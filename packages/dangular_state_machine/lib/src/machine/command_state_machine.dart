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
  List<_MachineChannelTap>? _channelTaps;
  Future<void>? _initFuture;
  Future<void>? _disposeFuture;
  bool _initialized = false;
  bool _slotsCompiled = false;
  bool _disposing = false;
  bool _disposed = false;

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
    if (_initialized || _disposing || _disposed) {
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
    if (_initialized || _disposing || _disposed) {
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
  String get machineStatusTag => 'init';

  /// Forwards a transition [statusTag] to synchronous internal channel taps.
  void notifyMachineTransition(String statusTag) {
    final taps = _channelTaps;
    if (taps == null || taps.isEmpty) return;
    for (final tap in List<_MachineChannelTap>.of(taps)) {
      tap.onTransition?.call(statusTag);
    }
  }

  /// Forwards a one-shot [notification] to synchronous internal channel taps.
  void notifyMachineNotification(Object? notification) {
    final taps = _channelTaps;
    if (taps == null || taps.isEmpty) return;
    for (final tap in List<_MachineChannelTap>.of(taps)) {
      tap.onNotification?.call(notification);
    }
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
    if (_isClosing) return;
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
      _registeredCommands.clear();
      _registeredDelegatedCommands.clear();
      for (final slot in _orderedSlots) {
        slot.admittedJobs.clear();
      }
      _slots.clear();
      _orderedSlots.clear();
      completion.complete();
    }

    final result = _steps(steps);
    if (result is Future<void>) {
      unawaited(result.whenComplete(finish));
      return completion.future;
    }
    finish();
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
    if (_observers.isEmpty) return;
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
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _reportError(error, stackTrace ?? StackTrace.current);

  void _reportCommandError(
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stack,
  ) {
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
    } catch (_) {
      /* Isolate error callbacks. */
    }
  }

  void _reportError(Object error, StackTrace stack) {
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
        return result.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            onThrown();
            _reportCommandError(command, event, error, stack);
          },
        );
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
        return result.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            _reportError(error, stack);
          },
        );
      }
    } catch (error, stack) {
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
    this.coordination,
  );

  final Command<dynamic, dynamic> command;
  final Set<CancelGroup> cancelGroups;
  final Set<CancelGroup> cancelsGroups;
  final CommandCoordination coordination;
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
  }) : cancelsSelfGroups =
           cancelGroups.isNotEmpty && cancelsGroups.any(cancelGroups.contains),
       policyKind = command.policy.kind,
       debounce = command.policy.debounce,
       needsJobCancel = command.policy.kind == EventPolicyKind.restartable,
       usesDirectMachineToken =
           command.policy.kind != EventPolicyKind.restartable &&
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
  Timer? _timer;

  bool get hasPending =>
      admittedJobs.isNotEmpty || _timer != null || _debounced != null;

  bool add(Object? event, VoidCallback onSettled) {
    final job = _CoordinatedJob<S, E>(this, event, onSettled);
    final duration = debounce;
    if (duration != null) {
      _timer?.cancel();
      if (_debounced != null) {
        _debounced!.settleCaller();
        _debounced!.markRunSettled();
      }
      _debounced = job;
      _timer = Timer(duration, () {
        _debounced = null;
        _timer = null;
        machine._scheduler.admit(this, job);
      });
      return job.isCallerSettled;
    }
    return machine._scheduler.admit(this, job);
  }

  void cancelDebounced() {
    _timer?.cancel();
    _timer = null;
    final debounced = _debounced;
    if (debounced != null) {
      _debounced = null;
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
  _CoordinatedJob(this.slot, this.event, this._onCallerSettled);

  final _CommandSlot<S, E> slot;
  final Object? event;
  VoidCallback? _onCallerSettled;
  bool _callerSettled = false;
  bool _runSettled = false;
  List<VoidCallback>? _runSettledListeners;
  CancelSource? jobCancel;
  CancelToken? waitToken;
  CancelToken? effectiveToken;
  VoidCallback? detachWaitCancel;

  bool get isCallerSettled => _callerSettled;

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
  int _deferBarrierLaunchDepth = 0;
  List<_CoordinatedJob<S, E>>? _deferredBarrierLaunches;

  bool _isLaneBusy(ExecutionLane lane) {
    final laneState = _laneQueues[lane];
    return laneState != null &&
        (laneState.holder != null || laneState.queue.isNotEmpty);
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
              if (!identical(job, excludeJob)) job,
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
    if (!machine._canAcceptWork) {
      job.settleCaller();
      job.markRunSettled();
      return true;
    }

    final policyKind = slot.policyKind;
    if (policyKind == EventPolicyKind.droppable &&
        slot.admittedJobs.isNotEmpty) {
      job.settleCaller();
      job.markRunSettled();
      return true;
    }

    final coord = slot.coordination;
    if (slot.hasDropWhile) {
      for (final lane in coord.dropWhileLanes) {
        if (_isLaneBusy(lane)) {
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
      }
      for (final group in coord.dropWhileGroups) {
        final active = _groupRuns[group];
        if (active != null && active.isNotEmpty) {
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
      }
    }

    if (slot.usesDirectMachineToken) {
      job.waitToken = machine.cancelToken;
    } else if (slot.needsJobCancel) {
      job.jobCancel = CancelSource(onListenerError: machine._reportError);
    }
    // Register in slot.admittedJobs before synchronous cancels so re-entrant
    // dispatches observe this job and preserve restartable/droppable rules.
    slot.admittedJobs.add(job);

    if (policyKind == EventPolicyKind.restartable &&
        slot.admittedJobs.length > 1) {
      for (final active in List<_CoordinatedJob<S, E>>.of(slot.admittedJobs)) {
        if (identical(active, job)) continue;
        try {
          active.jobCancel?.cancel(SupersededCancelReason(job.event));
        } catch (error, stack) {
          machine._reportError(error, stack);
        }
        active.settleCaller();
      }
      if (!machine._canAcceptWork || (job.jobCancel?.isCancelled ?? false)) {
        slot.admittedJobs.remove(job);
        job.jobCancel?.dispose();
        job.settleCaller();
        job.markRunSettled();
        return true;
      }
    }

    Set<_CoordinatedJob<S, E>>? barrierDeps;
    if (slot.hasBarriers) {
      if (coord.cancelAndAwaitGroups.isNotEmpty) {
        for (final group in coord.cancelAndAwaitGroups) {
          for (final candidate in machine._orderedSlots) {
            if (candidate.cancelGroups.contains(group)) {
              candidate.cancelDebounced();
            }
          }
          final previous = _groupControllers.remove(group);
          previous?.cancel(GroupCancelReason(group, job.event));
          previous?.dispose();
          final remaining = _groupRuns[group];
          if (remaining != null && remaining.isNotEmpty) {
            final deps = barrierDeps ??= <_CoordinatedJob<S, E>>{};
            for (final active in List<_CoordinatedJob<S, E>>.of(remaining)) {
              if (identical(active, job)) continue;
              active.settleCaller();
              deps.add(active);
            }
          }
        }
        if (!machine._canAcceptWork || (job.jobCancel?.isCancelled ?? false)) {
          slot.admittedJobs.remove(job);
          job.jobCancel?.dispose();
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
        if (slot.hasDropWhile) {
          var dropped = false;
          for (final lane in coord.dropWhileLanes) {
            if (_isLaneBusy(lane)) {
              dropped = true;
              break;
            }
          }
          if (!dropped) {
            for (final group in coord.dropWhileGroups) {
              final active = _groupRuns[group];
              if (active != null && active.isNotEmpty) {
                dropped = true;
                break;
              }
            }
          }
          if (dropped) {
            slot.admittedJobs.remove(job);
            job.jobCancel?.dispose();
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
              if (!identical(dep, job)) {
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
              if (!identical(dep, job)) {
                (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(dep);
              }
            }
          }
        }
      }
    }

    if (!slot.usesDirectMachineToken) {
      job.waitToken = _buildJobToken(slot, job.jobCancel);
    }
    _registerLaneAndGroups(job);

    if (barrierDeps != null && barrierDeps.isNotEmpty) {
      _enterWaitingBarriers(job, barrierDeps);
    } else {
      _acquireLaneOrRun(job);
    }
    return job.isCallerSettled;
  }

  CancelToken _buildJobToken(_CommandSlot<S, E> slot, CancelSource? jobCancel) {
    if (slot.cancelGroups.isEmpty) {
      if (jobCancel == null) return machine.cancelToken;
      return CancelToken.any(<CancelToken>[
        machine.cancelToken,
        jobCancel.token,
      ], onListenerError: machine._reportError);
    }
    return CancelToken.any(<CancelToken>[
      machine.cancelToken,
      if (jobCancel != null) jobCancel.token,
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
    if (!machine._canAcceptWork || job.waitToken!.isCancelled) {
      _cancelBeforeStart(job);
      return;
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
    if (!machine._canAcceptWork || job.waitToken!.isCancelled) {
      _cancelBeforeStart(job);
      return;
    }
    final lane = job.slot.effectiveLane;
    if (lane != null) {
      final laneState = _laneQueues[lane] ??= _LaneState<S, E>();
      if (laneState.holder != null || laneState.queue.isNotEmpty) {
        laneState.queue.addLast(job);
        if (!job.slot.usesDirectMachineToken) {
          var removed = false;
          late final VoidCallback detachToken;
          void onQueuedCancel() {
            if (removed) return;
            removed = true;
            detachToken();
            laneState.queue.remove(job);
            if (laneState.holder == null && laneState.queue.isEmpty) {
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
      }
      laneState.holder = job;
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
    job.settleCaller();
    job.markRunSettled();
  }

  void _runNow(_CoordinatedJob<S, E> job) {
    final slot = job.slot;
    final command = slot.command;
    final lane = slot.effectiveLane;
    if (!machine._canAcceptWork || job.waitToken!.isCancelled) {
      _abortBeforeCommand(job, lane);
      return;
    }
    for (final group in slot.cancelsGroups) {
      cancelGroup(group, GroupCancelReason(group, job.event), excludeJob: job);
    }
    final effectiveToken = slot.cancelsSelfGroups
        ? _buildJobToken(slot, job.jobCancel)
        : job.waitToken!;
    job.effectiveToken = effectiveToken;
    if (!machine._canAcceptWork || effectiveToken.isCancelled) {
      _abortBeforeCommand(job, lane);
      return;
    }

    final source = _Context<S, E>(machine, job.event, effectiveToken);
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
    if (!machine._canAcceptWork) {
      removeCancelListener?.call();
      source.emitter.finish();
      _abortBeforeCommand(job, lane);
      return;
    }

    void finish() {
      removeCancelListener?.call();
      source.emitter.finish();
      job.jobCancel?.dispose();
      _unregisterJob(job);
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
      if (lane != null) {
        final laneState = _laneQueues[lane];
        if (laneState != null && identical(laneState.holder, job)) {
          laneState.holder = null;
        }
      }
      if (_deferBarrierLaunchDepth == 0) {
        final deferred = _deferredBarrierLaunches;
        _deferredBarrierLaunches = null;
        if (deferred != null) {
          for (final ready in deferred) {
            if (!machine._canAcceptWork ||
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
      hasError = true;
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

    try {
      if (!context.cancelToken.isCancelled) {
        final beforeResult = command.before(context);
        if (beforeResult is Future<void>) {
          unawaited(
            _awaitBeforeExecuteAndFinish(
              beforeResult,
              command,
              context,
              job.event,
              markError,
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
                job.event,
                markError,
                finish,
              ),
            );
            return;
          }
        }
      }
    } catch (error, stack) {
      final recovery = _handleCommandFailure(
        command,
        context,
        job.event,
        error,
        stack,
        markError: markError,
      );
      if (recovery is Future<void>) {
        unawaited(
          _awaitRecoveryAfterAndFinish(
            recovery,
            command,
            context,
            job.event,
            markError,
            finish,
          ),
        );
        return;
      }
    }

    final afterResult = _runAfter(command, context, job.event, markError);
    if (afterResult is Future<void>) {
      unawaited(afterResult.whenComplete(finish));
    } else {
      finish();
    }
  }

  FutureOr<void> _handleCommandFailure(
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    Object error,
    StackTrace stack, {
    required void Function() markError,
  }) {
    if (error is CancelledException && context.cancelToken.isCancelled) {
      return null;
    }
    markError();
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
    void Function() markError,
  ) => machine._consumeCommand(
    command,
    event,
    () => command.after(context),
    onThrown: markError,
  );

  Future<void> _awaitBeforeExecuteAndFinish(
    Future<void> pendingBefore,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    void Function() markError,
    VoidCallback finish,
  ) async {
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
        final recovery = _handleCommandFailure(
          command,
          context,
          event,
          error,
          stack,
          markError: markError,
        );
        if (recovery is Future<void>) {
          await recovery;
        }
      }
      final afterResult = _runAfter(command, context, event, markError);
      if (afterResult is Future<void>) {
        await afterResult;
      }
    } finally {
      finish();
    }
  }

  Future<void> _awaitExecuteAndFinish(
    Future<void> pendingExecute,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    void Function() markError,
    VoidCallback finish,
  ) async {
    try {
      try {
        await pendingExecute;
      } catch (error, stack) {
        final recovery = _handleCommandFailure(
          command,
          context,
          event,
          error,
          stack,
          markError: markError,
        );
        if (recovery is Future<void>) {
          await recovery;
        }
      }
      final afterResult = _runAfter(command, context, event, markError);
      if (afterResult is Future<void>) {
        await afterResult;
      }
    } finally {
      finish();
    }
  }

  Future<void> _awaitRecoveryAfterAndFinish(
    Future<void> pendingRecovery,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    void Function() markError,
    VoidCallback finish,
  ) async {
    try {
      await pendingRecovery;
      final afterResult = _runAfter(command, context, event, markError);
      if (afterResult is Future<void>) {
        await afterResult;
      }
    } finally {
      finish();
    }
  }

  void _abortBeforeCommand(_CoordinatedJob<S, E> job, ExecutionLane? lane) {
    _unregisterJob(job);
    if (lane != null) {
      final laneState = _laneQueues[lane];
      if (laneState != null && identical(laneState.holder, job)) {
        laneState.holder = null;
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
      final laneState = _laneQueues[lane];
      if (laneState == null) return;
      while (laneState.holder == null &&
          laneState.queue.isNotEmpty &&
          machine._canAcceptWork) {
        final next = laneState.queue.removeFirst();
        final detachWait = next.detachWaitCancel;
        next.detachWaitCancel = null;
        detachWait?.call();
        if (!machine._canAcceptWork || (next.waitToken?.isCancelled ?? false)) {
          _cancelBeforeStart(next);
          continue;
        }
        laneState.holder = next;
        _runNow(next);
      }
      if (laneState.holder == null && laneState.queue.isEmpty) {
        _laneQueues.remove(lane);
      }
    } finally {
      _promotingLanes.remove(lane);
    }
  }

  void cancelAll(CancelReason reason) {
    for (final slot in machine._orderedSlots) {
      slot.cancelDebounced();
    }
    if (_laneQueues.isNotEmpty) {
      for (final laneState in List<_LaneState<S, E>>.of(_laneQueues.values)) {
        while (laneState.queue.isNotEmpty) {
          _cancelBeforeStart(laneState.queue.removeFirst());
        }
      }
      _laneQueues.removeWhere(
        (_, laneState) => laneState.holder == null && laneState.queue.isEmpty,
      );
    }
    for (final slot in machine._orderedSlots) {
      if (slot.admittedJobs.isEmpty) continue;
      for (final job in List<_CoordinatedJob<S, E>>.of(slot.admittedJobs)) {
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
    _laneQueues.clear();
    _promotingLanes.clear();
    _deferredBarrierLaunches?.clear();
    _deferredBarrierLaunches = null;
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
