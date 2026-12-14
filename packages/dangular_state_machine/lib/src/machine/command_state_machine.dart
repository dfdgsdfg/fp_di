import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import '../cancel/contract.dart';
import '../command/contract.dart';
import '../mixins/contract.dart';
import '../state/contract.dart';
import '../state/state_emitter.dart';
import 'contract.dart';

/// Command-driven [StateMachine] base. Override [onInit] and [onDispose].
abstract class CommandStateMachine<S, E> implements StateMachine<S, E> {
  /// Creates a [CommandStateMachine] with optional initial state, cancel token,
  /// observers, and emitter.
  CommandStateMachine({
    S? initialState,
    CancelToken? parentCancelToken,
    Iterable<StateMachineObserver> observers = const [],
    MutableStateSource<S>? stateEmitter,
    List<StateSelectorOverride<S?, Object?>> selectorOverrides = const [],
  }) : _emitter =
           stateEmitter ??
           StateEmitter<S>(
             initialState: initialState,
             overrides: selectorOverrides,
           ),
       _ownsEmitter = stateEmitter == null {
    _machineCancelToken = parentCancelToken == null
        ? _disposeCancel.token
        : CancelToken.any(<CancelToken>[
            parentCancelToken,
            _disposeCancel.token,
          ], onListenerError: _reportError);
    if (stateEmitter != null) {
      for (final entry in selectorOverrides) {
        stateEmitter.overrideSelector(entry.selector, entry.replacement);
      }
    }
    _observers.addAll(observers);
    _lastCommittedState = _emitter.valueOrNull;
    _detachEmitterCommit = _emitter.listen(_onCommittedState);
    _detachMachineCancel = _machineCancelToken.addListener(_cancelWork);
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      _notify(() => observer.onCreate(this));
    }
  }

  final MutableStateSource<S> _emitter;
  final bool _ownsEmitter;
  late final CancelSource _disposeCancel = CancelSource(
    onListenerError: _reportError,
  );
  late final CancelToken _machineCancelToken;
  CancelListener? _detachMachineCancel;
  S? _lastCommittedState;
  VoidCallback? _detachEmitterCommit;
  final _groupControllers = <CancelGroup, CancelSource>{};
  final _observers = LinkedHashSet<StateMachineObserver>.identity();
  final _disposers = <FutureOr<void> Function()>[];
  final _capabilities = <Type, Object>{};
  final _registeredCommands = <_RegisteredCommand>[];
  final _registeredDelegatedCommands = <_RegisteredCommand>[];
  final _runners = <Type, _Runner<S, E>>{};
  final _orderedRunners = <_Runner<S, E>>[];
  final _pending = <_Settlement>{};
  _MachineChannelTap? _channelTap;
  Future<void>? _initFuture;
  Future<void>? _disposeFuture;
  bool _initialized = false;
  bool _disposing = false;
  bool _disposed = false;

  /// Registers a typed [command] handling events of type [Ev] before [init].
  ///
  /// Commands subscribed to [cancelGroups] cancel synchronously when any of
  /// those groups cancels; [cancelsGroups] are cancelled when this command
  /// starts executing.
  void on<Ev extends E>(
    Command<S, Ev> command, {
    Iterable<CancelGroup> cancelGroups = const [],
    Iterable<CancelGroup> cancelsGroups = const [],
  }) {
    if (_initialized || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredCommands.add(
      _RegisteredCommand(
        command,
        Set<CancelGroup>.unmodifiable(cancelGroups),
        Set<CancelGroup>.unmodifiable(cancelsGroups),
      ),
    );
  }

  /// Registers a reusable supertype-state or delegated [command] before
  /// [init].
  void onDelegated(
    Command<dynamic, dynamic> command, {
    Iterable<CancelGroup> cancelGroups = const [],
    Iterable<CancelGroup> cancelsGroups = const [],
  }) {
    if (_initialized || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredDelegatedCommands.add(
      _RegisteredCommand(
        command,
        Set<CancelGroup>.unmodifiable(cancelGroups),
        Set<CancelGroup>.unmodifiable(cancelsGroups),
      ),
    );
  }

  @override
  StateSource<S> get state => _emitter;
  @override
  bool get isInitialized => _initialized;
  @override
  bool get isDisposing => _disposing;
  @override
  bool get isDisposed => _disposed;

  /// Token cancelled when this machine is disposed or its parent cancels.
  CancelToken get cancelToken => _machineCancelToken;
  bool get _isClosing => _disposing || _disposed;
  bool get _canAcceptWork => !_isClosing && !_machineCancelToken.isCancelled;

  /// Cancels active, queued, and debounced commands joined to [group] with
  /// [reason], and rotates [group] to a fresh active generation.
  void cancelGroup(CancelGroup group, {CancelReason? reason}) =>
      _cancelGroup(group, reason ?? GroupCancelReason(group));

  CancelToken _groupToken(CancelGroup group) =>
      (_groupControllers[group] ??= CancelSource(
        onListenerError: _reportError,
      )).token;

  void _cancelGroup(
    CancelGroup group,
    CancelReason reason, {
    _Job? excludeJob,
  }) {
    if (_isClosing) return;
    final previous = _groupControllers.remove(group);
    final cancelledJobs = <_Job>[];
    for (final runner in _orderedRunners) {
      if (runner.cancelGroups.contains(group)) {
        runner.prepareGroupCancel(cancelledJobs, excludeJob: excludeJob);
      }
    }
    previous?.cancel(reason);
    previous?.dispose();
    for (final job in cancelledJobs) {
      job.settle();
    }
  }

  @override
  FutureOr<void> init() {
    if (_initialized) return _initFuture;
    if (!_canAcceptWork) return null;
    final registered = <Type, _Runner<S, E>>{};
    final ordered = <_Runner<S, E>>[];
    for (final entry in <_RegisteredCommand>[
      ..._registeredCommands,
      ..._registeredDelegatedCommands,
    ]) {
      final command = entry.command;
      assert(
        command.eventType != dynamic &&
            command.eventType != Object &&
            command.eventType != _NullableObject,
        'Command ${command.runtimeType} must declare a concrete event type '
        '(not dynamic or Object) to avoid intercepting unrelated events.',
      );
      if (registered.containsKey(command.eventType)) {
        throw StateError('Duplicate command for ${command.eventType}.');
      }
      final runner = _Runner<S, E>(
        this,
        command,
        cancelGroups: entry.cancelGroups,
        cancelsGroups: entry.cancelsGroups,
      );
      registered[command.eventType] = runner;
      ordered.add(runner);
    }
    _runners.addAll(registered);
    _orderedRunners.addAll(ordered);
    _initialized = true;
    final result = onInit();
    if (result is Future<void>) {
      _initFuture = result;
      return result;
    }
  }

  /// Current transition status tag (`init`, `busy`, `idle`, or `failure`).
  String get machineStatusTag => 'init';

  /// Forwards a transition [statusTag] to synchronous internal channel taps.
  void notifyMachineTransition(String statusTag) {
    _channelTap?.onTransition?.call(statusTag);
  }

  /// Forwards a one-shot [notification] to synchronous internal channel taps.
  void notifyMachineNotification(Object? notification) {
    _channelTap?.onNotification?.call(notification);
  }

  /// Hook invoked once when [init] runs.
  FutureOr<void> onInit() {}

  /// Hook invoked during [dispose] after registered disposers run.
  FutureOr<void> onDispose() {}

  /// Hook invoked when an unhandled [error] and [stackTrace] are reported.
  void onError(Object error, StackTrace stackTrace) {}

  /// Registers a replacement [Signal] for [selector] before its first lookup.
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  ) => _emitter.overrideSelector(selector, replacement);

  /// Registers a [disposer] to run on [dispose], or now if already disposing or
  /// disposed.
  void registerDisposer(FutureOr<void> Function() disposer) {
    if (_isClosing) {
      _consume(disposer);
    } else {
      _disposers.add(disposer);
    }
  }

  /// Registers a [capability] instance keyed by [T].
  void registerCapability<T extends Object>(T capability) {
    _capabilities[T] = capability;
  }

  /// Returns the registered capability matching [T], preferring exact type
  /// registration over subtype fallback.
  T? capability<T extends Object>() {
    if (_isClosing) return null;
    final exact = _capabilities[T];
    if (exact != null) return exact as T;
    if (T == Object) return null;
    for (final value in _capabilities.values) {
      if (value is T) return value;
    }
    return null;
  }

  @override
  FutureOr<void> dispose() {
    if (_isClosing) return _disposeFuture;
    _disposing = true;
    _detachEmitterCommit?.call();
    _detachEmitterCommit = null;
    // Install the future before callbacks can reenter disposal.
    final completion = Completer<void>();
    _disposeFuture = completion.future;
    _disposeCancel.cancel(const DisposedCancelReason());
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
      _detachMachineCancel?.call();
      _detachMachineCancel = null;
      _disposeCancel.dispose();
      for (final groupController in _groupControllers.values) {
        groupController.dispose();
      }
      _groupControllers.clear();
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
    final reason = _machineCancelToken.reason ?? const DisposedCancelReason();
    for (final runner in _runners.values) {
      runner.cancel(reason);
    }
    for (final settlement in List<_Settlement>.of(_pending)) {
      settlement.complete();
    }
    _pending.clear();
  }

  @override
  void registerObserver(StateMachineObserver observer) {
    if (_isClosing) return;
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
    if (!_canAcceptWork) {
      settlement.complete();
      return settlement.future;
    }
    if (!_initialized) {
      throw StateError('Initialize the state machine before adding events.');
    }
    _pending.add(settlement);
    var unwrappedOriginal = false;
    Object? cachedOriginalUnwrapped;
    Object? unwrapOnce(E target) {
      if (identical(target, event) && unwrappedOriginal) {
        return cachedOriginalUnwrapped;
      }
      final unwrapped = _safeUnwrap(target);
      settlement.track(unwrapped);
      if (identical(target, event)) {
        unwrappedOriginal = true;
        cachedOriginalUnwrapped = unwrapped;
      }
      return unwrapped;
    }

    void finish() {
      if (!unwrappedOriginal && _canAcceptWork) {
        unwrapOnce(event);
      }
      settlement.complete();
      _pending.remove(settlement);
    }

    var invoked = false;
    FutureOr<void> run(E scheduled) {
      settlement.track(scheduled);
      if (invoked || !_canAcceptWork || settlement.isComplete) {
        finish();
        return null;
      }
      invoked = true;
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        if (scheduled != null) {
          _notify(() => observer.onEvent(this, scheduled as Object));
        }
      }
      final unwrapped = unwrapOnce(scheduled);
      final resolved = _resolveRunner(scheduled, unwrapped);
      if (resolved == null) {
        _reportError(
          StateError('No command for ${scheduled.runtimeType}.'),
          StackTrace.current,
        );
        finish();
        return null;
      }
      final (runner, matchedEvent) = resolved;
      return _then(_consume(() => runner.add(matchedEvent)), finish);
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

  /// Unwraps a [DelegatableEvent] for secondary dispatch resolution.
  Object? unwrapEvent(E event) =>
      event is DelegatableEvent ? event.event : null;

  Object? _safeUnwrap(E event) {
    try {
      return unwrapEvent(event);
    } catch (error, stack) {
      _reportError(error, stack);
      return null;
    }
  }

  (_Runner<S, E>, Object?)? _resolveRunner(E scheduled, Object? unwrapped) {
    final exact = _runners[scheduled.runtimeType];
    if (exact != null) return (exact, scheduled);

    if (unwrapped != null && !identical(unwrapped, scheduled)) {
      final unwrappedRunner = _runners[unwrapped.runtimeType];
      if (unwrappedRunner != null) return (unwrappedRunner, unwrapped);
    }

    for (final runner in _orderedRunners) {
      if (runner.command.matches(scheduled)) return (runner, scheduled);
    }
    if (unwrapped != null && !identical(unwrapped, scheduled)) {
      for (final runner in _orderedRunners) {
        if (runner.command.matches(unwrapped)) return (runner, unwrapped);
      }
    }
    return null;
  }

  /// Returns a future for a queued event's lifetime, or returns now to drop it.
  FutureOr<void> scheduleEvent(
    E event,
    FutureOr<void> Function(E scheduled) run, {
    required bool shouldComplete,
  }) => run(event);

  void _emit(S next) {
    if (!_canAcceptWork) return;
    _emitter.emit(next);
  }

  void _onCommittedState(S next) {
    if (_isClosing) return;
    final previous = _lastCommittedState;
    _lastCommittedState = next;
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

  void _notifyCommandStart(Command<dynamic, dynamic> command, Object? event) {
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      if (observer is CommandObserver) {
        _notify(() => observer.onCommandStart(this, command, event));
      }
    }
  }

  void _notifyCommandCancel(
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) {
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      if (observer is CommandObserver) {
        _notify(() => observer.onCommandCancel(this, command, event, reason));
      }
    }
  }

  void _notifyCommandComplete(
    Command<dynamic, dynamic> command,
    Object? event,
  ) {
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      if (observer is CommandObserver) {
        _notify(() => observer.onCommandComplete(this, command, event));
      }
    }
  }

  void _reportCommandError(
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stack,
  ) {
    // Error reporting must not interrupt cleanup or settlement.
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      try {
        if (observer is CommandObserver) {
          observer.onCommandError(this, command, event, error, stack);
        } else {
          observer.onError(this, error, stack);
        }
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

  FutureOr<void> _consumeCommand(
    Command<dynamic, dynamic> command,
    Object? event,
    FutureOr<void> Function() callback, {
    required void Function() onThrown,
  }) {
    try {
      final result = callback();
      if (result is Future<void>) {
        return result.catchError((Object error, StackTrace stack) {
          onThrown();
          _reportCommandError(command, event, error, stack);
        });
      }
    } catch (error, stack) {
      onThrown();
      _reportCommandError(command, event, error, stack);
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

typedef _NullableObject = Object?;

final class _Settlement {
  _Settlement(this.event) {
    track(event);
  }

  final Object? event;
  final _completer = Completer<void>();
  List<CompletableEvent>? _targets;

  Future<void> get future => _completer.future;
  bool get isComplete => _completer.isCompleted;

  void track(Object? candidate) {
    if (candidate is CompletableEvent) {
      _trackCompletable(candidate);
    }
    if (candidate is DelegatableEvent) {
      final inner = candidate.event;
      if (inner is CompletableEvent) {
        _trackCompletable(inner);
      }
    }
  }

  void _trackCompletable(CompletableEvent target) {
    if (_completer.isCompleted) {
      if (!target.completer.isCompleted) target.completer.complete();
    } else {
      (_targets ??= <CompletableEvent>[]).add(target);
    }
  }

  void complete() {
    if (!_completer.isCompleted) _completer.complete();
    final targets = _targets;
    if (targets != null) {
      for (final target in targets) {
        if (!target.completer.isCompleted) {
          target.completer.complete();
        }
      }
    }
  }
}

final class _Job {
  _Job(this.event);
  final Object? event;
  final done = Completer<void>();
  CancelSource? cancel;
  void settle() {
    if (!done.isCompleted) done.complete();
  }
}

final class _RegisteredCommand {
  const _RegisteredCommand(this.command, this.cancelGroups, this.cancelsGroups);

  final Command<dynamic, dynamic> command;
  final Set<CancelGroup> cancelGroups;
  final Set<CancelGroup> cancelsGroups;
}

final class _Runner<S, E> {
  _Runner(
    this.machine,
    this.command, {
    required this.cancelGroups,
    required this.cancelsGroups,
  });

  final CommandStateMachine<S, E> machine;
  final Command<dynamic, dynamic> command;
  final Set<CancelGroup> cancelGroups;
  final Set<CancelGroup> cancelsGroups;
  final _queue = Queue<_Job>();
  final _active = <_Job>{};
  _Job? _debounced;
  Timer? _timer;

  bool get _hasPending =>
      _active.isNotEmpty ||
      _queue.isNotEmpty ||
      _timer != null ||
      _debounced != null;

  FutureOr<void> add(Object? event) {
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

  void _accept(_Job job) {
    if (!machine._canAcceptWork) {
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
        for (final active in List<_Job>.of(_active)) {
          active.cancel?.cancel(SupersededCancelReason(job.event));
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

  void _start(_Job job) {
    for (final group in cancelsGroups) {
      machine._cancelGroup(
        group,
        GroupCancelReason(group, job.event),
        excludeJob: job,
      );
    }
    if (!machine._canAcceptWork) {
      job.settle();
      return;
    }
    final controller = job.cancel = CancelSource(
      onListenerError: machine._reportError,
    );
    final effectiveToken = CancelToken.any(<CancelToken>[
      machine.cancelToken,
      controller.token,
      for (final group in cancelGroups) machine._groupToken(group),
    ], onListenerError: machine._reportError);
    _active.add(job);
    final source = _Context<S, E>(machine, job.event, effectiveToken);
    var cancelled = false;
    var hasError = false;
    void notifyCancel() {
      if (cancelled) return;
      cancelled = true;
      machine._notifyCommandCancel(
        command,
        job.event,
        effectiveToken.reason ?? const ExternalCancelReason(),
      );
    }

    final removeCancelListener = effectiveToken.addListener(notifyCancel);
    machine._notifyCommandStart(command, job.event);

    void finish() {
      removeCancelListener();
      source.emitter.finish();
      controller.dispose();
      _active.remove(job);
      if (!hasError && !cancelled) {
        machine._notifyCommandComplete(command, job.event);
      }
      job.settle();
      if (_active.isEmpty && _queue.isNotEmpty && machine._canAcceptWork) {
        _start(_queue.removeFirst());
      }
    }

    final CommandContext<dynamic, dynamic> context;
    try {
      context = command.bindContext(source);
    } catch (error, stack) {
      hasError = true;
      machine._reportCommandError(command, job.event, error, stack);
      finish();
      return;
    }

    FutureOr<void> failure(Object error, StackTrace stack) {
      if (error is CancelledException && context.cancelToken.isCancelled) {
        return null;
      }
      hasError = true;
      machine._reportCommandError(command, job.event, error, stack);
      if (context.cancelToken.isCancelled) return null;
      return machine._consumeCommand(
        command,
        job.event,
        () => command.onError(context, error, stack),
        onThrown: () => hasError = true,
      );
    }

    FutureOr<void> action() => _steps([
      () => command.before(context),
      () {
        if (!context.cancelToken.isCancelled) return command.execute(context);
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

    final result = _then(
      guarded(),
      () => machine._consumeCommand(
        command,
        job.event,
        () => command.after(context),
        onThrown: () => hasError = true,
      ),
    );
    if (result is Future<void>) {
      unawaited(result.then((_) => finish()));
    } else {
      finish();
    }
  }

  void prepareGroupCancel(List<_Job> cancelledJobs, {_Job? excludeJob}) {
    _timer?.cancel();
    _timer = null;
    if (_debounced != null) {
      cancelledJobs.add(_debounced!);
      _debounced = null;
    }
    if (_queue.isNotEmpty) {
      cancelledJobs.addAll(_queue);
      _queue.clear();
    }
    for (final job in List<_Job>.of(_active)) {
      if (identical(job, excludeJob)) continue;
      _active.remove(job);
      cancelledJobs.add(job);
    }
  }

  void cancel(CancelReason reason) {
    _timer?.cancel();
    _timer = null;
    _debounced?.settle();
    _debounced = null;
    for (final job in _queue) {
      job.settle();
    }
    _queue.clear();
    for (final job in List<_Job>.of(_active)) {
      try {
        job.cancel?.cancel(reason);
      } catch (error, stack) {
        machine._reportError(error, stack);
      }
      job.settle();
    }
    _active.clear();
  }
}

final class _Context<S, E> implements CommandContext<S, Object?> {
  _Context(this.machine, this.event, this.cancelToken) {
    emitter = _Emitter(cancelToken, machine._emit);
  }
  final CommandStateMachine<S, E> machine;
  late final _Emitter<S> emitter;
  @override
  final Object? event;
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

/// Package-internal helper notifying registered [ExternalChannelObserver]s of
/// an inbound [event].
void notifyExternalEvent(
  CommandStateMachine<dynamic, dynamic> machine,
  Object event,
) {
  for (final observer in List<StateMachineObserver>.of(machine._observers)) {
    if (observer is ExternalChannelObserver) {
      machine._notify(() => observer.onExternalEvent(machine, event));
    }
  }
}

/// Package-internal helper notifying registered [ExternalChannelObserver]s of
/// an outbound [notification].
void notifyExternalNotification(
  CommandStateMachine<dynamic, dynamic> machine,
  Object notification,
) {
  for (final observer in List<StateMachineObserver>.of(machine._observers)) {
    if (observer is ExternalChannelObserver) {
      machine._notify(
        () => observer.onExternalNotification(machine, notification),
      );
    }
  }
}

/// Package-internal helper reporting whether [machine] has unsettled work.
bool stateMachineHasPendingWork(
  CommandStateMachine<dynamic, dynamic> machine,
) =>
    machine._pending.isNotEmpty ||
    machine._runners.values.any((runner) => runner._hasPending);

final class _MachineChannelTap {
  const _MachineChannelTap({this.onTransition, this.onNotification});

  final void Function(String statusTag)? onTransition;
  final void Function(Object? notification)? onNotification;
}

/// Package-internal hook attaching synchronous transition and notification
/// channel taps to [machine] for external observers and Track A exploration.
VoidCallback attachMachineChannelTap(
  CommandStateMachine<dynamic, dynamic> machine, {
  void Function(String statusTag)? onTransition,
  void Function(Object? notification)? onNotification,
}) {
  final previous = machine._channelTap;
  late final _MachineChannelTap tap;
  tap = _MachineChannelTap(
    onTransition: onTransition == null && previous?.onTransition == null
        ? null
        : (statusTag) {
            previous?.onTransition?.call(statusTag);
            onTransition?.call(statusTag);
          },
    onNotification: onNotification == null && previous?.onNotification == null
        ? null
        : (notification) {
            previous?.onNotification?.call(notification);
            onNotification?.call(notification);
          },
  );
  machine._channelTap = tap;
  return () {
    if (identical(machine._channelTap, tap)) {
      machine._channelTap = previous;
    }
  };
}
