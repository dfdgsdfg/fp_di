import 'dart:async';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:temporal_prop/temporal_prop.dart' show runTemporalGenerator;
import 'package:test/test.dart';

import '../support/verification.dart';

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

final class _UnhandledCoordEv with CompletableEventMixin {}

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
      dispatch:
          DispatchPolicy.cancelGroups([group]) + DispatchPolicy.onLane(lane),
    );
    on(
      _ReplaceCmd(log),
      dispatch: DispatchPolicy(lane: lane, cancelAndAwaitGroups: {group}),
    );
    onPlan<_PlanEvent>(
      (e) => e.plan,
      dispatch:
          DispatchPolicy.cancelGroups([group]) + DispatchPolicy.onLane(lane),
    );
  }

  final lane = CommandLane('coord');
  final group = CancelGroup('group');
  final log = <String>[];
}

void main() {
  group('V-T-SM-ORD-004 CoordinationTemporalObserver', () {
    test(
      'unobserved machine registers zero TemporalRegistry entries',
      () async {
        final machine = _CoordMachine();
        await machine.init();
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
          final machine = _CoordMachine();
          await machine.init();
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
            dispatch: DispatchPolicy.onLane(machine.lane),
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

      // 7a. event_conservation: started + unstarted overlap
      final v7a = replay([
        const CoordinationEventDispatched(runId: 10, event: 'e'),
        const CoordinationEventStarted(runId: 10),
        const CoordinationEventUnstartedSettled(
          runId: 10,
          reason: UnstartedEventReason.cancelled,
        ),
      ]);
      expect(v7a.single.propertyName, 'event_conservation');

      // 7b. event_conservation: duplicate unstarted settled
      final v7b = replay([
        const CoordinationEventDispatched(runId: 11, event: 'e'),
        const CoordinationEventUnstartedSettled(
          runId: 11,
          reason: UnstartedEventReason.debounced,
        ),
        const CoordinationEventUnstartedSettled(
          runId: 11,
          reason: UnstartedEventReason.cancelled,
        ),
      ]);
      expect(v7b.single.propertyName, 'event_conservation');

      // 7c. event_conservation catches leaked pending event on machineDisposed
      final v7c = replay([
        const CoordinationEventDispatched(runId: 99, event: 'x'),
        const CoordinationMachineDisposed(),
      ]);
      expect(v7c.single.propertyName, 'event_conservation');
    });

    test('live CoordinationTemporalObserver passes event_conservation across '
        'drop, debounce, unhandled, cancel, plan, and dispose', () async {
      final captured = await TemporalTestZone.capture(() async {
        final fuzz = AsyncFuzzController();
        final machine = _MultiCoordMachine(fuzz);
        await machine.init();
        final observer = CoordinationTemporalObserver.attach(
          machine,
          includeLiveness: true,
        );

        final f1 = machine.addCompletable(_DebounceG1Ev('d1'));
        final f2 = machine.addCompletable(_DebounceG1Ev('d2'));
        final fHold = machine.addCompletable(_LaneAEv('plan-hold'));
        final f3 = machine.addCompletable(_DropWhileEv('drop'));
        final f4 = machine.addCompletable(_UnhandledCoordEv());
        final planCancel = CancelSource();
        final planFuture = machine.runPlan(
          CommandPlan.dispatch(_AfterGroupEv('plan-child')),
          cancelToken: planCancel.token,
        );
        await Future<void>.delayed(Duration.zero);
        planCancel.cancel(const ExternalCancelReason('stop-plan'));
        expect(await planFuture, PlanOutcome.cancelled);
        planCancel.dispose();

        final f6 = machine.addCompletable(_ReplaceG1Ev('r1'));
        final rng = Random(7);
        for (var i = 0; i < 40 && fuzz.hasPending; i++) {
          unawaited(fuzz.completeRandom(rng));
          await Future<void>.delayed(Duration.zero);
        }
        await machine.dispose();
        await Future.wait([f1, f2, fHold, f3, f4, f6]);
        expect(observer.traceState.eventConservationViolated, isFalse);
        expect(observer.traceState.pendingDispatchedEvents, isEmpty);
        expect(
          observer.traceState.startedDispatchedEvents.intersection(
            observer.traceState.unstartedSettledEvents,
          ),
          isEmpty,
        );
        expect(observer.traceState.startedDispatchedEvents, isNotEmpty);
        expect(observer.traceState.unstartedSettledEvents, isNotEmpty);
        observer.dispose();
      });
      expect(captured, isEmpty);
    });

    test('legal ensure with guarded cleanup and cancelled recover inside '
        'ensure produce zero false-positive violations (F-10)', () async {
      final violations = await TemporalTestZone.capture(() async {
        final machine = _CoordMachine();
        await machine.init();
        final observer = CoordinationTemporalObserver.attach(machine);

        // Case A: guarded cleanup followed by a tail step.
        var tailRan = false;
        final outA = await machine.runPlan(
          const CommandPlan<int, Object>.empty()
              .ensure(CommandPlan<int, Object>.guard((_) => false))
              .then(
                CommandPlan.branch((_) {
                  tailRan = true;
                  return const CommandPlan.empty();
                }),
              ),
        );
        expect(outA, PlanOutcome.completed);
        expect(tailRan, isTrue);

        // Case B: cancelled body with failing cleanup handled by recover.
        final cancelSource = CancelSource();
        final gate = Completer<void>();
        var recovered = false;
        final planB = machine.runPlan(
          CommandPlan.awaitEffect<int, Object, void>((_) => gate.future).ensure(
            CommandPlan.awaitEffect<int, Object, void>(
              (_) => throw StateError('cleanup-fail'),
            ).recover((_, _, _) {
              recovered = true;
              return const CommandPlan.empty();
            }),
          ),
          cancelToken: cancelSource.token,
        );
        await Future<void>.delayed(Duration.zero);
        cancelSource.cancel(const ExternalCancelReason('stop'));
        expect(await planB, PlanOutcome.cancelled);
        expect(recovered, isTrue);
        gate.complete();

        expect(observer.traceState.planTailSafetyViolated, isFalse);
        expect(observer.traceState.absorbingCancellationViolated, isFalse);
        observer.dispose();
        cancelSource.dispose();
        await machine.dispose();
      });
      expect(violations, isEmpty);
    });

    test(
      'randomized interleavings satisfy all six coordination invariants',
      () async {
        final captured = await TemporalTestZone.capture(() async {
          for (var seed = 0; seed < 25; seed++) {
            final rng = Random(seed);
            final machine = _CoordMachine();
            await machine.init();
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
                      dispatch:
                          DispatchPolicy.cancelGroups([machine.group]) +
                          DispatchPolicy.onLane(machine.lane),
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

    test('TemporalGenerator multi-lane PBT passes safety + liveness with '
        'non-vacuous coverage', () async {
      final coverage = _CoordCoverage();
      final generator = TemporalGenerator<_CoordPbtHarness>(
        name: 'MultiLaneCoordinationPbt',
        create: (rng, fuzz) => _CoordPbtHarness(fuzz, coverage),
        dispose: (h) => h.dispose(),
        actions: [
          PbtAction.guided(
            name: 'dispatch_lane_a_group1',
            weight: 3,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              h.pending.add(
                h.machine.addCompletable(_LaneAEv('a${h.nextId++}')),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'dispatch_lane_b_after_a',
            weight: 3,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              h.pending.add(
                h.machine.addCompletable(_LaneBEv('b${h.nextId++}')),
              );
              h.pending.add(
                h.machine.addCompletable(_AfterLaneAEv('ala${h.nextId++}')),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'dispatch_drop_while',
            weight: 2,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              h.pending.add(
                h.machine.addCompletable(_DropWhileEv('d${h.nextId++}')),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'dispatch_after_group1',
            weight: 2,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              h.pending.add(
                h.machine.addCompletable(_AfterGroupEv('ag${h.nextId++}')),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'dispatch_cancel_and_await_g1',
            weight: 2,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              h.pending.add(
                h.machine.addCompletable(_ReplaceG1Ev('rep${h.nextId++}')),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'dispatch_restartable_lane_b',
            weight: 2,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              h.pending.add(
                h.machine.addCompletable(_RestartBEv('rb${h.nextId++}')),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'dispatch_debounced_g1',
            weight: 1,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              h.pending.add(
                h.machine.addCompletable(_DebounceG1Ev('db${h.nextId++}')),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'dispatch_on_plan_cross_lane',
            weight: 3,
            guard: (h) => !h.disposed,
            run: (h, ctx) async {
              final id = h.nextId++;
              final shouldFail = ctx.rng.nextBool();
              final plan =
                  CommandPlan<int, Object>.when(
                        (c) => (c.currentStateOrNull ?? 0).isEven,
                        thenPlan: CommandPlan.awaitEffect<int, Object, void>(
                          (_) => h.fuzz.schedule<void>('plan:$id', () {
                            if (shouldFail) throw StateError('plan-fail-$id');
                          }, onError: () => StateError('plan-err-$id')),
                        ).then(CommandPlan.dispatch(_LaneBEv('child-$id'))),
                        elsePlan: CommandPlan<int, Object>.guard(
                          (_) => ctx.rng.nextBool(),
                        ).then(CommandPlan.dispatch(_LaneBEv('else-$id'))),
                      )
                      .recover(
                        (_, _, _) =>
                            CommandPlan.dispatch(_LaneBEv('rec-child-$id')),
                      )
                      .ensure(
                        CommandPlan.ensure(
                          CommandPlan.dispatch(_LaneBEv('inner-ens-$id')),
                          const CommandPlan.empty(),
                        ),
                      );
              h.pending.add(h.machine.addCompletable(_MultiPlanEv(plan)));
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'run_plan_direct',
            weight: 2,
            guard: (h) => !h.disposed,
            run: (h, ctx) async {
              final id = h.nextId++;
              h.pending.add(
                h.machine.runPlan(
                  CommandPlan<int, Object>.dispatch(
                        _LaneAEv('rpa$id', fail: ctx.rng.nextBool()),
                      )
                      .recover((_, _, _) => const CommandPlan.empty())
                      .ensure(CommandPlan.dispatch(_LaneBEv('rpens$id'))),
                  dispatch:
                      DispatchPolicy.cancelGroups([h.machine.group1]) +
                      DispatchPolicy.onLane(h.machine.laneA),
                ),
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'cancel_group',
            weight: 2,
            guard: (h) => !h.disposed,
            run: (h, ctx) async {
              h.machine.cancelGroup(
                ctx.rng.nextBool() ? h.machine.group1 : h.machine.group2,
              );
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'complete_fuzz_task',
            weight: 4,
            guard: (h) => h.fuzz.hasPending,
            run: (h, ctx) async {
              unawaited(h.fuzz.completeRandom(ctx.rng));
              await h.yieldOnce();
            },
          ),
          PbtAction.guided(
            name: 'mid_flight_dispose',
            weight: 1,
            guard: (h) => !h.disposed,
            run: (h, _) async {
              await h.disposeMidFlight();
            },
          ),
        ],
      );

      final result = await runTemporalGenerator(
        generator,
        runs: 50,
        maxSteps: 18,
        seed: 20261228,
        throwOnFailure: true,
        shrink: true,
      );
      expect(result.passed, isTrue, reason: '${result.failure}');
      final report = result.report!;
      expect(report.vacuousProperties, isEmpty);
      for (final entry in report.actionStats.entries) {
        expect(entry.value.executed, greaterThan(0), reason: entry.key);
      }
      expect(coverage.waitingCount, greaterThan(0));
      expect(coverage.replacedCount, greaterThan(0));
      expect(coverage.ensureStartedCount, greaterThan(0));
      expect(coverage.ensureCompletedCount, greaterThan(0));
      expect(coverage.recoverStartedCount, greaterThan(0));
      expect(coverage.planAbortedCount, greaterThan(0));
      expect(coverage.laneReleasedCount, greaterThan(0));
    });

    test(
      'TemporalGenerator shrinks synthetic coordination violation to minimal '
      'counterexample',
      () async {
        final generator = TemporalGenerator<_FaultyCoordHarness>(
          name: 'FaultyCoordShrink',
          create: (_, _) => _FaultyCoordHarness(),
          dispose: (h) => h.dispose(),
          actions: [
            PbtAction.guided(name: 'noop', run: (h, _) {}),
            PbtAction.guided(
              name: 'inject_lane_overlap',
              run: (h, _) => h.injectOverlap(),
            ),
          ],
        );
        final result = await runTemporalGenerator(
          generator,
          runs: 30,
          maxSteps: 8,
          seed: 99,
          shrink: true,
        );
        expect(result.passed, isFalse);
        expect(result.failure, isNotNull);
        expect(result.failure!.violation.propertyName, 'lane_mutual_exclusion');
        expect(
          result.failure!.minimalSteps.length,
          lessThanOrEqualTo(result.failure!.originalStepCount),
        );
      },
    );
  });

  group('Adversarial re-entrant coordination TemporalGenerator PBT', () {
    test(
      'exercises pure atomic actions across restartable+ensure, lane promote '
      're-entrancy, debounced plans, observer re-entrancy, and ensure plans',
      () async {
        final coverage = _CoordCoverage();
        final oracle = _AdversarialOracle();
        final actions = <PbtAction<_AdversarialCoordHarness>>[
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_restartable_ensure_plan',
            weight: 3,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _RestartPlanEv(h.nextId++),
            onPending: (h, _, future) {
              if (h.activeRestartableDispatches > 0) {
                oracle.restartableSupersededObserved = true;
              }
              h.activeRestartableDispatches++;
              h.pending.add(
                future.whenComplete(() {
                  if (h.activeRestartableDispatches > 0) {
                    h.activeRestartableDispatches--;
                  }
                }),
              );
            },
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_blocker_laneL',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _BlockerLaneEv('blk-${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_sync_laneL',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _SyncLaneEv(h.nextId++),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_queued_laneL',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _QueuedLaneEv('q-${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_barrier_watcher',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _BarrierWatcherEv('spawn-a:${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_spawned_laneL',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _SpawnedAsyncLaneEv('spawn-b:${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.runPlan<_AdversarialCoordHarness, int, Object>(
            name: 'start_short_debounced_plan',
            weight: 3,
            machineOf: (h) => h.machine,
            createCancelSource: (h, _) {
              final source = CancelSource();
              h.planSources.add(source);
              return source;
            },
            buildPlan: (h, _) {
              final id = h.nextId++;
              h.lastPlanId = id;
              return CommandPlan<int, Object>.dispatch(
                _DebounceShortEv(id),
              ).then(CommandPlan.dispatch(_TailMarkerEv(id)));
            },
            onStarted: (h, future, source) {
              final id = h.lastPlanId;
              h.pending.add(
                future.then((outcome) {
                  if (outcome != PlanOutcome.completed) {
                    oracle.debouncedSupersededOrCancelledObserved = true;
                  }
                  if (!h.executedShortDebounceIds.contains(id) &&
                      (outcome == PlanOutcome.completed ||
                          h.executedTailIds.contains(id))) {
                    oracle.debouncedOutcomeViolated = true;
                  }
                  if (source != null) {
                    h.planSources.remove(source);
                    source.dispose();
                  }
                  return outcome;
                }),
              );
            },
          ),
          StateMachinePbtActions.runPlan<_AdversarialCoordHarness, int, Object>(
            name: 'start_long_debounced_plan',
            weight: 2,
            machineOf: (h) => h.machine,
            createCancelSource: (h, _) {
              final source = CancelSource();
              h.planSources.add(source);
              return source;
            },
            buildPlan: (h, _) {
              final id = h.nextId++;
              h.lastPlanId = id;
              return CommandPlan<int, Object>.dispatch(
                _DebounceLongEv(id),
              ).then(CommandPlan.dispatch(_TailMarkerEv(id)));
            },
            onStarted: (h, future, source) {
              final id = h.lastPlanId;
              h.pending.add(
                future.then((outcome) {
                  if (outcome != PlanOutcome.completed) {
                    oracle.debouncedSupersededOrCancelledObserved = true;
                  }
                  if (outcome != PlanOutcome.cancelled ||
                      h.executedTailIds.contains(id)) {
                    oracle.debouncedOutcomeViolated = true;
                  }
                  if (source != null) {
                    h.planSources.remove(source);
                    source.dispose();
                  }
                  return outcome;
                }),
              );
            },
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_debounced_external',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _DebounceShortEv(h.nextId++),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.cancelToken<_AdversarialCoordHarness>(
            name: 'cancel_plan_token',
            weight: 2,
            guard: (h) => h.pickActivePlanSource() != null,
            selectSource: (h, _) => h.pickActivePlanSource(),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_group1_member',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _GroupMemberEv('old-${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_replace_group1',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _ReplaceGroup1Ev('rep-${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
            onAfter: (h, _) => h.checkLastReentered(),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_groupG_member',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _GroupGMemberEv('g-${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_self_cancel_gh',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) {
              h.reentrantObserver.siblingCancelJustFired = false;
              return _SelfCancelGHEv(h.nextId++);
            },
            onPending: (h, _, future) => h.pending.add(future),
            onAfter: (h, _) =>
                h.reentrantObserver.siblingCancelJustFired = false,
          ),
          FuzzPbtActions.armToggle<_AdversarialCoordHarness, _ReentryMode>(
            name: 'arm_reenter_same_group',
            weight: 1,
            modeOf: (_, _) => _ReentryMode.reenterSameGroup,
            apply: (h, mode) => h.reentrantObserver.mode = mode,
          ),
          FuzzPbtActions.armToggle<_AdversarialCoordHarness, _ReentryMode>(
            name: 'arm_cancel_sibling_H',
            weight: 1,
            modeOf: (_, _) => _ReentryMode.cancelSiblingGroupH,
            apply: (h, mode) => h.reentrantObserver.mode = mode,
          ),
          FuzzPbtActions.armToggle<_AdversarialCoordHarness, _ReentryMode>(
            name: 'arm_dispose_on_complete',
            weight: 1,
            modeOf: (_, _) => _ReentryMode.disposeOnComplete,
            apply: (h, mode) => h.reentrantObserver.mode = mode,
          ),
          StateMachinePbtActions.runPlan<_AdversarialCoordHarness, int, Object>(
            name: 'start_ensure_recover_plan',
            weight: 2,
            machineOf: (h) => h.machine,
            buildPlan: (h, _) {
              final id = h.nextId++;
              return CommandPlan.awaitEffect<int, Object, void>(
                (_) => h.fuzz.schedule<void>(
                  'er-body:$id',
                  () {},
                  onError: () => StateError('er-body-err'),
                ),
              ).ensure(
                CommandPlan<int, Object>.dispatch(_FailChildEv(id)).recover(
                  (_, _, _) => CommandPlan.dispatch(_RecoverMarkerEv(id)),
                ),
              );
            },
            onStarted: (h, future, _) => h.pending.add(future),
          ),
          StateMachinePbtActions.runPlan<_AdversarialCoordHarness, int, Object>(
            name: 'start_ensure_guard_then_plan',
            weight: 2,
            machineOf: (h) => h.machine,
            buildPlan: (h, _) {
              final id = h.nextId++;
              return CommandPlan<int, Object>.dispatch(_SyncOkEv(id))
                  .ensure(CommandPlan<int, Object>.guard((_) => false))
                  .then(CommandPlan.dispatch(_AfterEnsureTailEv(id)));
            },
            onStarted: (h, future, _) => h.pending.add(future),
          ),
          StateMachinePbtActions.runPlan<_AdversarialCoordHarness, int, Object>(
            name: 'start_throw_after_plan',
            weight: 2,
            machineOf: (h) => h.machine,
            buildPlan: (h, _) =>
                CommandPlan<int, Object>.dispatch(_ThrowAfterEv(h.nextId++)),
            onStarted: (h, future, _) {
              h.pending.add(
                future.then((outcome) {
                  if (outcome == PlanOutcome.completed) {
                    oracle.throwAfterCompletedViolated = true;
                  }
                  return outcome;
                }),
              );
            },
          ),
          StateMachinePbtActions.dispatch<
            _AdversarialCoordHarness,
            int,
            Object
          >(
            name: 'dispatch_laneL_wait_target',
            weight: 2,
            machineOf: (h) => h.machine,
            buildEvent: (h, _) => _LaneLWaitTargetEv('wt-${h.nextId++}'),
            onPending: (h, _, future) => h.pending.add(future),
          ),
          StateMachinePbtActions.runPlan<_AdversarialCoordHarness, int, Object>(
            name: 'start_after_laneL_plan',
            weight: 2,
            machineOf: (h) => h.machine,
            buildPlan: (h, _) => CommandPlan<int, Object>.dispatch(
              _PostDisposeTailEv(h.nextId++),
            ),
            dispatchOf: (h, _) => DispatchPolicy.afterLanes([h.machine.laneL]),
            onStarted: (h, future, _) => h.pending.add(future),
          ),
          FuzzPbtActions.completeOne<_AdversarialCoordHarness>(
            name: 'complete_one_fuzz',
            weight: 6,
            fuzzOf: (h) => h.fuzz,
            yieldMicrotask: false,
          ),
        ];

        List<int> prefix(List<String> names) => [
          for (final name in names) actions.indexWhere((a) => a.name == name),
        ];

        final generator = TemporalGenerator<_AdversarialCoordHarness>(
          name: 'AdversarialCoordPbt',
          create: (_, fuzz) => _AdversarialCoordHarness(fuzz, coverage, oracle),
          dispose: (h) => h.dispose(),
          actions: actions,
          initialPrefixes: [
            prefix([
              'dispatch_restartable_ensure_plan',
              'dispatch_restartable_ensure_plan',
              'complete_one_fuzz',
            ]),
            prefix([
              'dispatch_blocker_laneL',
              'dispatch_sync_laneL',
              'dispatch_queued_laneL',
              'dispatch_barrier_watcher',
              'complete_one_fuzz',
              'dispatch_spawned_laneL',
            ]),
            prefix([
              'start_short_debounced_plan',
              'dispatch_debounced_external',
            ]),
            prefix(['start_long_debounced_plan', 'cancel_plan_token']),
            prefix([
              'dispatch_group1_member',
              'arm_reenter_same_group',
              'dispatch_replace_group1',
            ]),
            prefix([
              'dispatch_groupG_member',
              'arm_cancel_sibling_H',
              'dispatch_self_cancel_gh',
            ]),
            prefix([
              'dispatch_laneL_wait_target',
              'start_after_laneL_plan',
              'arm_dispose_on_complete',
              'complete_one_fuzz',
            ]),
            prefix(['start_ensure_recover_plan', 'complete_one_fuzz']),
          ],
        );

        final result = await runTemporalGenerator(
          generator,
          runs: 60,
          maxSteps: 20,
          seed: 20261229,
          throwOnFailure: true,
          shrink: true,
        );
        expect(result.passed, isTrue, reason: '${result.failure}');
        final report = result.report!;
        expect(report.vacuousProperties, isEmpty);
        for (final entry in report.actionStats.entries) {
          expect(entry.value.executed, greaterThan(0), reason: entry.key);
        }
        expect(oracle.restartEnsureOverlapViolated, isFalse);
        expect(oracle.debouncedOutcomeViolated, isFalse);
        expect(oracle.prematureReenteredSettle, isFalse);
        expect(oracle.selfCancelRanAfterSiblingCancel, isFalse);
        expect(oracle.throwAfterCompletedViolated, isFalse);
        expect(oracle.h1PromoteChainTriggered, greaterThan(0));
        expect(oracle.reenterSameGroupObserved, greaterThan(0));
        expect(oracle.siblingCancelObserved, greaterThan(0));
        expect(oracle.disposeOnCompleteObserved, greaterThan(0));
        expect(oracle.debouncedSupersededOrCancelledObserved, isTrue);
        expect(oracle.restartableSupersededObserved, isTrue);
        expect(coverage.waitingCount, greaterThan(0));
        expect(coverage.replacedCount, greaterThan(0));
        expect(coverage.ensureStartedCount, greaterThan(0));
        expect(coverage.ensureCompletedCount, greaterThan(0));
        expect(coverage.recoverStartedCount, greaterThan(0));
      },
    );

    test('synthetic lane_queue_non_preemption violations are caught for '
        'holder, started run, and ensure cleanup waiter', () {
      for (final scenario in ['holder', 'started', 'ensure']) {
        final machine = _CoordMachine()..init();
        final spec = buildCoordinationTemporalSpec(machine);
        final monitor =
            TemporalMonitor<
              CoordinationTraceState,
              Never,
              CoordinationTraceEvent,
              Never,
              Never
            >(
              name: 'non_preemption_$scenario',
              properties: spec.properties,
              maxTraceHistory: spec.maxTraceHistory,
            );
        var state = CoordinationTraceState.empty;
        monitor.onCreate(initialState: state, hasInitialState: true);
        void send(CoordinationTraceEvent ev) {
          state = state.apply(ev);
          monitor.onEvent(ev);
          monitor.onStateChange(state);
        }

        if (scenario == 'holder') {
          send(
            CoordinationLaneAcquired(
              runId: 1,
              lane: machine.lane,
              ancestorRunIds: const {},
            ),
          );
        } else if (scenario == 'started') {
          send(
            CoordinationRunStarted(
              runId: 1,
              event: null,
              lane: machine.lane,
              ancestorRunIds: const {},
              replacedRunIds: const {},
              inEnsureCleanup: false,
            ),
          );
        }

        expect(
          () => send(
            CoordinationLaneQueueReplaced(
              runId: 2,
              replacedRunId: 1,
              lane: machine.lane,
              replacedInEnsureCleanup: scenario == 'ensure',
            ),
          ),
          throwsA(isA<TemporalViolation>()),
        );
        monitor.disposeMonitor();
        machine.dispose();
      }
    });

    test('stateful PBT verifies LaneQueueBehavior and eventCancelToken across '
        'all 8 invariants, liveness, and settlement', () async {
      var dropIfBusyCount = 0;
      var replaceQueuedCount = 0;
      var preStartCancelCount = 0;
      var inflightCancelCount = 0;
      var ensureProtectedCount = 0;
      var reentrantEvictCount = 0;

      final actions = <PbtAction<_LaneQueuePbtHarness>>[
        StateMachinePbtActions.dispatchWithCancel<
          _LaneQueuePbtHarness,
          int,
          Object
        >(
          name: 'dispatch_slot_a',
          weight: 5,
          machineOf: (h) => h.machine,
          createCancelSource: (h, ctx) =>
              ctx.rng.nextBool() ? h.newSource() : null,
          preCancel: (_, ctx) => ctx.rng.nextInt(5) == 0,
          buildEvent: (h, ctx, token) => _LanePbtEv(
            h.nextId++,
            slot: 'A',
            behavior: LaneQueueBehavior.values[ctx.rng.nextInt(3)],
            token: token,
            onInflightCancel: () => inflightCancelCount++,
          ),
          onPending: (h, ev, future, _) =>
              h.trackEvent(ev as _LanePbtBase, future),
        ),
        StateMachinePbtActions.dispatchWithCancel<
          _LaneQueuePbtHarness,
          int,
          Object
        >(
          name: 'dispatch_slot_b',
          weight: 3,
          machineOf: (h) => h.machine,
          createCancelSource: (h, ctx) =>
              ctx.rng.nextBool() ? h.newSource() : null,
          buildEvent: (h, ctx, token) => _LanePbtOtherEv(
            h.nextId++,
            behavior: LaneQueueBehavior.values[ctx.rng.nextInt(3)],
            token: token,
            onInflightCancel: () => inflightCancelCount++,
          ),
          onPending: (h, ev, future, _) =>
              h.trackEvent(ev as _LanePbtBase, future),
        ),
        StateMachinePbtActions.dispatchWithCancel<
          _LaneQueuePbtHarness,
          int,
          Object
        >(
          name: 'dispatch_debounced',
          weight: 3,
          machineOf: (h) => h.machine,
          createCancelSource: (h, _) => h.newSource(),
          buildEvent: (h, _, token) =>
              _LanePbtDebouncedEv(h.nextId++, token: token),
          onPending: (h, ev, future, _) =>
              h.trackEvent(ev as _LanePbtBase, future),
        ),
        StateMachinePbtActions.runPlan<_LaneQueuePbtHarness, int, Object>(
          name: 'run_ensure_plan_on_lane',
          weight: 2,
          machineOf: (h) => h.machine,
          dispatchOf: (h, _) => DispatchPolicy.onLane(h.machine.lane),
          createCancelSource: (h, ctx) =>
              ctx.rng.nextBool() ? h.newSource() : null,
          buildPlan: (h, _) =>
              CommandPlan.awaitEffect<int, Object, void>(
                (_) => h.fuzz.schedule<void>('plan-body:${h.nextId++}', () {}),
              ).ensure(
                CommandPlan<int, Object>.dispatch(
                  _LanePbtEv(
                    h.nextId++,
                    slot: 'A',
                    behavior: LaneQueueBehavior.dropIfBusy,
                    token: CancelToken.cancelled(),
                    onExecute: () => ensureProtectedCount++,
                  ),
                ),
              ),
          onStarted: (h, future, _) => h.pending.add(future),
        ),
        StateMachinePbtActions.cancelToken<_LaneQueuePbtHarness>(
          name: 'cancel_one_token',
          weight: 5,
          guard: (h) => h.openSources.isNotEmpty,
          selectSource: (h, ctx) => h.openSources.isEmpty
              ? null
              : h.openSources.removeAt(ctx.rng.nextInt(h.openSources.length)),
        ),
        FuzzPbtActions.completeOne<_LaneQueuePbtHarness>(
          name: 'complete_one_fuzz',
          weight: 6,
          fuzzOf: (h) => h.fuzz,
          errorProbability: 0.15,
          yieldMicrotask: false,
        ),
        StateMachinePbtActions.dispose<_LaneQueuePbtHarness>(
          name: 'dispose_mid_flight',
          weight: 1,
          guard: (h) => !h.disposed && !h.machine.isDisposed,
          targetOf: (h) => h.machine,
          customDispose: (h) {
            final future = h.disposeMidFlight();
            h.pendingDispose = future;
            return future;
          },
        ),
      ];

      final generator = TemporalGenerator<_LaneQueuePbtHarness>(
        name: 'LaneQueueAndEventTokenPbt',
        create: (_, fuzz) => _LaneQueuePbtHarness(
          fuzz,
          onDropIfBusy: () => dropIfBusyCount++,
          onReplaceQueued: () => replaceQueuedCount++,
          onPreStartCancel: () => preStartCancelCount++,
          onReentrantEvict: () => reentrantEvictCount++,
        ),
        dispose: (h) => h.dispose(),
        actions: actions,
      );
      final result = await runTemporalGenerator<_LaneQueuePbtHarness>(
        generator,
        runs: 60,
        maxSteps: 28,
        seed: 20261230,
        throwOnFailure: true,
        shrink: true,
      );
      expect(result.passed, isTrue, reason: '${result.failure}');
      final report = result.report!;
      expect(report.vacuousProperties, isEmpty);
      for (final entry in report.actionStats.entries) {
        expect(entry.value.executed, greaterThan(0), reason: entry.key);
      }
      expect(dropIfBusyCount, greaterThan(0));
      expect(replaceQueuedCount, greaterThan(0));
      expect(preStartCancelCount, greaterThan(0));
      expect(inflightCancelCount, greaterThan(0));
      expect(ensureProtectedCount, greaterThan(0));
      expect(reentrantEvictCount, greaterThan(0));
    });
  });

  group('dispose-during-onEvent regression', () {
    test(
      'normal command settles unstarted once with zero coordination violations',
      () async {
        final machine = _OnEventDisposeMachine();
        await machine.init();
        final coordViolations = <TemporalViolation>[];
        final coord = CoordinationTemporalObserver.attach(
          machine,
          includeLiveness: true,
          onTemporalViolation: (v, _) => coordViolations.add(v),
        );
        final obs = _OnEventDisposeObserver(machine);
        machine.registerObserver(obs);

        final future = machine.addCompletable(const _OnEventDisposeEv());
        await future.timeout(const Duration(seconds: 1));
        await (obs.pendingDispose ?? Future<void>.value()).timeout(
          const Duration(seconds: 1),
        );

        expect(machine.unstartedReasons, hasLength(1));
        expect(machine.commandExecuted, isFalse);
        expect(coordViolations, isEmpty);
        coord.dispose();
      },
    );

    test(
      'debounced command settles unstarted once and never fires after dispose',
      () async {
        final machine = _OnEventDisposeMachine();
        await machine.init();
        final coordViolations = <TemporalViolation>[];
        final coord = CoordinationTemporalObserver.attach(
          machine,
          includeLiveness: true,
          onTemporalViolation: (v, _) => coordViolations.add(v),
        );
        final obs = _OnEventDisposeObserver(machine);
        machine.registerObserver(obs);

        final future = machine.addCompletable(
          const _OnEventDisposeDebouncedEv(),
        );
        await future.timeout(const Duration(seconds: 1));
        await (obs.pendingDispose ?? Future<void>.value()).timeout(
          const Duration(seconds: 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(machine.unstartedReasons, hasLength(1));
        expect(machine.commandExecuted, isFalse);
        expect(coordViolations, isEmpty);
        coord.dispose();
      },
    );
  });
}

final class _AdversarialOracle {
  bool restartEnsureOverlapViolated = false;
  bool debouncedOutcomeViolated = false;
  bool prematureReenteredSettle = false;
  bool selfCancelRanAfterSiblingCancel = false;
  bool throwAfterCompletedViolated = false;
  bool restartableSupersededObserved = false;
  bool debouncedSupersededOrCancelledObserved = false;
  int h1PromoteChainTriggered = 0;
  int reenterSameGroupObserved = 0;
  int siblingCancelObserved = 0;
  int disposeOnCompleteObserved = 0;
}

final class _RestartPlanEv with CompletableEventMixin {
  _RestartPlanEv(this.id);
  final int id;
}

final class _BlockerLaneEv with CompletableEventMixin {
  _BlockerLaneEv(this.tag);
  final String tag;
}

final class _SyncLaneEv with CompletableEventMixin {
  _SyncLaneEv(this.id);
  final int id;
}

final class _QueuedLaneEv with CompletableEventMixin {
  _QueuedLaneEv(this.tag);
  final String tag;
}

final class _SpawnedAsyncLaneEv with CompletableEventMixin {
  _SpawnedAsyncLaneEv(this.tag);
  final String tag;
}

final class _BarrierWatcherEv with CompletableEventMixin {
  _BarrierWatcherEv(this.spawnTag);
  final String spawnTag;
}

final class _DebounceShortEv with CompletableEventMixin {
  _DebounceShortEv(this.id);
  final int id;
}

final class _DebounceLongEv with CompletableEventMixin {
  _DebounceLongEv(this.id);
  final int id;
}

final class _TailMarkerEv with CompletableEventMixin {
  _TailMarkerEv(this.id);
  final int id;
}

final class _GroupMemberEv with CompletableEventMixin {
  _GroupMemberEv(this.tag, {this.isReentered = false});
  final String tag;
  final bool isReentered;
  bool executed = false;
  bool wasCancelled = false;
}

final class _ReplaceGroup1Ev with CompletableEventMixin {
  _ReplaceGroup1Ev(this.tag);
  final String tag;
}

final class _GroupGMemberEv with CompletableEventMixin {
  _GroupGMemberEv(this.tag);
  final String tag;
}

final class _SelfCancelGHEv with CompletableEventMixin {
  _SelfCancelGHEv(this.id);
  final int id;
}

final class _FailChildEv with CompletableEventMixin {
  _FailChildEv(this.id);
  final int id;
}

final class _RecoverMarkerEv with CompletableEventMixin {
  _RecoverMarkerEv(this.id);
  final int id;
}

final class _SyncOkEv with CompletableEventMixin {
  _SyncOkEv(this.id);
  final int id;
}

final class _AfterEnsureTailEv with CompletableEventMixin {
  _AfterEnsureTailEv(this.id);
  final int id;
}

final class _ThrowAfterEv with CompletableEventMixin {
  _ThrowAfterEv(this.id);
  final int id;
}

final class _LaneLWaitTargetEv with CompletableEventMixin {
  _LaneLWaitTargetEv(this.tag);
  final String tag;
}

final class _PostDisposeTailEv with CompletableEventMixin {
  _PostDisposeTailEv(this.id);
  final int id;
}

Future<void> _awaitFuzzOrCancel(
  AsyncFuzzController fuzz,
  String label,
  CancelToken cancelToken, {
  VoidCallback? onCancel,
}) async {
  final task = fuzz.schedule<void>(
    label,
    () {},
    onError: () => StateError('fuzz-err:$label'),
  );
  final race = Completer<void>();
  final detach = cancelToken.addListener(() {
    onCancel?.call();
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

final class _BlockerLaneCmd extends Command<int, _BlockerLaneEv> {
  _BlockerLaneCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _BlockerLaneEv;
  @override
  Future<void> execute(CommandContext<int, _BlockerLaneEv> context) =>
      _awaitFuzzOrCancel(fuzz, context.event.tag, context.cancelToken);
}

final class _SyncLaneCmd extends Command<int, _SyncLaneEv> {
  @override
  Type get eventType => _SyncLaneEv;
  @override
  void execute(CommandContext<int, _SyncLaneEv> context) {
    context.emit(context.event.id);
  }
}

final class _QueuedLaneCmd extends Command<int, _QueuedLaneEv> {
  _QueuedLaneCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _QueuedLaneEv;
  @override
  Future<void> execute(CommandContext<int, _QueuedLaneEv> context) =>
      _awaitFuzzOrCancel(fuzz, context.event.tag, context.cancelToken);
}

final class _SpawnedAsyncLaneCmd extends Command<int, _SpawnedAsyncLaneEv> {
  _SpawnedAsyncLaneCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _SpawnedAsyncLaneEv;
  @override
  Future<void> execute(CommandContext<int, _SpawnedAsyncLaneEv> context) =>
      _awaitFuzzOrCancel(fuzz, context.event.tag, context.cancelToken);
}

final class _BarrierWatcherCmd extends Command<int, _BarrierWatcherEv> {
  _BarrierWatcherCmd(this.machineOf, this.oracle);
  final _AdversarialCoordMachine Function() machineOf;
  final _AdversarialOracle oracle;
  @override
  Type get eventType => _BarrierWatcherEv;
  @override
  void execute(CommandContext<int, _BarrierWatcherEv> context) {
    oracle.h1PromoteChainTriggered++;
    final m = machineOf();
    if (m.isDisposing || m.isDisposed) return;
    m.add(_SpawnedAsyncLaneEv(context.event.spawnTag));
  }
}

final class _DebounceShortCmd extends Command<int, _DebounceShortEv> {
  _DebounceShortCmd(this.executedIds);
  final Set<int> executedIds;
  @override
  Type get eventType => _DebounceShortEv;
  @override
  CommandPolicy get policy =>
      const CommandPolicy.debounceRestartable(Duration(milliseconds: 10));
  @override
  void execute(CommandContext<int, _DebounceShortEv> context) {
    executedIds.add(context.event.id);
  }
}

final class _DebounceLongCmd extends Command<int, _DebounceLongEv> {
  @override
  Type get eventType => _DebounceLongEv;
  @override
  CommandPolicy get policy =>
      const CommandPolicy.debounceRestartable(Duration(seconds: 10));
  @override
  void execute(CommandContext<int, _DebounceLongEv> context) {}
}

final class _TailMarkerCmd extends Command<int, _TailMarkerEv> {
  _TailMarkerCmd(this.executedIds);
  final Set<int> executedIds;
  @override
  Type get eventType => _TailMarkerEv;
  @override
  void execute(CommandContext<int, _TailMarkerEv> context) {
    executedIds.add(context.event.id);
  }
}

final class _GroupMemberCmd extends Command<int, _GroupMemberEv> {
  _GroupMemberCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _GroupMemberEv;
  @override
  Future<void> execute(CommandContext<int, _GroupMemberEv> context) {
    final ev = context.event;
    ev.executed = true;
    return _awaitFuzzOrCancel(
      fuzz,
      ev.tag,
      context.cancelToken,
      onCancel: () => ev.wasCancelled = true,
    );
  }
}

final class _ReplaceGroup1Cmd extends Command<int, _ReplaceGroup1Ev> {
  @override
  Type get eventType => _ReplaceGroup1Ev;
  @override
  void execute(CommandContext<int, _ReplaceGroup1Ev> context) {}
}

final class _GroupGMemberCmd extends Command<int, _GroupGMemberEv> {
  _GroupGMemberCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _GroupGMemberEv;
  @override
  Future<void> execute(CommandContext<int, _GroupGMemberEv> context) =>
      _awaitFuzzOrCancel(fuzz, context.event.tag, context.cancelToken);
}

final class _SelfCancelGHCmd extends Command<int, _SelfCancelGHEv> {
  _SelfCancelGHCmd(this.onExecuted);
  final VoidCallback onExecuted;
  @override
  Type get eventType => _SelfCancelGHEv;
  @override
  void execute(CommandContext<int, _SelfCancelGHEv> context) {
    onExecuted();
  }
}

final class _FailChildCmd extends Command<int, _FailChildEv> {
  @override
  Type get eventType => _FailChildEv;
  @override
  void execute(CommandContext<int, _FailChildEv> context) {
    throw StateError('ensure-child-fail-${context.event.id}');
  }
}

final class _RecoverMarkerCmd extends Command<int, _RecoverMarkerEv> {
  @override
  Type get eventType => _RecoverMarkerEv;
  @override
  void execute(CommandContext<int, _RecoverMarkerEv> context) {}
}

final class _SyncOkCmd extends Command<int, _SyncOkEv> {
  @override
  Type get eventType => _SyncOkEv;
  @override
  void execute(CommandContext<int, _SyncOkEv> context) {}
}

final class _AfterEnsureTailCmd extends Command<int, _AfterEnsureTailEv> {
  @override
  Type get eventType => _AfterEnsureTailEv;
  @override
  void execute(CommandContext<int, _AfterEnsureTailEv> context) {}
}

final class _ThrowAfterCmd extends Command<int, _ThrowAfterEv> {
  @override
  Type get eventType => _ThrowAfterEv;
  @override
  void execute(CommandContext<int, _ThrowAfterEv> context) {}
  @override
  void after(CommandContext<int, _ThrowAfterEv> context) {
    throw StateError('after-throw-${context.event.id}');
  }
}

final class _LaneLWaitTargetCmd extends Command<int, _LaneLWaitTargetEv> {
  _LaneLWaitTargetCmd(this.fuzz);
  final AsyncFuzzController fuzz;
  @override
  Type get eventType => _LaneLWaitTargetEv;
  @override
  Future<void> execute(CommandContext<int, _LaneLWaitTargetEv> context) =>
      _awaitFuzzOrCancel(fuzz, context.event.tag, context.cancelToken);
}

final class _PostDisposeTailCmd extends Command<int, _PostDisposeTailEv> {
  @override
  Type get eventType => _PostDisposeTailEv;
  @override
  void execute(CommandContext<int, _PostDisposeTailEv> context) {}
}

enum _ReentryMode {
  none,
  reenterSameGroup,
  cancelSiblingGroupH,
  disposeOnComplete,
}

final class _AdversarialReentrantObserver implements CommandObserver {
  _AdversarialReentrantObserver(
    this.machineOf,
    this.oracle,
    this.onReenteredSpawn,
  );
  final _AdversarialCoordMachine Function() machineOf;
  final _AdversarialOracle oracle;
  final void Function(_GroupMemberEv ev, Future<void> done) onReenteredSpawn;
  _ReentryMode mode = _ReentryMode.none;
  bool siblingCancelJustFired = false;
  int _counter = 0;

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
  ) {
    if (mode != _ReentryMode.disposeOnComplete ||
        event is! _LaneLWaitTargetEv) {
      return;
    }
    mode = _ReentryMode.none;
    oracle.disposeOnCompleteObserved++;
    final m = machineOf();
    if (m.isDisposing || m.isDisposed || !m.isInitialized) return;
    unawaited(Future<void>.sync(m.dispose));
  }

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
    final activeMode = mode;
    if (activeMode == _ReentryMode.reenterSameGroup &&
        event is _GroupMemberEv &&
        !event.isReentered) {
      mode = _ReentryMode.none;
      oracle.reenterSameGroupObserved++;
      final m = machineOf();
      if (m.isDisposing || m.isDisposed || !m.isInitialized) return;
      final ev = _GroupMemberEv('reentered-${++_counter}', isReentered: true);
      onReenteredSpawn(ev, m.addCompletable(ev));
    } else if (activeMode == _ReentryMode.cancelSiblingGroupH &&
        event is _GroupGMemberEv) {
      mode = _ReentryMode.none;
      oracle.siblingCancelObserved++;
      final m = machineOf();
      if (m.isDisposing || m.isDisposed || !m.isInitialized) return;
      siblingCancelJustFired = true;
      m.cancelGroup(m.groupH);
    }
  }
}

final class _AdversarialCoordMachine extends CommandStateMachine<int, Object> {
  _AdversarialCoordMachine({
    required this.fuzz,
    required this.oracle,
    required this.executedShortDebounceIds,
    required this.executedTailIds,
    required this.observer,
    required this.onSelfCancelExecuted,
  }) : super(initialState: 0, observers: [observer]) {
    onPlan<_RestartPlanEv>(
      (ev) =>
          CommandPlan.awaitEffect<int, Object, void>((ctx) {
            if (activeRestartEnsure > 0) {
              oracle.restartEnsureOverlapViolated = true;
            }
            return fuzz.schedule<void>(
              'rp-body:${ev.id}',
              () {},
              onError: () => StateError('rp-body-err'),
            );
          }).ensure(
            CommandPlan.awaitEffect<int, Object, void>((_) async {
              activeRestartEnsure++;
              try {
                await fuzz.schedule<void>(
                  'rp-ens:${ev.id}',
                  () {},
                  onError: () => StateError('rp-ens-err'),
                );
              } finally {
                activeRestartEnsure--;
              }
            }),
          ),
      policy: const CommandPolicy.restartable(),
    );

    on(_BlockerLaneCmd(fuzz), dispatch: DispatchPolicy.onLane(laneL));
    on(
      _SyncLaneCmd(),
      dispatch:
          DispatchPolicy.cancelGroups([groupSync]) +
          DispatchPolicy.onLane(laneL),
    );
    on(
      _QueuedLaneCmd(fuzz),
      dispatch:
          DispatchPolicy.cancelGroups([groupCancelable]) +
          DispatchPolicy.onLane(laneL),
    );
    on(_SpawnedAsyncLaneCmd(fuzz), dispatch: DispatchPolicy.onLane(laneL));
    on(
      _BarrierWatcherCmd(() => this, oracle),
      dispatch:
          DispatchPolicy.cancelsGroups([groupCancelable]) +
          DispatchPolicy.afterGroups([groupSync]),
    );
    on(
      _DebounceShortCmd(executedShortDebounceIds),
      dispatch: DispatchPolicy.cancelGroups([group1]),
    );
    on(_DebounceLongCmd());
    on(_TailMarkerCmd(executedTailIds));
    on(_GroupMemberCmd(fuzz), dispatch: DispatchPolicy.cancelGroups([group1]));
    on(
      _ReplaceGroup1Cmd(),
      dispatch: DispatchPolicy(cancelAndAwaitGroups: {group1}),
    );
    on(_GroupGMemberCmd(fuzz), dispatch: DispatchPolicy.cancelGroups([groupG]));
    on(
      _SelfCancelGHCmd(onSelfCancelExecuted),
      dispatch:
          DispatchPolicy.cancelGroups([groupG, groupH]) +
          DispatchPolicy.cancelsGroups([groupG]),
    );
    on(_FailChildCmd());
    on(_RecoverMarkerCmd());
    on(_SyncOkCmd());
    on(_AfterEnsureTailCmd());
    on(_ThrowAfterCmd());
    on(_LaneLWaitTargetCmd(fuzz), dispatch: DispatchPolicy.onLane(laneL));
    on(_PostDisposeTailCmd());
  }

  final AsyncFuzzController fuzz;
  final _AdversarialOracle oracle;
  final Set<int> executedShortDebounceIds;
  final Set<int> executedTailIds;
  final _AdversarialReentrantObserver observer;
  final VoidCallback onSelfCancelExecuted;
  final laneL = CommandLane('laneL');
  final groupSync = CancelGroup('groupSync');
  final groupCancelable = CancelGroup('groupCancelable');
  final group1 = CancelGroup('advGroup1');
  final groupG = CancelGroup('advGroupG');
  final groupH = CancelGroup('advGroupH');
  int activeRestartEnsure = 0;
}

final class _AdversarialCoordHarness {
  _AdversarialCoordHarness(this.fuzz, this.coverage, this.oracle) {
    reentrantObserver = _AdversarialReentrantObserver(() => machine, oracle, (
      ev,
      done,
    ) {
      lastReentered = ev;
      if (ev.completer.isCompleted && !ev.wasCancelled && !ev.executed) {
        oracle.prematureReenteredSettle = true;
      }
      pending.add(done);
    });
    machine = _AdversarialCoordMachine(
      fuzz: fuzz,
      oracle: oracle,
      executedShortDebounceIds: executedShortDebounceIds,
      executedTailIds: executedTailIds,
      observer: reentrantObserver,
      onSelfCancelExecuted: () {
        if (reentrantObserver.siblingCancelJustFired) {
          oracle.selfCancelRanAfterSiblingCancel = true;
        }
      },
    )..init();
    coordObserver = CoordinationTemporalObserver.attach(
      machine,
      includeLiveness: true,
    );
  }

  final AsyncFuzzController fuzz;
  final _CoordCoverage coverage;
  final _AdversarialOracle oracle;
  late final _AdversarialReentrantObserver reentrantObserver;
  late final _AdversarialCoordMachine machine;
  late final CoordinationTemporalObserver coordObserver;
  final executedShortDebounceIds = <int>{};
  final executedTailIds = <int>{};
  final planSources = <CancelSource>[];
  final pending = <Future<Object?>>[];
  _GroupMemberEv? lastReentered;
  int activeRestartableDispatches = 0;
  int lastPlanId = 0;
  int nextId = 0;
  bool disposed = false;

  CancelSource? pickActivePlanSource() {
    for (var i = planSources.length - 1; i >= 0; i--) {
      if (!planSources[i].token.isCancelled) return planSources[i];
    }
    return null;
  }

  void checkLastReentered() {
    final reentered = lastReentered;
    lastReentered = null;
    if (reentered != null &&
        reentered.completer.isCompleted &&
        !reentered.wasCancelled &&
        !reentered.executed) {
      oracle.prematureReenteredSettle = true;
    }
  }

  void _drainFuzz() {
    final rng = Random(0);
    var guard = 0;
    while (fuzz.hasPending && guard < 500) {
      unawaited(fuzz.completeRandom(rng));
      guard++;
    }
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    for (final source in List<CancelSource>.of(planSources)) {
      if (!source.token.isCancelled) {
        source.cancel(const ExternalCancelReason('adv_dispose'));
      }
      source.dispose();
    }
    planSources.clear();
    _drainFuzz();
    final pendingFuture = Future.wait<Object?>(
      pending,
    ).catchError((_) => <Object?>[]);
    var pendingDone = false;
    unawaited(pendingFuture.whenComplete(() => pendingDone = true));
    for (var i = 0; i < 80 && (!pendingDone || fuzz.hasPending); i++) {
      _drainFuzz();
      await Future<void>.delayed(Duration.zero);
    }
    await pendingFuture.timeout(const Duration(seconds: 2));
    await Future<void>.sync(
      machine.dispose,
    ).timeout(const Duration(seconds: 2));
    coverage.harvest(coordObserver.monitor.trace);
    coordObserver.dispose();
  }
}

final class _CoordCoverage {
  int waitingCount = 0;
  int replacedCount = 0;
  int ensureStartedCount = 0;
  int ensureCompletedCount = 0;
  int recoverStartedCount = 0;
  int planAbortedCount = 0;
  int laneReleasedCount = 0;

  void harvest(
    List<
      TemporalSnapshot<
        CoordinationTraceState,
        Never,
        CoordinationTraceEvent,
        Never,
        Never
      >
    >
    trace,
  ) {
    for (final snap in trace) {
      final ev = snap.event;
      if (ev == null) continue;
      if (ev is CoordinationRunWaiting) waitingCount++;
      if (ev is CoordinationRunStarted && ev.replacedRunIds.isNotEmpty) {
        replacedCount++;
      }
      if (ev is CoordinationEnsureStarted) ensureStartedCount++;
      if (ev is CoordinationEnsureCompleted) ensureCompletedCount++;
      if (ev is CoordinationRecoverStarted) recoverStartedCount++;
      if (ev is CoordinationPlanAborted) planAbortedCount++;
      if (ev is CoordinationLaneReleased) laneReleasedCount++;
    }
  }
}

final class _LaneAEv with CompletableEventMixin {
  _LaneAEv(this.tag, {this.fail = false});
  final String tag;
  final bool fail;
}

final class _LaneBEv with CompletableEventMixin {
  _LaneBEv(this.tag);
  final String tag;
}

final class _AfterLaneAEv with CompletableEventMixin {
  _AfterLaneAEv(this.tag);
  final String tag;
}

final class _DropWhileEv with CompletableEventMixin {
  _DropWhileEv(this.tag);
  final String tag;
}

final class _AfterGroupEv with CompletableEventMixin {
  _AfterGroupEv(this.tag);
  final String tag;
}

final class _ReplaceG1Ev with CompletableEventMixin {
  _ReplaceG1Ev(this.tag);
  final String tag;
}

final class _RestartBEv with CompletableEventMixin {
  _RestartBEv(this.tag);
  final String tag;
}

final class _DebounceG1Ev with CompletableEventMixin {
  _DebounceG1Ev(this.tag);
  final String tag;
}

final class _MultiPlanEv with CompletableEventMixin {
  _MultiPlanEv(this.plan);
  final CommandPlan<int, Object> plan;
}

final class _FuzzCmd<Ev> extends Command<int, Ev> {
  _FuzzCmd(
    this.fuzz,
    this.label, {
    this.policy = const CommandPolicy.concurrent(),
    this.shouldFail,
  });

  final AsyncFuzzController fuzz;
  final String Function(Ev event) label;
  final bool Function(Ev event)? shouldFail;
  @override
  final CommandPolicy policy;

  @override
  Type get eventType => Ev;

  @override
  Future<void> execute(CommandContext<int, Ev> context) async {
    final ev = context.event;
    final tag = label(ev);
    await fuzz.schedule<void>(tag, () {
      if (shouldFail?.call(ev) ?? false) throw StateError('fail:$tag');
    }, onError: () => StateError('fuzz-err:$tag'));
    if (!context.cancelToken.isCancelled) {
      context.emit((context.currentStateOrNull ?? 0) + 1);
    }
  }
}

final class _MultiCoordMachine extends CommandStateMachine<int, Object> {
  _MultiCoordMachine(this.fuzz) : super(initialState: 0) {
    on(
      _FuzzCmd<_LaneAEv>(fuzz, (e) => e.tag, shouldFail: (e) => e.fail),
      dispatch:
          DispatchPolicy.cancelGroups([group1]) + DispatchPolicy.onLane(laneA),
    );
    on(
      _FuzzCmd<_LaneBEv>(fuzz, (e) => e.tag),
      dispatch:
          DispatchPolicy.cancelGroups([group2]) + DispatchPolicy.onLane(laneB),
    );
    on(
      _FuzzCmd<_AfterLaneAEv>(fuzz, (e) => e.tag),
      dispatch: DispatchPolicy.afterLanes([laneA]),
    );
    on(
      _FuzzCmd<_DropWhileEv>(fuzz, (e) => e.tag),
      dispatch: DispatchPolicy(
        dropWhileLanes: {laneA},
        dropWhileGroups: {group2},
      ),
    );
    on(
      _FuzzCmd<_AfterGroupEv>(fuzz, (e) => e.tag),
      dispatch: DispatchPolicy.afterGroups([group1]),
    );
    on(
      _FuzzCmd<_ReplaceG1Ev>(fuzz, (e) => e.tag),
      dispatch: DispatchPolicy(lane: laneA, cancelAndAwaitGroups: {group1}),
    );
    on(
      _FuzzCmd<_RestartBEv>(
        fuzz,
        (e) => e.tag,
        policy: const CommandPolicy.restartable(),
      ),
      dispatch: DispatchPolicy.onLane(laneB),
    );
    on(
      _FuzzCmd<_DebounceG1Ev>(
        fuzz,
        (e) => e.tag,
        policy: const CommandPolicy.debounceRestartable(
          Duration(milliseconds: 1),
        ),
      ),
      dispatch: DispatchPolicy.cancelGroups([group1]),
    );
    onPlan<_MultiPlanEv>(
      (e) => e.plan,
      childLanes: [laneB],
      dispatch:
          DispatchPolicy.cancelGroups([group1]) + DispatchPolicy.onLane(laneA),
    );
  }

  final AsyncFuzzController fuzz;
  final laneA = CommandLane('laneA');
  final laneB = CommandLane('laneB');
  final group1 = CancelGroup('group1');
  final group2 = CancelGroup('group2');
}

final class _CoordPbtHarness {
  _CoordPbtHarness(this.fuzz, this.coverage) {
    machine = _MultiCoordMachine(fuzz)..init();
    observer = CoordinationTemporalObserver.attach(
      machine,
      includeLiveness: true,
    );
  }

  final AsyncFuzzController fuzz;
  final _CoordCoverage coverage;
  late final _MultiCoordMachine machine;
  late final CoordinationTemporalObserver observer;
  final pending = <Future<Object?>>[];
  int nextId = 0;
  bool disposed = false;

  Future<void> yieldOnce() => Future<void>.delayed(Duration.zero);

  void _drainFuzz() {
    final rng = Random(0);
    var guard = 0;
    while (fuzz.hasPending && guard < 500) {
      fuzz.completeRandom(rng);
      guard++;
    }
  }

  Future<void> disposeMidFlight() async {
    if (disposed) return;
    disposed = true;
    final disposeFuture = Future<void>.sync(machine.dispose);
    var disposeDone = false;
    unawaited(disposeFuture.whenComplete(() => disposeDone = true));
    for (var i = 0; i < 60; i++) {
      _drainFuzz();
      if (disposeDone && !fuzz.hasPending) break;
      await Future<void>.delayed(Duration.zero);
    }
    await disposeFuture.timeout(const Duration(seconds: 2));
    // Ensure any pending non-ensure futures also drain cleanly.
    final pendingFuture = Future.wait<Object?>(
      pending,
    ).catchError((_) => <Object?>[]);
    var pendingDone = false;
    unawaited(pendingFuture.whenComplete(() => pendingDone = true));
    for (var i = 0; i < 60 && !pendingDone; i++) {
      _drainFuzz();
      await Future<void>.delayed(Duration.zero);
    }
    await pendingFuture.timeout(const Duration(seconds: 2));
    coverage.harvest(observer.monitor.trace);
    observer.dispose();
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    // Allow 1ms debounce timers to fire before draining so pending futures
    // never hang waiting on a post-drain fuzz task.
    await Future<void>.delayed(const Duration(milliseconds: 3));
    final pendingFuture = Future.wait<Object?>(
      pending,
    ).catchError((_) => <Object?>[]);
    var pendingDone = false;
    unawaited(pendingFuture.whenComplete(() => pendingDone = true));
    for (var i = 0; i < 80 && (!pendingDone || fuzz.hasPending); i++) {
      _drainFuzz();
      await Future<void>.delayed(Duration.zero);
    }
    await pendingFuture.timeout(const Duration(seconds: 2));
    expect(observer.traceState.laneHolders, isEmpty);
    await machine.dispose();
    coverage.harvest(observer.monitor.trace);
    observer.dispose();
  }
}

final class _FaultyCoordHarness {
  _FaultyCoordHarness() {
    machine = _CoordMachine()..init();
    final spec = buildCoordinationTemporalSpec(machine);
    monitor =
        TemporalMonitor<
          CoordinationTraceState,
          Never,
          CoordinationTraceEvent,
          Never,
          Never
        >(
          name: 'faulty',
          properties: spec.properties,
          maxTraceHistory: spec.maxTraceHistory,
        );
    monitor.onCreate(initialState: state, hasInitialState: true);
  }

  late final _CoordMachine machine;
  late final TemporalMonitor<
    CoordinationTraceState,
    Never,
    CoordinationTraceEvent,
    Never,
    Never
  >
  monitor;
  CoordinationTraceState state = CoordinationTraceState.empty;

  void injectOverlap() {
    for (final id in [1, 2]) {
      final ev = CoordinationLaneAcquired(
        runId: id,
        lane: machine.lane,
        ancestorRunIds: const {},
      );
      state = state.apply(ev);
      monitor.onEvent(ev);
      monitor.onStateChange(state);
    }
  }

  Future<void> dispose() async {
    monitor.disposeMonitor();
    await machine.dispose();
  }
}

sealed class _LanePbtBase with CompletableEventMixin {
  _LanePbtBase(
    this.id, {
    this.token,
    this.behavior = LaneQueueBehavior.enqueue,
    this.onInflightCancel,
    this.onExecute,
  });

  final int id;
  final CancelToken? token;
  final LaneQueueBehavior behavior;
  final VoidCallback? onInflightCancel;
  final VoidCallback? onExecute;
}

final class _LanePbtEv extends _LanePbtBase {
  _LanePbtEv(
    super.id, {
    required this.slot,
    super.behavior,
    super.token,
    super.onInflightCancel,
    super.onExecute,
  });
  final String slot;
}

final class _LanePbtOtherEv extends _LanePbtBase {
  _LanePbtOtherEv(
    super.id, {
    super.behavior,
    super.token,
    super.onInflightCancel,
  });
}

final class _LanePbtDebouncedEv extends _LanePbtBase {
  _LanePbtDebouncedEv(super.id, {super.token});
}

final class _LanePbtCmd<Ev extends _LanePbtBase> extends Command<int, Ev> {
  const _LanePbtCmd(
    this.fuzz, {
    this.policy = const CommandPolicy.concurrent(),
  });

  final AsyncFuzzController fuzz;
  @override
  final CommandPolicy policy;

  @override
  Type get eventType => Ev;

  @override
  Future<void> execute(CommandContext<int, Ev> context) async {
    final ev = context.event;
    ev.onExecute?.call();
    await _awaitFuzzOrCancel(
      fuzz,
      'lq:${ev.id}',
      context.cancelToken,
      onCancel: ev.onInflightCancel,
    );
    if (!context.cancelToken.isCancelled) {
      context.emit(context.currentState + 1);
    }
  }
}

final class _LaneQueuePbtMachine extends CommandStateMachine<int, Object> {
  _LaneQueuePbtMachine(this.fuzz, {required this.onUnstartedEvent})
    : super(initialState: 0) {
    on(_LanePbtCmd<_LanePbtEv>(fuzz), dispatch: DispatchPolicy.onLane(lane));
    on(
      _LanePbtCmd<_LanePbtOtherEv>(fuzz),
      dispatch: DispatchPolicy.onLane(lane),
    );
    on(
      _LanePbtCmd<_LanePbtDebouncedEv>(
        fuzz,
        policy: const CommandPolicy.debounceSequential(
          Duration(milliseconds: 1),
        ),
      ),
    );
  }

  final AsyncFuzzController fuzz;
  final CommandLane lane = CommandLane('pbt.lq.lane');
  final void Function(Object event, UnstartedEventReason reason)
  onUnstartedEvent;

  @override
  CancelToken? eventCancelToken(Object event) =>
      event is _LanePbtBase ? event.token : null;

  @override
  LaneQueueBehavior laneQueueBehavior(Object event) =>
      event is _LanePbtBase ? event.behavior : LaneQueueBehavior.enqueue;

  @override
  void onUnstartedEventSettled(Object event, UnstartedEventReason reason) =>
      onUnstartedEvent(event, reason);
}

final class _LaneQueuePbtHarness {
  _LaneQueuePbtHarness(
    this.fuzz, {
    required this.onDropIfBusy,
    required this.onReplaceQueued,
    required this.onPreStartCancel,
    required this.onReentrantEvict,
  }) {
    machine = _LaneQueuePbtMachine(
      fuzz,
      onUnstartedEvent: (event, reason) {
        if (reason == UnstartedEventReason.policyDropped &&
            event is _LanePbtBase) {
          if (event.behavior == LaneQueueBehavior.dropIfBusy) {
            onDropIfBusy();
          } else {
            onReplaceQueued();
          }
          if (!didReentrantEvict &&
              !machine.isDisposing &&
              !machine.isDisposed) {
            didReentrantEvict = true;
            onReentrantEvict();
            final extra = _LanePbtOtherEv(nextId++);
            trackEvent(extra, machine.addCompletable(extra));
          }
        } else if (reason == UnstartedEventReason.cancelled) {
          onPreStartCancel();
        }
      },
    );
    observer = CoordinationTemporalObserver.attach(
      machine,
      includeLiveness: true,
    );
    machine.init();
  }

  final AsyncFuzzController fuzz;
  final VoidCallback onDropIfBusy;
  final VoidCallback onReplaceQueued;
  final VoidCallback onPreStartCancel;
  final VoidCallback onReentrantEvict;
  late final _LaneQueuePbtMachine machine;
  late final CoordinationTemporalObserver observer;
  final openSources = <CancelSource>[];
  final allSources = <CancelSource>[];
  final trackedEvents = <_LanePbtBase>[];
  final pending = <Future<Object?>>[];
  int nextId = 1;
  bool didReentrantEvict = false;
  bool disposed = false;
  Future<void>? pendingDispose;

  CancelSource newSource() {
    final source = CancelSource();
    openSources.add(source);
    allSources.add(source);
    return source;
  }

  void trackEvent(_LanePbtBase ev, Future<void> future) {
    trackedEvents.add(ev);
    pending.add(future);
  }

  void _drainFuzz() {
    var guard = 0;
    while (fuzz.hasPending && guard++ < 50) {
      fuzz.completeAt(0);
    }
  }

  Future<void> _settleAll() async {
    await Future<void>.delayed(const Duration(milliseconds: 3));
    final all = Future.wait<Object?>(pending).catchError((_) => <Object?>[]);
    var done = false;
    unawaited(all.whenComplete(() => done = true));
    for (var i = 0; i < 80 && (!done || fuzz.hasPending); i++) {
      _drainFuzz();
      await Future<void>.delayed(Duration.zero);
    }
    await all.timeout(const Duration(seconds: 2));
  }

  Future<void> disposeMidFlight() async {
    if (disposed) return;
    disposed = true;
    final disposing = Future<void>.sync(machine.dispose);
    var done = false;
    unawaited(disposing.whenComplete(() => done = true));
    for (var i = 0; i < 60; i++) {
      _drainFuzz();
      if (done && !fuzz.hasPending) break;
      await Future<void>.delayed(Duration.zero);
    }
    await disposing.timeout(const Duration(seconds: 2));
    final all = Future.wait<Object?>(pending).catchError((_) => <Object?>[]);
    var allDone = false;
    unawaited(all.whenComplete(() => allDone = true));
    for (var i = 0; i < 60 && !allDone; i++) {
      _drainFuzz();
      await Future<void>.delayed(Duration.zero);
    }
    await all.timeout(const Duration(seconds: 2));
    for (final ev in trackedEvents) {
      expect(ev.completer.isCompleted, isTrue);
    }
    for (final src in allSources) {
      src.dispose();
    }
    observer.dispose();
  }

  Future<void> dispose() async {
    final inFlightDispose = pendingDispose;
    if (inFlightDispose != null) {
      await inFlightDispose;
      return;
    }
    if (disposed) return;
    disposed = true;
    await _settleAll();
    expect(observer.traceState.laneHolders, isEmpty);
    for (final ev in trackedEvents) {
      expect(ev.completer.isCompleted, isTrue);
    }
    await machine.dispose();
    for (final src in allSources) {
      src.dispose();
    }
    observer.dispose();
  }
}

final class _OnEventDisposeEv {
  const _OnEventDisposeEv();
}

final class _OnEventDisposeDebouncedEv {
  const _OnEventDisposeDebouncedEv();
}

final class _OnEventDisposeCmd extends Command<int, _OnEventDisposeEv> {
  const _OnEventDisposeCmd(this.onExecute);
  final VoidCallback onExecute;

  @override
  Type get eventType => _OnEventDisposeEv;

  @override
  void execute(CommandContext<int, _OnEventDisposeEv> context) {
    onExecute();
    context.emit(context.currentState + 1);
  }
}

final class _OnEventDisposeDebouncedCmd
    extends Command<int, _OnEventDisposeDebouncedEv> {
  const _OnEventDisposeDebouncedCmd(this.onExecute);
  final VoidCallback onExecute;

  @override
  CommandPolicy get policy =>
      const CommandPolicy.debounceRestartable(Duration(milliseconds: 5));

  @override
  Type get eventType => _OnEventDisposeDebouncedEv;

  @override
  void execute(CommandContext<int, _OnEventDisposeDebouncedEv> context) {
    onExecute();
    context.emit(context.currentState + 1);
  }
}

final class _OnEventDisposeMachine extends CommandStateMachine<int, Object> {
  _OnEventDisposeMachine() : super(initialState: 0) {
    on(_OnEventDisposeCmd(() => commandExecuted = true));
    on(_OnEventDisposeDebouncedCmd(() => commandExecuted = true));
  }

  final unstartedReasons = <UnstartedEventReason>[];
  bool commandExecuted = false;

  @override
  void onUnstartedEventSettled(Object event, UnstartedEventReason reason) {
    unstartedReasons.add(reason);
  }
}

final class _OnEventDisposeObserver extends StateMachineObserver {
  _OnEventDisposeObserver(this._machine);
  final _OnEventDisposeMachine _machine;
  Future<void>? pendingDispose;

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {
    pendingDispose ??= Future<void>.sync(_machine.dispose);
  }
}
