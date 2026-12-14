import 'dart:async';
import 'dart:collection';

/// Synchronous listener callback registered on a [CancelToken].
typedef CancelListener = void Function();

/// Error reporter invoked when a synchronous [CancelListener] throws.
typedef CancelErrorHandler = void Function(Object error, StackTrace stackTrace);

/// Extensible base cause describing why a [CancelToken] was cancelled.
abstract base class CancelReason {
  /// Creates a [CancelReason].
  const CancelReason();

  /// Creates a reason indicating the owning resource was disposed.
  const factory CancelReason.disposed() = DisposedCancelReason;

  /// Creates a reason indicating a deadline timer expired after [duration].
  const factory CancelReason.timedOut(Duration duration) = TimedOutCancelReason;

  /// Creates a reason for an external or caller-triggered cancellation.
  const factory CancelReason.external([Object? cause, String? message]) =
      ExternalCancelReason;

  /// Creates a combined reason produced when all branches of `all` cancel.
  const factory CancelReason.combined(List<CancelReason> causes) =
      CombinedCancelReason;
}

/// Cancellation triggered by owning resource disposal.
final class DisposedCancelReason extends CancelReason {
  /// Creates a disposal cancellation reason.
  const DisposedCancelReason();

  @override
  bool operator ==(Object other) => other is DisposedCancelReason;

  @override
  int get hashCode => (DisposedCancelReason).hashCode;

  @override
  String toString() => 'DisposedCancelReason()';
}

/// Cancellation triggered when a deadline [duration] elapsed.
final class TimedOutCancelReason extends CancelReason {
  /// Creates a timeout cancellation reason for [duration].
  const TimedOutCancelReason(this.duration);

  /// Configured timeout duration that elapsed.
  final Duration duration;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimedOutCancelReason && other.duration == duration;

  @override
  int get hashCode => Object.hash(TimedOutCancelReason, duration);

  @override
  String toString() => 'TimedOutCancelReason($duration)';
}

/// External or caller-initiated cancellation reason.
final class ExternalCancelReason extends CancelReason {
  /// Creates an external cancellation reason with [cause] and [message].
  const ExternalCancelReason([this.cause, this.message]);

  /// Optional underlying cause object.
  final Object? cause;

  /// Optional diagnostic message.
  final String? message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExternalCancelReason &&
          other.cause == cause &&
          other.message == message;

  @override
  int get hashCode => Object.hash(ExternalCancelReason, cause, message);

  @override
  String toString() => 'ExternalCancelReason(cause: $cause, message: $message)';
}

/// Combined cancellation reason containing the constituent [causes] of `all`.
final class CombinedCancelReason extends CancelReason {
  /// Creates a combined cancellation reason wrapping [causes].
  const CombinedCancelReason(this.causes);

  /// Reasons contributed by each constituent branch.
  final List<CancelReason> causes;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! CombinedCancelReason ||
        other.causes.length != causes.length) {
      return false;
    }
    for (var i = 0; i < causes.length; i++) {
      if (other.causes[i] != causes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(causes);

  @override
  String toString() => 'CombinedCancelReason($causes)';
}

/// Exception thrown when a checkpoint observes a cancelled [CancelToken].
final class CancelledException implements Exception {
  /// Creates a cancellation exception carrying the winning [reason].
  const CancelledException(this.reason);

  /// Winning cancellation reason observed at the checkpoint.
  final CancelReason reason;

  @override
  String toString() => 'CancelledException($reason)';
}

/// Algebraic cooperative cancellation token forming a bounded distributive
/// lattice (`never` bottom, `cancelled` top, `any`/`|` join, `all`/`&` meet).
abstract interface class CancelToken {
  /// Bottom identity token that never cancels.
  static const CancelToken never = _NeverCancelToken();

  /// Top absorbing token that is already cancelled with [reason].
  ///
  /// When [onListenerError] is provided, late listeners added to this token
  /// report any synchronous exceptions to [onListenerError] instead of
  /// `Zone.current.handleUncaughtError`.
  static CancelToken cancelled([
    CancelReason? reason,
    CancelErrorHandler? onListenerError,
  ]) {
    if (reason == null && onListenerError == null) {
      return const _CancelledToken(ExternalCancelReason());
    }
    return _CancelledToken(
      reason ?? const ExternalCancelReason(),
      onListenerError: onListenerError,
    );
  }

  /// Join combinator cancelling synchronously when any input token cancels.
  ///
  /// When the lattice simplifies to a single non-cancelled survivor and
  /// [onListenerError] is omitted, returns the identical token instance; when
  /// [onListenerError] is provided, wraps the survivor so listener errors
  /// route to [onListenerError].
  static CancelToken any(
    Iterable<CancelToken> tokens, {
    CancelErrorHandler? onListenerError,
  }) {
    final nonNever = <CancelToken>[];
    for (final token in tokens) {
      if (token is! _NeverCancelToken) nonNever.add(token);
    }
    if (nonNever.isEmpty) return never;
    if (nonNever.length == 1) {
      final only = nonNever.single;
      final onlyReason = only.reason;
      if (onlyReason != null) {
        return cancelled(onlyReason, onListenerError);
      }
      return onListenerError == null
          ? only
          : _ErrorRoutedCancelToken(only, onListenerError);
    }

    final flat = <CancelToken>[];
    void visit(CancelToken token) {
      if (token is _NeverCancelToken) return;
      if (token is _AnyCancelToken && token._latchedReason == null) {
        final children = token._tokens;
        if (children != null) {
          for (final child in children) {
            visit(child);
          }
          return;
        }
      }
      if (!flat.any((existing) => identical(existing, token))) {
        flat.add(token);
      }
    }

    for (final token in nonNever) {
      visit(token);
    }
    if (flat.isEmpty) return never;
    for (final token in flat) {
      final currentReason = token.reason;
      if (currentReason != null) {
        return cancelled(currentReason, onListenerError);
      }
    }
    if (flat.length == 1) {
      final single = flat.single;
      return onListenerError == null
          ? single
          : _ErrorRoutedCancelToken(single, onListenerError);
    }
    return _AnyCancelToken(
      List<CancelToken>.unmodifiable(flat),
      onListenerError: onListenerError,
    );
  }

  /// Meet combinator cancelling once every input token cancels.
  ///
  /// When the lattice simplifies to a single non-cancelled survivor and
  /// [onListenerError] is omitted, returns the identical token instance; when
  /// [onListenerError] is provided, wraps the survivor so listener errors
  /// route to [onListenerError].
  static CancelToken all(
    Iterable<CancelToken> tokens, {
    CancelErrorHandler? onListenerError,
  }) {
    final nonCancelled = <CancelToken>[];
    var sawCancelled = false;
    CancelReason? lastCancelledReason;

    for (final token in tokens) {
      if (token is _NeverCancelToken) return never;
      if (token is _CancelledToken) {
        sawCancelled = true;
        lastCancelledReason = token.reason;
        continue;
      }
      nonCancelled.add(token);
    }
    if (nonCancelled.isEmpty) {
      return sawCancelled
          ? cancelled(lastCancelledReason, onListenerError)
          : cancelled(null, onListenerError);
    }
    if (nonCancelled.length == 1) {
      final single = nonCancelled.single;
      final singleReason = single.reason;
      if (singleReason != null) {
        return cancelled(singleReason, onListenerError);
      }
      return onListenerError == null
          ? single
          : _ErrorRoutedCancelToken(single, onListenerError);
    }

    final flat = <CancelToken>[];
    void visit(CancelToken token) {
      if (token is _AllCancelToken && token._latchedReason == null) {
        final children = token._tokens;
        if (children != null) {
          for (final child in children) {
            visit(child);
          }
          return;
        }
      }
      if (!flat.any((existing) => identical(existing, token))) {
        flat.add(token);
      }
    }

    for (final token in nonCancelled) {
      visit(token);
    }

    if (flat.isEmpty) {
      return sawCancelled
          ? cancelled(lastCancelledReason, onListenerError)
          : cancelled(null, onListenerError);
    }
    if (flat.length == 1) {
      final single = flat.single;
      final singleReason = single.reason;
      if (singleReason != null) {
        return cancelled(singleReason, onListenerError);
      }
      return onListenerError == null
          ? single
          : _ErrorRoutedCancelToken(single, onListenerError);
    }

    final reasons = <CancelReason>[];
    for (final token in flat) {
      final currentReason = token.reason;
      if (currentReason == null) {
        return _AllCancelToken(
          List<CancelToken>.unmodifiable(flat),
          onListenerError: onListenerError,
        );
      }
      reasons.add(currentReason);
    }
    return cancelled(
      CombinedCancelReason(List<CancelReason>.unmodifiable(reasons)),
      onListenerError,
    );
  }

  /// Deadline token that arms a timer while observed and expires after
  /// [duration].
  ///
  /// The internal `Timer` binds to the first observing `Zone` so `FakeAsync`
  /// tests advance deadlines deterministically; once latched, pending
  /// [whenCancelled] waiters resolve independently in their respective zones.
  static CancelToken timeout(
    Duration duration, {
    CancelErrorHandler? onListenerError,
  }) {
    if (duration <= Duration.zero) {
      return cancelled(TimedOutCancelReason(duration), onListenerError);
    }
    return _TimeoutCancelToken(duration, onListenerError: onListenerError);
  }

  /// Leaf token cancelling when [trigger] completes or fails.
  ///
  /// Attachment of the continuation callback to [trigger] binds to the
  /// construction `Zone`; once latched, pending [whenCancelled] waiters resolve
  /// independently in their respective zones.
  static CancelToken fromFuture(
    Future<void> trigger, {
    CancelReason? reason,
    CancelErrorHandler? onListenerError,
  }) => _FutureCancelToken(trigger, reason, onListenerError: onListenerError);

  /// Whether cancellation has been triggered.
  bool get isCancelled;

  /// Reason recorded on cancellation, or `null` while active.
  CancelReason? get reason;

  /// Future completing with the winning [CancelReason] once cancelled.
  Future<CancelReason> get whenCancelled;

  /// Registers [onCancel] and returns a callback that detaches it.
  CancelListener addListener(CancelListener onCancel);
}

/// Lattice operators and checkpoint helpers on [CancelToken].
extension CancelTokenAlgebra on CancelToken {
  /// Join (`this || other`): cancels as soon as either token cancels.
  CancelToken operator |(CancelToken other) =>
      CancelToken.any(<CancelToken>[this, other]);

  /// Meet (`this && other`): cancels once both tokens are cancelled.
  CancelToken operator &(CancelToken other) =>
      CancelToken.all(<CancelToken>[this, other]);

  /// Throws [CancelledException] synchronously if this token is cancelled.
  void throwIfCancelled() {
    final current = reason;
    if (current != null) throw CancelledException(current);
  }
}

/// Package-internal listener invocation helper isolating errors without
/// rethrowing.
void invokeCancelListener(
  CancelListener listener,
  CancelErrorHandler? onListenerError,
) {
  try {
    listener();
  } on Object catch (error, stackTrace) {
    reportCancelListenerError(error, stackTrace, onListenerError);
  }
}

/// Package-internal snapshot listener dispatch isolating every error without
/// rethrowing.
void dispatchCancelListeners(
  LinkedHashSet<CancelListener> listeners,
  CancelErrorHandler? onListenerError,
) {
  if (listeners.isEmpty) return;
  final snapshot = List<CancelListener>.of(listeners);
  listeners.clear();
  for (final listener in snapshot) {
    invokeCancelListener(listener, onListenerError);
  }
}

/// Package-internal error reporter routing exceptions through [onListenerError]
/// or falling back to `Zone.current.handleUncaughtError`.
void reportCancelListenerError(
  Object error,
  StackTrace stackTrace,
  CancelErrorHandler? onListenerError,
) {
  if (onListenerError != null) {
    try {
      onListenerError(error, stackTrace);
      return;
    } on Object catch (handlerError, handlerStack) {
      Zone.current.handleUncaughtError(handlerError, handlerStack);
      Zone.current.handleUncaughtError(error, stackTrace);
      return;
    }
  }
  Zone.current.handleUncaughtError(error, stackTrace);
}

void _noop() {}

final class _NeverCancelToken implements CancelToken {
  const _NeverCancelToken();

  static final Future<CancelReason> _neverFuture =
      Completer<CancelReason>().future;

  @override
  bool get isCancelled => false;

  @override
  CancelReason? get reason => null;

  @override
  Future<CancelReason> get whenCancelled => _neverFuture;

  @override
  CancelListener addListener(CancelListener onCancel) => _noop;
}

final class _CancelledToken implements CancelToken {
  const _CancelledToken(this._reason, {CancelErrorHandler? onListenerError})
    : _onListenerError = onListenerError;

  final CancelReason _reason;
  final CancelErrorHandler? _onListenerError;

  @override
  bool get isCancelled => true;

  @override
  CancelReason? get reason => _reason;

  @override
  Future<CancelReason> get whenCancelled => Future<CancelReason>.value(_reason);

  @override
  CancelListener addListener(CancelListener onCancel) {
    invokeCancelListener(onCancel, _onListenerError);
    return _noop;
  }
}

final class _ErrorRoutedCancelToken implements CancelToken {
  const _ErrorRoutedCancelToken(this._inner, this._onListenerError);

  final CancelToken _inner;
  final CancelErrorHandler _onListenerError;

  @override
  bool get isCancelled => _inner.isCancelled;

  @override
  CancelReason? get reason => _inner.reason;

  @override
  Future<CancelReason> get whenCancelled => _inner.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) => _inner.addListener(
    () => invokeCancelListener(onCancel, _onListenerError),
  );
}

abstract base class _LatchingCancelToken implements CancelToken {
  _LatchingCancelToken({CancelErrorHandler? onListenerError})
    : _onListenerError = onListenerError;

  final CancelErrorHandler? _onListenerError;
  LinkedHashSet<CancelListener>? _listeners;
  // One completer per awaiting Zone keeps a dead Zone from stalling live Zones.
  Map<Zone, Completer<CancelReason>>? _waiters;
  CancelReason? _latchedReason;

  bool get hasListeners => _listeners != null && _listeners!.isNotEmpty;
  bool get hasWaiters => _waiters != null && _waiters!.isNotEmpty;

  @override
  bool get isCancelled => reason != null;

  @override
  CancelReason? get reason => _latchedReason ?? pollReason();

  CancelReason? pollReason() => null;
  void ensureAttached();
  void maybeDetach();
  void detachUpstreams();

  @override
  Future<CancelReason> get whenCancelled {
    final current = reason;
    if (current != null) return Future<CancelReason>.value(current);
    final waiters = _waiters ??= <Zone, Completer<CancelReason>>{};
    final zone = Zone.current;
    final existed = waiters.containsKey(zone);
    final waiter = waiters.putIfAbsent(zone, Completer<CancelReason>.new);
    try {
      ensureAttached();
    } catch (_) {
      if (!existed && _latchedReason == null) {
        waiters.remove(zone);
        if (waiters.isEmpty) _waiters = null;
      }
      rethrow;
    }
    final latched = _latchedReason;
    if (latched != null && !waiter.isCompleted) {
      waiter.complete(latched);
    }
    return waiter.future;
  }

  @override
  CancelListener addListener(CancelListener onCancel) {
    if (reason != null) {
      invokeCancelListener(onCancel, _onListenerError);
      return _noop;
    }
    // Give each registration an independent identity so detaching one copy
    // preserves other registrations of the same callback.
    void wrapper() => onCancel();
    final listeners = _listeners ??= LinkedHashSet<CancelListener>.identity();
    listeners.add(wrapper);
    try {
      ensureAttached();
    } catch (_) {
      if (_latchedReason == null) {
        listeners.remove(wrapper);
        if (listeners.isEmpty) _listeners = null;
      }
      rethrow;
    }
    if (_latchedReason != null) {
      final current = _listeners;
      if (current != null && current.remove(wrapper)) {
        if (current.isEmpty) _listeners = null;
        invokeCancelListener(onCancel, _onListenerError);
        return _noop;
      }
    }
    return () {
      final current = _listeners;
      if (current != null && current.remove(wrapper) && current.isEmpty) {
        _listeners = null;
        maybeDetach();
      }
    };
  }

  void latch(CancelReason cancelReason) {
    if (_latchedReason != null) return;
    _latchedReason = cancelReason;
    detachUpstreams();
    final waiters = _waiters?.values.toList(growable: false);
    _waiters = null;
    if (waiters != null) {
      for (final waiter in waiters) {
        if (!waiter.isCompleted) {
          waiter.complete(cancelReason);
        }
      }
    }
    final listeners = _listeners;
    _listeners = null;
    if (listeners != null && listeners.isNotEmpty) {
      dispatchCancelListeners(listeners, _onListenerError);
    }
  }
}

final class _ReadOnlyCancelTokenView implements CancelToken {
  const _ReadOnlyCancelTokenView(this._inner);

  final CancelToken _inner;

  @override
  bool get isCancelled => _inner.isCancelled;

  @override
  CancelReason? get reason => _inner.reason;

  @override
  Future<CancelReason> get whenCancelled => _inner.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) =>
      _inner.addListener(onCancel);
}

final class _DelegateLatchingToken extends _LatchingCancelToken {
  _DelegateLatchingToken(this._owner, {super.onListenerError});

  final CancelTokenBase _owner;
  bool _attached = false;

  @override
  CancelReason? pollReason() {
    final polled = _owner.pollReason();
    if (polled != null) {
      latch(polled);
      return _latchedReason;
    }
    return null;
  }

  @override
  void ensureAttached() {
    if (_latchedReason != null || _attached) return;
    _attached = true;
    try {
      _owner.onAttach();
    } catch (_) {
      _attached = false;
      rethrow;
    }
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null || !_attached || hasListeners || hasWaiters) {
      return;
    }
    _attached = false;
    _owner.onDetach(terminal: false);
  }

  @override
  void detachUpstreams() {
    if (!_attached) return;
    _attached = false;
    _owner.onDetach(terminal: true);
  }
}

/// Reusable base class for custom lazy [CancelToken] adapters providing
/// ref-counted `0 -> 1` attachment, `1 -> 0` detachment, per-`Zone`
/// [whenCancelled] isolation, and error-isolated listener dispatch.
abstract base class CancelTokenBase implements CancelToken {
  /// Creates a custom lazy token adapter routing listener errors to
  /// [onListenerError].
  CancelTokenBase({CancelErrorHandler? onListenerError}) {
    _core = _DelegateLatchingToken(this, onListenerError: onListenerError);
  }

  late final _DelegateLatchingToken _core;

  /// Read-only [CancelToken] view delegating to the private latching core so
  /// downstream callers cannot downcast to [CancelTokenBase].
  late final CancelToken token = _ReadOnlyCancelTokenView(_core);

  /// Whether any synchronous cancellation listener is currently registered.
  bool get hasListeners => _core.hasListeners;

  /// Whether any `Zone` is currently awaiting [whenCancelled].
  bool get hasWaiters => _core.hasWaiters;

  /// Whether at least one listener or `whenCancelled` waiter is active.
  bool get hasObservers => hasListeners || hasWaiters;

  @override
  bool get isCancelled => _core.isCancelled;

  @override
  CancelReason? get reason => _core.reason;

  @override
  Future<CancelReason> get whenCancelled => _core.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) =>
      _core.addListener(onCancel);

  /// Polls external cancellation state lazily when read without observers.
  CancelReason? pollReason() => null;

  /// Called once on the `0 -> 1` observer transition before settling.
  void onAttach() {}

  /// Called on observer cleanup: with `terminal: false` on reversible
  /// `1 -> 0` detach, or with `terminal: true` once when attached work settles
  /// via [completeCancel] or polling.
  void onDetach({required bool terminal}) {}

  /// Completes cancellation idempotently with [cancelReason], detaches
  /// upstreams terminals, resolves per-`Zone` waiters, and notifies listeners.
  void completeCancel(CancelReason cancelReason) => _core.latch(cancelReason);
}

final class _AnyCancelToken extends _LatchingCancelToken {
  _AnyCancelToken(List<CancelToken> tokens, {super.onListenerError})
    : _tokens = tokens;

  List<CancelToken>? _tokens;
  List<CancelListener>? _detaches;

  @override
  CancelReason? pollReason() {
    final tokens = _tokens;
    if (tokens == null) return null;
    for (final token in tokens) {
      final childReason = token.reason;
      if (childReason != null) {
        latch(childReason);
        return _latchedReason;
      }
    }
    return null;
  }

  @override
  void ensureAttached() {
    if (_latchedReason != null || _detaches != null) return;
    final tokens = _tokens;
    if (tokens == null) return;
    final detaches = <CancelListener>[];
    _detaches = detaches;
    for (final token in tokens) {
      detaches.add(
        token.addListener(() {
          if (_latchedReason == null) {
            latch(token.reason ?? const ExternalCancelReason());
          }
        }),
      );
      if (_latchedReason != null) break;
    }
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null || hasListeners || hasWaiters) {
      return;
    }
    final detaches = _detaches;
    _detaches = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }

  @override
  void detachUpstreams() {
    final detaches = _detaches;
    _detaches = null;
    _tokens = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }
}

final class _AllCancelToken extends _LatchingCancelToken {
  _AllCancelToken(List<CancelToken> tokens, {super.onListenerError})
    : _tokens = tokens;

  List<CancelToken>? _tokens;
  List<CancelListener>? _detaches;

  CombinedCancelReason? _checkAllCancelled(List<CancelToken> tokens) {
    final reasons = <CancelReason>[];
    for (final token in tokens) {
      final childReason = token.reason;
      if (childReason == null) return null;
      reasons.add(childReason);
    }
    return CombinedCancelReason(List<CancelReason>.unmodifiable(reasons));
  }

  @override
  CancelReason? pollReason() {
    final tokens = _tokens;
    if (tokens == null) return null;
    final combined = _checkAllCancelled(tokens);
    if (combined != null) {
      latch(combined);
      return _latchedReason;
    }
    return null;
  }

  void _onBranchCancelled() {
    if (_latchedReason != null) return;
    final tokens = _tokens;
    if (tokens == null) return;
    final combined = _checkAllCancelled(tokens);
    if (combined != null) {
      latch(combined);
    }
  }

  @override
  void ensureAttached() {
    if (_latchedReason != null || _detaches != null) return;
    final tokens = _tokens;
    if (tokens == null) return;
    final detaches = <CancelListener>[];
    _detaches = detaches;
    for (final token in tokens) {
      detaches.add(token.addListener(_onBranchCancelled));
      if (_latchedReason != null) break;
    }
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null || hasListeners || hasWaiters) {
      return;
    }
    final detaches = _detaches;
    _detaches = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }

  @override
  void detachUpstreams() {
    final detaches = _detaches;
    _detaches = null;
    _tokens = null;
    if (detaches != null) {
      for (final detach in detaches) {
        detach();
      }
    }
  }
}

final class _TimeoutCancelToken extends _LatchingCancelToken {
  _TimeoutCancelToken(this._duration, {super.onListenerError});

  final Duration _duration;
  Timer? _timer;

  @override
  void ensureAttached() {
    if (_latchedReason != null || _timer != null) return;
    _timer = Timer(_duration, () {
      _timer = null;
      latch(TimedOutCancelReason(_duration));
    });
  }

  @override
  void maybeDetach() {
    if (_latchedReason != null || hasListeners || hasWaiters) {
      return;
    }
    _timer?.cancel();
    _timer = null;
  }

  @override
  void detachUpstreams() {
    _timer?.cancel();
    _timer = null;
  }
}

final class _FutureCancelToken extends _LatchingCancelToken {
  _FutureCancelToken(
    Future<void> trigger,
    CancelReason? reason, {
    super.onListenerError,
  }) {
    unawaited(
      trigger.then<void>(
        (_) => latch(reason ?? const ExternalCancelReason()),
        onError: (Object error, StackTrace _) =>
            latch(reason ?? ExternalCancelReason(error)),
      ),
    );
  }

  @override
  void ensureAttached() {}

  @override
  void maybeDetach() {}

  @override
  void detachUpstreams() {}
}
