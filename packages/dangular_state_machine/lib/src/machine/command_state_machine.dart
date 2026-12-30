import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import '../cancel/contract.dart';
import '../command/contract.dart';
import '../coordination/contract.dart';
import '../state/contract.dart';
import '../state/state_emitter.dart';
import 'contract.dart';

part 'command_context.dart';
part 'coordination_scheduler.dart';
part 'machine_taps.dart';
part 'plan_runner.dart';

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
  int _nextDispatchId = 0;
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
  /// The optional [dispatch] policy specifies cross-command lanes, cancel
  /// groups, barriers, and busy drops.
  void on<Ev extends E>(
    Command<S, Ev> command, {
    DispatchPolicy dispatch = const DispatchPolicy.none(),
  }) {
    if (_initialized || _slotsCompiled || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredCommands.add(
      _RegisteredCommand(command, _freezeDispatch(dispatch)),
    );
  }

  /// Registers a reusable supertype-state or delegated [command] before
  /// [init].
  void onDelegated(
    Command<dynamic, dynamic> command, {
    DispatchPolicy dispatch = const DispatchPolicy.none(),
  }) {
    if (_initialized || _slotsCompiled || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredDelegatedCommands.add(
      _RegisteredCommand(command, _freezeDispatch(dispatch)),
    );
  }

  /// Registers a declarative [CommandPlan] handler for events of type [Ev]
  /// before [init].
  ///
  /// Declare any distinct [CommandLane]s targeted by child dispatches in
  /// [childLanes] so [init] can validate cross-lane cycles statically.
  void onPlan<Ev extends E>(
    CommandPlan<S, E> Function(Ev event) buildPlan, {
    CommandPolicy policy = const CommandPolicy.concurrent(),
    DispatchPolicy dispatch = const DispatchPolicy.none(),
    Iterable<CommandLane> childLanes = const [],
  }) {
    if (_initialized || _slotsCompiled || _disposing || _disposed) {
      throw StateError('Cannot register commands after initialization.');
    }
    _registeredCommands.add(
      _RegisteredCommand(
        _PlanCommand<S, E, Ev>(buildPlan, policy),
        _freezeDispatch(dispatch),
        childLanes: Set<CommandLane>.unmodifiable(childLanes),
      ),
    );
  }

  /// Runs [plan] directly through the coordination scheduler and returns its
  /// terminal [PlanOutcome].
  Future<PlanOutcome> runPlan(
    CommandPlan<S, E> plan, {
    DispatchPolicy dispatch = const DispatchPolicy.none(),
    CancelToken? cancelToken,
  }) {
    if (!_canAcceptWork || (cancelToken?.isCancelled ?? false)) {
      return Future<PlanOutcome>.value(PlanOutcome.cancelled);
    }
    if (!_initialized) {
      throw StateError('Initialize the state machine before running plans.');
    }
    final frozenDispatch = _freezeDispatch(dispatch);
    final command = _PlanCommand<S, E, _DirectPlanEvent>(
      (_) => plan,
      const CommandPolicy.concurrent(),
    );
    final slot = _CommandSlot<S, E>(
      this,
      command,
      dispatch: frozenDispatch,
      declaredLane: frozenDispatch.lane,
      effectiveLane: frozenDispatch.lane,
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
        final declaredLane = entry.dispatch.lane;
        final effectiveLane =
            declaredLane ??
            (command.policy.kind == CommandPolicyKind.sequential
                ? CommandLane('sequential:${command.eventType}')
                : null);
        final slot = _CommandSlot<S, E>(
          this,
          command,
          dispatch: entry.dispatch,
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

  /// Subclass hook invoked synchronously at most once when a dispatched
  /// [event] settles without starting command or plan execution (before
  /// `bindContext` or `buildForEvent`), strictly before caller settlement
  /// (`addCompletable` and [CompletableEvent] completers) completes.
  ///
  /// Unreached `CommandPlan` nodes skipped by an earlier sequence failure,
  /// cancellation, or unselected branch are never dispatched and do not invoke
  /// this hook. Exceptions thrown by overrides are isolated through error
  /// reporting.
  void onUnstartedEventSettled(E event, UnstartedEventReason reason) {}

  void _notifyUnstartedEvent(
    E event,
    UnstartedEventReason reason, {
    required int dispatchId,
  }) {
    _tapEventUnstartedSettled(this, dispatchId, reason);
    try {
      onUnstartedEventSettled(event, reason);
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        _reportErrorImpl(error, stack, rethrowTemporalViolation: false);
      } else {
        _reportError(error, stack);
      }
    }
  }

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
      _tapMachineDisposed(this);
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
      settlement.cancelUnstarted();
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
      final dispatchId = ++_nextDispatchId;
      _tapEventDispatched(this, dispatchId, event);
      _notifyUnstartedEvent(
        event,
        UnstartedEventReason.inactive,
        dispatchId: dispatchId,
      );
      _settleOrphanCompletable(event);
      return shouldComplete ? _Settlement._completedFuture : null;
    }
    if (!_initialized) {
      throw StateError('Initialize the state machine before adding events.');
    }
    final dispatchId = ++_nextDispatchId;
    _tapEventDispatched(this, dispatchId, event);
    var currentEvent = event;
    var unstartedNotified = false;
    var handedOff = false;
    void notifyUnstartedOnce(UnstartedEventReason reason) {
      if (unstartedNotified || handedOff) return;
      unstartedNotified = true;
      _notifyUnstartedEvent(currentEvent, reason, dispatchId: dispatchId);
    }

    final settlement = _Settlement(
      event,
      onCancelUnstarted: notifyUnstartedOnce,
    );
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
        if (!invoked) {
          currentEvent = scheduled;
          notifyUnstartedOnce(UnstartedEventReason.cancelled);
        }
        finish();
        return null;
      }
      currentEvent = scheduled;
      invoked = true;
      final eventToken = _safeEventCancelToken(scheduled);
      if (eventToken != null && eventToken.isCancelled) {
        notifyUnstartedOnce(UnstartedEventReason.cancelled);
        finish();
        return null;
      }
      if (_observers.isNotEmpty && scheduled != null) {
        for (final observer in List<StateMachineObserver>.of(_observers)) {
          _notify(() => observer.onEvent(this, scheduled as Object));
        }
      }
      if (!_canAcceptWork || settlement.isComplete) {
        notifyUnstartedOnce(UnstartedEventReason.cancelled);
        finish();
        return null;
      }
      final unwrapped = unwrapOnce(scheduled);
      final resolved = _resolveRunner(scheduled, unwrapped);
      if (resolved == null) {
        _reportError(
          StateError('No command for ${scheduled.runtimeType}.'),
          StackTrace.current,
        );
        notifyUnstartedOnce(UnstartedEventReason.unhandled);
        finish();
        return null;
      }
      final (slot, matchedEvent) = resolved;
      final queueBehavior = _safeLaneQueueBehavior(scheduled);
      if (!_canAcceptWork || settlement.isComplete) {
        notifyUnstartedOnce(UnstartedEventReason.cancelled);
        finish();
        return null;
      }
      final bool settled;
      try {
        handedOff = true;
        settled = slot.add(
          matchedEvent,
          finish,
          originalEvent: scheduled,
          dispatchId: dispatchId,
          externalCancelToken: eventToken,
          laneQueueBehavior: queueBehavior,
        );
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
      if (!invoked) {
        notifyUnstartedOnce(UnstartedEventReason.scheduleDropped);
        finish();
      }
      return shouldComplete ? settlement.future : null;
    }
    if (result is Future<void>) {
      if (!invoked || !identical(result, settlement.existingFuture)) {
        unawaited(
          result.then<void>(
            (_) {
              if (!invoked) {
                notifyUnstartedOnce(UnstartedEventReason.scheduleDropped);
                finish();
              }
            },
            onError: (Object error, StackTrace stack) {
              _reportError(error, stack);
              if (!invoked) {
                notifyUnstartedOnce(UnstartedEventReason.scheduleDropped);
                finish();
              }
            },
          ),
        );
      }
    } else if (!invoked) {
      notifyUnstartedOnce(UnstartedEventReason.scheduleDropped);
      finish();
    }
    return shouldComplete ? settlement.future : null;
  }

  /// Unwraps a [DelegatableEvent] for secondary dispatch resolution.
  ///
  /// Subclass overrides must be pure and side-effect-free.
  Object? unwrapEvent(E event) =>
      event is DelegatableEvent ? event.event : null;

  /// Returns an optional per-event [CancelToken] bound across pre-admission,
  /// debounce, barriers, lane queuing, and command execution.
  ///
  /// Subclass overrides must be pure and synchronous. This hook is bypassed
  /// during `CommandPlan.ensure` cleanup windows.
  CancelToken? eventCancelToken(E event) => null;

  /// Returns the fixed-[CommandLane] queue admission behavior for [event].
  ///
  /// Subclass overrides must be pure and synchronous. Slots without an
  /// effective [CommandLane] ignore non-default values, and
  /// `CommandPlan.ensure` cleanup dispatches always use
  /// [LaneQueueBehavior.enqueue].
  LaneQueueBehavior laneQueueBehavior(E event) => LaneQueueBehavior.enqueue;

  Object? _safeUnwrap(E event) {
    try {
      return unwrapEvent(event);
    } catch (error, stack) {
      _reportError(error, stack);
      return null;
    }
  }

  CancelToken? _safeEventCancelToken(E event) {
    try {
      return eventCancelToken(event);
    } catch (error, stack) {
      _reportError(error, stack);
      return null;
    }
  }

  LaneQueueBehavior _safeLaneQueueBehavior(E event) {
    try {
      return laneQueueBehavior(event);
    } catch (error, stack) {
      _reportError(error, stack);
      return LaneQueueBehavior.enqueue;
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
  _Settlement(this.event, {this.onCancelUnstarted}) {
    track(event);
  }

  static Future<void> get _completedFuture => Future<void>.value();

  final Object? event;
  final void Function(UnstartedEventReason reason)? onCancelUnstarted;
  Completer<void>? _completer;
  List<CompletableEvent>? _targets;
  bool _completed = false;

  Future<void>? get existingFuture => _completer?.future;
  Future<void> get future =>
      _completed ? _completedFuture : (_completer ??= Completer<void>()).future;
  bool get isComplete => _completed;

  void cancelUnstarted() {
    if (_completed) return;
    onCancelUnstarted?.call(UnstartedEventReason.cancelled);
    complete();
  }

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

DispatchPolicy _freezeDispatch(DispatchPolicy d) => DispatchPolicy(
  lane: d.lane,
  cancelGroups: Set<CancelGroup>.unmodifiable(d.cancelGroups),
  cancelsGroups: Set<CancelGroup>.unmodifiable(d.cancelsGroups),
  afterLanes: Set<CommandLane>.unmodifiable(d.afterLanes),
  afterGroups: Set<CancelGroup>.unmodifiable(d.afterGroups),
  cancelAndAwaitGroups: Set<CancelGroup>.unmodifiable(d.cancelAndAwaitGroups),
  dropWhileLanes: Set<CommandLane>.unmodifiable(d.dropWhileLanes),
  dropWhileGroups: Set<CancelGroup>.unmodifiable(d.dropWhileGroups),
);

void _validateCoordinationGraph<S, E>(List<_CommandSlot<S, E>> slots) {
  final adjacency = <CommandLane, Set<CommandLane>>{};
  for (final slot in slots) {
    final lane = slot.declaredLane;
    if (lane == null) continue;
    final afterLanes = slot.dispatch.afterLanes;
    if (afterLanes.contains(lane)) {
      throw StateError(
        'Command ${slot.command.runtimeType} cannot specify its own '
        'CommandLane $lane in afterLanes.',
      );
    }
    if (afterLanes.isNotEmpty) {
      (adjacency[lane] ??= <CommandLane>{}).addAll(afterLanes);
    }
    if (slot.childLanes.isNotEmpty) {
      for (final childLane in slot.childLanes) {
        if (!identical(childLane, lane)) {
          (adjacency[lane] ??= <CommandLane>{}).add(childLane);
        }
      }
    }
  }
  if (adjacency.isEmpty) return;

  // 0 = unvisited, 1 = visiting, 2 = visited
  final color = <CommandLane, int>{};
  final stack = <CommandLane>[];
  void dfs(CommandLane node) {
    color[node] = 1;
    stack.add(node);
    final neighbors = adjacency[node];
    if (neighbors != null) {
      for (final next in neighbors) {
        final nextColor = color[next] ?? 0;
        if (nextColor == 1) {
          final start = stack.indexOf(next);
          final cycle = <CommandLane>[...stack.sublist(start), next];
          throw StateError(
            'Cyclic CommandLane afterLanes dependency detected: '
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
    this.dispatch, {
    this.childLanes = const <CommandLane>{},
  });

  final Command<dynamic, dynamic> command;
  final DispatchPolicy dispatch;
  final Set<CommandLane> childLanes;
}

bool _isTemporalViolation(Object error) =>
    error is AssertionError &&
    error.runtimeType.toString() == 'TemporalViolation';

/// Package-internal helper checking whether capability lookup is closed.
bool isCapabilityLookupClosed(CommandStateMachine<dynamic, dynamic> machine) =>
    machine._isCapabilityClosed;

/// Package-internal helper invoking [callback] for each registered
/// [StateMachineObserver] under [machine]'s error isolation.
void notifyRegisteredObservers(
  CommandStateMachine<dynamic, dynamic> machine,
  void Function(StateMachineObserver observer) callback,
) {
  if (machine._observers.isEmpty) return;
  for (final observer in List<StateMachineObserver>.of(machine._observers)) {
    machine._notify(() => callback(observer));
  }
}

/// Package-internal helper reporting whether [machine] has unsettled work.
bool stateMachineHasPendingWork(
  CommandStateMachine<dynamic, dynamic> machine,
) =>
    machine._pending.isNotEmpty ||
    machine._orderedSlots.any((slot) => slot.hasPending);

/// Package-internal helper returning the distinct declared [CommandLane]s and
/// [CancelGroup]s registered on [machine].
({List<CommandLane> lanes, List<CancelGroup> cancelGroups})
stateMachineCoordinationTopology(
  CommandStateMachine<dynamic, dynamic> machine,
) {
  final lanes = LinkedHashSet<CommandLane>.identity();
  final groups = LinkedHashSet<CancelGroup>.identity();
  for (final slot in machine._orderedSlots) {
    if (slot.declaredLane != null) lanes.add(slot.declaredLane!);
    lanes.addAll(slot.childLanes);
    lanes.addAll(slot.dispatch.afterLanes);
    lanes.addAll(slot.dispatch.dropWhileLanes);
    groups.addAll(slot.dispatch.cancelGroups);
    groups.addAll(slot.dispatch.cancelsGroups);
    groups.addAll(slot.dispatch.afterGroups);
    groups.addAll(slot.dispatch.cancelAndAwaitGroups);
    groups.addAll(slot.dispatch.dropWhileGroups);
  }
  return (
    lanes: List<CommandLane>.unmodifiable(lanes),
    cancelGroups: List<CancelGroup>.unmodifiable(groups),
  );
}
