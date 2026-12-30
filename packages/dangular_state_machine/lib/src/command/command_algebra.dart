import 'dart:async';

import '../cancel/contract.dart';
import '../state/contract.dart';
import 'contract.dart';

/// Reader (`local`) and Lens (`focus`) projections over [CommandContext].
extension CommandContextAlgebra<S, E> on CommandContext<S, E> {
  /// Returns a scoped view adding [token] to both [cancelToken] and [emit].
  ///
  /// When either the outer command token or [token] cancels, `emit.isDone`
  /// flips `true` synchronously and scoped `onEach`/`forEach` stream
  /// subscriptions detach immediately without cancelling the outer command.
  CommandContext<S, E> withCancel(CancelToken token) {
    if (identical(token, CancelToken.never)) return this;
    final scoped = cancelToken | token;
    if (identical(scoped, cancelToken)) return this;
    return _CancelScopedContext<S, E>(this, scoped);
  }

  /// Returns a view replacing [event] with [event] while preserving all other
  /// context channels.
  CommandContext<S, E2> withEvent<E2>(E2 event) =>
      _EventScopedContext<S, E, E2>(this, event);

  /// Returns a view overriding local capability lookup for [T] (and its
  /// non-`Object` supertypes) with [value].
  CommandContext<S, E> withCapability<T extends Object>(T value) =>
      _CapabilityScopedContext<S, E, T>(this, value);

  /// Projects this context onto sub-state [SubS] using a `(get, set)` lens.
  ///
  /// Reads project the current state through [get]; emissions merge against the
  /// latest outer state through [set].
  CommandContext<SubS, E> focus<SubS>({
    required SubS Function(S state) get,
    required S Function(S current, SubS next) set,
  }) => _FocusedCommandContext<S, SubS, E>(this, get, set);

  /// Emits `transform(currentState)` when active and seeded.
  ///
  /// Returns `true` if a new state was emitted, or `false` when cancelled or
  /// unseeded.
  bool update(S Function(S current) transform) {
    if (emit.isDone || cancelToken.isCancelled || !hasState) return false;
    emit(transform(currentState));
    return true;
  }

  /// Evaluates a Reader projection [selector] against this context.
  R read<R>(R Function(CommandContext<S, E> context) selector) =>
      selector(this);
}

/// Profunctor, Lens, and policy combinators on [Command].
extension CommandAlgebra<S, E> on Command<S, E> {
  /// Lifts this command to outer events [OuterE] mapped synchronously by
  /// [extract].
  Command<S, OuterE> contramapEvent<OuterE>(E Function(OuterE event) extract) =>
      _ContramapEventCommand<S, E, OuterE>(this, extract);

  /// Lifts this sub-state command to outer state [OuterS] via a `(get, set)`
  /// lens.
  Command<OuterS, E> focusState<OuterS>({
    required S Function(OuterS state) get,
    required OuterS Function(OuterS current, S next) set,
  }) => _FocusedStateCommand<OuterS, S, E>(this, get, set);

  /// Returns a command with concurrency [policy] applied while preserving all
  /// lifecycle hooks and event matching.
  Command<S, E> withPolicy(CommandPolicy policy) =>
      _PolicyCommand<S, E>(this, policy);

  /// Returns a command attaching a per-run scoped [CancelToken] built from each
  /// outer context before `before` runs.
  Command<S, E> withScopedCancel(
    CancelToken Function(CommandContext<S, E> context) buildToken,
  ) => _ScopedCancelCommand<S, E>(this, buildToken);

  /// Returns a command joining [token] into each run's scoped context.
  Command<S, E> withCancelToken(CancelToken token) =>
      withScopedCancel((_) => token);

  /// Returns a command arming a fresh deadline of [duration] for each run.
  Command<S, E> withTimeout(Duration duration) =>
      withScopedCancel((_) => CancelToken.timeout(duration));
}

final class _CancelScopedContext<S, E> implements CommandContext<S, E> {
  _CancelScopedContext(this._source, this.cancelToken);

  final CommandContext<S, E> _source;

  @override
  final CancelToken cancelToken;

  @override
  late final CommandEmitter<S> emit = _ScopedCommandEmitter<S>(
    _source.emit,
    cancelToken,
  );

  @override
  E get event => _source.event;

  @override
  S get currentState => _source.currentState;

  @override
  S? get currentStateOrNull => _source.currentStateOrNull;

  @override
  bool get hasState => _source.hasState;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _source.reportError(error, stackTrace);

  @override
  T? capability<T extends Object>() => _source.capability<T>();
}

final class _ScopedCommandEmitter<S> implements CommandEmitter<S> {
  _ScopedCommandEmitter(this._source, this._scopedToken);

  final CommandEmitter<S> _source;
  final CancelToken _scopedToken;

  @override
  bool get isDone => _source.isDone || _scopedToken.isCancelled;

  @override
  void call(S nextState) {
    if (!isDone) _source(nextState);
  }

  @override
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    if (isDone) return Future<void>.value();
    final proxy = StreamController<T>(sync: true);
    // Cancelled deterministically by cleanup() on done, error, or token cancel.
    // ignore: cancel_subscriptions
    StreamSubscription<T>? sourceSub;
    VoidCallback? detachToken;
    var cleaned = false;

    void cleanup() {
      if (cleaned) return;
      cleaned = true;
      detachToken?.call();
      detachToken = null;
      final sub = sourceSub;
      sourceSub = null;
      if (sub != null) {
        unawaited(sub.cancel().then<void>((_) {}, onError: (Object _) {}));
      }
      if (!proxy.isClosed) {
        unawaited(proxy.close());
      }
    }

    proxy
      ..onListen = () {
        if (cleaned || isDone) {
          cleanup();
          return;
        }
        try {
          sourceSub = stream.listen(
            (data) {
              if (!cleaned && !isDone && !proxy.isClosed) {
                proxy.add(data);
              }
            },
            onError: (Object error, StackTrace stack) {
              if (!cleaned && !isDone && !proxy.isClosed) {
                proxy.addError(error, stack);
              }
            },
            onDone: cleanup,
          );
          if (cleaned) {
            final sub = sourceSub;
            sourceSub = null;
            if (sub != null) {
              unawaited(
                sub.cancel().then<void>((_) {}, onError: (Object _) {}),
              );
            }
          }
        } catch (error, stack) {
          if (!cleaned && !isDone && !proxy.isClosed) {
            proxy.addError(error, stack);
          }
          cleanup();
        }
      }
      ..onPause = () {
        sourceSub?.pause();
      }
      ..onResume = () {
        sourceSub?.resume();
      }
      ..onCancel = cleanup;

    detachToken = _scopedToken.addListener(cleanup);
    if (cleaned) return Future<void>.value();

    return _source
        .onEach<T>(
          proxy.stream,
          onData: (data) {
            if (!isDone) onData(data);
          },
          onError: onError == null
              ? null
              : (error, stack) {
                  if (!isDone) onError(error, stack);
                },
        )
        .whenComplete(cleanup);
  }

  @override
  Future<void> forEach<T>(
    Stream<T> stream, {
    required S Function(T data) onData,
    S Function(Object error, StackTrace stackTrace)? onError,
  }) => onEach<T>(
    stream,
    onData: (data) => call(onData(data)),
    onError: onError == null
        ? null
        : (error, stack) => call(onError(error, stack)),
  );
}

final class _EventScopedContext<S, E, E2> implements CommandContext<S, E2> {
  const _EventScopedContext(this._source, this.event);

  final CommandContext<S, E> _source;

  @override
  final E2 event;

  @override
  S get currentState => _source.currentState;

  @override
  S? get currentStateOrNull => _source.currentStateOrNull;

  @override
  bool get hasState => _source.hasState;

  @override
  CommandEmitter<S> get emit => _source.emit;

  @override
  CancelToken get cancelToken => _source.cancelToken;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _source.reportError(error, stackTrace);

  @override
  T? capability<T extends Object>() => _source.capability<T>();
}

final class _CapabilityScopedContext<S, E, T extends Object>
    implements CommandContext<S, E> {
  const _CapabilityScopedContext(this._source, this._value);

  final CommandContext<S, E> _source;
  final T _value;

  @override
  E get event => _source.event;

  @override
  S get currentState => _source.currentState;

  @override
  S? get currentStateOrNull => _source.currentStateOrNull;

  @override
  bool get hasState => _source.hasState;

  @override
  CommandEmitter<S> get emit => _source.emit;

  @override
  CancelToken get cancelToken => _source.cancelToken;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _source.reportError(error, stackTrace);

  @override
  C? capability<C extends Object>() {
    if (C == T) return _value as C;
    if (C != Object && _value is C) return _value as C;
    return _source.capability<C>();
  }
}

final class _FocusedCommandContext<OuterS, SubS, E>
    implements CommandContext<SubS, E> {
  _FocusedCommandContext(this._source, this._get, this._set);

  final CommandContext<OuterS, E> _source;
  final SubS Function(OuterS state) _get;
  final OuterS Function(OuterS current, SubS next) _set;

  @override
  late final CommandEmitter<SubS> emit = _FocusedCommandEmitter<OuterS, SubS>(
    _source,
    _set,
  );

  @override
  E get event => _source.event;

  @override
  SubS get currentState => _get(_source.currentState);

  @override
  SubS? get currentStateOrNull =>
      _source.hasState ? _get(_source.currentState) : null;

  @override
  bool get hasState => _source.hasState;

  @override
  CancelToken get cancelToken => _source.cancelToken;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _source.reportError(error, stackTrace);

  @override
  T? capability<T extends Object>() => _source.capability<T>();
}

final class _FocusedCommandEmitter<OuterS, SubS>
    implements CommandEmitter<SubS> {
  const _FocusedCommandEmitter(this._source, this._set);

  final CommandContext<OuterS, dynamic> _source;
  final OuterS Function(OuterS current, SubS next) _set;

  @override
  bool get isDone => _source.emit.isDone;

  @override
  void call(SubS nextState) {
    if (isDone || !_source.hasState) return;
    _source.emit(_set(_source.currentState, nextState));
  }

  @override
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) => _source.emit.onEach<T>(stream, onData: onData, onError: onError);

  @override
  Future<void> forEach<T>(
    Stream<T> stream, {
    required SubS Function(T data) onData,
    SubS Function(Object error, StackTrace stackTrace)? onError,
  }) => _source.emit.onEach<T>(
    stream,
    onData: (data) => call(onData(data)),
    onError: onError == null
        ? null
        : (error, stack) => call(onError(error, stack)),
  );
}

final class _PairedCommandContext<OuterS, OuterE>
    implements CommandContext<OuterS, OuterE> {
  const _PairedCommandContext(this.outer, this.inner, {this.onDispose});

  final CommandContext<OuterS, OuterE> outer;
  final CommandContext<dynamic, dynamic> inner;
  final VoidCallback? onDispose;

  @override
  OuterE get event => outer.event;

  @override
  OuterS get currentState => outer.currentState;

  @override
  OuterS? get currentStateOrNull => outer.currentStateOrNull;

  @override
  bool get hasState => outer.hasState;

  @override
  CommandEmitter<OuterS> get emit => outer.emit;

  @override
  CancelToken get cancelToken => inner.cancelToken;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      outer.reportError(error, stackTrace);

  @override
  T? capability<T extends Object>() => outer.capability<T>();
}

final class _ContramapEventCommand<S, InnerE, OuterE>
    extends Command<S, OuterE> {
  const _ContramapEventCommand(this._inner, this._extract);

  final Command<S, InnerE> _inner;
  final InnerE Function(OuterE event) _extract;

  @override
  CommandPolicy get policy => _inner.policy;

  CommandContext<S, InnerE> _resolveInner(CommandContext<S, OuterE> context) =>
      context is _PairedCommandContext<S, OuterE>
      ? context.inner as CommandContext<S, InnerE>
      : _inner.bindContext(context.withEvent<InnerE>(_extract(context.event)));

  @override
  CommandContext<S, OuterE> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    final outer = super.bindContext(context);
    final inner = _inner.bindContext(
      outer.withEvent<InnerE>(_extract(outer.event)),
    );
    return _PairedCommandContext<S, OuterE>(outer, inner);
  }

  @override
  FutureOr<void> before(CommandContext<S, OuterE> context) =>
      _inner.before(_resolveInner(context));

  @override
  FutureOr<void> execute(CommandContext<S, OuterE> context) =>
      _inner.execute(_resolveInner(context));

  @override
  FutureOr<void> onError(
    CommandContext<S, OuterE> context,
    Object error,
    StackTrace stackTrace,
  ) => _inner.onError(_resolveInner(context), error, stackTrace);

  @override
  FutureOr<void> after(CommandContext<S, OuterE> context) =>
      _inner.after(_resolveInner(context));
}

final class _FocusedStateCommand<OuterS, SubS, E> extends Command<OuterS, E> {
  const _FocusedStateCommand(this._inner, this._get, this._set);

  final Command<SubS, E> _inner;
  final SubS Function(OuterS state) _get;
  final OuterS Function(OuterS current, SubS next) _set;

  @override
  Type get eventType => _inner.eventType;

  @override
  bool matches(Object? event) => _inner.matches(event);

  @override
  CommandPolicy get policy => _inner.policy;

  CommandContext<SubS, E> _resolveInner(CommandContext<OuterS, E> context) =>
      context is _PairedCommandContext<OuterS, E>
      ? context.inner as CommandContext<SubS, E>
      : _inner.bindContext(context.focus<SubS>(get: _get, set: _set));

  @override
  CommandContext<OuterS, E> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    final outer = super.bindContext(context);
    final inner = _inner.bindContext(outer.focus<SubS>(get: _get, set: _set));
    return _PairedCommandContext<OuterS, E>(outer, inner);
  }

  @override
  FutureOr<void> before(CommandContext<OuterS, E> context) =>
      _inner.before(_resolveInner(context));

  @override
  FutureOr<void> execute(CommandContext<OuterS, E> context) =>
      _inner.execute(_resolveInner(context));

  @override
  FutureOr<void> onError(
    CommandContext<OuterS, E> context,
    Object error,
    StackTrace stackTrace,
  ) => _inner.onError(_resolveInner(context), error, stackTrace);

  @override
  FutureOr<void> after(CommandContext<OuterS, E> context) =>
      _inner.after(_resolveInner(context));
}

final class _PolicyCommand<S, E> extends Command<S, E> {
  const _PolicyCommand(this._inner, this.policy);

  final Command<S, E> _inner;

  @override
  final CommandPolicy policy;

  @override
  Type get eventType => _inner.eventType;

  @override
  bool matches(Object? event) => _inner.matches(event);

  @override
  CommandContext<S, E> bindContext(CommandContext<dynamic, dynamic> context) =>
      _inner.bindContext(context);

  @override
  FutureOr<void> before(CommandContext<S, E> context) => _inner.before(context);

  @override
  FutureOr<void> execute(CommandContext<S, E> context) =>
      _inner.execute(context);

  @override
  FutureOr<void> onError(
    CommandContext<S, E> context,
    Object error,
    StackTrace stackTrace,
  ) => _inner.onError(context, error, stackTrace);

  @override
  FutureOr<void> after(CommandContext<S, E> context) => _inner.after(context);
}

final class _ScopedCancelCommand<S, E> extends Command<S, E> {
  const _ScopedCancelCommand(this._inner, this._buildToken);

  final Command<S, E> _inner;
  final CancelToken Function(CommandContext<S, E> context) _buildToken;

  @override
  Type get eventType => _inner.eventType;

  @override
  bool matches(Object? event) => _inner.matches(event);

  @override
  CommandPolicy get policy => _inner.policy;

  CommandContext<S, E> _resolveInner(CommandContext<S, E> context) =>
      context is _PairedCommandContext<S, E>
      ? context.inner as CommandContext<S, E>
      : _inner.bindContext(context.withCancel(_buildToken(context)));

  @override
  CommandContext<S, E> bindContext(CommandContext<dynamic, dynamic> context) {
    final outer = super.bindContext(context);
    final inner = _inner.bindContext(outer.withCancel(_buildToken(outer)));
    // Arm lazy deadline/signal tokens on entry and detach deterministically in
    // after() so fast runs cancel unused timers.
    try {
      final detach = inner.cancelToken.addListener(_noopCancel);
      return _PairedCommandContext<S, E>(outer, inner, onDispose: detach);
    } catch (_) {
      final Object innerObj = inner;
      if (innerObj is _PairedCommandContext<dynamic, dynamic>) {
        innerObj.onDispose?.call();
      }
      rethrow;
    }
  }

  @override
  FutureOr<void> before(CommandContext<S, E> context) =>
      _inner.before(_resolveInner(context));

  @override
  FutureOr<void> execute(CommandContext<S, E> context) =>
      _inner.execute(_resolveInner(context));

  @override
  FutureOr<void> onError(
    CommandContext<S, E> context,
    Object error,
    StackTrace stackTrace,
  ) => _inner.onError(_resolveInner(context), error, stackTrace);

  @override
  FutureOr<void> after(CommandContext<S, E> context) {
    final onDispose = context is _PairedCommandContext<S, E>
        ? context.onDispose
        : null;
    try {
      final result = _inner.after(_resolveInner(context));
      if (result is Future<void>) {
        return result.whenComplete(() => onDispose?.call());
      }
      onDispose?.call();
      return result;
    } catch (_) {
      onDispose?.call();
      rethrow;
    }
  }
}

void _noopCancel() {}
