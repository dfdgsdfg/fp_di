import 'dart:async';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:test/test.dart';

final class _StepEvent with CompletableEventMixin {
  _StepEvent(this.tag, {this.failWith});

  final String tag;
  final Error? failWith;
}

final class _DropEvent with CompletableEventMixin {
  _DropEvent(this.tag, {this.gate});
  final String tag;
  final Completer<void>? gate;
}

final class _SameLaneChild with CompletableEventMixin {
  _SameLaneChild(this.tag);
  final String tag;
}

final class _CrossLaneChildA with CompletableEventMixin {
  _CrossLaneChildA(this.tag);
  final String tag;
}

final class _CrossLaneChildB with CompletableEventMixin {
  _CrossLaneChildB(this.tag);
  final String tag;
}

final class _RunPlanEvent with CompletableEventMixin {
  _RunPlanEvent(this.plan);
  final CommandPlan<String, Object> plan;
}

final class _StepCmd extends Command<String, _StepEvent> {
  _StepCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _StepEvent;

  @override
  Future<void> execute(CommandContext<String, _StepEvent> context) async {
    final ev = context.event;
    log.add('exec:${ev.tag}');
    final failWith = ev.failWith;
    if (failWith != null) throw failWith;
  }

  @override
  Future<void> after(CommandContext<String, _StepEvent> context) async {
    log.add('after-enter:${context.event.tag}');
    log.add('after-exit:${context.event.tag}');
  }
}

final class _DropCmd extends Command<String, _DropEvent> {
  _DropCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _DropEvent;

  @override
  EventPolicy get policy => const EventPolicy.droppable();

  @override
  Future<void> execute(CommandContext<String, _DropEvent> context) async {
    log.add('drop-exec:${context.event.tag}');
    final gate = context.event.gate;
    if (gate != null) await gate.future;
  }
}

final class _UnregisteredEvent {}

final class _PlanTestMachine extends CommandStateMachine<String, Object> {
  _PlanTestMachine({
    ExecutionLane? mainLane,
    ExecutionLane? otherLane,
    CancelGroup? group,
    List<ExecutionLane> childLanes = const [],
  }) : mainLane = mainLane ?? ExecutionLane('main'),
       otherLane = otherLane ?? ExecutionLane('other'),
       group = group ?? CancelGroup('session'),
       super(initialState: 'init') {
    on(
      _StepCmd(log),
      cancelGroups: [this.group],
      coordination: CommandCoordination.onLane(this.mainLane),
    );
    on(_DropCmd(log));
    on(
      _SimpleCmd<_SameLaneChild>(log, (e) => 'same:${e.tag}'),
      coordination: CommandCoordination.onLane(this.mainLane),
    );
    on(
      _SimpleCmd<_CrossLaneChildA>(log, (e) => 'laneA:${e.tag}'),
      coordination: CommandCoordination.onLane(this.mainLane),
    );
    on(
      _SimpleCmd<_CrossLaneChildB>(log, (e) => 'laneB:${e.tag}'),
      coordination: CommandCoordination.onLane(this.otherLane),
    );
    onPlan<_RunPlanEvent>(
      (e) => e.plan,
      cancelGroups: [this.group],
      coordination: CommandCoordination.onLane(this.mainLane),
      childLanes: childLanes,
    );
  }

  final ExecutionLane mainLane;
  final ExecutionLane otherLane;
  final CancelGroup group;
  final log = <String>[];
  final errors = <Object>[];
  bool disposedFlag = false;

  @override
  void onError(Object error, StackTrace stackTrace) {
    errors.add(error);
  }

  @override
  void onDispose() {
    disposedFlag = true;
    log.add('onDispose');
  }
}

final class _SimpleCmd<Ev> extends Command<String, Ev> {
  _SimpleCmd(this.log, this.label);
  final List<String> log;
  final String Function(Ev event) label;

  @override
  Type get eventType => Ev;

  @override
  void execute(CommandContext<String, Ev> context) {
    log.add(label(context.event));
  }
}

final class _DropWhileSelfMachine extends CommandStateMachine<String, Object> {
  _DropWhileSelfMachine() : super(initialState: 'init') {
    on(
      _SimpleCmd<_SameLaneChild>(log, (e) => 'self:${e.tag}'),
      coordination: CommandCoordination(lane: lane, dropWhileLanes: {lane}),
    );
    onPlan<_RunPlanEvent>(
      (e) => e.plan,
      coordination: CommandCoordination.onLane(lane),
    );
  }

  final lane = ExecutionLane('self-drop');
  final log = <String>[];
}

final class _CyclicPlanMachine extends CommandStateMachine<String, Object> {
  _CyclicPlanMachine() : super(initialState: 'init') {
    final laneA = ExecutionLane('A');
    final laneB = ExecutionLane('B');
    onPlan<_RunPlanEvent>(
      (e) => e.plan,
      coordination: CommandCoordination.onLane(laneA),
      childLanes: [laneB],
    );
    on(
      _SimpleCmd<_CrossLaneChildB>(<String>[], (e) => e.tag),
      coordination: CommandCoordination(lane: laneB, afterLanes: {laneA}),
    );
  }
}

final class _SyncObserver implements StateMachineObserver {
  _SyncObserver(this.log);
  final List<String> log;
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
  void onDispose(StateMachine<dynamic, dynamic> sm) =>
      log.add('observer.onDispose');
}

void main() {
  group('V-T-SM-ORD-005 CommandPlan AST, monoid, and selective laws', () {
    test('sequence flattens nested sequences and strips empty nodes', () {
      final d1 = CommandPlan<String, Object>.dispatch(_StepEvent('1'));
      final d2 = CommandPlan<String, Object>.dispatch(_StepEvent('2'));
      final d3 = CommandPlan<String, Object>.dispatch(_StepEvent('3'));
      final empty = CommandPlan<String, Object>.empty();

      expect(empty.then(d1), same(d1));
      expect(d1.then(empty), same(d1));
      expect(
        CommandPlan<String, Object>.sequence([empty, empty]),
        isA<EmptyCommandPlan<String, Object>>(),
      );

      final assoc =
          (d1.then(d2)).then(d3) as SequenceCommandPlan<String, Object>;
      expect(assoc.steps, [d1, d2, d3]);
    });

    test(
      'CommandPlan.when exposes both subtrees and evaluates only chosen one',
      () async {
        final machine = _PlanTestMachine();
        await machine.init();
        var predicates = 0;
        final thenSub = CommandPlan<String, Object>.dispatch(
          _SameLaneChild('then'),
        );
        final elseSub = CommandPlan<String, Object>.dispatch(
          _SameLaneChild('else'),
        );
        final whenNode =
            CommandPlan<String, Object>.when(
                  (ctx) {
                    predicates++;
                    return ctx.currentState == 'init';
                  },
                  thenPlan: thenSub,
                  elsePlan: elseSub,
                )
                as WhenCommandPlan<String, Object>;

        expect(whenNode.thenPlan, same(thenSub));
        expect(whenNode.elsePlan, same(elseSub));

        final outcome = await machine.runPlan(whenNode);
        expect(outcome, PlanOutcome.completed);
        expect(predicates, 1);
        expect(machine.log, ['same:then']);

        await machine.dispose();
      },
    );

    test(
      'guard=false, PlanDropBehavior.abort/continuePlan, and unregistered event',
      () async {
        final machine = _PlanTestMachine();
        await machine.init();
        var tailEvaluated = false;

        final guarded = CommandPlan<String, Object>.guard((_) => false).then(
          CommandPlan.branch((_) {
            tailEvaluated = true;
            return CommandPlan.dispatch(_SameLaneChild('never'));
          }),
        );
        expect(await machine.runPlan(guarded), PlanOutcome.dropped);
        expect(tailEvaluated, isFalse);

        // Fill droppable command slot.
        final hold = Completer<void>();
        final firstDrop = machine.addCompletable(
          _DropEvent('first', gate: hold),
        );
        await Future<void>.delayed(Duration.zero);

        final aborted = CommandPlan<String, Object>.dispatch(
          _DropEvent('second'),
          onDrop: PlanDropBehavior.abort,
        ).then(CommandPlan.dispatch(_SameLaneChild('tail')));
        expect(await machine.runPlan(aborted), PlanOutcome.dropped);
        expect(machine.log, isNot(contains('same:tail')));

        final continued = CommandPlan<String, Object>.dispatch(
          _DropEvent('third'),
          onDrop: PlanDropBehavior.continuePlan,
        ).then(CommandPlan.dispatch(_SameLaneChild('after-drop')));
        expect(await machine.runPlan(continued), PlanOutcome.completed);
        expect(machine.log, contains('same:after-drop'));

        hold.complete();
        await firstDrop;

        // Unregistered event fails cleanly with StateError.
        final bad = CommandPlan<String, Object>.dispatch(_UnregisteredEvent());
        expect(await machine.runPlan(bad), PlanOutcome.failed);
        expect(machine.errors.last, isA<StateError>());

        await machine.dispose();
      },
    );

    test('recover catches domain failures but never cancelled, dropped, or '
        'TemporalViolation', () async {
      final machine = _PlanTestMachine();
      await machine.init();
      var recoverCalled = false;

      final recovered =
          CommandPlan<String, Object>.dispatch(
            _StepEvent('fail', failWith: StateError('boom')),
          ).recover((error, _, _) {
            recoverCalled = true;
            return CommandPlan.dispatch(_SameLaneChild('fallback'));
          });
      expect(await machine.runPlan(recovered), PlanOutcome.completed);
      expect(recoverCalled, isTrue);
      expect(machine.log, contains('same:fallback'));

      // Dropped is absorbing across recover.
      recoverCalled = false;
      final dropped = CommandPlan<String, Object>.guard((_) => false).recover((
        _,
        _,
        _,
      ) {
        recoverCalled = true;
        return const CommandPlan.empty();
      });
      expect(await machine.runPlan(dropped), PlanOutcome.dropped);
      expect(recoverCalled, isFalse);

      // Cancelled is absorbing across recover.
      recoverCalled = false;
      final cancelSource = CancelSource();
      final effectGate = Completer<void>();
      var onCancelFired = false;
      final cancelledPlan =
          CommandPlan.awaitEffect<String, Object, void>(
            (_) => effectGate.future,
            onCancel: () => onCancelFired = true,
          ).recover((_, _, _) {
            recoverCalled = true;
            return const CommandPlan.empty();
          });
      final future = machine.runPlan(
        cancelledPlan,
        cancelToken: cancelSource.token,
      );
      await Future<void>.delayed(Duration.zero);
      cancelSource.cancel(const ExternalCancelReason('abort'));
      expect(await future, PlanOutcome.cancelled);
      expect(onCancelFired, isTrue);
      expect(recoverCalled, isFalse);
      effectGate.complete();

      // TemporalViolation bypasses recover and ensure absorption.
      recoverCalled = false;
      final violationPlan =
          CommandPlan<String, Object>.branch(
            (_) => throw TemporalViolation(
              monitorName: 'test',
              propertyName: 'p',
              propertyKind: 'Always',
              formulaDescription: 'f',
              reason: 'invariant broken',
              stepIndex: 0,
              formattedTrace: const [],
            ),
          ).recover((_, _, _) {
            recoverCalled = true;
            return const CommandPlan.empty();
          });
      await expectLater(
        () => machine.runPlan(violationPlan),
        throwsA(isA<TemporalViolation>()),
      );
      expect(recoverCalled, isFalse);

      await machine.dispose();
    });

    test('ensure runs uninterruptible cleanup LIFO before dispose and '
        'replacements', () async {
      final log = <String>[];
      final obs = _SyncObserver(log);
      final machine = _PlanTestMachine();
      await machine.init();
      machine.registerObserver(obs);

      final bodyGate = Completer<void>();
      final innerCleanupGate = Completer<void>();
      final outerCleanupGate = Completer<void>();

      final plan = CommandPlan<String, Object>.ensure(
        CommandPlan.ensure(
          CommandPlan.awaitEffect<String, Object, void>(
            (_) => bodyGate.future,
            onCancel: () => machine.log.add('body.onCancel'),
          ),
          CommandPlan.awaitEffect<String, Object, void>((_) async {
            machine.log.add('inner.cleanup.start');
            await innerCleanupGate.future;
            machine.log.add('inner.cleanup.end');
          }),
        ),
        CommandPlan.awaitEffect<String, Object, void>((_) async {
          machine.log.add('outer.cleanup.start');
          await outerCleanupGate.future;
          machine.log.add('outer.cleanup.end');
        }),
      );

      final runFuture = machine.runPlan(
        plan,
        cancelGroups: [machine.group],
        coordination: CommandCoordination.onLane(machine.mainLane),
      );
      await Future<void>.delayed(Duration.zero);

      final disposeFuture = machine.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(machine.isDisposing, isTrue);
      expect(machine.isDisposed, isFalse);
      expect(log, isEmpty);

      innerCleanupGate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(machine.isDisposed, isFalse);

      outerCleanupGate.complete();
      await disposeFuture;
      final outcome = await runFuture;
      expect(outcome, PlanOutcome.cancelled);
      expect(machine.isDisposed, isTrue);
      expect(machine.log, [
        'body.onCancel',
        'inner.cleanup.start',
        'inner.cleanup.end',
        'outer.cleanup.start',
        'outer.cleanup.end',
        'onDispose',
      ]);
      expect(log, ['observer.onDispose']);
      bodyGate.complete();
    });

    test('ancestorRunIds prevents same-lane deadlock and self-drop', () async {
      final machine = _DropWhileSelfMachine();
      await machine.init();
      final outcome = await machine.runPlan(
        CommandPlan.dispatch(_SameLaneChild('nested')),
        coordination: CommandCoordination.onLane(machine.lane),
      );
      expect(outcome, PlanOutcome.completed);
      expect(machine.log, ['self:nested']);
      await machine.dispose();
    });

    test('init rejects static cross-lane cycles declared via childLanes', () {
      final machine = _CyclicPlanMachine();
      expect(machine.init, throwsA(isA<StateError>()));
    });

    test(
      'cancelAndAwaitGroups waits for ensure cleanup before replacement starts',
      () async {
        final machine = _PlanTestMachine();
        await machine.init();
        final bodyGate = Completer<void>();
        final ensureGate = Completer<void>();
        final planFuture = machine.runPlan(
          CommandPlan.awaitEffect<String, Object, void>(
            (_) => bodyGate.future,
            onCancel: () => machine.log.add('plan.onCancel'),
          ).ensure(
            CommandPlan.awaitEffect<String, Object, void>((_) async {
              machine.log.add('ensure.start');
              await ensureGate.future;
              machine.log.add('ensure.end');
            }),
          ),
          cancelGroups: [machine.group],
        );
        await Future<void>.delayed(Duration.zero);

        final replacementFuture = machine.runPlan(
          CommandPlan.dispatch(_SameLaneChild('replacement')),
          coordination: CommandCoordination.cancelAndAwaitGroups([
            machine.group,
          ]),
        );
        await Future<void>.delayed(Duration.zero);
        expect(machine.log, ['plan.onCancel', 'ensure.start']);
        expect(machine.log, isNot(contains('same:replacement')));

        ensureGate.complete();
        expect(await planFuture, PlanOutcome.cancelled);
        expect(await replacementFuture, PlanOutcome.completed);
        expect(machine.log, [
          'plan.onCancel',
          'ensure.start',
          'ensure.end',
          'same:replacement',
        ]);
        bodyGate.complete();
        await machine.dispose();
      },
    );

    test('async TemporalViolation inside ensure cleanup bypasses absorption '
        'and does not wedge dispose', () async {
      final machine = _PlanTestMachine();
      await machine.init();
      final cleanupGate = Completer<void>();
      final plan = CommandPlan<String, Object>.empty().ensure(
        CommandPlan.awaitEffect<String, Object, void>((_) async {
          await cleanupGate.future;
          throw TemporalViolation(
            monitorName: 'test',
            propertyName: 'ensure_prop',
            propertyKind: 'Always',
            formulaDescription: 'f',
            reason: 'async ensure violation',
            stepIndex: 1,
            formattedTrace: const [],
          );
        }),
      );
      final runFuture = machine.runPlan(plan);
      await Future<void>.delayed(Duration.zero);
      final disposeFuture = machine.dispose();
      cleanupGate.complete();

      await expectLater(runFuture, throwsA(isA<TemporalViolation>()));
      await disposeFuture;
      expect(machine.isDisposed, isTrue);
    });

    test(
      '60-seed generative AST laws: monoid identity, associativity, '
      'left-zero short-circuiting, and nested ensure/recover semantics',
      () async {
        final machine = _PlanTestMachine();
        await machine.init();

        CommandPlan<String, Object> buildRandomPlan(
          Random rng,
          List<String> trace,
          int depth,
        ) {
          if (depth <= 0) {
            final pick = rng.nextInt(5);
            return switch (pick) {
              0 => const CommandPlan.empty(),
              1 => CommandPlan.awaitEffect<String, Object, void>(
                (_) => trace.add('ok'),
              ),
              2 => CommandPlan.guard((_) {
                trace.add('guard-false');
                return false;
              }),
              3 => CommandPlan.awaitEffect<String, Object, void>((_) {
                trace.add('fail');
                throw StateError('gen-fail');
              }),
              _ => CommandPlan.dispatch(_SameLaneChild('d')),
            };
          }
          final kind = rng.nextInt(4);
          return switch (kind) {
            0 => buildRandomPlan(
              rng,
              trace,
              depth - 1,
            ).then(buildRandomPlan(rng, trace, depth - 1)),
            1 => CommandPlan.when(
              (_) => rng.nextBool(),
              thenPlan: buildRandomPlan(rng, trace, depth - 1),
              elsePlan: buildRandomPlan(rng, trace, depth - 1),
            ),
            2 => buildRandomPlan(rng, trace, depth - 1).recover(
              (_, _, _) => CommandPlan.awaitEffect<String, Object, void>(
                (_) => trace.add('rec'),
              ),
            ),
            _ => buildRandomPlan(rng, trace, depth - 1).ensure(
              CommandPlan.awaitEffect<String, Object, void>(
                (_) => trace.add('ens'),
              ),
            ),
          };
        }

        for (var seed = 0; seed < 60; seed++) {
          final logL = <String>[];
          final logR = <String>[];
          final logId1 = <String>[];
          final logId2 = <String>[];

          // Monoid identity.
          final p1 = buildRandomPlan(Random(seed), logId1, 2);
          final p2 = buildRandomPlan(Random(seed), logId2, 2);
          final outBase = await machine.runPlan(p1);
          final outLeft = await machine.runPlan(
            const CommandPlan<String, Object>.empty().then(p2),
          );
          expect(outLeft, outBase, reason: 'left identity seed=$seed');
          expect(logId2, logId1, reason: 'left identity log seed=$seed');

          final logId3 = <String>[];
          final p3 = buildRandomPlan(Random(seed), logId3, 2);
          final outRight = await machine.runPlan(
            p3.then(const CommandPlan.empty()),
          );
          expect(outRight, outBase, reason: 'right identity seed=$seed');
          expect(logId3, logId1, reason: 'right identity log seed=$seed');

          // Associativity: (a >> b) >> c == a >> (b >> c).
          final rngL = Random(seed + 100);
          final aL = buildRandomPlan(rngL, logL, 1);
          final bL = buildRandomPlan(rngL, logL, 1);
          final cL = buildRandomPlan(rngL, logL, 1);
          final rngR = Random(seed + 100);
          final aR = buildRandomPlan(rngR, logR, 1);
          final bR = buildRandomPlan(rngR, logR, 1);
          final cR = buildRandomPlan(rngR, logR, 1);
          final outL = await machine.runPlan((aL.then(bL)).then(cL));
          final outR = await machine.runPlan(aR.then(bR.then(cR)));
          expect(outL, outR, reason: 'assoc outcome seed=$seed');
          expect(logL, logR, reason: 'assoc log seed=$seed');

          // Left-zero short-circuiting.
          var tailRan = false;
          final abortPrefix = seed.isEven
              ? CommandPlan<String, Object>.guard((_) => false)
              : CommandPlan.awaitEffect<String, Object, void>(
                  (_) => throw StateError('lz-$seed'),
                );
          final lzOut = await machine.runPlan(
            abortPrefix.then(
              CommandPlan.branch((_) {
                tailRan = true;
                return const CommandPlan.empty();
              }),
            ),
          );
          expect(lzOut, isNot(PlanOutcome.completed));
          expect(tailRan, isFalse, reason: 'left-zero tail seed=$seed');
        }

        // Cleanup failure upgrades completed -> failed, preserves failed,
        // and nested recover inside cleanup catches cleanup errors.
        final upgrade = await machine.runPlan(
          const CommandPlan<String, Object>.empty().ensure(
            CommandPlan.awaitEffect<String, Object, void>(
              (_) => throw StateError('cleanup-boom'),
            ),
          ),
        );
        expect(upgrade, PlanOutcome.failed);

        final recoveredCleanup = await machine.runPlan(
          const CommandPlan<String, Object>.empty().ensure(
            CommandPlan.awaitEffect<String, Object, void>(
              (_) => throw StateError('cleanup-caught'),
            ).recover((_, _, _) => const CommandPlan.empty()),
          ),
        );
        expect(recoveredCleanup, PlanOutcome.completed);

        final cancelPreserved = CancelSource();
        final gate = Completer<void>();
        final cancelRun = machine.runPlan(
          CommandPlan.awaitEffect<String, Object, void>(
            (_) => gate.future,
          ).ensure(
            CommandPlan.awaitEffect<String, Object, void>(
              (_) => throw StateError('cleanup-during-cancel'),
            ),
          ),
          cancelToken: cancelPreserved.token,
        );
        await Future<void>.delayed(Duration.zero);
        cancelPreserved.cancel(const ExternalCancelReason('keep-cancelled'));
        expect(await cancelRun, PlanOutcome.cancelled);
        gate.complete();

        await machine.dispose();
      },
    );

    test('restartable lane-free onPlan awaits active ensure cleanup including '
        'nested child ensure and triple burst (H2/F-03)', () async {
      final log = <String>[];
      final bodyGates = <int, Completer<void>>{};
      final cleanupGates = <int, Completer<void>>{};
      final host = CommandStateMachineTestHost(
        configure: (self) {
          self.onPlan<_RestartEnsureEv>(
            (ev) =>
                CommandPlan.awaitEffect<String, Object, void>(
                  (_) async {
                    log.add('body-start:${ev.id}');
                    await bodyGates[ev.id]!.future;
                    log.add('body-end:${ev.id}');
                  },
                  onCancel: () {
                    log.add('cancel:${ev.id}');
                    if (!bodyGates[ev.id]!.isCompleted) {
                      bodyGates[ev.id]!.complete();
                    }
                  },
                ).ensure(
                  CommandPlan.awaitEffect<String, Object, void>((_) async {
                    log.add('cleanup-start:${ev.id}');
                    await cleanupGates[ev.id]!.future;
                    log.add('cleanup-end:${ev.id}');
                  }),
                ),
            policy: const EventPolicy.restartable(),
          );
        },
      );
      final observer = CoordinationTemporalObserver.attach(host);
      await host.init();

      bodyGates[1] = Completer<void>();
      cleanupGates[1] = Completer<void>();
      bodyGates[2] = Completer<void>();
      cleanupGates[2] = Completer<void>();
      bodyGates[3] = Completer<void>();
      cleanupGates[3] = Completer<void>();

      final f1 = host.addCompletable(_RestartEnsureEv(1));
      await Future<void>.delayed(Duration.zero);
      expect(log, ['body-start:1']);

      final f2 = host.addCompletable(_RestartEnsureEv(2));
      final f3 = host.addCompletable(_RestartEnsureEv(3));
      await Future<void>.delayed(Duration.zero);
      // Run 2 was superseded by Run 3 while waiting on Run 1's ensure;
      // Run 3 must not start until Run 1's cleanup finishes.
      expect(log, contains('cleanup-start:1'));
      expect(log, isNot(contains('body-start:2')));
      expect(log, isNot(contains('body-start:3')));

      cleanupGates[1]!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(
        log.indexOf('cleanup-end:1'),
        lessThan(log.indexOf('body-start:3')),
      );
      expect(log, isNot(contains('body-start:2')));

      bodyGates[3]!.complete();
      cleanupGates[3]!.complete();
      await Future.wait([f1, f2, f3]);

      expect(observer.traceState.cleanupBeforeStartViolated, isFalse);
      expect(observer.traceState.ensureBeforeReplacementViolated, isFalse);
      observer.dispose();
      await host.dispose();
    });

    test('debounced CommandPlan.dispatch returns cancelled when superseded and '
        'cancels timer on parentPlanToken cancel (H3/M4/F-07)', () async {
      final log = <String>[];
      final searchStarted = Completer<void>();
      final searchGate = Completer<void>();
      final host = CommandStateMachineTestHost(
        configure: (self) {
          self.on(_DebouncedRestartableCmd(log, searchStarted, searchGate));
        },
      );
      await host.init();

      // Part A: external add() supersedes debounced child -> cancelled, tail
      // skipped.
      var tailRan = false;
      final planA = host.runPlan(
        const CommandPlan<String, Object>.dispatch(_DebouncedEv('a')).then(
          CommandPlan.branch((_) {
            tailRan = true;
            return const CommandPlan.empty();
          }),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      host.add(_DebouncedEv('b'));
      expect(await planA, PlanOutcome.cancelled);
      expect(tailRan, isFalse);

      // Wait for 'b' to start running.
      await searchStarted.future.timeout(const Duration(seconds: 2));
      expect(log, ['start:b']);

      // Part B: cancelling parent plan during debounce does not supersede 'b'.
      final cancelSource = CancelSource();
      final planB = host.runPlan(
        const CommandPlan<String, Object>.dispatch(_DebouncedEv('c')),
        cancelToken: cancelSource.token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      cancelSource.cancel(const ExternalCancelReason('abort-debounce'));
      expect(
        await planB.timeout(const Duration(milliseconds: 200)),
        PlanOutcome.cancelled,
      );
      // Wait past debounce window to ensure late timer cannot cancel 'b'.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(log, ['start:b']);

      searchGate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(log, ['start:b', 'done:b']);
      cancelSource.dispose();
      await host.dispose();
    });

    test('re-entrant dispose in onCommandComplete settles deferred barrier '
        'runPlan without hanging (F-06)', () async {
      final lane1 = ExecutionLane('l1');
      final lane2 = ExecutionLane('l2');
      final gateA = Completer<void>();
      var disposeOnce = false;
      late final CommandStateMachineTestHost host;
      host = CommandStateMachineTestHost(
        configure: (self) {
          self.on(
            _AsyncBarrierTriggerCmd(gateA),
            coordination: CommandCoordination.onLane(lane1),
          );
          self.registerObserver(
            _DisposeOnCompleteObserver(() {
              if (!disposeOnce) {
                disposeOnce = true;
                final disposing = host.dispose();
                if (disposing is Future<void>) unawaited(disposing);
              }
            }),
          );
        },
      );
      await host.init();

      final runA = host.addCompletable(_BarrierTriggerEv());
      final deferredPlan = host.runPlan(
        const CommandPlan.empty(),
        coordination:
            CommandCoordination.onLane(lane2) +
            CommandCoordination.afterLanes([lane1]),
      );

      gateA.complete();
      await runA;
      expect(
        await deferredPlan.timeout(const Duration(seconds: 2)),
        PlanOutcome.cancelled,
      );
      expect(host.isDisposed, isTrue);
    });

    test('after()-only failure fails CommandPlan.dispatch and dropped ensure '
        'cleanup reports StateError (L5)', () async {
      final errors = <Object>[];
      final gate = Completer<void>();
      final host = CommandStateMachineTestHost(
        configure: (self) {
          self.on(_AfterFailCmd());
          self.on(_DroppableCleanupCmd(gate));
          self.registerObserver(_ErrorCollectorObserver(errors.add));
        },
      );
      await host.init();

      final afterFailOutcome = await host.runPlan(
        CommandPlan<String, Object>.dispatch(_AfterFailEv()),
      );
      expect(afterFailOutcome, PlanOutcome.failed);

      // Start the droppable command so ensure cleanup dispatch gets dropped.
      final runningDrop = host.addCompletable(_DroppableCleanupEv());
      await Future<void>.delayed(Duration.zero);
      errors.clear();
      final ensureDropOutcome = await host.runPlan(
        const CommandPlan<String, Object>.empty().ensure(
          CommandPlan<String, Object>.dispatch(_DroppableCleanupEv()),
        ),
      );
      expect(ensureDropOutcome, PlanOutcome.completed);
      expect(errors.whereType<StateError>(), isNotEmpty);

      gate.complete();
      await runningDrop;
      await host.dispose();
    });

    test('CommandPlan.dispatch settles CompletableEvent and nested '
        'DelegatableEvent completers across all outcomes', () async {
      final order = <String>[];
      final lane = ExecutionLane('plan-settle');
      final dropGate = Completer<void>();
      final holdGate = Completer<void>();
      final machine = _CompletablePlanMachine(
        lane: lane,
        onUnstarted: (event, reason) {
          final target = event is CompletableEvent
              ? event
              : (event is DelegatableEvent && event.event is CompletableEvent
                    ? event.event as CompletableEvent
                    : null);
          if (target != null) {
            expect(
              target.completer.isCompleted,
              isFalse,
              reason: 'onUnstartedEventSettled must precede completer',
            );
          }
          order.add('${event.runtimeType}:${reason.name}');
        },
      );
      await machine.init();

      // 1. Normal completion (plain and DelegatableEvent-wrapped).
      final okStep = _StepEvent('ok');
      final wrappedInner = _StepEvent('wrapped-ok');
      final wrappedOk = _DelegatedPlanChild(wrappedInner);
      expect(
        await machine.runPlan(
          CommandPlan<String, Object>.dispatch(
            okStep,
          ).then(CommandPlan.dispatch(wrappedOk)),
        ),
        PlanOutcome.completed,
      );
      expect(okStep.completer.isCompleted, isTrue);
      expect(wrappedInner.completer.isCompleted, isTrue);

      // 2. Command failure.
      final failStep = _StepEvent('fail', failWith: StateError('boom'));
      expect(
        await machine.runPlan(CommandPlan.dispatch(failStep)),
        PlanOutcome.failed,
      );
      expect(failStep.completer.isCompleted, isTrue);

      // 3. Droppable drop (hook fires strictly before completer completes).
      final runningDrop = _DropEvent('busy', gate: dropGate);
      final runningFuture = machine.addCompletable(runningDrop);
      await Future<void>.delayed(Duration.zero);
      final dropped = _DropEvent('dropped');
      final droppedDone = dropped.completer.future.then(
        (_) => order.add('completer:dropped'),
      );
      expect(
        await machine.runPlan(CommandPlan.dispatch(dropped)),
        PlanOutcome.dropped,
      );
      await droppedDone;
      expect(
        order.indexOf('_DropEvent:policyDropped'),
        lessThan(order.indexOf('completer:dropped')),
      );
      dropGate.complete();
      await runningFuture;

      // 4a. parentPlanToken cancelled mid-plan leaves unreached sequence node
      // untouched while a branch-returned dispatch entering _executeDispatch
      // with a cancelled token settles its completer.
      final preCancelled = _StepEvent('pre-cancelled');
      final seqCancel = CancelSource();
      addTearDown(seqCancel.dispose);
      expect(
        await machine.runPlan(
          CommandPlan<String, Object>.branch((_) {
            seqCancel.cancel(const ExternalCancelReason('mid-plan'));
            return const CommandPlan.empty();
          }).then(CommandPlan.dispatch(preCancelled)),
          cancelToken: seqCancel.token,
        ),
        PlanOutcome.cancelled,
      );
      expect(preCancelled.completer.isCompleted, isFalse);

      final directCancelSource = CancelSource();
      addTearDown(directCancelSource.dispose);
      final directCancelled = _StepEvent('direct-cancelled');
      expect(
        await machine.runPlan(
          CommandPlan<String, Object>.branch((_) {
            directCancelSource.cancel(const ExternalCancelReason('now'));
            return CommandPlan.dispatch(directCancelled);
          }),
          cancelToken: directCancelSource.token,
        ),
        PlanOutcome.cancelled,
      );
      expect(directCancelled.completer.isCompleted, isTrue);

      // 4b. Debounced supersede and debounced cancel via parentPlanToken.
      final db1 = _CompletableDebouncedEv('db1');
      final db2 = _CompletableDebouncedEv('db2');
      final dbCancel1 = CancelSource();
      final dbCancel2 = CancelSource();
      addTearDown(dbCancel1.dispose);
      addTearDown(dbCancel2.dispose);
      final dbPlan1 = machine.runPlan(
        CommandPlan.dispatch(db1),
        cancelToken: dbCancel1.token,
      );
      final dbPlan2 = machine.runPlan(
        CommandPlan.dispatch(db2),
        cancelToken: dbCancel2.token,
      );
      expect(await dbPlan1, PlanOutcome.cancelled);
      expect(db1.completer.isCompleted, isTrue);
      dbCancel2.cancel(const ExternalCancelReason('stop-db2'));
      expect(await dbPlan2, PlanOutcome.cancelled);
      expect(db2.completer.isCompleted, isTrue);

      // 5. Unhandled (unregistered) plain and wrapped child events.
      final unhandled = _CompletableUnhandledEv();
      final unhandledInner = _CompletableUnhandledEv();
      expect(
        await machine.runPlan(CommandPlan.dispatch(unhandled)),
        PlanOutcome.failed,
      );
      expect(unhandled.completer.isCompleted, isTrue);
      expect(
        await machine.runPlan(
          CommandPlan.dispatch(_DelegatedPlanChild(unhandledInner)),
        ),
        PlanOutcome.failed,
      );
      expect(unhandledInner.completer.isCompleted, isTrue);

      // 4c. Queued on lane during dispose() + 6. ensure cleanup dispatch.
      final holder = _HoldLaneEv(holdGate);
      final holderFuture = machine.addCompletable(holder);
      await Future<void>.delayed(Duration.zero);
      final queuedStep = _StepEvent('queued');
      final queuedPlan = machine.runPlan(CommandPlan.dispatch(queuedStep));
      final ensureCleanup = _StepEvent('ensure-cleanup');
      final ensurePlan = machine.runPlan(
        CommandPlan.awaitEffect<String, Object, void>(
          (_) => Completer<void>().future,
        ).ensure(CommandPlan.dispatch(ensureCleanup)),
      );
      await Future<void>.delayed(Duration.zero);
      final disposing = Future<void>.sync(machine.dispose);
      holdGate.complete();
      await Future.wait([holderFuture, queuedPlan, ensurePlan, disposing]);
      expect(queuedStep.completer.isCompleted, isTrue);
      expect(ensureCleanup.completer.isCompleted, isTrue);
    });
  });
}

final class _AfterFailEv {}

final class _AfterFailCmd extends Command<String, _AfterFailEv> {
  @override
  Type get eventType => _AfterFailEv;
  @override
  void execute(CommandContext<String, _AfterFailEv> context) {}
  @override
  void after(CommandContext<String, _AfterFailEv> context) =>
      throw StateError('after-only-boom');
}

final class _DroppableCleanupEv with CompletableEventMixin {}

final class _DroppableCleanupCmd extends Command<String, _DroppableCleanupEv> {
  _DroppableCleanupCmd(this.gate);
  final Completer<void> gate;
  @override
  Type get eventType => _DroppableCleanupEv;
  @override
  EventPolicy get policy => const EventPolicy.droppable();
  @override
  Future<void> execute(CommandContext<String, _DroppableCleanupEv> context) =>
      gate.future;
}

final class _ErrorCollectorObserver with StateMachineObserver {
  _ErrorCollectorObserver(this.onErr);
  final void Function(Object error) onErr;
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => onErr(error);
}

final class _RestartEnsureEv with CompletableEventMixin {
  _RestartEnsureEv(this.id);
  final int id;
}

final class _DebouncedEv {
  const _DebouncedEv(this.tag);
  final String tag;
}

final class _DebouncedRestartableCmd extends Command<String, _DebouncedEv> {
  _DebouncedRestartableCmd(this.log, this.started, this.gate);
  final List<String> log;
  final Completer<void> started;
  final Completer<void> gate;

  @override
  Type get eventType => _DebouncedEv;

  @override
  EventPolicy get policy =>
      const EventPolicy.debounceRestartable(Duration(milliseconds: 80));

  @override
  Future<void> execute(CommandContext<String, _DebouncedEv> context) async {
    log.add('start:${context.event.tag}');
    if (!started.isCompleted) started.complete();
    await gate.future;
    if (!context.cancelToken.isCancelled) {
      log.add('done:${context.event.tag}');
    }
  }
}

final class _BarrierTriggerEv with CompletableEventMixin {}

final class _AsyncBarrierTriggerCmd extends Command<String, _BarrierTriggerEv> {
  _AsyncBarrierTriggerCmd(this.gate);
  final Completer<void> gate;

  @override
  Type get eventType => _BarrierTriggerEv;

  @override
  Future<void> execute(
    CommandContext<String, _BarrierTriggerEv> context,
  ) async {
    await gate.future;
  }
}

final class _DisposeOnCompleteObserver
    with StateMachineObserver, CommandObserver {
  _DisposeOnCompleteObserver(this.onComplete);
  final VoidCallback onComplete;

  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => onComplete();
}

final class CommandStateMachineTestHost
    extends CommandStateMachine<String, Object> {
  CommandStateMachineTestHost({
    required void Function(CommandStateMachineTestHost self) configure,
  }) : super(initialState: 'init') {
    configure(this);
  }
}

final class _DelegatedPlanChild implements DelegatableEvent<Object> {
  const _DelegatedPlanChild(this.event);
  @override
  final Object event;
}

final class _CompletableDebouncedEv with CompletableEventMixin {
  _CompletableDebouncedEv(this.tag);
  final String tag;
}

final class _CompletableDebouncedCmd
    extends Command<String, _CompletableDebouncedEv> {
  const _CompletableDebouncedCmd();
  @override
  Type get eventType => _CompletableDebouncedEv;
  @override
  EventPolicy get policy =>
      const EventPolicy.debounceSequential(Duration(milliseconds: 80));
  @override
  void execute(CommandContext<String, _CompletableDebouncedEv> context) {}
}

final class _CompletableUnhandledEv with CompletableEventMixin {}

final class _HoldLaneEv with CompletableEventMixin {
  _HoldLaneEv(this.gate);
  final Completer<void> gate;
}

final class _HoldLaneCmd extends Command<String, _HoldLaneEv> {
  const _HoldLaneCmd();
  @override
  Type get eventType => _HoldLaneEv;
  @override
  Future<void> execute(CommandContext<String, _HoldLaneEv> context) =>
      context.event.gate.future;
}

final class _CompletablePlanMachine
    extends CommandStateMachine<String, Object> {
  _CompletablePlanMachine({
    required ExecutionLane lane,
    required this.onUnstarted,
  }) : super(initialState: 'init') {
    on(_StepCmd(<String>[]), coordination: CommandCoordination.onLane(lane));
    on(_DropCmd(<String>[]));
    on(const _CompletableDebouncedCmd());
    on(const _HoldLaneCmd(), coordination: CommandCoordination.onLane(lane));
  }

  final void Function(Object event, UnstartedEventReason reason) onUnstarted;

  @override
  void onUnstartedEventSettled(Object event, UnstartedEventReason reason) {
    onUnstarted(event, reason);
  }
}
