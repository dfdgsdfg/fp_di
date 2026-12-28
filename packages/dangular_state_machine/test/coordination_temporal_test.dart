import 'dart:async';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:test/test.dart';

final class _WorkEvent with CompletableEventMixin {
  _WorkEvent(this.tag, {this.gate, this.afterGate, this.fail = false});
  final String tag;
  final Completer<void>? gate;
  final Completer<void>? afterGate;
  final bool fail;
}

final class _ReplaceEvent with CompletableEventMixin {
  _ReplaceEvent(this.tag);
  final String tag;
}

final class _PlanEvent with CompletableEventMixin {
  _PlanEvent(this.plan);
  final CommandPlan<int, Object> plan;
}

final class _WorkCmd extends Command<int, _WorkEvent> {
  _WorkCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _WorkEvent;

  @override
  Future<void> execute(CommandContext<int, _WorkEvent> context) async {
    log.add('exec:${context.event.tag}');
    final gate = context.event.gate;
    if (gate != null) await gate.future;
    if (context.event.fail) throw StateError('work-fail');
    context.emit(context.currentState + 1);
  }

  @override
  Future<void> after(CommandContext<int, _WorkEvent> context) async {
    final afterGate = context.event.afterGate;
    if (afterGate != null) await afterGate.future;
    log.add('after:${context.event.tag}');
  }
}

final class _ReplaceCmd extends Command<int, _ReplaceEvent> {
  _ReplaceCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _ReplaceEvent;

  @override
  void execute(CommandContext<int, _ReplaceEvent> context) {
    log.add('replace:${context.event.tag}');
    context.emit(context.currentState + 10);
  }
}

final class _CoordMachine extends CommandStateMachine<int, Object> {
  _CoordMachine() : super(initialState: 0) {
    on(
      _WorkCmd(log),
      cancelGroups: [group],
      coordination: CommandCoordination.onLane(lane),
    );
    on(
      _ReplaceCmd(log),
      coordination: CommandCoordination(
        lane: lane,
        cancelAndAwaitGroups: {group},
      ),
    );
    onPlan<_PlanEvent>(
      (e) => e.plan,
      cancelGroups: [group],
      coordination: CommandCoordination.onLane(lane),
    );
  }

  final lane = ExecutionLane('coord');
  final group = CancelGroup('group');
  final log = <String>[];
}

void main() {
  group('V-T-SM-ORD-004 CoordinationTemporalObserver', () {
    test(
      'unobserved machine registers zero TemporalRegistry entries',
      () async {
        final machine = _CoordMachine()..init();
        await machine.addCompletable(_WorkEvent('w1'));
        expect(
          TemporalRegistry.monitorOf<
            dynamic,
            dynamic,
            dynamic,
            dynamic,
            dynamic
          >(machine),
          isNull,
        );
        await machine.dispose();
      },
    );

    test(
      'valid concurrent, barrier, and plan traces pass all six invariants',
      () async {
        final captured = await TemporalTestZone.capture(() async {
          final machine = _CoordMachine()..init();
          final violations = <TemporalViolation>[];
          final observer = CoordinationTemporalObserver.attach(
            machine,
            onTemporalViolation: (v, _) => violations.add(v),
          );

          final gate = Completer<void>();
          final afterGate = Completer<void>();
          final f1 = machine.addCompletable(
            _WorkEvent('w1', gate: gate, afterGate: afterGate),
          );
          final f2 = machine.addCompletable(_ReplaceEvent('r1'));
          await Future<void>.delayed(Duration.zero);
          gate.complete();
          afterGate.complete();
          await Future.wait([f1, f2]);

          // Plan with recover + ensure + nested same-lane dispatch.
          final outcome = await machine.runPlan(
            CommandPlan<int, Object>.dispatch(_WorkEvent('boom', fail: true))
                .recover(
                  (_, _, _) => CommandPlan.dispatch(_WorkEvent('recovered')),
                )
                .ensure(CommandPlan.dispatch(_WorkEvent('cleanup'))),
            coordination: CommandCoordination.onLane(machine.lane),
          );
          expect(outcome, PlanOutcome.completed);
          expect(violations, isEmpty);

          // Cancelled plan with ensure cleanup must not trip plan_tail_safety.
          final bodyGate = Completer<void>();
          final ensureGate = Completer<void>();
          final cancelSource = CancelSource();
          final cancelledFuture = machine.runPlan(
            CommandPlan.awaitEffect<int, Object, void>(
              (_) => bodyGate.future,
            ).ensure(
              CommandPlan.awaitEffect<int, Object, void>((_) async {
                await ensureGate.future;
              }).then(CommandPlan.dispatch(_WorkEvent('in-ensure'))),
            ),
            cancelToken: cancelSource.token,
          );
          await Future<void>.delayed(Duration.zero);
          cancelSource.cancel(const ExternalCancelReason('stop'));
          ensureGate.complete();
          expect(await cancelledFuture, PlanOutcome.cancelled);
          expect(violations, isEmpty);
          bodyGate.complete();

          observer.dispose();
          await machine.dispose();
        });
        expect(captured, isEmpty);
      },
    );

    test('synthetic negative traces catch all six invariants', () {
      final machine = _CoordMachine();
      final lane = machine.lane;

      List<TemporalViolation> replay(List<CoordinationTraceEvent> events) {
        final violations = <TemporalViolation>[];
        final spec = buildCoordinationTemporalSpec(machine);
        final monitor =
            TemporalMonitor<
              CoordinationTraceState,
              Never,
              CoordinationTraceEvent,
              Never,
              Never
            >(
              name: 'synthetic',
              properties: spec.properties,
              maxTraceHistory: spec.maxTraceHistory,
            );
        var state = CoordinationTraceState.empty;
        monitor.onCreate(initialState: state, hasInitialState: true);
        for (final event in events) {
          state = state.apply(event);
          try {
            monitor.onEvent(event);
            monitor.onStateChange(state);
          } on TemporalViolation catch (v) {
            violations.add(v);
          }
        }
        try {
          monitor.onDispose();
        } on TemporalViolation catch (v) {
          if (violations.isEmpty) violations.add(v);
        }
        return violations;
      }

      // 1. lane_mutual_exclusion
      final v1 = replay([
        CoordinationLaneAcquired(runId: 1, lane: lane, ancestorRunIds: {}),
        CoordinationLaneAcquired(runId: 2, lane: lane, ancestorRunIds: {}),
      ]);
      expect(v1.single.propertyName, 'lane_mutual_exclusion');

      // 2. after_barrier_ordering
      final v2 = replay([
        CoordinationRunWaiting(
          runId: 2,
          ancestorRunIds: {},
          lane: lane,
          waitOnRunIds: {1},
          waitOnGroups: {},
        ),
        CoordinationRunStarted(
          runId: 2,
          event: null,
          lane: lane,
          ancestorRunIds: {},
          replacedRunIds: {},
          inEnsureCleanup: false,
        ),
      ]);
      expect(v2.single.propertyName, 'after_barrier_ordering');

      // 3. cleanup_before_start
      final v3 = replay([
        CoordinationRunStarted(
          runId: 2,
          event: null,
          lane: lane,
          ancestorRunIds: {},
          replacedRunIds: {1},
          inEnsureCleanup: false,
        ),
      ]);
      expect(v3.single.propertyName, 'cleanup_before_start');

      // 4. plan_tail_safety
      final v4 = replay([
        const CoordinationPlanAborted(runId: 1, outcome: 'failed'),
        const CoordinationPlanStepStarted(
          runId: 1,
          stepKind: 'dispatch',
          stepIndex: 1,
        ),
      ]);
      expect(v4.single.propertyName, 'plan_tail_safety');

      // 5. absorbing_cancellation
      final v5 = replay([
        const CoordinationPlanAborted(runId: 1, outcome: 'cancelled'),
        const CoordinationRecoverStarted(runId: 1),
      ]);
      expect(v5.single.propertyName, 'absorbing_cancellation');

      // 6. ensure_before_replacement
      final v6 = replay([
        CoordinationEnsureStarted(runId: 1, lane: lane),
        CoordinationRunAfterCompleted(runId: 1, lane: lane),
        CoordinationRunStarted(
          runId: 2,
          event: null,
          lane: lane,
          ancestorRunIds: {},
          replacedRunIds: {1},
          inEnsureCleanup: false,
        ),
      ]);
      expect(v6.single.propertyName, 'ensure_before_replacement');
    });

    test(
      'randomized interleavings satisfy all six coordination invariants',
      () async {
        final captured = await TemporalTestZone.capture(() async {
          for (var seed = 0; seed < 25; seed++) {
            final rng = Random(seed);
            final machine = _CoordMachine()..init();
            final violations = <TemporalViolation>[];
            final observer = CoordinationTemporalObserver.attach(
              machine,
              onTemporalViolation: (v, _) => violations.add(v),
            );
            final pending = <Future<Object?>>[];
            final gates = <Completer<void>>[];

            for (var step = 0; step < 12; step++) {
              final choice = rng.nextInt(6);
              switch (choice) {
                case 0:
                  final gate = Completer<void>();
                  gates.add(gate);
                  pending.add(
                    machine.addCompletable(
                      _WorkEvent(
                        's$seed-$step',
                        gate: gate,
                        fail: rng.nextBool(),
                      ),
                    ),
                  );
                case 1:
                  pending.add(machine.addCompletable(_ReplaceEvent('r$step')));
                case 2:
                  final gate = Completer<void>();
                  gates.add(gate);
                  pending.add(
                    machine.addCompletable(
                      _PlanEvent(
                        CommandPlan<int, Object>.when(
                              (ctx) => (ctx.currentStateOrNull ?? 0).isEven,
                              thenPlan:
                                  CommandPlan.awaitEffect<int, Object, void>(
                                    (_) => gate.future,
                                  ),
                              elsePlan: CommandPlan.guard(
                                (_) => rng.nextBool(),
                              ),
                            )
                            .recover(
                              (_, _, _) =>
                                  CommandPlan.dispatch(_WorkEvent('rec-$step')),
                            )
                            .ensure(
                              CommandPlan.dispatch(_WorkEvent('ens-$step')),
                            ),
                      ),
                    ),
                  );
                case 3:
                  pending.add(
                    machine.runPlan(
                      CommandPlan<int, Object>.dispatch(
                        _WorkEvent('rp-$step', fail: rng.nextBool()),
                      ).recover((_, _, _) => const CommandPlan.empty()),
                      cancelGroups: [machine.group],
                      coordination: CommandCoordination.onLane(machine.lane),
                    ),
                  );
                case 4:
                  machine.cancelGroup(machine.group);
                default:
                  if (gates.isNotEmpty) {
                    final g = gates.removeAt(rng.nextInt(gates.length));
                    if (!g.isCompleted) g.complete();
                  }
              }
              if (rng.nextBool()) {
                await Future<void>.delayed(Duration.zero);
              }
            }

            for (final g in gates) {
              if (!g.isCompleted) g.complete();
            }
            await Future.wait<Object?>(pending);
            expect(violations, isEmpty, reason: 'seed $seed failed');
            observer.dispose();
            await machine.dispose();
          }
        });
        expect(captured, isEmpty);
      },
    );
  });
}
