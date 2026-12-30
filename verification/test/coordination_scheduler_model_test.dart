import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:temporal_prop/temporal_prop.dart'
    show
        FairnessConstraint,
        ModelAction,
        ModelChecker,
        TemporalModel,
        TemporalProperty,
        prop;
import 'package:test/test.dart';

enum _JobPhase {
  idle,
  waitingBarriers,
  queuedInLane,
  running,
  ensureCleanup,
  settled,
}

enum _Lifecycle { running, disposing, disposed }

final class _CoordSchedulerModelState {
  const _CoordSchedulerModelState({
    required this.j1Phase,
    required this.j2Phase,
    required this.childActive,
    required this.laneAHolder,
    required this.lifecycle,
    required this.j1Failed,
    required this.j1Cancelled,
    required this.j1RecoveredAfterCancel,
    required this.j1TailAfterAbort,
    required this.laneOverlapViolated,
    required this.barrierOrderViolated,
    required this.replacementBeforeEnsureViolated,
    required this.disposeBeforeEnsureViolated,
  });

  const _CoordSchedulerModelState.initial()
    : j1Phase = _JobPhase.idle,
      j2Phase = _JobPhase.idle,
      childActive = false,
      laneAHolder = 0,
      lifecycle = _Lifecycle.running,
      j1Failed = false,
      j1Cancelled = false,
      j1RecoveredAfterCancel = false,
      j1TailAfterAbort = false,
      laneOverlapViolated = false,
      barrierOrderViolated = false,
      replacementBeforeEnsureViolated = false,
      disposeBeforeEnsureViolated = false;

  final _JobPhase j1Phase;
  final _JobPhase j2Phase;
  final bool childActive;
  final int laneAHolder; // 0 = none, 1 = j1, 2 = j2
  final _Lifecycle lifecycle;
  final bool j1Failed;
  final bool j1Cancelled;
  final bool j1RecoveredAfterCancel;
  final bool j1TailAfterAbort;
  final bool laneOverlapViolated;
  final bool barrierOrderViolated;
  final bool replacementBeforeEnsureViolated;
  final bool disposeBeforeEnsureViolated;

  _CoordSchedulerModelState copyWith({
    _JobPhase? j1Phase,
    _JobPhase? j2Phase,
    bool? childActive,
    int? laneAHolder,
    _Lifecycle? lifecycle,
    bool? j1Failed,
    bool? j1Cancelled,
    bool? j1RecoveredAfterCancel,
    bool? j1TailAfterAbort,
    bool? laneOverlapViolated,
    bool? barrierOrderViolated,
    bool? replacementBeforeEnsureViolated,
    bool? disposeBeforeEnsureViolated,
  }) => _CoordSchedulerModelState(
    j1Phase: j1Phase ?? this.j1Phase,
    j2Phase: j2Phase ?? this.j2Phase,
    childActive: childActive ?? this.childActive,
    laneAHolder: laneAHolder ?? this.laneAHolder,
    lifecycle: lifecycle ?? this.lifecycle,
    j1Failed: j1Failed ?? this.j1Failed,
    j1Cancelled: j1Cancelled ?? this.j1Cancelled,
    j1RecoveredAfterCancel:
        j1RecoveredAfterCancel ?? this.j1RecoveredAfterCancel,
    j1TailAfterAbort: j1TailAfterAbort ?? this.j1TailAfterAbort,
    laneOverlapViolated: laneOverlapViolated ?? this.laneOverlapViolated,
    barrierOrderViolated: barrierOrderViolated ?? this.barrierOrderViolated,
    replacementBeforeEnsureViolated:
        replacementBeforeEnsureViolated ?? this.replacementBeforeEnsureViolated,
    disposeBeforeEnsureViolated:
        disposeBeforeEnsureViolated ?? this.disposeBeforeEnsureViolated,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CoordSchedulerModelState &&
          other.j1Phase == j1Phase &&
          other.j2Phase == j2Phase &&
          other.childActive == childActive &&
          other.laneAHolder == laneAHolder &&
          other.lifecycle == lifecycle &&
          other.j1Failed == j1Failed &&
          other.j1Cancelled == j1Cancelled &&
          other.j1RecoveredAfterCancel == j1RecoveredAfterCancel &&
          other.j1TailAfterAbort == j1TailAfterAbort &&
          other.laneOverlapViolated == laneOverlapViolated &&
          other.barrierOrderViolated == barrierOrderViolated &&
          other.replacementBeforeEnsureViolated ==
              replacementBeforeEnsureViolated &&
          other.disposeBeforeEnsureViolated == disposeBeforeEnsureViolated;

  @override
  int get hashCode => Object.hash(
    j1Phase,
    j2Phase,
    childActive,
    laneAHolder,
    lifecycle,
    j1Failed,
    j1Cancelled,
    j1RecoveredAfterCancel,
    j1TailAfterAbort,
    laneOverlapViolated,
    barrierOrderViolated,
    replacementBeforeEnsureViolated,
    disposeBeforeEnsureViolated,
  );

  @override
  String toString() =>
      'CoordModel(j1=$j1Phase, j2=$j2Phase, child=$childActive, '
      'holder=$laneAHolder, life=$lifecycle, j1Cancel=$j1Cancelled)';
}

TemporalModel<_CoordSchedulerModelState> _buildCoordinationModel({
  bool injectLaneOverlap = false,
  bool injectBarrierOrderViolation = false,
  bool injectEarlyReplacement = false,
  bool injectDisposeBeforeEnsure = false,
  bool injectTailAfterAbort = false,
  bool injectRecoverAfterCancel = false,
  bool injectDisposedActiveEnsure = false,
  bool injectStuckEnsure = false,
  bool injectStuckReplacement = false,
  bool injectStuckDispose = false,
}) => TemporalModel<_CoordSchedulerModelState>(
  name: 'TwoAxisCoordinationSchedulerModel',
  initialStates: const [_CoordSchedulerModelState.initial()],
  actions: [
    ModelAction.deterministic(
      name: 'admitJ1',
      guard: (s) =>
          s.lifecycle == _Lifecycle.running &&
          s.j1Phase == _JobPhase.idle &&
          s.laneAHolder == 0,
      step: (s) => s.copyWith(j1Phase: _JobPhase.running, laneAHolder: 1),
    ),
    ModelAction.deterministic(
      name: 'admitJ2',
      guard: (s) =>
          s.lifecycle == _Lifecycle.running && s.j2Phase == _JobPhase.idle,
      step: (s) {
        if (s.j1Phase == _JobPhase.running) {
          if (injectLaneOverlap) {
            return s.copyWith(
              j1Cancelled: true,
              j2Phase: _JobPhase.running,
              laneAHolder: 2,
              laneOverlapViolated: true,
            );
          }
          // cancelAndAwaitGroups cancels j1 and waits in waitingBarriers.
          return s.copyWith(
            j1Cancelled: true,
            j2Phase: _JobPhase.waitingBarriers,
          );
        }
        if (s.j1Phase == _JobPhase.ensureCleanup) {
          if (injectEarlyReplacement) {
            return s.copyWith(
              j2Phase: _JobPhase.running,
              laneAHolder: 2,
              replacementBeforeEnsureViolated: true,
            );
          }
          return s.copyWith(j2Phase: _JobPhase.waitingBarriers);
        }
        return s.copyWith(j2Phase: _JobPhase.running, laneAHolder: 2);
      },
    ),
    ModelAction.deterministic(
      name: 'spawnAncestorChild',
      // A cancelled parent stops spawning new child dispatches while draining
      // any already-running child before entering ensure cleanup.
      guard: (s) =>
          s.lifecycle == _Lifecycle.running &&
          s.j1Phase == _JobPhase.running &&
          !s.j1Cancelled &&
          !s.childActive,
      step: (s) => s.copyWith(childActive: true),
    ),
    ModelAction.deterministic(
      name: 'finishAncestorChild',
      guard: (s) => s.childActive,
      step: (s) => s.copyWith(childActive: false),
    ),
    ModelAction.deterministic(
      name: 'failJ1',
      guard: (s) =>
          s.j1Phase == _JobPhase.running && !s.j1Failed && !s.childActive,
      step: (s) => s.copyWith(j1Failed: true),
    ),
    ModelAction.deterministic(
      name: 'runJ1TailStep',
      guard: (s) =>
          s.j1Phase == _JobPhase.running &&
          (injectTailAfterAbort
              ? (s.j1Cancelled || s.j1Failed)
              : (!s.j1Cancelled && !s.j1Failed)),
      step: (s) => s.copyWith(
        j1TailAfterAbort: s.j1TailAfterAbort || s.j1Cancelled || s.j1Failed,
      ),
    ),
    ModelAction.deterministic(
      name: 'runJ1Recover',
      guard: (s) =>
          s.j1Phase == _JobPhase.running &&
          s.j1Failed &&
          (injectRecoverAfterCancel ? s.j1Cancelled : !s.j1Cancelled),
      step: (s) => s.copyWith(
        j1Failed: false,
        j1RecoveredAfterCancel: s.j1RecoveredAfterCancel || s.j1Cancelled,
      ),
    ),
    ModelAction.deterministic(
      name: 'enterJ1Ensure',
      guard: (s) => s.j1Phase == _JobPhase.running && !s.childActive,
      step: (s) => s.copyWith(j1Phase: _JobPhase.ensureCleanup),
    ),
    ModelAction.deterministic(
      name: 'finishJ1Ensure',
      guard: (s) => !injectStuckEnsure && s.j1Phase == _JobPhase.ensureCleanup,
      step: (s) {
        final j2Waiting = s.j2Phase == _JobPhase.waitingBarriers;
        return s.copyWith(
          j1Phase: _JobPhase.settled,
          j2Phase: j2Waiting ? _JobPhase.queuedInLane : s.j2Phase,
          laneAHolder: s.laneAHolder == 1 ? 0 : s.laneAHolder,
        );
      },
    ),
    ModelAction.deterministic(
      name: 'startQueuedJ2',
      guard: (s) =>
          (s.j2Phase == _JobPhase.queuedInLane && s.laneAHolder == 0) ||
          (injectBarrierOrderViolation &&
              s.j2Phase == _JobPhase.waitingBarriers &&
              s.j1Phase == _JobPhase.running),
      step: (s) {
        final early =
            s.j1Phase == _JobPhase.running ||
            s.j1Phase == _JobPhase.ensureCleanup;
        return s.copyWith(
          j2Phase: _JobPhase.running,
          laneAHolder: 2,
          barrierOrderViolated: s.barrierOrderViolated || early,
          replacementBeforeEnsureViolated:
              s.replacementBeforeEnsureViolated ||
              (!injectBarrierOrderViolation && early),
        );
      },
    ),
    ModelAction.deterministic(
      name: 'finishJ2',
      guard: (s) => !injectStuckReplacement && s.j2Phase == _JobPhase.running,
      step: (s) => s.copyWith(
        j2Phase: _JobPhase.settled,
        laneAHolder: s.laneAHolder == 2 ? 0 : s.laneAHolder,
      ),
    ),
    ModelAction.deterministic(
      name: 'requestDispose',
      guard: (s) => s.lifecycle == _Lifecycle.running,
      step: (s) {
        if (s.j1Phase == _JobPhase.running) {
          return s.copyWith(
            lifecycle: _Lifecycle.disposing,
            j1Cancelled: true,
            j2Phase:
                s.j2Phase == _JobPhase.waitingBarriers ||
                    s.j2Phase == _JobPhase.queuedInLane ||
                    s.j2Phase == _JobPhase.running
                ? _JobPhase.settled
                : s.j2Phase,
            laneAHolder: s.laneAHolder == 2 ? 0 : s.laneAHolder,
          );
        }
        return s.copyWith(
          lifecycle: _Lifecycle.disposing,
          j2Phase:
              s.j2Phase == _JobPhase.waitingBarriers ||
                  s.j2Phase == _JobPhase.queuedInLane ||
                  s.j2Phase == _JobPhase.running
              ? _JobPhase.settled
              : s.j2Phase,
          laneAHolder: s.laneAHolder == 2 ? 0 : s.laneAHolder,
        );
      },
    ),
    ModelAction.deterministic(
      name: 'completeDispose',
      guard: (s) =>
          !injectStuckDispose &&
          s.lifecycle == _Lifecycle.disposing &&
          (injectDisposeBeforeEnsure ||
              injectDisposedActiveEnsure ||
              (s.j1Phase != _JobPhase.ensureCleanup &&
                  s.j1Phase != _JobPhase.running &&
                  !s.childActive)),
      step: (s) {
        final earlyEnsure =
            s.j1Phase == _JobPhase.ensureCleanup ||
            s.j1Phase == _JobPhase.running;
        return s.copyWith(
          lifecycle: _Lifecycle.disposed,
          disposeBeforeEnsureViolated:
              s.disposeBeforeEnsureViolated ||
              (!injectDisposedActiveEnsure && earlyEnsure),
        );
      },
    ),
  ],
  fairness: [
    FairnessConstraint.weakFair('finishAncestorChild'),
    FairnessConstraint.weakFair('enterJ1Ensure'),
    FairnessConstraint.weakFair('finishJ1Ensure'),
    FairnessConstraint.weakFair('startQueuedJ2'),
    FairnessConstraint.weakFair('finishJ2'),
    FairnessConstraint.weakFair('completeDispose'),
  ],
  invariants: [
    TemporalProperty.always(
      'lane_mutual_exclusion',
      prop((s) => !s.laneOverlapViolated, label: 'single non-ancestor holder'),
    ),
    TemporalProperty.always(
      'after_barrier_ordering',
      prop((s) => !s.barrierOrderViolated, label: 'barriers precede start'),
    ),
    TemporalProperty.always(
      'replacement_before_ensure',
      prop(
        (s) => !s.replacementBeforeEnsureViolated,
        label: 'ensure completes before replacement starts',
      ),
    ),
    TemporalProperty.always(
      'dispose_after_ensure',
      prop(
        (s) => !s.disposeBeforeEnsureViolated,
        label: 'dispose awaits ensure cleanup',
      ),
    ),
    TemporalProperty.always(
      'plan_tail_safety',
      prop((s) => !s.j1TailAfterAbort, label: 'no tail step after abort'),
    ),
    TemporalProperty.always(
      'absorbing_cancellation',
      prop(
        (s) => !s.j1RecoveredAfterCancel,
        label: 'no recover after cancellation',
      ),
    ),
    TemporalProperty.always(
      'disposed_has_no_active_ensure',
      prop(
        (s) =>
            s.lifecycle != _Lifecycle.disposed ||
            s.j1Phase != _JobPhase.ensureCleanup,
        label: 'disposed state never retains active ensure',
      ),
    ),
  ],
  liveness: [
    TemporalProperty.leadsTo(
      'ensure_eventually_completes',
      prop((s) => s.j1Phase == _JobPhase.ensureCleanup, label: 'in ensure'),
      prop((s) => s.j1Phase == _JobPhase.settled, label: 'ensure settled'),
    ),
    TemporalProperty.leadsTo(
      'replacement_eventually_settles',
      prop(
        (s) =>
            s.j2Phase == _JobPhase.waitingBarriers ||
            s.j2Phase == _JobPhase.queuedInLane ||
            s.j2Phase == _JobPhase.running,
        label: 'j2 active or waiting',
      ),
      prop((s) => s.j2Phase == _JobPhase.settled, label: 'j2 settled'),
    ),
    TemporalProperty.leadsTo(
      'disposing_eventually_disposed',
      prop((s) => s.lifecycle == _Lifecycle.disposing, label: 'disposing'),
      prop((s) => s.lifecycle == _Lifecycle.disposed, label: 'disposed'),
    ),
  ],
);

final class _ChildEv with CompletableEventMixin {
  _ChildEv(this.tag);
  final String tag;
}

final class _ChildCmd extends Command<int, _ChildEv> {
  _ChildCmd(this.log);
  final List<String> log;
  @override
  Type get eventType => _ChildEv;
  @override
  void execute(CommandContext<int, _ChildEv> context) {
    log.add('child:${context.event.tag}');
  }
}

final class _J2Ev with CompletableEventMixin {
  _J2Ev(this.tag);
  final String tag;
}

final class _J2Cmd extends Command<int, _J2Ev> {
  _J2Cmd(this.log);
  final List<String> log;
  @override
  Type get eventType => _J2Ev;
  @override
  void execute(CommandContext<int, _J2Ev> context) {
    log.add('j2:${context.event.tag}');
  }
}

final class _ConformanceMachine extends CommandStateMachine<int, Object> {
  _ConformanceMachine() : super(initialState: 0) {
    on(_ChildCmd(log), dispatch: DispatchPolicy.onLane(laneA));
    on(
      _J2Cmd(log),
      dispatch: DispatchPolicy(lane: laneA, cancelAndAwaitGroups: {group1}),
    );
  }

  final laneA = CommandLane('laneA');
  final group1 = CancelGroup('group1');
  final log = <String>[];
}

void main() {
  group('Two-axis coordination scheduler ModelChecker BFS & fairness', () {
    test('all 7 safety invariants and 3 liveness properties pass', () {
      final result = const ModelChecker().verify(_buildCoordinationModel());
      expect(result.passed, isTrue, reason: result.formatReport());
      expect(result.statesExplored, greaterThan(0));
    });

    test('negative mutation controls catch injected defects', () {
      final overlap = const ModelChecker().verify(
        _buildCoordinationModel(injectLaneOverlap: true),
      );
      expect(overlap.passed, isFalse);
      expect(overlap.violatedProperty, 'lane_mutual_exclusion');
      expect(overlap.counterexample, isNotEmpty);

      final earlyReplace = const ModelChecker().verify(
        _buildCoordinationModel(injectEarlyReplacement: true),
      );
      expect(earlyReplace.passed, isFalse);
      expect(earlyReplace.violatedProperty, 'replacement_before_ensure');
      expect(earlyReplace.counterexample, isNotEmpty);

      final earlyDispose = const ModelChecker().verify(
        _buildCoordinationModel(injectDisposeBeforeEnsure: true),
      );
      expect(earlyDispose.passed, isFalse);
      expect(earlyDispose.violatedProperty, 'dispose_after_ensure');
      expect(earlyDispose.counterexample, isNotEmpty);

      final tailAfterAbort = const ModelChecker().verify(
        _buildCoordinationModel(injectTailAfterAbort: true),
      );
      expect(tailAfterAbort.passed, isFalse);
      expect(tailAfterAbort.violatedProperty, 'plan_tail_safety');
      expect(tailAfterAbort.counterexample, isNotEmpty);

      final recoverAfterCancel = const ModelChecker().verify(
        _buildCoordinationModel(injectRecoverAfterCancel: true),
      );
      expect(recoverAfterCancel.passed, isFalse);
      expect(recoverAfterCancel.violatedProperty, 'absorbing_cancellation');
      expect(recoverAfterCancel.counterexample, isNotEmpty);

      final barrierOrder = const ModelChecker().verify(
        _buildCoordinationModel(injectBarrierOrderViolation: true),
      );
      expect(barrierOrder.passed, isFalse);
      expect(barrierOrder.violatedProperty, 'after_barrier_ordering');
      expect(barrierOrder.counterexample, isNotEmpty);

      final disposedActiveEnsure = const ModelChecker().verify(
        _buildCoordinationModel(injectDisposedActiveEnsure: true),
      );
      expect(disposedActiveEnsure.passed, isFalse);
      expect(
        disposedActiveEnsure.violatedProperty,
        'disposed_has_no_active_ensure',
      );
      expect(disposedActiveEnsure.counterexample, isNotEmpty);

      final stuckEnsure = const ModelChecker().verify(
        _buildCoordinationModel(injectStuckEnsure: true),
      );
      expect(stuckEnsure.passed, isFalse);
      expect(stuckEnsure.violatedProperty, 'ensure_eventually_completes');
      expect(stuckEnsure.counterexample, isNotEmpty);
      expect(stuckEnsure.lassoLoopStartIndex, isNotNull);

      final stuckReplacement = const ModelChecker().verify(
        _buildCoordinationModel(injectStuckReplacement: true),
      );
      expect(stuckReplacement.passed, isFalse);
      expect(
        stuckReplacement.violatedProperty,
        'replacement_eventually_settles',
      );
      expect(stuckReplacement.counterexample, isNotEmpty);
      expect(stuckReplacement.lassoLoopStartIndex, isNotNull);

      final stuckDispose = const ModelChecker().verify(
        _buildCoordinationModel(injectStuckDispose: true),
      );
      expect(stuckDispose.passed, isFalse);
      expect(stuckDispose.violatedProperty, 'disposing_eventually_disposed');
      expect(stuckDispose.counterexample, isNotEmpty);
      expect(stuckDispose.lassoLoopStartIndex, isNotNull);
    });

    test('live CommandStateMachine conforms to coordination model under '
        'CoordinationTemporalObserver with liveness enabled', () async {
      final captured = await TemporalTestZone.capture(() async {
        final machine = _ConformanceMachine();
        await machine.init();
        final observer = CoordinationTemporalObserver.attach(
          machine,
          includeLiveness: true,
        );
        final bodyGate = Completer<void>();
        final ensureGate = Completer<void>();

        final j1 = machine.runPlan(
          CommandPlan<int, Object>.dispatch(_ChildEv('c1'))
              .then(
                CommandPlan.awaitEffect<int, Object, void>(
                  (_) => bodyGate.future,
                ),
              )
              .ensure(
                CommandPlan.awaitEffect<int, Object, void>((_) async {
                  machine.log.add('ensure:start');
                  await ensureGate.future;
                  machine.log.add('ensure:end');
                }),
              ),
          dispatch:
              DispatchPolicy.cancelGroups([machine.group1]) +
              DispatchPolicy.onLane(machine.laneA),
        );
        await Future<void>.delayed(Duration.zero);

        final j2 = machine.addCompletable(_J2Ev('rep'));
        await Future<void>.delayed(Duration.zero);
        expect(machine.log, ['child:c1', 'ensure:start']);

        ensureGate.complete();
        expect(await j1, PlanOutcome.cancelled);
        await j2;
        expect(machine.log, [
          'child:c1',
          'ensure:start',
          'ensure:end',
          'j2:rep',
        ]);

        bodyGate.complete();
        await machine.dispose();
        observer.dispose();
      });
      expect(captured, isEmpty);
    });

    test('LaneQueueBehavior dropIfBusy/replaceQueued and eventCancelToken '
        'uphold all 8 coordination temporal invariants', () async {
      final violations = <Object>[];
      final machine = _LaneQueueConformanceMachine();
      final observer = CoordinationTemporalObserver.attach(
        machine,
        includeLiveness: true,
        onTemporalViolation: (v, _) => violations.add(v),
      );
      await machine.init();

      final hold = Completer<void>();
      final qCancel = CancelSource();
      addTearDown(qCancel.dispose);

      final f1 = machine.addCompletable(_LaneQueueEv('h1', gate: hold));
      final fDrop = machine.addCompletable(
        _LaneQueueEv('drop', behavior: LaneQueueBehavior.dropIfBusy),
      );
      final fStale = machine.addCompletable(_LaneQueueEv('stale'));
      final fLatest = machine.addCompletable(
        _LaneQueueEv('latest', behavior: LaneQueueBehavior.replaceQueued),
      );
      final fGuarded = machine.addCompletable(
        _LaneQueueEv('guarded', token: qCancel.token),
      );
      qCancel.cancel(const ExternalCancelReason('cancel-queued'));

      await Future.wait([fDrop, fStale, fGuarded]);
      hold.complete();
      await Future.wait([f1, fLatest]);

      await machine.dispose();
      observer.dispose();

      expect(machine.log, ['h1', 'latest']);
      expect(machine.unstarted, [
        ('drop', UnstartedEventReason.policyDropped),
        ('stale', UnstartedEventReason.policyDropped),
        ('guarded', UnstartedEventReason.cancelled),
      ]);
      expect(violations, isEmpty);
    });
  });
}

final class _LaneQueueEv with CompletableEventMixin {
  _LaneQueueEv(
    this.tag, {
    this.gate,
    this.token,
    this.behavior = LaneQueueBehavior.enqueue,
  });

  final String tag;
  final Completer<void>? gate;
  final CancelToken? token;
  final LaneQueueBehavior behavior;
}

final class _LaneQueueConformanceCmd extends Command<int, _LaneQueueEv> {
  const _LaneQueueConformanceCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _LaneQueueEv;

  @override
  Future<void> execute(CommandContext<int, _LaneQueueEv> context) async {
    log.add(context.event.tag);
    await context.event.gate?.future;
  }
}

final class _LaneQueueConformanceMachine
    extends CommandStateMachine<int, Object> {
  _LaneQueueConformanceMachine() : super(initialState: 0) {
    on(_LaneQueueConformanceCmd(log), dispatch: DispatchPolicy.onLane(lane));
  }

  final lane = CommandLane('conformance');
  final log = <String>[];
  final unstarted = <(String, UnstartedEventReason)>[];

  @override
  CancelToken? eventCancelToken(Object event) =>
      event is _LaneQueueEv ? event.token : null;

  @override
  LaneQueueBehavior laneQueueBehavior(Object event) =>
      event is _LaneQueueEv ? event.behavior : LaneQueueBehavior.enqueue;

  @override
  void onUnstartedEventSettled(Object event, UnstartedEventReason reason) {
    if (event is _LaneQueueEv) {
      unstarted.add((event.tag, reason));
    }
  }
}
