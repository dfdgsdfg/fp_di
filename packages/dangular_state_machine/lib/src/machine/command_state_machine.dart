import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import '../cancel/contract.dart';
import '../command/contract.dart';
import '../coordination/contract.dart';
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
    for (final observer in observers) {
      if (_observers.add(observer) && observer is CommandObserver) {
        _commandObserverCount++;
      }
    }
    _lastCommittedState = _emitter.valueOrNull;
    _detachEmitterCommit = _emitter.listen(_onCommittedState);
    _detachMachineCancel = _machineCancelToken.addListener(_cancelWork);
    if (_observers.isNotEmpty) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        _notify(() => observer.onCreate(this));
      }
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
  late final _CoordinationScheduler<S, E> _scheduler =
      _CoordinationScheduler<S, E>(this);
  final _observers = LinkedHashSet<StateMachineObserver>.identity();
  int _commandObserverCount = 0;
  final _disposers = <FutureOr<void> Function()>[];
  final _capabilities = <Type, Object>{};
  final _registeredCommands = <_RegisteredCommand>[];
  final _registeredDelegatedCommands = <_RegisteredCommand>[];
  final _slots = <Type, _CommandSlot<S, E>>{};
  final _orderedSlots = <_CommandSlot<S, E>>[];
  final _pending = <_Settlement>{};
  final _activeEnsures = <Future<void>>{};
  List<_MachineChannelTap>? _channelTaps;
  List<CoordinationTap>? _coordinationTaps;
  Future<void>? _initFuture;
  Future<void>? _disposeFuture;
  bool _initialized = false;
  bool _slotsCompiled = false;
  bool _disposing = false;
  bool _disposed = false;
  bool _allowClosingCapabilityLookup = false;

  /// Registers a typed [command] handling events of type [Ev] before [init].
  ///
  /// Commands subscribed to [cancelGroups] cancel synchronously when any of
  /// those groups cancels; [cancelsGroups] are cancelled when this command
  /// starts executing; [coordination] specifies cross-command lanes, barriers,
  /// and busy drops.
  void on<Ev extends E>(
    Command<S, Ev> command, {
    Iterable<CancelGroup> cancelGroups = const [],
    Iterable<CancelGroup> cancelsGroups = const [],
    CommandCoordination coordination = const CommandCoordination.none(),
  }) {
    if (_initialized || _slotsCompiled || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredCommands.add(
      _RegisteredCommand(
        command,
        Set<CancelGroup>.unmodifiable(cancelGroups),
        Set<CancelGroup>.unmodifiable(cancelsGroups),
        _freezeCoordination(coordination),
      ),
    );
  }

  /// Registers a reusable supertype-state or delegated [command] before
  /// [init].
  void onDelegated(
    Command<dynamic, dynamic> command, {
    Iterable<CancelGroup> cancelGroups = const [],
    Iterable<CancelGroup> cancelsGroups = const [],
    CommandCoordination coordination = const CommandCoordination.none(),
  }) {
    if (_initialized || _slotsCompiled || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredDelegatedCommands.add(
      _RegisteredCommand(
        command,
        Set<CancelGroup>.unmodifiable(cancelGroups),
        Set<CancelGroup>.unmodifiable(cancelsGroups),
        _freezeCoordination(coordination),
      ),
    );
  }

  /// Registers a declarative [CommandPlan] handler for events of type [Ev]
  /// before [init].
  ///
  /// Declare any distinct [ExecutionLane]s targeted by child dispatches in
  /// [childLanes] so [init] can validate cross-lane cycles statically.
  void onPlan<Ev extends E>(
    CommandPlan<S, E> Function(Ev event) buildPlan, {
    EventPolicy policy = const EventPolicy.concurrent(),
    Iterable<CancelGroup> cancelGroups = const [],
    Iterable<CancelGroup> cancelsGroups = const [],
    CommandCoordination coordination = const CommandCoordination.none(),
    Iterable<ExecutionLane> childLanes = const [],
  }) {
    if (_initialized || _slotsCompiled || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredCommands.add(
      _RegisteredCommand(
        _PlanCommand<S, E, Ev>(buildPlan, policy),
        Set<CancelGroup>.unmodifiable(cancelGroups),
        Set<CancelGroup>.unmodifiable(cancelsGroups),
        _freezeCoordination(coordination),
        childLanes: Set<ExecutionLane>.unmodifiable(childLanes),
      ),
    );
  }

  /// Runs [plan] directly through the coordination scheduler and returns its
  /// terminal [PlanOutcome].
  Future<PlanOutcome> runPlan(
    CommandPlan<S, E> plan, {
    Iterable<CancelGroup> cancelGroups = const [],
    Iterable<CancelGroup> cancelsGroups = const [],
    CommandCoordination coordination = const CommandCoordination.none(),
    CancelToken? cancelToken,
  }) {
    if (!_canAcceptWork || (cancelToken?.isCancelled ?? false)) {
      return Future<PlanOutcome>.value(PlanOutcome.cancelled);
    }
    if (!_initialized) {
      throw StateError('Initialize the state machine before running plans.');
    }
    final frozenCoord = _freezeCoordination(coordination);
    final command = _PlanCommand<S, E, _DirectPlanEvent>(
      (_) => plan,
      const EventPolicy.concurrent(),
    );
    final slot = _CommandSlot<S, E>(
      this,
      command,
      cancelGroups: Set<CancelGroup>.unmodifiable(cancelGroups),
      cancelsGroups: Set<CancelGroup>.unmodifiable(cancelsGroups),
      coordination: frozenCoord,
      declaredLane: frozenCoord.lane,
      effectiveLane: frozenCoord.lane,
      isTemporaryPlanSlot: true,
    );
    final outcomeCompleter = Completer<PlanOutcome>();
    final settlement = _Settlement(null);
    _pending.add(settlement);
    final job = _CoordinatedJob<S, E>(slot, const _DirectPlanEvent(), () {
      settlement.complete();
      _pending.remove(settlement);
    }, externalCancelToken: cancelToken);
    job.addRunSettledListener(() {
      if (!outcomeCompleter.isCompleted) {
        if (job.temporalViolation != null) {
          outcomeCompleter.completeError(
            job.temporalViolation!,
            job.temporalViolationStack ?? StackTrace.current,
          );
          return;
        }
        final outcome =
            job.planOutcome ??
            (job.wasDropped
                ? PlanOutcome.dropped
                : job.failedError != null
                ? PlanOutcome.failed
                : PlanOutcome.cancelled);
        outcomeCompleter.complete(outcome);
      }
    });
    _scheduler.admit(slot, job);
    return outcomeCompleter.future;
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
      _scheduler.cancelGroup(group, reason ?? GroupCancelReason(group));

  @override
  FutureOr<void> init() {
    if (_initialized) return _initFuture;
    if (!_canAcceptWork) return null;
    if (!_slotsCompiled) {
      final registered = <Type, _CommandSlot<S, E>>{};
      final ordered = <_CommandSlot<S, E>>[];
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
        final declaredLane = entry.coordination.lane;
        final effectiveLane =
            declaredLane ??
            (command.policy.kind == EventPolicyKind.sequential
                ? ExecutionLane('sequential:${command.eventType}')
                : null);
        final slot = _CommandSlot<S, E>(
          this,
          command,
          cancelGroups: entry.cancelGroups,
          cancelsGroups: entry.cancelsGroups,
          coordination: entry.coordination,
          declaredLane: declaredLane,
          effectiveLane: effectiveLane,
          childLanes: entry.childLanes,
        );
        registered[command.eventType] = slot;
        ordered.add(slot);
      }
      _validateCoordinationGraph(ordered);
      _slots.addAll(registered);
      _orderedSlots.addAll(ordered);
      _registeredCommands.clear();
      _registeredDelegatedCommands.clear();
      _slotsCompiled = true;
    }
    _initialized = true;
    final FutureOr<void> result;
    try {
      result = onInit();
    } catch (error, stack) {
      _initialized = false;
      _reportError(error, stack);
      rethrow;
    }
    if (result is Future<void>) {
      final tracked = result.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          _initialized = false;
          _initFuture = null;
          _reportError(error, stack);
          Error.throwWithStackTrace(error, stack);
        },
      );
      _initFuture = tracked;
      return tracked;
    }
  }

  /// Current transition status tag (`init`, `busy`, `idle`, or `failure`).
  ///
  /// Internal bridge read by `testing.dart` and `verification.dart` observers.
  String get machineStatusTag => 'init';

  /// Forwards a transition [statusTag] to synchronous internal channel taps.
  ///
  /// Intended for subclasses such as `CommandViewModel`, not external callers.
  void notifyMachineTransition(String statusTag) {
    final taps = _channelTaps;
    if (taps == null || taps.isEmpty) return;
    for (final tap in List<_MachineChannelTap>.of(taps)) {
      tap.onTransition?.call(statusTag);
    }
  }

  /// Forwards a one-shot [notification] to synchronous internal channel taps.
  ///
  /// Intended for subclasses such as `CommandViewModel`, not external callers.
  void notifyMachineNotification(Object? notification) {
    final taps = _channelTaps;
    if (taps == null || taps.isEmpty) return;
    for (final tap in List<_MachineChannelTap>.of(taps)) {
      tap.onNotification?.call(notification);
    }
  }

  /// Subclass hook invoked once when [init] runs.
  FutureOr<void> onInit() {}

  /// Subclass hook invoked during [dispose] after registered disposers run.
  FutureOr<void> onDispose() {}

  /// Subclass hook invoked when an unhandled [error] and [stackTrace] occur.
  void onError(Object error, StackTrace stackTrace) {}

  /// Registers a replacement [Signal] for [selector] before its first lookup.
  ///
  /// Intended for subclass setup before state selectors are read.
  void overrideSelector<R>(
    StateSelector<S?, R> selector,
    Signal<R> replacement,
  ) => _emitter.overrideSelector(selector, replacement);

  /// Registers a [disposer] to run on [dispose], or now if already disposing or
  /// disposed.
  ///
  /// Intended for subclass and mixin resource management.
  void registerDisposer(FutureOr<void> Function() disposer) {
    if (_isClosing) {
      _consume(disposer);
    } else {
      _disposers.add(disposer);
    }
  }

  /// Registers a [capability] instance keyed by [T].
  ///
  /// Intended for subclass and mixin configuration.
  void registerCapability<T extends Object>(T capability) {
    if (_isClosing) return;
    _capabilities[T] = capability;
  }

  bool get _isCapabilityClosed =>
      _allowClosingCapabilityLookup ? _disposed : _isClosing;

  /// Returns the registered capability matching [T], preferring exact type
  /// registration over subtype fallback.
  T? capability<T extends Object>() {
    if (_isCapabilityClosed) return null;
    final exact = _capabilities[T];
    if (exact != null) return exact as T;
    if (T == Object) return null;
    for (final value in _capabilities.values) {
      if (value is T) return value;
    }
    return null;
  }

  T? _capabilityForCleanup<T extends Object>() {
    if (_disposed) return null;
    final previous = _allowClosingCapabilityLookup;
    _allowClosingCapabilityLookup = true;
    try {
      return capability<T>();
    } finally {
      _allowClosingCapabilityLookup = previous;
    }
  }

  Future<void>? _awaitActiveEnsures() {
    if (_activeEnsures.isEmpty) return null;
    return () async {
      while (_activeEnsures.isNotEmpty) {
        final pending = List<Future<void>>.of(_activeEnsures);
        await Future.wait<void>(pending);
      }
    }();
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
    void finish() {
      if (_ownsEmitter) _emitter.close();
      _detachMachineCancel?.call();
      _detachMachineCancel = null;
      _disposeCancel.dispose();
      _scheduler.dispose();
      _disposed = true;
      _disposing = false;
      if (_observers.isNotEmpty) {
        for (final observer in List<StateMachineObserver>.of(_observers)) {
          _notify(() => observer.onDispose(this));
        }
        _observers.clear();
      }
      _commandObserverCount = 0;
      _capabilities.clear();
      _lastCommittedState = null;
      _initFuture = null;
      _channelTaps = null;
      _coordinationTaps = null;
      _registeredCommands.clear();
      _registeredDelegatedCommands.clear();
      for (final slot in _orderedSlots) {
        slot.admittedJobs.clear();
      }
      _slots.clear();
      _orderedSlots.clear();
      completion.complete();
    }

    FutureOr<void> runTeardown() {
      final steps = <FutureOr<void> Function()>[
        ..._disposers.reversed.map(
          (dispose) =>
              () => _consume(dispose),
        ),
        () => _consume(onDispose),
      ];
      _disposers.clear();
      final FutureOr<void> result;
      try {
        result = _steps(steps);
      } catch (_) {
        finish();
        rethrow;
      }
      if (result is Future<void>) {
        return result.whenComplete(finish);
      }
      finish();
    }

    final ensureWait = _awaitActiveEnsures();
    if (ensureWait is Future<void>) {
      unawaited(
        ensureWait.whenComplete(() {
          final teardown = runTeardown();
          if (teardown is Future<void>) {
            unawaited(teardown);
          }
        }),
      );
      return completion.future;
    }
    final teardown = runTeardown();
    if (teardown is Future<void>) {
      return completion.future;
    }
  }

  void _cancelWork() {
    final reason = _machineCancelToken.reason ?? const DisposedCancelReason();
    _scheduler.cancelAll(reason);
    for (final settlement in List<_Settlement>.of(_pending)) {
      settlement.complete();
    }
    _pending.clear();
  }

  @override
  void registerObserver(StateMachineObserver observer) {
    if (_isClosing) return;
    if (_observers.add(observer)) {
      if (observer is CommandObserver) _commandObserverCount++;
      _notify(() => observer.onCreate(this));
    }
  }

  @override
  void unregisterObserver(StateMachineObserver observer) {
    if (_observers.remove(observer) && observer is CommandObserver) {
      _commandObserverCount--;
    }
  }

  @override
  void add(E event) => _dispatchCore(event, false);

  @override
  Future<void> addCompletable(E event) =>
      _dispatchCore(event, true) ?? _Settlement._completedFuture;

  Future<void>? _dispatchCore(E event, bool shouldComplete) {
    if (!_canAcceptWork) {
      _settleOrphanCompletable(event);
      return shouldComplete ? _Settlement._completedFuture : null;
    }
    if (!_initialized) {
      throw StateError('Initialize the state machine before adding events.');
    }
    final settlement = _Settlement(event);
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
      if (_observers.isNotEmpty && scheduled != null) {
        for (final observer in List<StateMachineObserver>.of(_observers)) {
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
      final (slot, matchedEvent) = resolved;
      final bool settled;
      try {
        settled = slot.add(matchedEvent, finish);
      } catch (error, stack) {
        _reportError(error, stack);
        finish();
        return null;
      }
      return settled ? null : settlement.future;
    }

    final FutureOr<void> result;
    try {
      result = scheduleEvent(event, run, shouldComplete: shouldComplete);
    } catch (error, stack) {
      _reportError(error, stack);
      if (!invoked) finish();
      return shouldComplete ? settlement.future : null;
    }
    if (result is Future<void>) {
      if (!invoked || !identical(result, settlement.existingFuture)) {
        unawaited(
          result.then<void>(
            (_) {
              if (!invoked) finish();
            },
            onError: (Object error, StackTrace stack) {
              _reportError(error, stack);
              if (!invoked) finish();
            },
          ),
        );
      }
    } else if (!invoked) {
      finish();
    }
    return shouldComplete ? settlement.future : null;
  }

  /// Unwraps a [DelegatableEvent] for secondary dispatch resolution.
  ///
  /// Subclass overrides must be pure and side-effect-free.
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

  (_CommandSlot<S, E>, Object?)? _resolveRunner(
    E scheduled,
    Object? unwrapped,
  ) {
    final exact = _slots[scheduled.runtimeType];
    if (exact != null) return (exact, scheduled);

    if (unwrapped != null && !identical(unwrapped, scheduled)) {
      final unwrappedSlot = _slots[unwrapped.runtimeType];
      if (unwrappedSlot != null) return (unwrappedSlot, unwrapped);
    }

    for (final slot in _orderedSlots) {
      if (slot.command.matches(scheduled)) return (slot, scheduled);
    }
    if (unwrapped != null && !identical(unwrapped, scheduled)) {
      for (final slot in _orderedSlots) {
        if (slot.command.matches(unwrapped)) return (slot, unwrapped);
      }
    }
    return null;
  }

  /// Returns a future for a queued event's lifetime, or returns now to drop it.
  ///
  /// Subclass overrides must invoke [run] at most once; returning without
  /// calling [run] drops and settles the event.
  FutureOr<void> scheduleEvent(
    E event,
    FutureOr<void> Function(E scheduled) run, {
    required bool shouldComplete,
  }) => run(event);

  void _emit(S next) {
    if (!_canAcceptWork) return;
    _emitter.emit(next);
  }

  void _emitForCleanup(S next) {
    if (_disposed) return;
    _emitter.emit(next);
  }

  void _onCommittedState(S next) {
    if (_isClosing) return;
    final previous = _lastCommittedState;
    _lastCommittedState = next;
    if (_observers.isEmpty) return;
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      _notify(() => observer.onChange(this, previous, next));
    }
  }

  void _notify(void Function() callback) {
    try {
      callback();
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        _reportErrorImpl(error, stack, rethrowTemporalViolation: false);
      } else {
        _reportError(error, stack);
      }
    }
  }

  void _notifyCommandStart(Command<dynamic, dynamic> command, Object? event) {
    if (_commandObserverCount == 0) return;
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
    if (_commandObserverCount == 0) return;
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
    if (_commandObserverCount == 0) return;
    for (final observer in List<StateMachineObserver>.of(_observers)) {
      if (observer is CommandObserver) {
        _notify(() => observer.onCommandComplete(this, command, event));
      }
    }
  }

  /// Reports [error] and [stackTrace] to registered observers and isolated
  /// [onError] handling.
  ///
  /// Intended for subclasses and mixins forwarding non-command failures.
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _reportError(error, stackTrace ?? StackTrace.current);

  void _reportCommandError(
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stack,
  ) {
    if (_isTemporalViolation(error)) {
      Error.throwWithStackTrace(error, stack);
    }
    if (_disposed) return;
    // Error reporting must not interrupt cleanup or settlement.
    if (_observers.isNotEmpty) {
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
    }
    try {
      onError(error, stack);
    } catch (innerError, innerStack) {
      if (_isTemporalViolation(innerError)) {
        Error.throwWithStackTrace(innerError, innerStack);
      }
    }
  }

  void _reportError(Object error, StackTrace stack) =>
      _reportErrorImpl(error, stack, rethrowTemporalViolation: true);

  void _reportErrorImpl(
    Object error,
    StackTrace stack, {
    required bool rethrowTemporalViolation,
  }) {
    if (rethrowTemporalViolation && _isTemporalViolation(error)) {
      Error.throwWithStackTrace(error, stack);
    }
    if (_disposed) return;
    // Error reporting must not interrupt cleanup or settlement.
    if (_observers.isNotEmpty) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        try {
          observer.onError(this, error, stack);
        } catch (_) {
          /* Isolate observers. */
        }
      }
    }
    try {
      onError(error, stack);
    } catch (innerError, innerStack) {
      if (rethrowTemporalViolation && _isTemporalViolation(innerError)) {
        Error.throwWithStackTrace(innerError, innerStack);
      }
    }
  }

  FutureOr<void> _consumeCommand(
    Command<dynamic, dynamic> command,
    Object? event,
    FutureOr<void> Function() callback, {
    required void Function() onThrown,
    void Function(Object error, StackTrace stack)? onErrorRecorded,
  }) {
    try {
      final result = callback();
      if (result is Future<void>) {
        return result.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            if (_isTemporalViolation(error)) {
              Error.throwWithStackTrace(error, stack);
            }
            onThrown();
            onErrorRecorded?.call(error, stack);
            _reportCommandError(command, event, error, stack);
          },
        );
      }
    } catch (error, stack) {
      if (_isTemporalViolation(error)) rethrow;
      onThrown();
      onErrorRecorded?.call(error, stack);
      _reportCommandError(command, event, error, stack);
    }
  }

  FutureOr<void> _consume(FutureOr<void> Function() callback) {
    try {
      final result = callback();
      if (result is Future<void>) {
        return result.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            if (_isTemporalViolation(error)) {
              Error.throwWithStackTrace(error, stack);
            }
            _reportError(error, stack);
          },
        );
      }
    } catch (error, stack) {
      if (_isTemporalViolation(error)) rethrow;
      _reportError(error, stack);
    }
  }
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

void _settleOrphanCompletable(Object? event) {
  if (event is CompletableEvent && !event.completer.isCompleted) {
    event.completer.complete();
  }
  if (event is DelegatableEvent) {
    final inner = event.event;
    if (inner is CompletableEvent && !inner.completer.isCompleted) {
      inner.completer.complete();
    }
  }
}

final class _Settlement {
  _Settlement(this.event) {
    track(event);
  }

  static Future<void> get _completedFuture => Future<void>.value();

  final Object? event;
  Completer<void>? _completer;
  List<CompletableEvent>? _targets;
  bool _completed = false;

  Future<void>? get existingFuture => _completer?.future;
  Future<void> get future =>
      _completed ? _completedFuture : (_completer ??= Completer<void>()).future;
  bool get isComplete => _completed;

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
    if (_completed) {
      if (!target.completer.isCompleted) target.completer.complete();
    } else {
      (_targets ??= <CompletableEvent>[]).add(target);
    }
  }

  void complete() {
    if (_completed) return;
    _completed = true;
    final completer = _completer;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    final targets = _targets;
    _targets = null;
    if (targets != null) {
      for (final target in targets) {
        if (!target.completer.isCompleted) {
          target.completer.complete();
        }
      }
    }
  }
}

CommandCoordination _freezeCoordination(CommandCoordination c) =>
    CommandCoordination(
      lane: c.lane,
      afterLanes: Set<ExecutionLane>.unmodifiable(c.afterLanes),
      afterGroups: Set<CancelGroup>.unmodifiable(c.afterGroups),
      cancelAndAwaitGroups: Set<CancelGroup>.unmodifiable(
        c.cancelAndAwaitGroups,
      ),
      dropWhileLanes: Set<ExecutionLane>.unmodifiable(c.dropWhileLanes),
      dropWhileGroups: Set<CancelGroup>.unmodifiable(c.dropWhileGroups),
    );

void _validateCoordinationGraph<S, E>(List<_CommandSlot<S, E>> slots) {
  final adjacency = <ExecutionLane, Set<ExecutionLane>>{};
  for (final slot in slots) {
    final lane = slot.declaredLane;
    if (lane == null) continue;
    final afterLanes = slot.coordination.afterLanes;
    if (afterLanes.contains(lane)) {
      throw StateError(
        'Command ${slot.command.runtimeType} cannot specify its own '
        'ExecutionLane $lane in afterLanes.',
      );
    }
    if (afterLanes.isNotEmpty) {
      (adjacency[lane] ??= <ExecutionLane>{}).addAll(afterLanes);
    }
    if (slot.childLanes.isNotEmpty) {
      for (final childLane in slot.childLanes) {
        if (!identical(childLane, lane)) {
          (adjacency[lane] ??= <ExecutionLane>{}).add(childLane);
        }
      }
    }
  }
  if (adjacency.isEmpty) return;

  // 0 = unvisited, 1 = visiting, 2 = visited
  final color = <ExecutionLane, int>{};
  final stack = <ExecutionLane>[];
  void dfs(ExecutionLane node) {
    color[node] = 1;
    stack.add(node);
    final neighbors = adjacency[node];
    if (neighbors != null) {
      for (final next in neighbors) {
        final nextColor = color[next] ?? 0;
        if (nextColor == 1) {
          final start = stack.indexOf(next);
          final cycle = <ExecutionLane>[...stack.sublist(start), next];
          throw StateError(
            'Cyclic ExecutionLane afterLanes dependency detected: '
            '${cycle.join(' -> ')}.',
          );
        }
        if (nextColor == 0) {
          dfs(next);
        }
      }
    }
    stack.removeLast();
    color[node] = 2;
  }

  for (final lane in adjacency.keys) {
    if ((color[lane] ?? 0) == 0) {
      dfs(lane);
    }
  }
}

final class _RegisteredCommand {
  const _RegisteredCommand(
    this.command,
    this.cancelGroups,
    this.cancelsGroups,
    this.coordination, {
    this.childLanes = const <ExecutionLane>{},
  });

  final Command<dynamic, dynamic> command;
  final Set<CancelGroup> cancelGroups;
  final Set<CancelGroup> cancelsGroups;
  final CommandCoordination coordination;
  final Set<ExecutionLane> childLanes;
}

final class _DirectPlanEvent {
  const _DirectPlanEvent();
}

final class _PlanCommand<S, E, Ev> extends Command<S, Ev> {
  const _PlanCommand(this.buildPlan, this.policy);

  final CommandPlan<S, E> Function(Ev event) buildPlan;
  @override
  final EventPolicy policy;

  @override
  Type get eventType => Ev;

  CommandPlan<S, E> buildForEvent(Object? event) => buildPlan(event as Ev);

  @override
  void execute(CommandContext<S, Ev> context) {}
}

bool _isTemporalViolation(Object error) =>
    error is AssertionError &&
    error.runtimeType.toString() == 'TemporalViolation';

final class _PlanErrorSlot {
  Object? error;
  StackTrace? stackTrace;
  bool reported = false;

  void set(Object err, StackTrace stack, {required bool reported}) {
    error = err;
    stackTrace = stack;
    this.reported = reported;
  }

  void clear() {
    error = null;
    stackTrace = null;
    reported = false;
  }
}

final class _PlanContext<S, E> implements CommandPlanContext<S, E> {
  const _PlanContext(this._machine, this.cancelToken, this._inEnsureCleanup);

  final CommandStateMachine<S, E> _machine;
  final bool _inEnsureCleanup;

  @override
  final CancelToken cancelToken;

  @override
  S get currentState => _machine.state.value;

  @override
  S? get currentStateOrNull => _machine.state.valueOrNull;

  @override
  bool get hasState => _machine.state.hasValue;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _machine.reportError(error, stackTrace);

  @override
  T? capability<T extends Object>() => _inEnsureCleanup
      ? _machine._capabilityForCleanup<T>()
      : _machine.capability<T>();
}

final class _CommandSlot<S, E> {
  _CommandSlot(
    this.machine,
    this.command, {
    required this.cancelGroups,
    required this.cancelsGroups,
    required this.coordination,
    required this.declaredLane,
    required this.effectiveLane,
    this.childLanes = const <ExecutionLane>{},
    this.isTemporaryPlanSlot = false,
  }) : isPlan = command is _PlanCommand<S, E, dynamic>,
       cancelsSelfGroups =
           cancelGroups.isNotEmpty && cancelsGroups.any(cancelGroups.contains),
       policyKind = command.policy.kind,
       debounce = command.policy.debounce,
       needsJobCancel =
           command.policy.kind == EventPolicyKind.restartable ||
           command is _PlanCommand<S, E, dynamic>,
       usesDirectMachineToken =
           command.policy.kind != EventPolicyKind.restartable &&
           command is! _PlanCommand<S, E, dynamic> &&
           cancelGroups.isEmpty,
       hasDropWhile =
           coordination.dropWhileLanes.isNotEmpty ||
           coordination.dropWhileGroups.isNotEmpty,
       hasBarriers =
           coordination.cancelAndAwaitGroups.isNotEmpty ||
           coordination.afterLanes.isNotEmpty ||
           coordination.afterGroups.isNotEmpty;

  final CommandStateMachine<S, E> machine;
  final Command<dynamic, dynamic> command;
  final Set<CancelGroup> cancelGroups;
  final Set<CancelGroup> cancelsGroups;
  final Set<ExecutionLane> childLanes;
  final bool isTemporaryPlanSlot;
  final bool isPlan;
  final bool cancelsSelfGroups;
  final EventPolicyKind policyKind;
  final Duration? debounce;
  final bool needsJobCancel;
  final bool usesDirectMachineToken;
  final bool hasDropWhile;
  final bool hasBarriers;
  final CommandCoordination coordination;
  final ExecutionLane? declaredLane;
  final ExecutionLane? effectiveLane;
  final admittedJobs = <_CoordinatedJob<S, E>>{};
  _CoordinatedJob<S, E>? _debounced;
  VoidCallback? _detachDebouncedCancel;
  Timer? _timer;

  bool get hasPending =>
      admittedJobs.isNotEmpty || _timer != null || _debounced != null;

  bool add(Object? event, VoidCallback onSettled) {
    final job = _CoordinatedJob<S, E>(this, event, onSettled);
    final duration = debounce;
    if (duration != null) {
      cancelDebounced();
      _debounced = job;
      _timer = Timer(duration, () {
        if (!identical(_debounced, job)) return;
        _debounced = null;
        _timer = null;
        machine._scheduler.admit(this, job);
      });
      return job.isCallerSettled;
    }
    return machine._scheduler.admit(this, job);
  }

  _CoordinatedJob<S, E> addChild(
    Object? event, {
    required Set<int> ancestorRunIds,
    required bool inEnsureCleanup,
    required CancelToken parentPlanToken,
    _CoordinatedJob<S, E>? parentJob,
  }) {
    final job = _CoordinatedJob<S, E>(
      this,
      event,
      null,
      ancestorRunIds: ancestorRunIds,
      inEnsureCleanup: inEnsureCleanup,
      parentPlanToken: parentPlanToken,
      parentJob: parentJob,
    );
    final duration = debounce;
    if (duration != null && !inEnsureCleanup) {
      if (parentPlanToken.isCancelled) {
        job.wasCancelled = true;
        job.planOutcome = PlanOutcome.cancelled;
        job.settleCaller();
        job.markRunSettled();
        return job;
      }
      cancelDebounced();
      _debounced = job;
      _detachDebouncedCancel = parentPlanToken.addListener(() {
        if (identical(_debounced, job)) {
          cancelDebounced();
        }
      });
      if (!identical(_debounced, job)) return job;
      _timer = Timer(duration, () {
        if (!identical(_debounced, job)) return;
        _debounced = null;
        _timer = null;
        final detach = _detachDebouncedCancel;
        _detachDebouncedCancel = null;
        detach?.call();
        machine._scheduler.admit(this, job);
      });
      return job;
    }
    machine._scheduler.admit(this, job);
    return job;
  }

  void cancelDebounced() {
    _timer?.cancel();
    _timer = null;
    final detach = _detachDebouncedCancel;
    _detachDebouncedCancel = null;
    detach?.call();
    final debounced = _debounced;
    if (debounced != null) {
      _debounced = null;
      debounced.wasCancelled = true;
      debounced.planOutcome ??= PlanOutcome.cancelled;
      debounced.settleCaller();
      debounced.markRunSettled();
    }
  }
}

final class _LaneState<S, E> {
  _CoordinatedJob<S, E>? holder;
  final Queue<_CoordinatedJob<S, E>> queue = Queue<_CoordinatedJob<S, E>>();
}

final class _CoordinatedJob<S, E> {
  _CoordinatedJob(
    this.slot,
    this.event,
    this._onCallerSettled, {
    this.ancestorRunIds = const <int>{},
    this.inEnsureCleanup = false,
    this.externalCancelToken,
    this.parentPlanToken,
    this.parentJob,
  });

  final _CommandSlot<S, E> slot;
  final Object? event;
  final Set<int> ancestorRunIds;
  final bool inEnsureCleanup;
  final CancelToken? externalCancelToken;
  final CancelToken? parentPlanToken;
  final _CoordinatedJob<S, E>? parentJob;
  int runId = 0;
  int activeEnsureCount = 0;
  Set<int> replacedRunIds = const <int>{};
  bool ownsLaneHolder = false;
  bool wasDropped = false;
  bool wasCancelled = false;
  Object? failedError;
  StackTrace? failedStack;
  bool failedErrorReported = false;
  Object? temporalViolation;
  StackTrace? temporalViolationStack;
  PlanOutcome? planOutcome;
  VoidCallback? _onCallerSettled;
  bool _callerSettled = false;
  bool _runSettled = false;
  List<VoidCallback>? _runSettledListeners;
  CancelSource? jobCancel;
  CancelToken? waitToken;
  CancelToken? nonSelfWaitToken;
  CancelToken? effectiveToken;
  VoidCallback? detachWaitCancel;

  bool get isCallerSettled => _callerSettled;

  void incrementActiveEnsure() {
    for (
      _CoordinatedJob<S, E>? cursor = this;
      cursor != null;
      cursor = cursor.parentJob
    ) {
      cursor.activeEnsureCount++;
    }
  }

  void decrementActiveEnsure() {
    for (
      _CoordinatedJob<S, E>? cursor = this;
      cursor != null;
      cursor = cursor.parentJob
    ) {
      if (cursor.activeEnsureCount > 0) cursor.activeEnsureCount--;
    }
  }

  void settleCaller() {
    if (_callerSettled) return;
    _callerSettled = true;
    final callback = _onCallerSettled;
    _onCallerSettled = null;
    callback?.call();
  }

  VoidCallback addRunSettledListener(VoidCallback listener) {
    if (_runSettled) {
      listener();
      return () {};
    }
    final list = _runSettledListeners ??= <VoidCallback>[];
    list.add(listener);
    return () {
      _runSettledListeners?.remove(listener);
    };
  }

  void markRunSettled() {
    if (_runSettled) return;
    _runSettled = true;
    final listeners = _runSettledListeners;
    _runSettledListeners = null;
    if (listeners != null) {
      for (final listener in List<VoidCallback>.of(listeners)) {
        listener();
      }
    }
  }
}

final class _CoordinationScheduler<S, E> {
  _CoordinationScheduler(this.machine);

  final CommandStateMachine<S, E> machine;
  final _groupControllers = <CancelGroup, CancelSource>{};
  final _groupRuns = <CancelGroup, Set<_CoordinatedJob<S, E>>>{};
  final _laneRuns = <ExecutionLane, Set<_CoordinatedJob<S, E>>>{};
  final _laneQueues = <ExecutionLane, _LaneState<S, E>>{};
  final _promotingLanes = <ExecutionLane>{};
  final _activeRunPlanJobs = <_CoordinatedJob<S, E>>{};
  int _nextRunId = 1;
  int _deferBarrierLaunchDepth = 0;
  List<_CoordinatedJob<S, E>>? _deferredBarrierLaunches;

  bool _acceptsJob(_CoordinatedJob<S, E> job) =>
      job.inEnsureCleanup ? !machine._disposed : machine._canAcceptWork;

  bool _isLaneBusy(
    ExecutionLane lane, {
    Set<int> excludeRunIds = const <int>{},
  }) {
    final laneState = _laneQueues[lane];
    if (laneState == null) return false;
    final holder = laneState.holder;
    if (holder != null &&
        (excludeRunIds.isEmpty || !excludeRunIds.contains(holder.runId))) {
      return true;
    }
    if (excludeRunIds.isEmpty) return laneState.queue.isNotEmpty;
    for (final queued in laneState.queue) {
      if (!excludeRunIds.contains(queued.runId)) return true;
    }
    return false;
  }

  bool _isGroupBusy(CancelGroup group, Set<int> excludeRunIds) {
    final active = _groupRuns[group];
    if (active == null || active.isEmpty) return false;
    if (excludeRunIds.isEmpty) return true;
    for (final run in active) {
      if (!excludeRunIds.contains(run.runId)) return true;
    }
    return false;
  }

  CancelToken groupToken(CancelGroup group) =>
      (_groupControllers[group] ??= CancelSource(
        onListenerError: machine._reportError,
      )).token;

  void cancelGroup(
    CancelGroup group,
    CancelReason reason, {
    _CoordinatedJob<S, E>? excludeJob,
  }) {
    if (machine._isClosing) return;
    for (final slot in machine._orderedSlots) {
      if (slot.cancelGroups.contains(group)) {
        slot.cancelDebounced();
      }
    }
    final previous = _groupControllers.remove(group);
    final groupJobs = _groupRuns[group];
    final activeToSettleCaller = groupJobs == null || groupJobs.isEmpty
        ? null
        : <_CoordinatedJob<S, E>>[
            for (final job in groupJobs)
              if (!identical(job, excludeJob) && !job.inEnsureCleanup) job,
          ];
    previous?.cancel(reason);
    previous?.dispose();
    if (activeToSettleCaller != null) {
      for (final job in activeToSettleCaller) {
        job.settleCaller();
      }
    }
  }

  bool admit(_CommandSlot<S, E> slot, _CoordinatedJob<S, E> job) {
    if (job.runId == 0) {
      job.runId = _nextRunId++;
    }
    if (!_acceptsJob(job) ||
        (!job.inEnsureCleanup &&
            ((job.parentPlanToken?.isCancelled ?? false) ||
                (job.externalCancelToken?.isCancelled ?? false)))) {
      job.wasCancelled = true;
      job.planOutcome ??= PlanOutcome.cancelled;
      if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
      job.settleCaller();
      job.markRunSettled();
      return true;
    }

    final policyKind = slot.policyKind;
    if (policyKind == EventPolicyKind.droppable &&
        slot.admittedJobs.isNotEmpty) {
      job.wasDropped = true;
      job.planOutcome = PlanOutcome.dropped;
      if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
      job.settleCaller();
      job.markRunSettled();
      return true;
    }

    final coord = slot.coordination;
    final ancestors = job.ancestorRunIds;
    if (slot.hasDropWhile) {
      for (final lane in coord.dropWhileLanes) {
        if (_isLaneBusy(lane, excludeRunIds: ancestors)) {
          job.wasDropped = true;
          job.planOutcome = PlanOutcome.dropped;
          if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
      }
      for (final group in coord.dropWhileGroups) {
        if (_isGroupBusy(group, ancestors)) {
          job.wasDropped = true;
          job.planOutcome = PlanOutcome.dropped;
          if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
      }
    }

    final useDirect =
        slot.usesDirectMachineToken &&
        job.externalCancelToken == null &&
        job.parentPlanToken == null &&
        !job.inEnsureCleanup;
    if (useDirect) {
      job.waitToken = machine.cancelToken;
    } else if (slot.needsJobCancel) {
      job.jobCancel = CancelSource(onListenerError: machine._reportError);
    }
    // Register in slot.admittedJobs before synchronous cancels so re-entrant
    // dispatches observe this job and preserve restartable/droppable rules.
    slot.admittedJobs.add(job);
    if (slot.isTemporaryPlanSlot) {
      _activeRunPlanJobs.add(job);
    }

    Set<_CoordinatedJob<S, E>>? barrierDeps;
    final replacedIds = machine._coordinationTaps != null ? <int>{} : null;
    if (policyKind == EventPolicyKind.restartable &&
        slot.admittedJobs.length > 1) {
      final priorRestartable = <_CoordinatedJob<S, E>>[
        for (final active in slot.admittedJobs)
          if (!identical(active, job) && !ancestors.contains(active.runId))
            active,
      ];
      for (final active in priorRestartable) {
        if (!active.inEnsureCleanup) {
          try {
            active.jobCancel?.cancel(SupersededCancelReason(job.event));
          } catch (error, stack) {
            machine._reportError(error, stack);
          }
          active.settleCaller();
        }
        if (!active._runSettled &&
            active.activeEnsureCount > 0 &&
            slot.admittedJobs.contains(active)) {
          (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(active);
          replacedIds?.add(active.runId);
        }
      }
      if (!_acceptsJob(job) ||
          (!job.inEnsureCleanup && (job.jobCancel?.isCancelled ?? false))) {
        slot.admittedJobs.remove(job);
        if (slot.isTemporaryPlanSlot) _activeRunPlanJobs.remove(job);
        job.jobCancel?.dispose();
        job.wasCancelled = true;
        job.planOutcome ??= PlanOutcome.cancelled;
        if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
        job.settleCaller();
        job.markRunSettled();
        return true;
      }
    }

    if (slot.hasBarriers) {
      if (coord.cancelAndAwaitGroups.isNotEmpty) {
        for (final group in coord.cancelAndAwaitGroups) {
          for (final candidate in machine._orderedSlots) {
            if (candidate.cancelGroups.contains(group)) {
              candidate.cancelDebounced();
            }
          }
          final groupJobs = _groupRuns[group];
          final snapshot = groupJobs == null || groupJobs.isEmpty
              ? null
              : List<_CoordinatedJob<S, E>>.of(groupJobs);
          final previous = _groupControllers.remove(group);
          previous?.cancel(GroupCancelReason(group, job.event));
          previous?.dispose();
          if (snapshot != null) {
            final remaining = _groupRuns[group];
            for (final active in snapshot) {
              if (identical(active, job) || ancestors.contains(active.runId)) {
                continue;
              }
              if (!active.inEnsureCleanup) {
                active.settleCaller();
              }
              if (remaining != null &&
                  remaining.contains(active) &&
                  !active._runSettled) {
                (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(active);
                replacedIds?.add(active.runId);
              }
            }
          }
        }
        if (!_acceptsJob(job) ||
            (!job.inEnsureCleanup && (job.jobCancel?.isCancelled ?? false))) {
          slot.admittedJobs.remove(job);
          if (slot.isTemporaryPlanSlot) _activeRunPlanJobs.remove(job);
          job.jobCancel?.dispose();
          job.wasCancelled = true;
          job.planOutcome ??= PlanOutcome.cancelled;
          if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
        if (slot.hasDropWhile) {
          var dropped = false;
          for (final lane in coord.dropWhileLanes) {
            if (_isLaneBusy(lane, excludeRunIds: ancestors)) {
              dropped = true;
              break;
            }
          }
          if (!dropped) {
            for (final group in coord.dropWhileGroups) {
              if (_isGroupBusy(group, ancestors)) {
                dropped = true;
                break;
              }
            }
          }
          if (dropped) {
            slot.admittedJobs.remove(job);
            if (slot.isTemporaryPlanSlot) _activeRunPlanJobs.remove(job);
            job.jobCancel?.dispose();
            job.wasDropped = true;
            job.planOutcome = PlanOutcome.dropped;
            if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
            job.settleCaller();
            job.markRunSettled();
            return true;
          }
        }
      }

      if (coord.afterLanes.isNotEmpty) {
        for (final lane in coord.afterLanes) {
          final active = _laneRuns[lane];
          if (active != null && active.isNotEmpty) {
            for (final dep in active) {
              if (!identical(dep, job) && !ancestors.contains(dep.runId)) {
                (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(dep);
              }
            }
          }
        }
      }
      if (coord.afterGroups.isNotEmpty) {
        for (final group in coord.afterGroups) {
          final active = _groupRuns[group];
          if (active != null && active.isNotEmpty) {
            for (final dep in active) {
              if (!identical(dep, job) && !ancestors.contains(dep.runId)) {
                (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(dep);
              }
            }
          }
        }
      }
    }

    if (replacedIds != null && replacedIds.isNotEmpty) {
      job.replacedRunIds = Set<int>.unmodifiable(replacedIds);
    }

    if (!useDirect) {
      job.waitToken = _buildJobToken(slot, job);
    }
    _registerLaneAndGroups(job);

    if (barrierDeps != null && barrierDeps.isNotEmpty) {
      _enterWaitingBarriers(job, barrierDeps);
    } else {
      _acquireLaneOrRun(job);
    }
    return job.isCallerSettled;
  }

  CancelToken _buildJobToken(
    _CommandSlot<S, E> slot,
    _CoordinatedJob<S, E> job,
  ) {
    if (job.inEnsureCleanup) return CancelToken.never;
    final jobCancel = job.jobCancel;
    final external = job.externalCancelToken;
    final parentPlan = job.parentPlanToken;
    if (slot.cancelsSelfGroups) {
      final nonSelfGroups = <CancelGroup>[
        for (final group in slot.cancelGroups)
          if (!slot.cancelsGroups.contains(group)) group,
      ];
      final nonSelf =
          nonSelfGroups.isEmpty &&
              external == null &&
              parentPlan == null &&
              jobCancel == null
          ? machine.cancelToken
          : CancelToken.any(<CancelToken>[
              machine.cancelToken,
              if (jobCancel != null) jobCancel.token,
              ?external,
              ?parentPlan,
              for (final group in nonSelfGroups) groupToken(group),
            ], onListenerError: machine._reportError);
      job.nonSelfWaitToken = nonSelf;
      return CancelToken.any(<CancelToken>[
        nonSelf,
        for (final group in slot.cancelGroups)
          if (slot.cancelsGroups.contains(group)) groupToken(group),
      ], onListenerError: machine._reportError);
    }
    if (slot.cancelGroups.isEmpty && external == null && parentPlan == null) {
      if (jobCancel == null) return machine.cancelToken;
      return CancelToken.any(<CancelToken>[
        machine.cancelToken,
        jobCancel.token,
      ], onListenerError: machine._reportError);
    }
    return CancelToken.any(<CancelToken>[
      machine.cancelToken,
      if (jobCancel != null) jobCancel.token,
      ?external,
      ?parentPlan,
      for (final group in slot.cancelGroups) groupToken(group),
    ], onListenerError: machine._reportError);
  }

  void _registerLaneAndGroups(_CoordinatedJob<S, E> job) {
    final slot = job.slot;
    final lane = slot.effectiveLane;
    if (lane != null) {
      (_laneRuns[lane] ??= <_CoordinatedJob<S, E>>{}).add(job);
    }
    for (final group in slot.cancelGroups) {
      (_groupRuns[group] ??= <_CoordinatedJob<S, E>>{}).add(job);
    }
  }

  void _unregisterJob(_CoordinatedJob<S, E> job) {
    final slot = job.slot;
    slot.admittedJobs.remove(job);
    if (slot.isTemporaryPlanSlot) {
      _activeRunPlanJobs.remove(job);
    }
    final lane = slot.effectiveLane;
    if (lane != null) {
      final runs = _laneRuns[lane];
      if (runs != null) {
        runs.remove(job);
        if (runs.isEmpty) _laneRuns.remove(lane);
      }
    }
    for (final group in slot.cancelGroups) {
      final runs = _groupRuns[group];
      if (runs != null) {
        runs.remove(job);
        if (runs.isEmpty) _groupRuns.remove(group);
      }
    }
  }

  void _enterWaitingBarriers(
    _CoordinatedJob<S, E> job,
    Set<_CoordinatedJob<S, E>> barrierDeps,
  ) {
    if (!_acceptsJob(job) || job.waitToken!.isCancelled) {
      _cancelBeforeStart(job);
      return;
    }
    if (machine._coordinationTaps != null) {
      _tapRunWaiting(
        machine,
        job.runId,
        job.ancestorRunIds,
        job.slot.effectiveLane,
        Set<int>.unmodifiable(<int>{for (final d in barrierDeps) d.runId}),
        job.slot.coordination.afterGroups,
      );
    }
    var completed = false;
    final barrierCleanups = <VoidCallback>[];
    late final VoidCallback detachToken;
    void onCancelled() {
      if (completed) return;
      completed = true;
      detachToken();
      for (final detach in barrierCleanups) {
        detach();
      }
      job.detachWaitCancel = null;
      _cancelBeforeStart(job);
    }

    detachToken = job.waitToken!.addListener(onCancelled);
    if (completed) return;
    job.detachWaitCancel = () {
      completed = true;
      detachToken();
      for (final detach in barrierCleanups) {
        detach();
      }
    };

    var remaining = barrierDeps.length;
    for (final dep in barrierDeps) {
      barrierCleanups.add(
        dep.addRunSettledListener(() {
          if (completed) return;
          remaining--;
          if (remaining == 0) {
            completed = true;
            final detach = job.detachWaitCancel;
            job.detachWaitCancel = null;
            detach?.call();
            _acquireLaneOrRun(job);
          }
        }),
      );
    }
  }

  void _acquireLaneOrRun(_CoordinatedJob<S, E> job) {
    if (!_acceptsJob(job) || job.waitToken!.isCancelled) {
      _cancelBeforeStart(job);
      return;
    }
    final lane = job.slot.effectiveLane;
    if (lane != null) {
      final laneState = _laneQueues[lane] ??= _LaneState<S, E>();
      final holder = laneState.holder;
      if (holder != null && job.ancestorRunIds.contains(holder.runId)) {
        // Re-entrant child dispatch shares the ancestor's lane hold so it
        // neither queues behind external waiters nor releases the lane early.
        job.ownsLaneHolder = false;
      } else if (holder != null || laneState.queue.isNotEmpty) {
        laneState.queue.addLast(job);
        if (!job.slot.usesDirectMachineToken ||
            job.externalCancelToken != null ||
            job.parentPlanToken != null) {
          var removed = false;
          late final VoidCallback detachToken;
          void onQueuedCancel() {
            if (removed) return;
            removed = true;
            detachToken();
            laneState.queue.remove(job);
            if (identical(_laneQueues[lane], laneState) &&
                laneState.holder == null &&
                laneState.queue.isEmpty) {
              _laneQueues.remove(lane);
            }
            job.detachWaitCancel = null;
            _cancelBeforeStart(job);
          }

          detachToken = job.waitToken!.addListener(onQueuedCancel);
          if (!removed) {
            job.detachWaitCancel = () {
              removed = true;
              detachToken();
            };
          }
        }
        return;
      } else {
        laneState.holder = job;
        job.ownsLaneHolder = true;
        _tapLaneAcquired(machine, job.runId, lane, job.ancestorRunIds);
      }
    }
    if (_deferBarrierLaunchDepth > 0) {
      (_deferredBarrierLaunches ??= <_CoordinatedJob<S, E>>[]).add(job);
      return;
    }
    _runNow(job);
  }

  void _cancelBeforeStart(_CoordinatedJob<S, E> job) {
    final detach = job.detachWaitCancel;
    job.detachWaitCancel = null;
    detach?.call();
    _unregisterJob(job);
    job.jobCancel?.dispose();
    job.wasCancelled = true;
    job.planOutcome ??= PlanOutcome.cancelled;
    if (job.slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
    _tapRunAfterCompleted(machine, job.runId, job.slot.effectiveLane);
    job.settleCaller();
    job.markRunSettled();
  }

  void _runNow(_CoordinatedJob<S, E> job) {
    final slot = job.slot;
    final command = slot.command;
    final lane = slot.effectiveLane;
    if (!_acceptsJob(job) || job.waitToken!.isCancelled) {
      _abortBeforeCommand(job, lane);
      return;
    }
    for (final group in slot.cancelsGroups) {
      cancelGroup(group, GroupCancelReason(group, job.event), excludeJob: job);
    }
    final CancelToken effectiveToken;
    if (job.inEnsureCleanup) {
      effectiveToken = CancelToken.never;
    } else if (slot.cancelsSelfGroups) {
      final nonSelf = job.nonSelfWaitToken;
      if (nonSelf != null && nonSelf.isCancelled) {
        _abortBeforeCommand(job, lane);
        return;
      }
      effectiveToken = CancelToken.any(<CancelToken>[
        nonSelf ?? machine.cancelToken,
        for (final group in slot.cancelGroups)
          if (slot.cancelsGroups.contains(group)) groupToken(group),
      ], onListenerError: machine._reportError);
    } else {
      effectiveToken = job.waitToken!;
    }
    job.effectiveToken = effectiveToken;
    if (!_acceptsJob(job) || effectiveToken.isCancelled) {
      _abortBeforeCommand(job, lane);
      return;
    }

    if (command is _PlanCommand<S, E, dynamic>) {
      _runPlanJob(job, command, lane, effectiveToken);
      return;
    }

    final source = _Context<S, E>(
      machine,
      job.event,
      effectiveToken,
      emitFn: job.inEnsureCleanup ? machine._emitForCleanup : machine._emit,
      inEnsureCleanup: job.inEnsureCleanup,
    );
    var activeToken = effectiveToken;
    var cancelled = false;
    var hasError = false;
    void notifyCancel() {
      if (cancelled) return;
      cancelled = true;
      machine._notifyCommandCancel(
        command,
        job.event,
        activeToken.reason ?? const ExternalCancelReason(),
      );
    }

    var removeCancelListener = machine._commandObserverCount > 0
        ? activeToken.addListener(notifyCancel)
        : null;
    machine._notifyCommandStart(command, job.event);
    if (!_acceptsJob(job)) {
      removeCancelListener?.call();
      source.emitter.finish();
      _abortBeforeCommand(job, lane);
      return;
    }

    _tapRunStarted(
      machine,
      job.runId,
      job.event,
      lane,
      job.ancestorRunIds,
      job.replacedRunIds,
      job.inEnsureCleanup,
    );

    void finish() {
      removeCancelListener?.call();
      source.emitter.finish();
      job.jobCancel?.dispose();
      job.wasCancelled = cancelled || activeToken.isCancelled;
      _unregisterJob(job);
      _tapRunAfterCompleted(machine, job.runId, lane);
      // Settle barrier waiters while still holding the lane so waiters on this
      // lane enqueue ahead of synchronous observer dispatches.
      _deferBarrierLaunchDepth++;
      try {
        job.markRunSettled();
      } finally {
        _deferBarrierLaunchDepth--;
      }
      if (!hasError && !cancelled && !activeToken.isCancelled) {
        machine._notifyCommandComplete(command, job.event);
      }
      job.settleCaller();
      if (lane != null && job.ownsLaneHolder) {
        final laneState = _laneQueues[lane];
        if (laneState != null && identical(laneState.holder, job)) {
          laneState.holder = null;
          job.ownsLaneHolder = false;
          _tapLaneReleased(machine, job.runId, lane);
        }
      }
      if (_deferBarrierLaunchDepth == 0) {
        final deferred = _deferredBarrierLaunches;
        _deferredBarrierLaunches = null;
        if (deferred != null) {
          for (final ready in deferred) {
            if (!_acceptsJob(ready) ||
                (ready.waitToken?.isCancelled ?? false)) {
              _abortBeforeCommand(ready, ready.slot.effectiveLane);
            } else {
              _runNow(ready);
            }
          }
        }
      }
      if (lane != null) {
        _promoteLane(lane);
      }
    }

    final CommandContext<dynamic, dynamic> context;
    try {
      context = command.bindContext(source);
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        finish();
        rethrow;
      }
      hasError = true;
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
      machine._reportCommandError(command, job.event, error, stack);
      finish();
      return;
    }
    if (!identical(context.cancelToken, activeToken)) {
      removeCancelListener?.call();
      activeToken = context.cancelToken;
      removeCancelListener = machine._commandObserverCount > 0
          ? activeToken.addListener(notifyCancel)
          : null;
    }

    void markError() => hasError = true;
    void recordFailure(Object error, StackTrace stack) {
      hasError = true;
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
    }

    void recordAfterFailure(Object error, StackTrace stack) {
      if (job.failedError == null) {
        job.failedError = error;
        job.failedStack = stack;
        job.failedErrorReported = true;
      }
    }

    try {
      if (!context.cancelToken.isCancelled) {
        final beforeResult = command.before(context);
        if (beforeResult is Future<void>) {
          unawaited(
            _awaitBeforeExecuteAndFinish(
              beforeResult,
              command,
              context,
              job,
              markError,
              recordFailure,
              recordAfterFailure,
              finish,
            ),
          );
          return;
        }
        if (!context.cancelToken.isCancelled) {
          final executeResult = command.execute(context);
          if (executeResult is Future<void>) {
            unawaited(
              _awaitExecuteAndFinish(
                executeResult,
                command,
                context,
                job,
                markError,
                recordFailure,
                recordAfterFailure,
                finish,
              ),
            );
            return;
          }
        }
      }
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        try {
          final afterResult = _runAfter(
            command,
            context,
            job.event,
            markError,
            onErrorRecorded: recordAfterFailure,
          );
          if (afterResult is Future<void>) {
            unawaited(afterResult.whenComplete(finish));
          } else {
            finish();
          }
        } catch (_) {
          finish();
        }
        rethrow;
      }
      final FutureOr<void> recovery;
      try {
        recovery = _handleCommandFailure(
          command,
          context,
          job.event,
          error,
          stack,
          markError: markError,
          recordFailure: recordFailure,
        );
      } catch (innerError, innerStack) {
        if (_isTemporalViolation(innerError)) {
          job.temporalViolation = innerError;
          job.temporalViolationStack = innerStack;
          try {
            final afterResult = _runAfter(
              command,
              context,
              job.event,
              markError,
              onErrorRecorded: recordAfterFailure,
            );
            if (afterResult is Future<void>) {
              unawaited(afterResult.whenComplete(finish));
            } else {
              finish();
            }
          } catch (_) {
            finish();
          }
          rethrow;
        }
        finish();
        rethrow;
      }
      if (recovery is Future<void>) {
        unawaited(
          _awaitRecoveryAfterAndFinish(
            recovery,
            command,
            context,
            job,
            markError,
            recordAfterFailure,
            finish,
          ),
        );
        return;
      }
    }

    final FutureOr<void> afterResult;
    try {
      afterResult = _runAfter(
        command,
        context,
        job.event,
        markError,
        onErrorRecorded: recordAfterFailure,
      );
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
      }
      finish();
      rethrow;
    }
    if (afterResult is Future<void>) {
      unawaited(
        afterResult.then<void>(
          (_) => finish(),
          onError: (Object error, StackTrace stack) {
            if (_isTemporalViolation(error)) {
              job.temporalViolation = error;
              job.temporalViolationStack = stack;
            }
            finish();
            Error.throwWithStackTrace(error, stack);
          },
        ),
      );
    } else {
      finish();
    }
  }

  void _runPlanJob(
    _CoordinatedJob<S, E> job,
    _PlanCommand<S, E, dynamic> command,
    ExecutionLane? lane,
    CancelToken effectiveToken,
  ) {
    _tapRunStarted(
      machine,
      job.runId,
      job.event,
      lane,
      job.ancestorRunIds,
      job.replacedRunIds,
      job.inEnsureCleanup,
    );

    void finish(PlanOutcome outcome) {
      job.planOutcome = outcome;
      job.wasCancelled = outcome == PlanOutcome.cancelled;
      job.wasDropped = outcome == PlanOutcome.dropped;
      job.jobCancel?.dispose();
      _unregisterJob(job);
      _tapRunAfterCompleted(machine, job.runId, lane);
      _deferBarrierLaunchDepth++;
      try {
        job.markRunSettled();
      } finally {
        _deferBarrierLaunchDepth--;
      }
      job.settleCaller();
      if (lane != null && job.ownsLaneHolder) {
        final laneState = _laneQueues[lane];
        if (laneState != null && identical(laneState.holder, job)) {
          laneState.holder = null;
          job.ownsLaneHolder = false;
          _tapLaneReleased(machine, job.runId, lane);
        }
      }
      if (_deferBarrierLaunchDepth == 0) {
        final deferred = _deferredBarrierLaunches;
        _deferredBarrierLaunches = null;
        if (deferred != null) {
          for (final ready in deferred) {
            if (!_acceptsJob(ready) ||
                (ready.waitToken?.isCancelled ?? false)) {
              _abortBeforeCommand(ready, ready.slot.effectiveLane);
            } else {
              _runNow(ready);
            }
          }
        }
      }
      if (lane != null) {
        _promoteLane(lane);
      }
    }

    final CommandPlan<S, E> plan;
    try {
      plan = command.buildForEvent(job.event);
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        finish(PlanOutcome.failed);
        if (!job.slot.isTemporaryPlanSlot) {
          rethrow;
        }
        return;
      }
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
      _tapPlanAborted(machine, job.runId, 'failed');
      machine._reportError(error, stack);
      finish(PlanOutcome.failed);
      return;
    }

    final runner = _PlanRunner<S, E>(machine, job, lane);
    final rootErrors = _PlanErrorSlot();
    final FutureOr<PlanOutcome> result;
    try {
      result = runner.execute(
        plan,
        cancelToken: effectiveToken,
        inEnsureCleanup: job.inEnsureCleanup,
        errorSlot: rootErrors,
        suppressAbortTap: false,
      );
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        finish(PlanOutcome.failed);
        if (!job.slot.isTemporaryPlanSlot) {
          rethrow;
        }
        return;
      }
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
      _tapPlanAborted(machine, job.runId, 'failed');
      machine._reportError(error, stack);
      finish(PlanOutcome.failed);
      return;
    }

    void completePlan(PlanOutcome outcome) {
      if (outcome == PlanOutcome.failed && rootErrors.error != null) {
        job.failedError = rootErrors.error;
        job.failedStack = rootErrors.stackTrace ?? StackTrace.current;
        job.failedErrorReported = rootErrors.reported;
        if (!rootErrors.reported) {
          rootErrors.reported = true;
          machine._reportError(job.failedError!, job.failedStack!);
        }
      }
      finish(outcome);
    }

    if (result is Future<PlanOutcome>) {
      unawaited(
        result.then<void>(
          completePlan,
          onError: (Object error, StackTrace stack) {
            if (_isTemporalViolation(error)) {
              job.temporalViolation = error;
              job.temporalViolationStack = stack;
              finish(PlanOutcome.failed);
              if (!job.slot.isTemporaryPlanSlot) {
                Error.throwWithStackTrace(error, stack);
              }
              return;
            }
            job.failedError = error;
            job.failedStack = stack;
            job.failedErrorReported = true;
            _tapPlanAborted(machine, job.runId, 'failed');
            machine._reportError(error, stack);
            finish(PlanOutcome.failed);
          },
        ),
      );
    } else {
      completePlan(result);
    }
  }

  FutureOr<void> _handleCommandFailure(
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    Object error,
    StackTrace stack, {
    required void Function() markError,
    void Function(Object error, StackTrace stack)? recordFailure,
  }) {
    if (error is CancelledException && context.cancelToken.isCancelled) {
      return null;
    }
    if (recordFailure != null) {
      recordFailure(error, stack);
    } else {
      markError();
    }
    machine._reportCommandError(command, event, error, stack);
    if (context.cancelToken.isCancelled) return null;
    return machine._consumeCommand(
      command,
      event,
      () => command.onError(context, error, stack),
      onThrown: markError,
    );
  }

  FutureOr<void> _runAfter(
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    void Function() markError, {
    void Function(Object error, StackTrace stack)? onErrorRecorded,
  }) => machine._consumeCommand(
    command,
    event,
    () => command.after(context),
    onThrown: markError,
    onErrorRecorded: onErrorRecorded,
  );

  Future<void> _awaitBeforeExecuteAndFinish(
    Future<void> pendingBefore,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    _CoordinatedJob<S, E> job,
    void Function() markError,
    void Function(Object error, StackTrace stack) recordFailure,
    void Function(Object error, StackTrace stack) recordAfterFailure,
    VoidCallback finish,
  ) async {
    Object? violation;
    StackTrace? violationStack;
    try {
      try {
        await pendingBefore;
        if (!context.cancelToken.isCancelled) {
          final execResult = command.execute(context);
          if (execResult is Future<void>) {
            await execResult;
          }
        }
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          violation = error;
          violationStack = stack;
          job.temporalViolation = error;
          job.temporalViolationStack = stack;
        } else {
          try {
            final recovery = _handleCommandFailure(
              command,
              context,
              job.event,
              error,
              stack,
              markError: markError,
              recordFailure: recordFailure,
            );
            if (recovery is Future<void>) {
              await recovery;
            }
          } catch (innerError, innerStack) {
            if (_isTemporalViolation(innerError)) {
              violation = innerError;
              violationStack = innerStack;
              job.temporalViolation = innerError;
              job.temporalViolationStack = innerStack;
            } else {
              rethrow;
            }
          }
        }
      }
      try {
        final afterResult = _runAfter(
          command,
          context,
          job.event,
          markError,
          onErrorRecorded: recordAfterFailure,
        );
        if (afterResult is Future<void>) {
          await afterResult;
        }
      } catch (error, stack) {
        if (violation == null) {
          if (_isTemporalViolation(error)) {
            job.temporalViolation = error;
            job.temporalViolationStack = stack;
          }
          rethrow;
        }
      }
      if (violation != null) {
        Error.throwWithStackTrace(violation, violationStack!);
      }
    } finally {
      finish();
    }
  }

  Future<void> _awaitExecuteAndFinish(
    Future<void> pendingExecute,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    _CoordinatedJob<S, E> job,
    void Function() markError,
    void Function(Object error, StackTrace stack) recordFailure,
    void Function(Object error, StackTrace stack) recordAfterFailure,
    VoidCallback finish,
  ) async {
    Object? violation;
    StackTrace? violationStack;
    try {
      try {
        await pendingExecute;
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          violation = error;
          violationStack = stack;
          job.temporalViolation = error;
          job.temporalViolationStack = stack;
        } else {
          try {
            final recovery = _handleCommandFailure(
              command,
              context,
              job.event,
              error,
              stack,
              markError: markError,
              recordFailure: recordFailure,
            );
            if (recovery is Future<void>) {
              await recovery;
            }
          } catch (innerError, innerStack) {
            if (_isTemporalViolation(innerError)) {
              violation = innerError;
              violationStack = innerStack;
              job.temporalViolation = innerError;
              job.temporalViolationStack = innerStack;
            } else {
              rethrow;
            }
          }
        }
      }
      try {
        final afterResult = _runAfter(
          command,
          context,
          job.event,
          markError,
          onErrorRecorded: recordAfterFailure,
        );
        if (afterResult is Future<void>) {
          await afterResult;
        }
      } catch (error, stack) {
        if (violation == null) {
          if (_isTemporalViolation(error)) {
            job.temporalViolation = error;
            job.temporalViolationStack = stack;
          }
          rethrow;
        }
      }
      if (violation != null) {
        Error.throwWithStackTrace(violation, violationStack!);
      }
    } finally {
      finish();
    }
  }

  Future<void> _awaitRecoveryAfterAndFinish(
    Future<void> pendingRecovery,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    _CoordinatedJob<S, E> job,
    void Function() markError,
    void Function(Object error, StackTrace stack) recordAfterFailure,
    VoidCallback finish,
  ) async {
    Object? violation;
    StackTrace? violationStack;
    try {
      try {
        await pendingRecovery;
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          violation = error;
          violationStack = stack;
          job.temporalViolation = error;
          job.temporalViolationStack = stack;
        } else {
          rethrow;
        }
      }
      try {
        final afterResult = _runAfter(
          command,
          context,
          job.event,
          markError,
          onErrorRecorded: recordAfterFailure,
        );
        if (afterResult is Future<void>) {
          await afterResult;
        }
      } catch (error, stack) {
        if (violation == null) {
          if (_isTemporalViolation(error)) {
            job.temporalViolation = error;
            job.temporalViolationStack = stack;
          }
          rethrow;
        }
      }
      if (violation != null) {
        Error.throwWithStackTrace(violation, violationStack!);
      }
    } finally {
      finish();
    }
  }

  void _abortBeforeCommand(_CoordinatedJob<S, E> job, ExecutionLane? lane) {
    _unregisterJob(job);
    job.wasCancelled = true;
    job.planOutcome ??= PlanOutcome.cancelled;
    if (job.slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
    _tapRunAfterCompleted(machine, job.runId, lane);
    if (lane != null && job.ownsLaneHolder) {
      final laneState = _laneQueues[lane];
      if (laneState != null && identical(laneState.holder, job)) {
        laneState.holder = null;
        job.ownsLaneHolder = false;
        _tapLaneReleased(machine, job.runId, lane);
      }
    }
    job.jobCancel?.dispose();
    job.settleCaller();
    job.markRunSettled();
    if (lane != null) {
      _promoteLane(lane);
    }
  }

  void _promoteLane(ExecutionLane lane) {
    if (_promotingLanes.contains(lane)) return;
    _promotingLanes.add(lane);
    try {
      while (true) {
        final laneState = _laneQueues[lane];
        if (laneState == null) return;
        if (laneState.holder != null || laneState.queue.isEmpty) {
          if (identical(_laneQueues[lane], laneState) &&
              laneState.holder == null &&
              laneState.queue.isEmpty) {
            _laneQueues.remove(lane);
          }
          return;
        }
        final next = laneState.queue.removeFirst();
        final detachWait = next.detachWaitCancel;
        next.detachWaitCancel = null;
        detachWait?.call();
        if (!_acceptsJob(next) || (next.waitToken?.isCancelled ?? false)) {
          _cancelBeforeStart(next);
          continue;
        }
        laneState.holder = next;
        next.ownsLaneHolder = true;
        _tapLaneAcquired(machine, next.runId, lane, next.ancestorRunIds);
        _runNow(next);
      }
    } finally {
      _promotingLanes.remove(lane);
    }
  }

  void cancelAll(CancelReason reason) {
    for (final slot in machine._orderedSlots) {
      slot.cancelDebounced();
    }
    final deferred = _deferredBarrierLaunches;
    if (deferred != null && deferred.isNotEmpty) {
      final keptDeferred = <_CoordinatedJob<S, E>>[];
      final abortedDeferred = <_CoordinatedJob<S, E>>[];
      for (final ready in List<_CoordinatedJob<S, E>>.of(deferred)) {
        if (ready.inEnsureCleanup) {
          keptDeferred.add(ready);
        } else {
          abortedDeferred.add(ready);
        }
      }
      _deferredBarrierLaunches = keptDeferred.isEmpty ? null : keptDeferred;
      for (final ready in abortedDeferred) {
        _abortBeforeCommand(ready, ready.slot.effectiveLane);
      }
    }
    if (_laneQueues.isNotEmpty) {
      for (final laneState in List<_LaneState<S, E>>.of(_laneQueues.values)) {
        final kept = Queue<_CoordinatedJob<S, E>>();
        while (laneState.queue.isNotEmpty) {
          final queued = laneState.queue.removeFirst();
          if (queued.inEnsureCleanup) {
            kept.addLast(queued);
          } else {
            _cancelBeforeStart(queued);
          }
        }
        laneState.queue.addAll(kept);
      }
      _laneQueues.removeWhere(
        (_, laneState) => laneState.holder == null && laneState.queue.isEmpty,
      );
    }
    for (final slot in machine._orderedSlots) {
      if (slot.admittedJobs.isEmpty) continue;
      for (final job in List<_CoordinatedJob<S, E>>.of(slot.admittedJobs)) {
        if (job.inEnsureCleanup) continue;
        try {
          job.jobCancel?.cancel(reason);
        } catch (error, stack) {
          machine._reportError(error, stack);
        }
        job.settleCaller();
      }
    }
    if (_activeRunPlanJobs.isNotEmpty) {
      for (final job in List<_CoordinatedJob<S, E>>.of(_activeRunPlanJobs)) {
        if (job.inEnsureCleanup) continue;
        try {
          job.jobCancel?.cancel(reason);
        } catch (error, stack) {
          machine._reportError(error, stack);
        }
        job.settleCaller();
      }
    }
  }

  void dispose() {
    for (final groupController in _groupControllers.values) {
      groupController.dispose();
    }
    _groupControllers.clear();
    _groupRuns.clear();
    _laneRuns.clear();
    if (_laneQueues.isNotEmpty) {
      for (final entry in List<MapEntry<ExecutionLane, _LaneState<S, E>>>.of(
        _laneQueues.entries,
      )) {
        final holder = entry.value.holder;
        if (holder != null && holder.ownsLaneHolder) {
          entry.value.holder = null;
          holder.ownsLaneHolder = false;
          _tapLaneReleased(machine, holder.runId, entry.key);
        }
      }
    }
    _laneQueues.clear();
    _promotingLanes.clear();
    _activeRunPlanJobs.clear();
    final deferred = _deferredBarrierLaunches;
    _deferredBarrierLaunches = null;
    if (deferred != null) {
      for (final ready in deferred) {
        ready.wasCancelled = true;
        ready.planOutcome ??= PlanOutcome.cancelled;
        ready.jobCancel?.dispose();
        ready.settleCaller();
        ready.markRunSettled();
      }
    }
  }
}

final class _PlanRunner<S, E> {
  _PlanRunner(this.machine, this.parentJob, this.lane)
    : childAncestors = Set<int>.unmodifiable(<int>{
        ...parentJob.ancestorRunIds,
        parentJob.runId,
      });

  final CommandStateMachine<S, E> machine;
  final _CoordinatedJob<S, E> parentJob;
  final ExecutionLane? lane;
  final Set<int> childAncestors;
  int _stepIndex = 0;

  int _nextStepIndex() => _stepIndex++;

  FutureOr<PlanOutcome> execute(
    CommandPlan<S, E> plan, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    switch (plan) {
      case EmptyCommandPlan<S, E>():
        return PlanOutcome.completed;

      case GuardCommandPlan<S, E>(:final predicate):
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapPlanStepStarted(
          machine,
          parentJob.runId,
          'guard',
          _nextStepIndex(),
        );
        final bool passed;
        try {
          passed = predicate(
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (error, stack) {
          if (_isTemporalViolation(error)) rethrow;
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        if (!passed) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'dropped');
          }
          return PlanOutcome.dropped;
        }
        return PlanOutcome.completed;

      case WhenCommandPlan<S, E>(
        :final predicate,
        :final thenPlan,
        :final elsePlan,
      ):
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapPlanStepStarted(machine, parentJob.runId, 'when', _nextStepIndex());
        final bool takeThen;
        try {
          takeThen = predicate(
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (error, stack) {
          if (_isTemporalViolation(error)) rethrow;
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return execute(
          takeThen ? thenPlan : elsePlan,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case BranchCommandPlan<S, E>(:final select):
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapPlanStepStarted(
          machine,
          parentJob.runId,
          'branch',
          _nextStepIndex(),
        );
        final CommandPlan<S, E> chosen;
        try {
          chosen = select(
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (error, stack) {
          if (_isTemporalViolation(error)) rethrow;
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return execute(
          chosen,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case SequenceCommandPlan<S, E>(:final steps):
        return _executeSequence(
          steps,
          0,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case DispatchCommandPlan<S, E>(:final event, :final onDrop):
        return _executeDispatch(
          event,
          onDrop,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case AwaitEffectCommandPlan<dynamic, dynamic, dynamic>():
        return (plan as AwaitEffectCommandPlan<S, E, dynamic>)
            .withEffectType<FutureOr<PlanOutcome>>(
              <EffectR>(typed) => _executeAwaitEffect<EffectR>(
                typed,
                cancelToken: cancelToken,
                inEnsureCleanup: inEnsureCleanup,
                errorSlot: errorSlot,
                suppressAbortTap: suppressAbortTap,
              ),
            );

      case RecoverCommandPlan<S, E>(:final body, :final onError):
        return _executeRecover(
          body,
          onError,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case EnsureCommandPlan<S, E>(:final body, :final cleanup):
        return _executeEnsure(
          body,
          cleanup,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );
    }
  }

  FutureOr<PlanOutcome> _executeSequence(
    List<CommandPlan<S, E>> steps,
    int index, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    for (var i = index; i < steps.length; i++) {
      if (cancelToken.isCancelled) {
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      final result = execute(
        steps[i],
        cancelToken: cancelToken,
        inEnsureCleanup: inEnsureCleanup,
        errorSlot: errorSlot,
        suppressAbortTap: suppressAbortTap,
      );
      if (result is Future<PlanOutcome>) {
        return result.then((outcome) {
          if (outcome != PlanOutcome.completed) return outcome;
          return _executeSequence(
            steps,
            i + 1,
            cancelToken: cancelToken,
            inEnsureCleanup: inEnsureCleanup,
            errorSlot: errorSlot,
            suppressAbortTap: suppressAbortTap,
          );
        });
      }
      if (result != PlanOutcome.completed) return result;
    }
    return PlanOutcome.completed;
  }

  FutureOr<PlanOutcome> _executeDispatch(
    E event,
    PlanDropBehavior onDrop, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      return PlanOutcome.cancelled;
    }
    _tapPlanStepStarted(machine, parentJob.runId, 'dispatch', _nextStepIndex());
    final unwrapped = machine._safeUnwrap(event);
    final resolved = machine._resolveRunner(event, unwrapped);
    if (resolved == null) {
      errorSlot.set(
        StateError('No command for ${event.runtimeType}.'),
        StackTrace.current,
        reported: false,
      );
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'failed');
      }
      return PlanOutcome.failed;
    }
    final (slot, matchedEvent) = resolved;
    final childJob = slot.addChild(
      matchedEvent,
      ancestorRunIds: childAncestors,
      inEnsureCleanup: inEnsureCleanup,
      parentPlanToken: cancelToken,
      parentJob: parentJob,
    );

    PlanOutcome interpret() {
      if (childJob.temporalViolation != null) {
        Error.throwWithStackTrace(
          childJob.temporalViolation!,
          childJob.temporalViolationStack ?? StackTrace.current,
        );
      }
      if (childJob.wasDropped) {
        if (onDrop == PlanDropBehavior.continuePlan) {
          return PlanOutcome.completed;
        }
        if (inEnsureCleanup) {
          machine._reportError(
            StateError(
              'CommandPlan.ensure cleanup dispatch ${event.runtimeType} was '
              'dropped.',
            ),
            StackTrace.current,
          );
        }
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'dropped');
        }
        return PlanOutcome.dropped;
      }
      if (childJob.failedError != null) {
        errorSlot.set(
          childJob.failedError!,
          childJob.failedStack ?? StackTrace.current,
          reported: childJob.failedErrorReported,
        );
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'failed');
        }
        return PlanOutcome.failed;
      }
      if (childJob.wasCancelled || cancelToken.isCancelled) {
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      return PlanOutcome.completed;
    }

    if (childJob._runSettled) return interpret();
    final done = Completer<PlanOutcome>();
    childJob.addRunSettledListener(() {
      if (done.isCompleted) return;
      try {
        done.complete(interpret());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  FutureOr<PlanOutcome> _executeAwaitEffect<EffectR>(
    AwaitEffectCommandPlan<S, E, EffectR> node, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      return PlanOutcome.cancelled;
    }
    _tapPlanStepStarted(
      machine,
      parentJob.runId,
      'awaitEffect',
      _nextStepIndex(),
    );

    final planCtx = _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup);
    var cancelFired = false;
    var finished = false;
    Completer<PlanOutcome>? race;
    VoidCallback? detachCancel;

    void handleCancel() {
      if (finished || cancelFired) return;
      cancelFired = true;
      detachCancel?.call();
      detachCancel = null;
      FutureOr<void> cancelRes;
      try {
        cancelRes = node.onCancel?.call();
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          final activeRace = race;
          if (activeRace != null && !activeRace.isCompleted) {
            activeRace.completeError(error, stack);
            return;
          }
          rethrow;
        }
        machine._reportError(error, stack);
        cancelRes = null;
      }
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      if (cancelRes is Future<void>) {
        unawaited(
          cancelRes.then<void>(
            (_) {
              final activeRace = race;
              if (activeRace != null && !activeRace.isCompleted) {
                activeRace.complete(PlanOutcome.cancelled);
              }
            },
            onError: (Object error, StackTrace stack) {
              final activeRace = race;
              if (_isTemporalViolation(error)) {
                if (activeRace != null && !activeRace.isCompleted) {
                  activeRace.completeError(error, stack);
                }
                return;
              }
              machine._reportError(error, stack);
              if (activeRace != null && !activeRace.isCompleted) {
                activeRace.complete(PlanOutcome.cancelled);
              }
            },
          ),
        );
      } else {
        final activeRace = race;
        if (activeRace != null && !activeRace.isCompleted) {
          activeRace.complete(PlanOutcome.cancelled);
        }
      }
    }

    PlanOutcome continueWith(EffectR value) {
      return PlanOutcome.completed;
    }

    FutureOr<PlanOutcome> afterValue(EffectR value) {
      if (cancelFired || cancelToken.isCancelled) {
        if (!suppressAbortTap && !cancelFired) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      final next = node.next;
      if (next == null) return continueWith(value);
      final CommandPlan<S, E> nextPlan;
      try {
        nextPlan = next(value, planCtx);
      } catch (error, stack) {
        if (_isTemporalViolation(error)) rethrow;
        errorSlot.set(error, stack, reported: false);
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'failed');
        }
        return PlanOutcome.failed;
      }
      return execute(
        nextPlan,
        cancelToken: cancelToken,
        inEnsureCleanup: inEnsureCleanup,
        errorSlot: errorSlot,
        suppressAbortTap: suppressAbortTap,
      );
    }

    FutureOr<EffectR> effectResult;
    try {
      effectResult = node.run(planCtx);
    } catch (error, stack) {
      finished = true;
      if (_isTemporalViolation(error)) rethrow;
      if (error is CancelledException && cancelToken.isCancelled) {
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      errorSlot.set(error, stack, reported: false);
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'failed');
      }
      return PlanOutcome.failed;
    }

    if (effectResult is Future<EffectR>) {
      final activeRace = Completer<PlanOutcome>();
      race = activeRace;
      detachCancel = cancelToken.addListener(handleCancel);
      effectResult.then<void>(
        (value) {
          if (finished || cancelFired) return;
          finished = true;
          detachCancel?.call();
          detachCancel = null;
          try {
            final nextOutcome = afterValue(value);
            if (nextOutcome is Future<PlanOutcome>) {
              unawaited(
                nextOutcome.then<void>(
                  (o) {
                    if (!activeRace.isCompleted) activeRace.complete(o);
                  },
                  onError: (Object error, StackTrace stack) {
                    if (!activeRace.isCompleted) {
                      activeRace.completeError(error, stack);
                    }
                  },
                ),
              );
            } else if (!activeRace.isCompleted) {
              activeRace.complete(nextOutcome);
            }
          } catch (error, stack) {
            if (!activeRace.isCompleted) activeRace.completeError(error, stack);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (finished || cancelFired) return;
          finished = true;
          detachCancel?.call();
          detachCancel = null;
          if (_isTemporalViolation(error)) {
            if (!activeRace.isCompleted) activeRace.completeError(error, stack);
            return;
          }
          if (error is CancelledException && cancelToken.isCancelled) {
            if (!suppressAbortTap) {
              _tapPlanAborted(machine, parentJob.runId, 'cancelled');
            }
            if (!activeRace.isCompleted) {
              activeRace.complete(PlanOutcome.cancelled);
            }
            return;
          }
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          if (!activeRace.isCompleted) {
            activeRace.complete(PlanOutcome.failed);
          }
        },
      );
      return activeRace.future;
    }

    finished = true;
    return afterValue(effectResult);
  }

  FutureOr<PlanOutcome> _executeRecover(
    CommandPlan<S, E> body,
    CommandPlan<S, E> Function(
      Object error,
      StackTrace stackTrace,
      CommandPlanContext<S, E> context,
    )
    onError, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      return PlanOutcome.cancelled;
    }
    final bodyErrors = _PlanErrorSlot();
    final bodyResult = execute(
      body,
      cancelToken: cancelToken,
      inEnsureCleanup: inEnsureCleanup,
      errorSlot: bodyErrors,
      suppressAbortTap: true,
    );

    FutureOr<PlanOutcome> handleOutcome(PlanOutcome outcome) {
      if (outcome == PlanOutcome.failed) {
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapRecoverStarted(machine, parentJob.runId);
        final err = bodyErrors.error ?? StateError('Plan step failed.');
        final stack = bodyErrors.stackTrace ?? StackTrace.current;
        final CommandPlan<S, E> fallback;
        try {
          fallback = onError(
            err,
            stack,
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (fallbackErr, fallbackStack) {
          if (_isTemporalViolation(fallbackErr)) rethrow;
          errorSlot.set(fallbackErr, fallbackStack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return execute(
          fallback,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );
      }
      if (outcome != PlanOutcome.completed && !suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, outcome.name);
      }
      return outcome;
    }

    if (bodyResult is Future<PlanOutcome>) {
      return bodyResult.then(handleOutcome);
    }
    return handleOutcome(bodyResult);
  }

  FutureOr<PlanOutcome> _executeEnsure(
    CommandPlan<S, E> body,
    CommandPlan<S, E> cleanup, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      return PlanOutcome.cancelled;
    }
    final ensureCompleter = Completer<void>();
    final ensureFuture = ensureCompleter.future;
    machine._activeEnsures.add(ensureFuture);
    parentJob.incrementActiveEnsure();
    var ensureReleased = false;

    void releaseEnsureHandle() {
      if (ensureReleased) return;
      ensureReleased = true;
      machine._activeEnsures.remove(ensureFuture);
      parentJob.decrementActiveEnsure();
      if (!ensureCompleter.isCompleted) {
        ensureCompleter.complete();
      }
    }

    FutureOr<PlanOutcome> runCleanup(PlanOutcome bodyOutcome) {
      _tapEnsureStarted(machine, parentJob.runId, lane);
      final cleanupErrors = _PlanErrorSlot();
      void finishCleanupTap() {
        _tapEnsureCompleted(machine, parentJob.runId, lane);
        releaseEnsureHandle();
      }

      PlanOutcome combine(PlanOutcome cleanupOutcome) {
        if (cleanupOutcome == PlanOutcome.failed &&
            cleanupErrors.error != null) {
          if (!cleanupErrors.reported) {
            cleanupErrors.reported = true;
            machine._reportError(
              cleanupErrors.error!,
              cleanupErrors.stackTrace ?? StackTrace.current,
            );
          }
          if (bodyOutcome == PlanOutcome.completed) {
            errorSlot.set(
              cleanupErrors.error!,
              cleanupErrors.stackTrace ?? StackTrace.current,
              reported: true,
            );
            if (!suppressAbortTap) {
              _tapPlanAborted(machine, parentJob.runId, 'failed');
            }
            return PlanOutcome.failed;
          }
        }
        return bodyOutcome;
      }

      FutureOr<PlanOutcome> cleanupResult;
      try {
        cleanupResult = execute(
          cleanup,
          cancelToken: CancelToken.never,
          inEnsureCleanup: true,
          errorSlot: cleanupErrors,
          suppressAbortTap: true,
        );
      } catch (error, stack) {
        finishCleanupTap();
        if (_isTemporalViolation(error)) rethrow;
        machine._reportError(error, stack);
        if (bodyOutcome == PlanOutcome.completed) {
          errorSlot.set(error, stack, reported: true);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return bodyOutcome;
      }
      if (cleanupResult is Future<PlanOutcome>) {
        return cleanupResult.then(
          (outcome) {
            finishCleanupTap();
            return combine(outcome);
          },
          onError: (Object error, StackTrace stack) {
            finishCleanupTap();
            if (_isTemporalViolation(error)) {
              Error.throwWithStackTrace(error, stack);
            }
            machine._reportError(error, stack);
            if (bodyOutcome == PlanOutcome.completed) {
              errorSlot.set(error, stack, reported: true);
              if (!suppressAbortTap) {
                _tapPlanAborted(machine, parentJob.runId, 'failed');
              }
              return PlanOutcome.failed;
            }
            return bodyOutcome;
          },
        );
      }
      finishCleanupTap();
      return combine(cleanupResult);
    }

    FutureOr<PlanOutcome> bodyResult;
    try {
      bodyResult = execute(
        body,
        cancelToken: cancelToken,
        inEnsureCleanup: inEnsureCleanup,
        errorSlot: errorSlot,
        suppressAbortTap: suppressAbortTap,
      );
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        releaseEnsureHandle();
        rethrow;
      }
      errorSlot.set(error, stack, reported: false);
      return runCleanup(PlanOutcome.failed);
    }
    if (bodyResult is Future<PlanOutcome>) {
      return bodyResult.then(
        runCleanup,
        onError: (Object error, StackTrace stack) {
          if (_isTemporalViolation(error)) {
            releaseEnsureHandle();
            Error.throwWithStackTrace(error, stack);
          }
          errorSlot.set(error, stack, reported: false);
          return runCleanup(PlanOutcome.failed);
        },
      );
    }
    return runCleanup(bodyResult);
  }
}

final class _Context<S, E> implements CommandContext<S, Object?> {
  _Context(
    this.machine,
    this.event,
    this.cancelToken, {
    void Function(S)? emitFn,
    this.inEnsureCleanup = false,
  }) {
    emitter = _Emitter(cancelToken, emitFn ?? machine._emit);
  }
  final CommandStateMachine<S, E> machine;
  final bool inEnsureCleanup;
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
  T? capability<T extends Object>() => inEnsureCleanup
      ? machine._capabilityForCleanup<T>()
      : machine.capability<T>();
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      machine._reportError(error, stackTrace ?? StackTrace.current);
}

final class _Emitter<S> implements CommandEmitter<S> {
  _Emitter(this.token, this.emit);

  final CancelToken token;
  final void Function(S) emit;
  List<void Function()>? _bindings;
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
    final detach = _detach;
    _detach = null;
    detach?.call();
    final bindings = _bindings;
    _bindings = null;
    if (bindings != null && bindings.isNotEmpty) {
      for (final cancel in List<void Function()>.of(bindings)) {
        cancel();
      }
    }
  }

  @override
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) {
    if (isDone) return Future<void>.value();
    _detach ??= token.addListener(finish);
    if (isDone) return Future<void>.value();
    final done = Completer<void>();
    StreamSubscription<T>? subscription;
    var stopped = false;
    void stop([Object? error, StackTrace? stack]) {
      if (stopped) return;
      stopped = true;
      final cancellation = subscription?.cancel();
      if (cancellation != null) {
        unawaited(cancellation.then<void>((_) {}, onError: (Object _) {}));
      }
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error, stack);
      }
    }

    (_bindings ??= <void Function()>[]).add(stop);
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
    return done.future.whenComplete(() => _bindings?.remove(stop));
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

/// Package-internal helper checking whether capability lookup is closed.
bool isCapabilityLookupClosed(CommandStateMachine<dynamic, dynamic> machine) =>
    machine._isCapabilityClosed;

/// Package-internal helper notifying registered [ExternalChannelObserver]s of
/// an inbound [event].
void notifyExternalEvent(
  CommandStateMachine<dynamic, dynamic> machine,
  Object event,
) {
  if (machine._observers.isEmpty) return;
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
  if (machine._observers.isEmpty) return;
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
    machine._orderedSlots.any((slot) => slot.hasPending);

final class _MachineChannelTap {
  _MachineChannelTap({this.onTransition, this.onNotification});

  final void Function(String statusTag)? onTransition;
  final void Function(Object? notification)? onNotification;
}

void _noopChannelTap() {}

/// Package-internal tap callback bundle emitted by coordination scheduling
/// and `CommandPlan` execution.
final class CoordinationTap {
  /// Creates a [CoordinationTap].
  const CoordinationTap({
    this.onRunWaiting,
    this.onLaneAcquired,
    this.onRunStarted,
    this.onRunAfterCompleted,
    this.onEnsureStarted,
    this.onEnsureCompleted,
    this.onLaneReleased,
    this.onPlanStepStarted,
    this.onRecoverStarted,
    this.onPlanAborted,
  });

  /// Invoked when a run enters `WaitingBarriers`.
  final void Function(
    int runId,
    Set<int> ancestorRunIds,
    ExecutionLane? lane,
    Set<int> waitOnRunIds,
    Set<CancelGroup> waitOnGroups,
  )?
  onRunWaiting;

  /// Invoked when a run acquires a lane lock.
  final void Function(int runId, ExecutionLane lane, Set<int> ancestorRunIds)?
  onLaneAcquired;

  /// Invoked immediately before a command or plan run begins.
  final void Function(
    int runId,
    Object? event,
    ExecutionLane? lane,
    Set<int> ancestorRunIds,
    Set<int> replacedRunIds,
    bool inEnsureCleanup,
  )?
  onRunStarted;

  /// Invoked once a run's `after()` or `ensure` cleanup completes.
  final void Function(int runId, ExecutionLane? lane)? onRunAfterCompleted;

  /// Invoked when an `ensure` cleanup window starts.
  final void Function(int runId, ExecutionLane? lane)? onEnsureStarted;

  /// Invoked when an `ensure` cleanup window finishes.
  final void Function(int runId, ExecutionLane? lane)? onEnsureCompleted;

  /// Invoked when a run releases its lane lock.
  final void Function(int runId, ExecutionLane lane)? onLaneReleased;

  /// Invoked when a `CommandPlan` executes a step node.
  final void Function(int runId, String stepKind, int stepIndex)?
  onPlanStepStarted;

  /// Invoked when a `CommandPlan.recover` fallback begins.
  final void Function(int runId)? onRecoverStarted;

  /// Invoked when a `CommandPlan` aborts with a non-completed outcome.
  final void Function(int runId, String outcome)? onPlanAborted;
}

/// Package-internal hook attaching coordination trace taps to [machine] for
/// external temporal observers.
VoidCallback attachCoordinationTap(
  CommandStateMachine<dynamic, dynamic> machine,
  CoordinationTap tap,
) {
  if (machine._isClosing) return _noopChannelTap;
  (machine._coordinationTaps ??= <CoordinationTap>[]).add(tap);
  return () {
    final taps = machine._coordinationTaps;
    if (taps != null && taps.remove(tap) && taps.isEmpty) {
      machine._coordinationTaps = null;
    }
  };
}

void _tapRunWaiting(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  Set<int> ancestorRunIds,
  ExecutionLane? lane,
  Set<int> waitOnRunIds,
  Set<CancelGroup> waitOnGroups,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRunWaiting?.call(
      runId,
      ancestorRunIds,
      lane,
      waitOnRunIds,
      waitOnGroups,
    );
  }
}

void _tapLaneAcquired(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  ExecutionLane lane,
  Set<int> ancestorRunIds,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onLaneAcquired?.call(runId, lane, ancestorRunIds);
  }
}

void _tapRunStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  Object? event,
  ExecutionLane? lane,
  Set<int> ancestorRunIds,
  Set<int> replacedRunIds,
  bool inEnsureCleanup,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRunStarted?.call(
      runId,
      event,
      lane,
      ancestorRunIds,
      replacedRunIds,
      inEnsureCleanup,
    );
  }
}

void _tapRunAfterCompleted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  ExecutionLane? lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRunAfterCompleted?.call(runId, lane);
  }
}

void _tapEnsureStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  ExecutionLane? lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onEnsureStarted?.call(runId, lane);
  }
}

void _tapEnsureCompleted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  ExecutionLane? lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onEnsureCompleted?.call(runId, lane);
  }
}

void _tapLaneReleased(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  ExecutionLane lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onLaneReleased?.call(runId, lane);
  }
}

void _tapPlanStepStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  String stepKind,
  int stepIndex,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onPlanStepStarted?.call(runId, stepKind, stepIndex);
  }
}

void _tapRecoverStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRecoverStarted?.call(runId);
  }
}

void _tapPlanAborted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  String outcome,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onPlanAborted?.call(runId, outcome);
  }
}

/// Package-internal hook attaching synchronous transition and notification
/// channel taps to [machine] for external observers and Track A exploration.
VoidCallback attachMachineChannelTap(
  CommandStateMachine<dynamic, dynamic> machine, {
  void Function(String statusTag)? onTransition,
  void Function(Object? notification)? onNotification,
}) {
  if (machine._isClosing) {
    return _noopChannelTap;
  }
  final tap = _MachineChannelTap(
    onTransition: onTransition,
    onNotification: onNotification,
  );
  (machine._channelTaps ??= <_MachineChannelTap>[]).add(tap);
  return () {
    final taps = machine._channelTaps;
    if (taps != null && taps.remove(tap) && taps.isEmpty) {
      machine._channelTaps = null;
    }
  };
}
