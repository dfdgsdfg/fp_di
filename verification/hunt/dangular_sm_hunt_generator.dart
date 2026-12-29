import 'dart:async';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Immutable observation snapshot of [DangularSmHuntHost] for [TemporalSpec].
final class DangularSmHuntObs {
  const DangularSmHuntObs({
    required this.laneMutualExclusionOk,
    required this.restartEnsureSerializedOk,
    required this.debouncedOutcomeOk,
    required this.reentrantGroupPreservedOk,
    required this.recoverInEnsureCleanOk,
    required this.allPendingSettled,
  });

  final bool laneMutualExclusionOk;
  final bool restartEnsureSerializedOk;
  final bool debouncedOutcomeOk;
  final bool reentrantGroupPreservedOk;
  final bool recoverInEnsureCleanOk;
  final bool allPendingSettled;
}

/// First-class temporal contract governing adversarial `dangular_state_machine`
/// coordination scenarios.
final TemporalSpec<DangularSmHuntObs, void, String, void, void>
dangularSmHuntSpec =
    TemporalSpec<DangularSmHuntObs, void, String, void, void>.all([
      TemporalSpec.invariant(
        'LaneMutualExclusion',
        holds: (s) => s.state!.laneMutualExclusionOk,
      ),
      TemporalSpec.invariant(
        'RestartableEnsureSerialized',
        when: (s) => s.event == 'restartable_ensure',
        holds: (s) => s.state!.restartEnsureSerializedOk,
      ),
      TemporalSpec.invariant(
        'DebouncedPlanOutcomeConsistent',
        when: (s) => s.event == 'debounced_plan_supersede',
        holds: (s) => s.state!.debouncedOutcomeOk,
      ),
      TemporalSpec.invariant(
        'ReentrantGroupPreserved',
        when: (s) => s.event == 'reenter_group_cancel',
        holds: (s) => s.state!.reentrantGroupPreservedOk,
      ),
      TemporalSpec.invariant(
        'RecoverInEnsureClean',
        when: (s) => s.event == 'ensure_recover',
        holds: (s) => s.state!.recoverInEnsureCleanOk,
      ),
      TemporalSpec.invariant(
        'AllPendingSettled',
        when: (s) => s.event == 'drain',
        holds: (s) => s.state!.allPendingSettled,
      ),
    ], debugLabel: 'DangularSmHunt');

final class _LaneWorkEv with CompletableEventMixin {
  _LaneWorkEv(this.id);
  final int id;
}

final class _RestartEnsureEv with CompletableEventMixin {
  _RestartEnsureEv(this.id);
  final int id;
}

final class _DebouncedChildEv with CompletableEventMixin {
  _DebouncedChildEv(this.id);
  final int id;
}

final class _TailCheckEv with CompletableEventMixin {
  _TailCheckEv(this.id);
  final int id;
}

final class _GroupEv with CompletableEventMixin {
  _GroupEv(this.gate, {this.isReentered = false});
  final Completer<void> gate;
  final bool isReentered;
  bool executed = false;
  bool cancelled = false;
}

final class _ReplaceGroupEv with CompletableEventMixin {
  _ReplaceGroupEv();
}

final class _FailEnsureEv with CompletableEventMixin {
  _FailEnsureEv();
}

final class _RecoverEnsureEv with CompletableEventMixin {
  _RecoverEnsureEv();
}

final class _LaneWorkCmd extends Command<int, _LaneWorkEv> {
  _LaneWorkCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _LaneWorkEv;
  @override
  Future<void> execute(CommandContext<int, _LaneWorkEv> context) async {
    await fuzz.schedule<void>(
      'lane:${context.event.id}',
      () {},
      onError: () => StateError('lane-err'),
    );
    if (!context.cancelToken.isCancelled) {
      context.emit(context.currentState + 1);
    }
  }
}

final class _DebouncedChildCmd extends Command<int, _DebouncedChildEv> {
  _DebouncedChildCmd(this.executedIds);
  final Set<int> executedIds;
  @override
  Type get eventType => _DebouncedChildEv;
  @override
  EventPolicy get policy =>
      const EventPolicy.debounceRestartable(Duration.zero);
  @override
  void execute(CommandContext<int, _DebouncedChildEv> context) {
    executedIds.add(context.event.id);
  }
}

final class _TailCheckCmd extends Command<int, _TailCheckEv> {
  _TailCheckCmd(this.executedIds);
  final Set<int> executedIds;
  @override
  Type get eventType => _TailCheckEv;
  @override
  void execute(CommandContext<int, _TailCheckEv> context) {
    executedIds.add(context.event.id);
  }
}

final class _GroupCmd extends Command<int, _GroupEv> {
  @override
  Type get eventType => _GroupEv;
  @override
  Future<void> execute(CommandContext<int, _GroupEv> context) async {
    final ev = context.event;
    ev.executed = true;
    final detach = context.cancelToken.addListener(() {
      ev.cancelled = true;
      if (!ev.gate.isCompleted) ev.gate.complete();
    });
    try {
      await ev.gate.future;
    } finally {
      detach();
    }
  }
}

final class _ReplaceGroupCmd extends Command<int, _ReplaceGroupEv> {
  @override
  Type get eventType => _ReplaceGroupEv;
  @override
  void execute(CommandContext<int, _ReplaceGroupEv> context) {}
}

final class _FailEnsureCmd extends Command<int, _FailEnsureEv> {
  @override
  Type get eventType => _FailEnsureEv;
  @override
  void execute(CommandContext<int, _FailEnsureEv> context) {
    throw StateError('hunt-ensure-fail');
  }
}

final class _RecoverEnsureCmd extends Command<int, _RecoverEnsureEv> {
  @override
  Type get eventType => _RecoverEnsureEv;
  @override
  void execute(CommandContext<int, _RecoverEnsureEv> context) {}
}

final class _HuntReentrantObserver implements CommandObserver {
  _HuntReentrantObserver(this.machineOf, this.onSpawned);
  final _HuntMachine Function() machineOf;
  final void Function(_GroupEv ev, Future<void> done) onSpawned;
  bool armed = false;

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {}
  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {}
  @override
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) {
    if (!armed || event is! _GroupEv || event.isReentered) return;
    armed = false;
    final m = machineOf();
    if (m.isDisposing || m.isDisposed || !m.isInitialized) return;
    final reentered = _GroupEv(Completer<void>(), isReentered: true);
    onSpawned(reentered, m.addCompletable(reentered));
  }
}

final class _HuntMachine extends CommandStateMachine<int, Object> {
  _HuntMachine({
    required this.fuzz,
    required this.observer,
    required this.executedDebounceIds,
    required this.executedTailIds,
    required this.onRestartOverlap,
  }) : super(initialState: 0, observers: [observer]) {
    on(_LaneWorkCmd(fuzz), coordination: CommandCoordination.onLane(lane));
    onPlan<_RestartEnsureEv>(
      (ev) =>
          CommandPlan.awaitEffect<int, Object, void>((_) {
            if (activeRestartEnsure > 0) onRestartOverlap();
            return fuzz.schedule<void>(
              're-body:${ev.id}',
              () {},
              onError: () => StateError('re-body-err'),
            );
          }).ensure(
            CommandPlan.awaitEffect<int, Object, void>((_) async {
              activeRestartEnsure++;
              try {
                await fuzz.schedule<void>(
                  're-ens:${ev.id}',
                  () {},
                  onError: () => StateError('re-ens-err'),
                );
              } finally {
                activeRestartEnsure--;
              }
            }),
          ),
      policy: const EventPolicy.restartable(),
    );
    on(_DebouncedChildCmd(executedDebounceIds));
    on(_TailCheckCmd(executedTailIds));
    on(_GroupCmd(), cancelGroups: [group]);
    on(
      _ReplaceGroupCmd(),
      coordination: CommandCoordination(cancelAndAwaitGroups: {group}),
    );
    on(_FailEnsureCmd());
    on(_RecoverEnsureCmd());
  }

  final AsyncFuzzController fuzz;
  final _HuntReentrantObserver observer;
  final Set<int> executedDebounceIds;
  final Set<int> executedTailIds;
  final VoidCallback onRestartOverlap;
  final lane = ExecutionLane('huntLane');
  final group = CancelGroup('huntGroup');
  int activeRestartEnsure = 0;
}

/// Live `dangular_state_machine` host driven by shallow vs. guided generators.
final class DangularSmHuntHost {
  DangularSmHuntHost(this.fuzz) {
    _reentrantObserver = _HuntReentrantObserver(() => _machine, (ev, done) {
      _lastReentered = ev;
      pending.add(done);
    });
    _machine = _HuntMachine(
      fuzz: fuzz,
      observer: _reentrantObserver,
      executedDebounceIds: executedDebounceIds,
      executedTailIds: executedTailIds,
      onRestartOverlap: () => _restartOverlapViolated = true,
    )..init();
    coordObserver = CoordinationTemporalObserver.attach(
      _machine,
      includeLiveness: true,
      onTemporalViolation: (_, _) => _coordViolated = true,
    );
    _monitor = dangularSmHuntSpec.createMonitor(name: 'DangularSmHunt')
      ..onCreate(initialState: _observe());
  }

  final AsyncFuzzController fuzz;
  late final _HuntReentrantObserver _reentrantObserver;
  late final _HuntMachine _machine;
  late final CoordinationTemporalObserver coordObserver;
  late final TemporalMonitor<DangularSmHuntObs, void, String, void, void>
  _monitor;

  final executedDebounceIds = <int>{};
  final executedTailIds = <int>{};
  final pending = <Future<Object?>>[];
  final openGates = <Completer<void>>[];
  _GroupEv? _lastReentered;
  int _nextId = 0;
  bool _restartOverlapViolated = false;
  bool _debouncedOutcomeViolated = false;
  bool _reentrantGroupViolated = false;
  bool _coordViolated = false;
  bool _allSettled = true;
  bool _disposed = false;

  DangularSmHuntObs _observe() => DangularSmHuntObs(
    laneMutualExclusionOk:
        !_coordViolated &&
        !coordObserver.traceState.laneMutualExclusionViolated,
    restartEnsureSerializedOk:
        !_restartOverlapViolated &&
        !coordObserver.traceState.ensureBeforeReplacementViolated,
    debouncedOutcomeOk: !_debouncedOutcomeViolated,
    reentrantGroupPreservedOk: !_reentrantGroupViolated,
    recoverInEnsureCleanOk:
        !_coordViolated &&
        !coordObserver.traceState.absorbingCancellationViolated &&
        !coordObserver.traceState.planTailSafetyViolated,
    allPendingSettled: _allSettled,
  );

  void _record(String eventName) {
    if (_disposed) return;
    _monitor.onEvent(eventName);
    _monitor.onStateChange(_observe(), label: eventName);
  }

  void _drainFuzz() {
    final rng = Random(0);
    var guard = 0;
    while (fuzz.hasPending && guard < 400) {
      fuzz.completeRandom(rng);
      guard++;
    }
  }

  Future<void> dispatchLaneWork() async {
    pending.add(_machine.addCompletable(_LaneWorkEv(_nextId++)));
    await Future<void>.delayed(Duration.zero);
    _record('lane_work');
  }

  Future<void> dispatchRestartableEnsurePair() async {
    final id1 = _nextId++;
    final id2 = _nextId++;
    pending.add(_machine.addCompletable(_RestartEnsureEv(id1)));
    await Future<void>.delayed(Duration.zero);
    pending.add(_machine.addCompletable(_RestartEnsureEv(id2)));
    await Future<void>.delayed(Duration.zero);
    _record('restartable_ensure');
  }

  Future<void> runDebouncedPlanSupersede() async {
    final id = _nextId++;
    final planFuture = _machine.runPlan(
      CommandPlan<int, Object>.dispatch(
        _DebouncedChildEv(id),
      ).then(CommandPlan.dispatch(_TailCheckEv(id))),
    );
    pending.add(_machine.addCompletable(_DebouncedChildEv(_nextId++)));
    final outcome = await planFuture.timeout(const Duration(seconds: 2));
    if (!executedDebounceIds.contains(id) &&
        (outcome == PlanOutcome.completed || executedTailIds.contains(id))) {
      _debouncedOutcomeViolated = true;
    }
    _record('debounced_plan_supersede');
  }

  Future<void> triggerReentrantGroupCancel() async {
    final oldGate = Completer<void>();
    openGates.add(oldGate);
    _lastReentered = null;
    pending.add(_machine.addCompletable(_GroupEv(oldGate)));
    await Future<void>.delayed(Duration.zero);
    _reentrantObserver.armed = true;
    final replaceFuture = _machine.addCompletable(_ReplaceGroupEv());
    final reentered = _lastReentered;
    if (reentered != null) {
      openGates.add(reentered.gate);
      if (reentered.completer.isCompleted &&
          !reentered.cancelled &&
          !reentered.executed) {
        _reentrantGroupViolated = true;
      }
      if (!reentered.gate.isCompleted) reentered.gate.complete();
    }
    pending.add(replaceFuture);
    await Future<void>.delayed(Duration.zero);
    _record('reenter_group_cancel');
  }

  Future<void> runEnsureRecover() async {
    final id = _nextId++;
    pending.add(
      _machine.runPlan(
        CommandPlan.awaitEffect<int, Object, void>(
          (_) => fuzz.schedule<void>(
            'er:$id',
            () {},
            onError: () => StateError('er-err'),
          ),
        ).ensure(
          CommandPlan<int, Object>.dispatch(
            _FailEnsureEv(),
          ).recover((_, _, _) => CommandPlan.dispatch(_RecoverEnsureEv())),
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    _record('ensure_recover');
  }

  Future<void> drainAll() async {
    for (final gate in openGates) {
      if (!gate.isCompleted) gate.complete();
    }
    openGates.clear();
    _drainFuzz();
    final pendingFuture = Future.wait<Object?>(
      pending,
    ).catchError((_) => <Object?>[]);
    var done = false;
    unawaited(pendingFuture.whenComplete(() => done = true));
    for (var i = 0; i < 60 && (!done || fuzz.hasPending); i++) {
      _drainFuzz();
      await Future<void>.delayed(Duration.zero);
    }
    try {
      await pendingFuture.timeout(const Duration(seconds: 2));
      _allSettled = true;
    } on TimeoutException {
      _allSettled = false;
    }
    pending.clear();
    _record('drain');
  }

  Future<void> dispose() async {
    if (_disposed) return;
    await drainAll();
    _disposed = true;
    await Future<void>.sync(
      _machine.dispose,
    ).timeout(const Duration(seconds: 2));
    coordObserver.dispose();
    _monitor.onDispose();
  }
}

/// Baseline shallow generator covering only basic lane work and drain.
TemporalGenerator<DangularSmHuntHost> buildShallowDangularSmGenerator() =>
    TemporalGenerator<DangularSmHuntHost>(
      name: 'DangularSmHuntShallow',
      create: (_, fuzz) => DangularSmHuntHost(fuzz),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'lane_work',
          weight: 4,
          run: (h, _) => h.dispatchLaneWork(),
        ),
        PbtAction.guided(name: 'drain', weight: 2, run: (h, _) => h.drainAll()),
      ],
    );

/// Guided generator exercising adversarial coordination paths and resolving
/// every vacuous property in [dangularSmHuntSpec].
TemporalGenerator<DangularSmHuntHost> buildGuidedDangularSmGenerator() =>
    TemporalGenerator<DangularSmHuntHost>(
      name: 'DangularSmHuntGuided',
      create: (_, fuzz) => DangularSmHuntHost(fuzz),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'lane_work',
          weight: 2,
          run: (h, _) => h.dispatchLaneWork(),
        ),
        PbtAction.guided(
          name: 'restartable_ensure',
          weight: 3,
          run: (h, ctx) async {
            ctx.classify('restartable_ensure');
            await h.dispatchRestartableEnsurePair();
          },
        ),
        PbtAction.guided(
          name: 'debounced_plan_supersede',
          weight: 3,
          run: (h, ctx) async {
            ctx.classify('debounced_plan_supersede');
            await h.runDebouncedPlanSupersede();
          },
        ),
        PbtAction.guided(
          name: 'reenter_group_cancel',
          weight: 3,
          run: (h, ctx) async {
            ctx.classify('reenter_group_cancel');
            await h.triggerReentrantGroupCancel();
          },
        ),
        PbtAction.guided(
          name: 'ensure_recover',
          weight: 3,
          run: (h, ctx) async {
            ctx.classify('ensure_recover');
            await h.runEnsureRecover();
          },
        ),
        PbtAction.guided(name: 'drain', weight: 2, run: (h, _) => h.drainAll()),
      ],
    );
