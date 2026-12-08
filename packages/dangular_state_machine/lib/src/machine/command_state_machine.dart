import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import '../cancel/cancel_token_controller.dart';
import '../cancel/contract.dart';
import '../command/contract.dart';
import '../state/contract.dart';
import '../state/state_emitter.dart';
import 'contract.dart';

/// Command-driven [StateMachine] base. Override [onInit] and [onDispose].
abstract class CommandStateMachine<S, E> implements StateMachine<S, E> {
  /// Creates a [CommandStateMachine] with optional state, cancel token, and
  /// emitter.
  CommandStateMachine({
    S? initialState,
    CancelToken? parentCancelToken,
    Iterable<StateMachineObserver> observers = const [],
    MutableStateSource<S>? stateEmitter,
    List<StateDerivedOverride<S?, Object?>> derivedOverrides = const [],
  }) : _emitter =
           stateEmitter ??
           StateEmitter<S>(
             initialState: initialState,
             overrides: derivedOverrides,
           ),
       _ownsEmitter = stateEmitter == null,
       _cancel = CancelTokenController(parent: parentCancelToken) {
    if (stateEmitter != null) {
      for (final entry in derivedOverrides) {
        stateEmitter.overrideDerived(entry.token, entry.replacement);
      }
    }
    _observers.addAll(observers);
    _cancel.addListener(_cancelWork);
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      _notify(() => observer.onCreate(this));
    }
  }

  final MutableStateSource<S> _emitter;
  final bool _ownsEmitter;
  final CancelTokenController _cancel;
  final _observers = LinkedHashSet<StateMachineObserver>.identity();
  final _disposers = <FutureOr<void> Function()>[];
  final _capabilities = <Type, Object>{};
  final _runners = <Type, _Runner<S, E>>{};
  final _pending = <_Settlement>{};
  Future<void>? _initFuture;
  Future<void>? _disposeFuture;
  bool _initialized = false;
  bool _disposing = false;
  bool _disposed = false;

  /// Commands declared directly by this state machine.
  List<Command<S, dynamic>> get commands => const [];

  /// Commands delegated to this state machine from collaborators.
  List<Command<S, dynamic>> get delegatedCommands => const [];
  @override
  StateSource<S> get state => _emitter;
  @override
  bool get isInitialized => _initialized;
  @override
  bool get isDisposing => _disposing;
  @override
  bool get isDisposed => _disposed;

  /// Token cancelled when this machine is disposed or its parent cancels.
  CancelToken get cancelToken => _cancel.token;
  bool get _inactive => _disposing || _disposed || _cancel.isCancelled;

  @override
  FutureOr<void> init() {
    if (_initialized) return _initFuture;
    if (_inactive) return null;
    final registered = <Type, _Runner<S, E>>{};
    for (final command in [...commands, ...delegatedCommands]) {
      if (registered.containsKey(command.eventType)) {
        throw StateError('Duplicate command for ${command.eventType}.');
      }
      registered[command.eventType] = _Runner(this, command);
    }
    _runners.addAll(registered);
    _initialized = true;
    final result = onInit();
    if (result is Future<void>) {
      _initFuture = result;
      return result;
    }
  }

  /// Hook invoked once when [init] runs.
  FutureOr<void> onInit() {}

  /// Hook invoked during [dispose] after registered disposers run.
  FutureOr<void> onDispose() {}

  /// Hook invoked when an unhandled [error] and [stackTrace] are reported.
  void onError(Object error, StackTrace stackTrace) {}

  /// Registers a replacement [Signal] for [token] before its first lookup.
  void overrideDerived<R>(StateDerived<S?, R> token, Signal<R> replacement) =>
      _emitter.overrideDerived(token, replacement);

  /// Registers a [disposer] to run on [dispose], or now if already inactive.
  void registerDisposer(FutureOr<void> Function() disposer) {
    if (_inactive) {
      _consume(disposer);
    } else {
      _disposers.add(disposer);
    }
  }

  /// Registers a [capability] instance keyed by [T].
  void registerCapability<T extends Object>(T capability) {
    _capabilities[T] = capability;
  }

  /// Returns the registered capability of type [T], or `null` if absent.
  T? capability<T extends Object>() => _capabilities[T] as T?;

  @override
  FutureOr<void> dispose() {
    if (_disposing || _disposed) return _disposeFuture;
    _disposing = true;
    // Install the future before callbacks can reenter disposal.
    final completion = Completer<void>();
    _disposeFuture = completion.future;
    try {
      _cancel.cancel();
    } catch (error, stack) {
      _reportError(error, stack);
    }
    _cancelWork();
    final steps = <FutureOr<void> Function()>[
      ..._disposers.reversed.map(
        (dispose) =>
            () => _consume(dispose),
      ),
      () => _consume(onDispose),
    ];
    _disposers.clear();
    void finish() {
      if (_ownsEmitter) _emitter.close();
      _cancel.dispose();
      _disposed = true;
      _disposing = false;
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        _notify(() => observer.onDispose(this));
      }
      _observers.clear();
      _capabilities.clear();
      completion.complete();
    }

    final result = _steps(steps);
    if (result is Future<void>) {
      unawaited(result.then((_) => finish()));
      return completion.future;
    }
    finish();
  }

  void _cancelWork() {
    for (final runner in _runners.values) {
      runner.cancel();
    }
    for (final settlement in List<_Settlement>.of(_pending)) {
      settlement.complete();
    }
    _pending.clear();
  }

  @override
  void registerObserver(StateMachineObserver observer) {
    if (_disposing || _disposed) return;
    if (_observers.add(observer)) _notify(() => observer.onCreate(this));
  }

  @override
  void unregisterObserver(StateMachineObserver observer) =>
      _observers.remove(observer);

  @override
  void add(E event) => _dispatch(event, false);

  @override
  Future<void> addCompletable(E event) => _dispatch(event, true);

  Future<void> _dispatch(E event, bool shouldComplete) {
    final settlement = _Settlement(event);
    if (_inactive) {
      settlement.complete();
      return settlement.future;
    }
    if (!_initialized) {
      throw StateError('Initialize the state machine before adding events.');
    }
    _pending.add(settlement);
    void finish() {
      settlement.complete();
      _pending.remove(settlement);
    }

    var invoked = false;
    FutureOr<void> run(E scheduled) {
      if (invoked || _inactive || settlement.isComplete) {
        finish();
        return null;
      }
      invoked = true;
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        if (scheduled != null) {
          _notify(() => observer.onEvent(this, scheduled as Object));
        }
      }
      final runner = _runners[scheduled.runtimeType];
      if (runner == null) {
        _reportError(
          StateError('No command for ${scheduled.runtimeType}.'),
          StackTrace.current,
        );
        finish();
        return null;
      }
      return _then(_consume(() => runner.add(scheduled)), finish);
    }

    final result = _consume(
      () => scheduleEvent(event, run, shouldComplete: shouldComplete),
    );
    if (result is Future<void>) {
      unawaited(
        result.then((_) {
          if (!invoked) finish();
        }),
      );
    } else if (!invoked) {
      finish();
    }
    return settlement.future;
  }

  /// Returns a future for a queued event's lifetime, or returns now to drop it.
  FutureOr<void> scheduleEvent(
    E event,
    FutureOr<void> Function(E scheduled) run, {
    required bool shouldComplete,
  }) => run(event);

  void _emit(S next) {
    if (_inactive) return;
    final previous = _emitter.valueOrNull;
    _emitter.emit(next);
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      _notify(() => observer.onChange(this, previous, next));
    }
  }

  void _notify(void Function() callback) {
    try {
      callback();
    } catch (error, stack) {
      _reportError(error, stack);
    }
  }

  void _reportError(Object error, StackTrace stack) {
    // Error reporting must not interrupt cleanup or settlement.
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      try {
        observer.onError(this, error, stack);
      } catch (_) {
        /* Isolate observers. */
      }
    }
    try {
      onError(error, stack);
    } catch (_) {
      /* Isolate error callbacks. */
    }
  }

  FutureOr<void> _consume(FutureOr<void> Function() callback) {
    try {
      final result = callback();
      if (result is Future<void>) {
        return result.catchError((Object error, StackTrace stack) {
          _reportError(error, stack);
        });
      }
    } catch (error, stack) {
      _reportError(error, stack);
    }
  }
}

FutureOr<void> _then(FutureOr<void> first, FutureOr<void> Function() next) {
  if (first is Future<void>) return first.then((_) => next());
  return next();
}

FutureOr<void> _steps(List<FutureOr<void> Function()> steps) {
  for (var i = 0; i < steps.length; i++) {
    final result = steps[i]();
    if (result is Future<void>) {
      return result.then((_) => _steps(steps.sublist(i + 1)));
    }
  }
}

final class _Settlement {
  _Settlement(this.event);
  final Object? event;
  final _completer = Completer<void>();
  Future<void> get future => _completer.future;
  bool get isComplete => _completer.isCompleted;
  void complete() {
    if (!_completer.isCompleted) _completer.complete();
    final value = event;
    if (value is CompletableEvent && !value.completer.isCompleted) {
      value.completer.complete();
    }
  }
}

final class _Job<E> {
  _Job(this.event);
  final E event;
  final done = Completer<void>();
  CancelTokenController? cancel;
  void settle() {
    if (!done.isCompleted) done.complete();
  }
}

final class _Runner<S, E> {
  _Runner(this.machine, this.command);
  final CommandStateMachine<S, E> machine;
  final Command<S, dynamic> command;
  final _queue = Queue<_Job<E>>();
  final _active = <_Job<E>>{};
  _Job<E>? _debounced;
  Timer? _timer;

  FutureOr<void> add(E event) {
    final job = _Job(event);
    final duration = command.policy.debounce;
    if (duration != null) {
      _timer?.cancel();
      _debounced?.settle();
      _debounced = job;
      _timer = Timer(duration, () {
        _debounced = null;
        _timer = null;
        _accept(job);
      });
      return job.done.future;
    }
    _accept(job);
    return job.done.isCompleted ? null : job.done.future;
  }

  void _accept(_Job<E> job) {
    if (machine._inactive) {
      job.settle();
      return;
    }
    switch (command.policy.kind) {
      case EventPolicyKind.droppable:
        if (_active.isNotEmpty) {
          job.settle();
          return;
        }
      case EventPolicyKind.restartable:
        for (final active in List<_Job<E>>.of(_active)) {
          try {
            active.cancel?.cancel();
          } catch (error, stack) {
            machine._reportError(error, stack);
          }
          active.settle();
        }
        _active.clear();
      case EventPolicyKind.sequential:
        if (_active.isNotEmpty) {
          _queue.add(job);
          return;
        }
      case EventPolicyKind.inline:
      case EventPolicyKind.concurrent:
        break;
    }
    _start(job);
  }

  void _start(_Job<E> job) {
    final controller = job.cancel = CancelTokenController(
      parent: machine.cancelToken,
    );
    _active.add(job);
    final source = _Context<S, E>(machine, job.event, controller.token);
    void finish() {
      source.emitter.finish();
      controller.dispose();
      _active.remove(job);
      job.settle();
      if (_queue.isNotEmpty && !machine._inactive) _start(_queue.removeFirst());
    }

    final CommandContext<S, dynamic> context;
    try {
      context = command.bindContext(source);
    } catch (error, stack) {
      machine._reportError(error, stack);
      finish();
      return;
    }

    FutureOr<void> failure(Object error, StackTrace stack) {
      machine._reportError(error, stack);
      return machine._consume(
        () => command.afterFailure(context, error, stack),
      );
    }

    FutureOr<void> action() => _steps([
      () => command.before(context),
      () {
        if (!context.cancelToken.isCancelled) return command.execute(context);
      },
      () {
        if (!context.cancelToken.isCancelled) {
          return command.afterSuccess(context);
        }
      },
    ]);

    FutureOr<void> guarded() {
      try {
        final result = action();
        if (result is Future<void>) {
          return result.catchError(
            (Object error, StackTrace stack) => failure(error, stack),
          );
        }
      } catch (error, stack) {
        return failure(error, stack);
      }
    }

    final result = machine._consume(
      () => _then(
        guarded(),
        () => machine._consume(() => command.after(context)),
      ),
    );
    if (result is Future<void>) {
      unawaited(result.then((_) => finish()));
    } else {
      finish();
    }
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _debounced?.settle();
    _debounced = null;
    for (final job in _queue) {
      job.settle();
    }
    _queue.clear();
    for (final job in List<_Job<E>>.of(_active)) {
      try {
        job.cancel?.cancel();
      } catch (error, stack) {
        machine._reportError(error, stack);
      }
      job.settle();
    }
    _active.clear();
  }
}

final class _Context<S, E> implements CommandContext<S, E> {
  _Context(this.machine, this.event, this.cancelToken) {
    emitter = _Emitter(cancelToken, machine._emit);
  }
  final CommandStateMachine<S, E> machine;
  late final _Emitter<S> emitter;
  @override
  final E event;
  @override
  final CancelToken cancelToken;
  @override
  CommandEmitter<S> get emit => emitter;
  @override
  S get currentState => machine.state.value;
  @override
  S? get currentStateOrNull => machine.state.valueOrNull;
  @override
  bool get hasState => machine.state.hasValue;
  @override
  T? capability<T extends Object>() => machine.capability<T>();
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      machine._reportError(error, stackTrace ?? StackTrace.current);
}

final class _Emitter<S> implements CommandEmitter<S> {
  _Emitter(this.token, this.emit) {
    _detach = token.addListener(finish);
  }
  final CancelToken token;
  final void Function(S) emit;
  final _bindings = <void Function()>[];
  VoidCallback? _detach;
  bool _done = false;
  @override
  bool get isDone => _done || token.isCancelled;
  @override
  void call(S nextState) {
    if (!isDone) emit(nextState);
  }

  void finish() {
    if (_done) return;
    _done = true;
    _detach?.call();
    for (final cancel in List<void Function()>.of(_bindings)) {
      cancel();
    }
    _bindings.clear();
  }

  @override
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    if (isDone) return Future<void>.value();
    final done = Completer<void>();
    StreamSubscription<T>? subscription;
    var stopped = false;
    void stop([Object? error, StackTrace? stack]) {
      if (stopped) return;
      stopped = true;
      final cancellation = subscription?.cancel();
      if (cancellation != null) {
        unawaited(cancellation.catchError((Object _) {}));
      }
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error, stack);
      }
    }

    _bindings.add(stop);
    try {
      subscription = stream.listen(
        (data) {
          if (isDone || stopped) return;
          try {
            onData(data);
          } catch (error, stack) {
            stop(error, stack);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (isDone || stopped) return;
          if (onError == null) {
            stop(error, stack);
            return;
          }
          try {
            onError(error, stack);
          } catch (error, stack) {
            stop(error, stack);
          }
        },
        onDone: stop,
      );
      if (stopped) unawaited(subscription.cancel());
    } catch (error, stack) {
      stop(error, stack);
    }
    return done.future.whenComplete(() => _bindings.remove(stop));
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
