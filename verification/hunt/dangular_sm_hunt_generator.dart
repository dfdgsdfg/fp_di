import 'dart:async';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import '../../packages/dangular_state_machine/test/support/verification.dart';

/// Immutable observation snapshot of [DangularSmHuntHost] for [TemporalSpec].
final class DangularSmHuntObs {
  const DangularSmHuntObs({
    required this.laneMutualExclusionOk,
    required this.restartEnsureSerializedOk,
    required this.debouncedOutcomeOk,
    required this.reentrantGroupPreservedOk,
    required this.recoverInEnsureCleanOk,
    required this.allPendingSettled,
    required this.restartableSupersededObserved,
    required this.debouncedSupersededOrCancelledObserved,
    required this.reentrantGroupObserved,
    required this.ensureRecoverObserved,
  });

  final bool laneMutualExclusionOk;
  final bool restartEnsureSerializedOk;
  final bool debouncedOutcomeOk;
  final bool reentrantGroupPreservedOk;
  final bool recoverInEnsureCleanOk;
  final bool allPendingSettled;
  final bool restartableSupersededObserved;
  final bool debouncedSupersededOrCancelledObserved;
  final bool reentrantGroupObserved;
  final bool ensureRecoverObserved;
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
        when: (s) => s.state!.restartableSupersededObserved,
        holds: (s) => s.state!.restartEnsureSerializedOk,
      ),
      TemporalSpec.invariant(
        'DebouncedPlanOutcomeConsistent',
        when: (s) => s.state!.debouncedSupersededOrCancelledObserved,
        holds: (s) => s.state!.debouncedOutcomeOk,
      ),
      TemporalSpec.invariant(
        'ReentrantGroupPreserved',
        when: (s) => s.state!.reentrantGroupObserved,
        holds: (s) => s.state!.reentrantGroupPreservedOk,
      ),
      TemporalSpec.invariant(
        'RecoverInEnsureClean',
        when: (s) => s.state!.ensureRecoverObserved,
        holds: (s) => s.state!.recoverInEnsureCleanOk,
      ),
      TemporalSpec.invariant(
        'AllPendingSettled',
        when: (s) => s.event == 'drain',
        holds: (s) => s.state!.allPendingSettled,
      ),
    ], debugLabel: 'DangularSmHunt');

List<int> _prefixByName<H>(List<PbtAction<H>> actions, List<String> names) => [
  for (final name in names) actions.indexWhere((a) => a.name == name),
];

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
  _GroupEv(this.tag, {this.isReentered = false});
  final String tag;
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
  CommandPolicy get policy =>
      const CommandPolicy.debounceRestartable(Duration(milliseconds: 10));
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
  _GroupCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _GroupEv;
  @override
  Future<void> execute(CommandContext<int, _GroupEv> context) async {
    final ev = context.event;
    ev.executed = true;
    final task = fuzz.schedule<void>(
      'group:${ev.tag}',
      () {},
      onError: () => StateError('group-err'),
    );
    final race = Completer<void>();
    final detach = context.cancelToken.addListener(() {
      ev.cancelled = true;
      if (!race.isCompleted) race.complete();
    });
    unawaited(
      task.then(
        (_) {
          if (!race.isCompleted) race.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!race.isCompleted) race.completeError(error, stack);
        },
      ),
    );
    try {
      await race.future;
    } finally {
      detach();
    }
  }
}

final class _ReplaceGroupCmd extends Command<int, _ReplaceGroupEv> {
  _ReplaceGroupCmd();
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
  _RecoverEnsureCmd(this.onRecover);
  final VoidCallback onRecover;
  @override
  Type get eventType => _RecoverEnsureEv;
  @override
  void execute(CommandContext<int, _RecoverEnsureEv> context) {
    onRecover();
  }
}

final class _HuntReentrantObserver implements CommandObserver {
  _HuntReentrantObserver(this.machineOf, this.onSpawned);
  final _HuntMachine Function() machineOf;
  final void Function(_GroupEv ev, Future<void> done) onSpawned;
  bool armed = false;
  int _spawnSeq = 0;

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
    final reentered = _GroupEv('re-${++_spawnSeq}', isReentered: true);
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
    required this.onRecoverExecuted,
  }) : super(initialState: 0, observers: [observer]) {
    on(_LaneWorkCmd(fuzz), dispatch: DispatchPolicy.onLane(lane));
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
      policy: const CommandPolicy.restartable(),
    );
    on(
      _DebouncedChildCmd(executedDebounceIds),
      dispatch: DispatchPolicy.cancelGroups([debounceGroup]),
    );
    on(_TailCheckCmd(executedTailIds));
    on(_GroupCmd(fuzz), dispatch: DispatchPolicy.cancelGroups([group]));
    on(
      _ReplaceGroupCmd(),
      dispatch: DispatchPolicy(cancelAndAwaitGroups: {group}),
    );
    on(_FailEnsureCmd());
    on(_RecoverEnsureCmd(onRecoverExecuted));
  }

  final AsyncFuzzController fuzz;
  final _HuntReentrantObserver observer;
  final Set<int> executedDebounceIds;
  final Set<int> executedTailIds;
  final VoidCallback onRestartOverlap;
  final VoidCallback onRecoverExecuted;
  final lane = CommandLane('huntLane');
  final group = CancelGroup('huntGroup');
  final debounceGroup = CancelGroup('huntDebounce');
  int activeRestartEnsure = 0;
}

/// Live `dangular_state_machine` host driven by atomic [PbtAction]s.
final class DangularSmHuntHost {
  DangularSmHuntHost(this.fuzz) {
    _reentrantObserver = _HuntReentrantObserver(() => _machine, (ev, done) {
      _lastReentered = ev;
      _reentrantGroupObserved = true;
      if (ev.completer.isCompleted && !ev.cancelled && !ev.executed) {
        _reentrantGroupViolated = true;
      }
      _pending.add(done);
    });
    _machine = _HuntMachine(
      fuzz: fuzz,
      observer: _reentrantObserver,
      executedDebounceIds: _executedDebounceIds,
      executedTailIds: _executedTailIds,
      onRestartOverlap: () => _restartOverlapViolated = true,
      onRecoverExecuted: () {
        _ensureRecoverObserved = true;
        _record('recover_executed');
      },
    )..init();
    _coordObserver = CoordinationTemporalObserver.attach(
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
  late final CoordinationTemporalObserver _coordObserver;
  late final TemporalMonitor<DangularSmHuntObs, void, String, void, void>
  _monitor;

  final _executedDebounceIds = <int>{};
  final _executedTailIds = <int>{};
  final _pending = <Future<Object?>>[];
  final _activePlanSources = <CancelSource>[];
  _GroupEv? _lastReentered;
  int _nextId = 0;
  int _activeRestartableDispatches = 0;
  int _pendingPlanId = 0;
  bool _restartOverlapViolated = false;
  bool _debouncedOutcomeViolated = false;
  bool _reentrantGroupViolated = false;
  bool _coordViolated = false;
  bool _allSettled = true;
  bool _restartableSupersededObserved = false;
  bool _debouncedSupersededOrCancelledObserved = false;
  bool _reentrantGroupObserved = false;
  bool _ensureRecoverObserved = false;
  bool _disposed = false;

  DangularSmHuntObs _observe() => DangularSmHuntObs(
    laneMutualExclusionOk:
        !_coordViolated &&
        !_coordObserver.traceState.laneMutualExclusionViolated,
    restartEnsureSerializedOk:
        !_restartOverlapViolated &&
        !_coordObserver.traceState.ensureBeforeReplacementViolated,
    debouncedOutcomeOk: !_debouncedOutcomeViolated,
    reentrantGroupPreservedOk: !_reentrantGroupViolated,
    recoverInEnsureCleanOk:
        !_coordViolated &&
        !_coordObserver.traceState.absorbingCancellationViolated &&
        !_coordObserver.traceState.planTailSafetyViolated,
    allPendingSettled: _allSettled,
    restartableSupersededObserved: _restartableSupersededObserved,
    debouncedSupersededOrCancelledObserved:
        _debouncedSupersededOrCancelledObserved,
    reentrantGroupObserved: _reentrantGroupObserved,
    ensureRecoverObserved: _ensureRecoverObserved,
  );

  void _record(String eventName) {
    if (_disposed) return;
    _monitor.onEvent(eventName);
    _monitor.onStateChange(_observe(), label: eventName);
  }

  void _checkLastReentered() {
    final reentered = _lastReentered;
    _lastReentered = null;
    if (reentered != null &&
        reentered.completer.isCompleted &&
        !reentered.cancelled &&
        !reentered.executed) {
      _reentrantGroupViolated = true;
    }
  }

  CancelSource? _pickActivePlanSource() {
    for (var i = _activePlanSources.length - 1; i >= 0; i--) {
      if (!_activePlanSources[i].token.isCancelled) {
        return _activePlanSources[i];
      }
    }
    return null;
  }

  Future<void> _settlePending() async {
    final pendingFuture = Future.wait<Object?>(
      _pending,
    ).catchError((_) => <Object?>[]);
    var done = false;
    unawaited(pendingFuture.whenComplete(() => done = true));
    for (var turn = 0; turn < 60 && (!done || fuzz.hasPending); turn++) {
      var inner = 0;
      while (fuzz.hasPending && inner < 400) {
        unawaited(fuzz.completeRandom(Random(0)));
        inner++;
      }
      await Future<void>.delayed(Duration.zero);
    }
    try {
      await pendingFuture.timeout(const Duration(seconds: 2));
      _allSettled = true;
    } on TimeoutException {
      _allSettled = false;
    }
    _pending.clear();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    for (final source in _activePlanSources) {
      if (!source.token.isCancelled) {
        source.cancel(const ExternalCancelReason('hunt_dispose'));
      }
      source.dispose();
    }
    _activePlanSources.clear();
    for (var turn = 0; turn < 60 && fuzz.hasPending; turn++) {
      var inner = 0;
      while (fuzz.hasPending && inner < 400) {
        unawaited(fuzz.completeRandom(Random(0)));
        inner++;
      }
      await Future<void>.delayed(Duration.zero);
    }
    await _settlePending();
    _disposed = true;
    await Future<void>.sync(
      _machine.dispose,
    ).timeout(const Duration(seconds: 2));
    _coordObserver.dispose();
    _monitor.onDispose();
  }
}

/// Baseline shallow generator covering only basic lane work and drain.
TemporalGenerator<DangularSmHuntHost> buildShallowDangularSmGenerator() {
  final actions = <PbtAction<DangularSmHuntHost>>[
    StateMachinePbtActions.dispatch<DangularSmHuntHost, int, Object>(
      name: 'lane_work',
      weight: 4,
      machineOf: (h) => h._machine,
      buildEvent: (h, _) => _LaneWorkEv(h._nextId++),
      onPending: (h, _, future) => h._pending.add(future),
      onAfter: (h, _) => h._record('lane_work'),
    ),
    FuzzPbtActions.completeOne<DangularSmHuntHost>(
      name: 'complete_one_fuzz',
      weight: 3,
      fuzzOf: (h) => h.fuzz,
      yieldMicrotask: false,
      onAfter: (h) => h._record('complete_one_fuzz'),
    ),
    FuzzPbtActions.completeAllPending<DangularSmHuntHost>(
      name: 'drain',
      weight: 2,
      fuzzOf: (h) => h.fuzz,
      onAfterDrain: (h) async {
        await h._settlePending();
        h._record('drain');
      },
    ),
  ];
  return TemporalGenerator<DangularSmHuntHost>(
    name: 'DangularSmHuntShallow',
    create: (_, fuzz) => DangularSmHuntHost(fuzz),
    actions: actions,
    dispose: (h) => h.dispose(),
  );
}

/// Guided generator exercising pure 1-operation atomic coordination actions
/// and resolving every vacuous property in [dangularSmHuntSpec].
TemporalGenerator<DangularSmHuntHost> buildGuidedDangularSmGenerator() {
  final actions = <PbtAction<DangularSmHuntHost>>[
    StateMachinePbtActions.dispatch<DangularSmHuntHost, int, Object>(
      name: 'lane_work',
      weight: 2,
      machineOf: (h) => h._machine,
      buildEvent: (h, _) => _LaneWorkEv(h._nextId++),
      onPending: (h, _, future) => h._pending.add(future),
      onAfter: (h, _) => h._record('lane_work'),
    ),
    StateMachinePbtActions.dispatch<DangularSmHuntHost, int, Object>(
      name: 'dispatch_restartable_ensure',
      weight: 3,
      classification: 'restartable_ensure',
      machineOf: (h) => h._machine,
      buildEvent: (h, _) => _RestartEnsureEv(h._nextId++),
      onPending: (h, _, future) {
        if (h._activeRestartableDispatches > 0) {
          h._restartableSupersededObserved = true;
        }
        h._activeRestartableDispatches++;
        h._pending.add(
          future.whenComplete(() {
            if (h._activeRestartableDispatches > 0) {
              h._activeRestartableDispatches--;
            }
          }),
        );
      },
      onAfter: (h, _) => h._record('dispatch_restartable_ensure'),
    ),
    StateMachinePbtActions.runPlan<DangularSmHuntHost, int, Object>(
      name: 'start_debounced_plan',
      weight: 3,
      classification: 'debounced_plan',
      machineOf: (h) => h._machine,
      createCancelSource: (h, _) {
        final source = CancelSource();
        h._activePlanSources.add(source);
        return source;
      },
      buildPlan: (h, _) {
        final id = h._nextId++;
        h._pendingPlanId = id;
        return CommandPlan<int, Object>.dispatch(
          _DebouncedChildEv(id),
        ).then(CommandPlan.dispatch(_TailCheckEv(id)));
      },
      onStarted: (h, future, source) {
        final id = h._pendingPlanId;
        h._pending.add(
          future.then((outcome) {
            if (outcome != PlanOutcome.completed) {
              h._debouncedSupersededOrCancelledObserved = true;
            }
            if (!h._executedDebounceIds.contains(id) &&
                (outcome == PlanOutcome.completed ||
                    h._executedTailIds.contains(id))) {
              h._debouncedOutcomeViolated = true;
            }
            if (source != null) {
              h._activePlanSources.remove(source);
              source.dispose();
            }
            h._record('debounced_plan_settled');
            return outcome;
          }),
        );
      },
      onAfter: (h) => h._record('start_debounced_plan'),
    ),
    StateMachinePbtActions.dispatch<DangularSmHuntHost, int, Object>(
      name: 'dispatch_debounced_external',
      weight: 2,
      classification: 'debounced_supersede',
      machineOf: (h) => h._machine,
      buildEvent: (h, _) => _DebouncedChildEv(h._nextId++),
      onPending: (h, _, future) => h._pending.add(future),
      onAfter: (h, _) => h._record('dispatch_debounced_external'),
    ),
    StateMachinePbtActions.cancelToken<DangularSmHuntHost>(
      name: 'cancel_plan_token',
      weight: 2,
      classification: 'cancel_plan_token',
      guard: (h) => h._pickActivePlanSource() != null,
      selectSource: (h, _) => h._pickActivePlanSource(),
      onAfter: (h, _) => h._record('cancel_plan_token'),
    ),
    StateMachinePbtActions.dispatch<DangularSmHuntHost, int, Object>(
      name: 'dispatch_group_member',
      weight: 3,
      machineOf: (h) => h._machine,
      buildEvent: (h, _) => _GroupEv('m-${h._nextId++}'),
      onPending: (h, _, future) => h._pending.add(future),
      onAfter: (h, _) => h._record('dispatch_group_member'),
    ),
    FuzzPbtActions.armToggle<DangularSmHuntHost, bool>(
      name: 'arm_reenter_on_cancel',
      weight: 2,
      modeOf: (_, _) => true,
      apply: (h, value) => h._reentrantObserver.armed = value,
      onAfter: (h, _) => h._record('arm_reenter_on_cancel'),
    ),
    StateMachinePbtActions.dispatch<DangularSmHuntHost, int, Object>(
      name: 'dispatch_replace_group',
      weight: 3,
      classification: 'reenter_group_cancel',
      machineOf: (h) => h._machine,
      buildEvent: (_, _) => _ReplaceGroupEv(),
      onPending: (h, _, future) => h._pending.add(future),
      onAfter: (h, _) {
        h._checkLastReentered();
        h._record('dispatch_replace_group');
      },
    ),
    StateMachinePbtActions.runPlan<DangularSmHuntHost, int, Object>(
      name: 'start_ensure_recover_plan',
      weight: 3,
      classification: 'ensure_recover',
      machineOf: (h) => h._machine,
      buildPlan: (h, _) {
        final id = h._nextId++;
        return CommandPlan.awaitEffect<int, Object, void>(
          (_) => h.fuzz.schedule<void>(
            'er:$id',
            () {},
            onError: () => StateError('er-err'),
          ),
        ).ensure(
          CommandPlan<int, Object>.dispatch(
            _FailEnsureEv(),
          ).recover((_, _, _) => CommandPlan.dispatch(_RecoverEnsureEv())),
        );
      },
      onStarted: (h, future, _) => h._pending.add(future),
      onAfter: (h) => h._record('start_ensure_recover_plan'),
    ),
    FuzzPbtActions.completeOne<DangularSmHuntHost>(
      name: 'complete_one_fuzz',
      weight: 4,
      fuzzOf: (h) => h.fuzz,
      yieldMicrotask: false,
      onAfter: (h) => h._record('complete_one_fuzz'),
    ),
    FuzzPbtActions.completeAllPending<DangularSmHuntHost>(
      name: 'drain',
      weight: 2,
      fuzzOf: (h) => h.fuzz,
      onBeforeDrain: (h) {
        for (final source in List<CancelSource>.of(h._activePlanSources)) {
          if (!source.token.isCancelled) {
            source.cancel(const ExternalCancelReason('hunt_drain'));
          }
        }
        h._machine.cancelGroup(h._machine.debounceGroup);
      },
      onAfterDrain: (h) async {
        await h._settlePending();
        h._record('drain');
      },
    ),
  ];

  return TemporalGenerator<DangularSmHuntHost>(
    name: 'DangularSmHuntGuided',
    create: (_, fuzz) => DangularSmHuntHost(fuzz),
    actions: actions,
    dispose: (h) => h.dispose(),
    initialPrefixes: [
      _prefixByName(actions, [
        'dispatch_restartable_ensure',
        'dispatch_restartable_ensure',
        'complete_one_fuzz',
      ]),
      _prefixByName(actions, [
        'start_debounced_plan',
        'dispatch_debounced_external',
        'drain',
      ]),
      _prefixByName(actions, [
        'start_debounced_plan',
        'cancel_plan_token',
        'drain',
      ]),
      _prefixByName(actions, [
        'dispatch_group_member',
        'arm_reenter_on_cancel',
        'dispatch_replace_group',
        'drain',
      ]),
      _prefixByName(actions, [
        'start_ensure_recover_plan',
        'complete_one_fuzz',
        'drain',
      ]),
    ],
  );
}
