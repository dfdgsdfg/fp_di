import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/verification.dart';
import 'package:temporal_prop/temporal_prop.dart' show runTemporalGenerator;
import 'package:test/test.dart';

final class _AtomicEvent with CompletableEventMixin {
  _AtomicEvent(this.tag);
  final String tag;
}

final class _AtomicCmd extends Command<int, _AtomicEvent> {
  _AtomicCmd(this.fuzz);
  final AsyncFuzzController fuzz;

  @override
  Type get eventType => _AtomicEvent;

  @override
  Future<void> execute(CommandContext<int, _AtomicEvent> context) async {
    final task = fuzz.schedule<void>('atomic:${context.event.tag}', () {});
    final race = Completer<void>();
    final detach = context.cancelToken.addListener(() {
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
    if (!context.cancelToken.isCancelled) {
      context.emit(context.currentState + 1);
    }
  }
}

final class _AtomicMachine extends CommandStateMachine<int, Object>
    with ExternalChannelMixin<int, int, int, Object> {
  _AtomicMachine(this.fuzz) : super(initialState: 0) {
    on(_AtomicCmd(fuzz), cancelGroups: [group]);
  }

  final AsyncFuzzController fuzz;
  final group = CancelGroup('atomic_group');
  int externalSeen = 0;

  @override
  void handleExternalEvent(int event) {
    externalSeen += event;
    emitExternalNotification(externalSeen);
  }
}

final class _AtomicSmHarness {
  _AtomicSmHarness(this.fuzz) {
    machine = _AtomicMachine(fuzz);
    sub = machine.state.stream.listen(seenStates.add);
  }

  final AsyncFuzzController fuzz;
  late final _AtomicMachine machine;
  StreamSubscription<int>? sub;
  final seenStates = <int>[];
  final pending = <Future<Object?>>[];
  final sources = <CancelSource>[];
  int nextId = 0;
  bool armed = false;

  CancelSource? activeSource() {
    for (final source in sources) {
      if (!source.token.isCancelled) return source;
    }
    return null;
  }

  Future<void> dispose() async {
    for (final source in sources) {
      if (!source.token.isCancelled) {
        source.cancel(const ExternalCancelReason('harness_dispose'));
      }
      source.dispose();
    }
    sources.clear();
    await Future<void>.sync(machine.dispose);
    await sub?.cancel();
  }
}

enum _SupPhase { a, b, c }

final class _SupChild extends CommandStateMachine<int, int> {
  _SupChild(this.id, {super.parentCancelToken}) : super(initialState: id);
  final int id;
}

final class _AtomicSupHarness {
  _AtomicSupHarness(this.fuzz) {
    plan = SupervisorPlan<_SupPhase>(
      initial: _SupPhase.a,
      transitions: {
        _SupPhase.a: {_SupPhase.b},
        _SupPhase.b: {_SupPhase.c, _SupPhase.a},
        _SupPhase.c: {_SupPhase.a},
      },
    );
    source = StateMachinePlanKeySource<_SupPhase>(plan: plan);
    supervisor = StateMachineSupervisor<_SupPhase, int, int>.fromSignal(
      keySignal: source.keySignal,
      plan: plan,
      create: (key, token) =>
          _SupChild(key.index + 1, parentCancelToken: token),
    );
  }

  final AsyncFuzzController fuzz;
  late final SupervisorPlan<_SupPhase> plan;
  late final StateMachinePlanKeySource<_SupPhase> source;
  late final StateMachineSupervisor<_SupPhase, int, int> supervisor;
  final pending = <Future<Object?>>[];
  int errorCount = 0;

  Future<void> dispose() async {
    await Future.wait(pending);
    await Future<void>.sync(supervisor.dispose);
    source.dispose();
  }
}

void main() {
  test('StateMachinePbtActions and FuzzPbtActions cover every atomic builder '
      'with guards and classifications', () async {
    final actions = <PbtAction<_AtomicSmHarness>>[
      StateMachinePbtActions.init<_AtomicSmHarness, int, Object>(
        weight: 4,
        classification: 'init',
        machineOf: (h) => h.machine,
      ),
      StateMachinePbtActions.dispatch<_AtomicSmHarness, int, Object>(
        name: 'dispatch_event',
        weight: 3,
        classification: 'dispatch',
        machineOf: (h) => h.machine,
        buildEvent: (h, _) => _AtomicEvent('e${h.nextId++}'),
        onPending: (h, _, future) => h.pending.add(future),
      ),
      StateMachinePbtActions.runPlan<_AtomicSmHarness, int, Object>(
        name: 'run_plan',
        weight: 3,
        classification: 'plan',
        machineOf: (h) => h.machine,
        createCancelSource: (h, _) {
          final source = CancelSource();
          h.sources.add(source);
          return source;
        },
        buildPlan: (h, _) =>
            CommandPlan<int, Object>.dispatch(_AtomicEvent('p${h.nextId++}')),
        onStarted: (h, future, _) => h.pending.add(future),
      ),
      StateMachinePbtActions.cancelGroup<_AtomicSmHarness, int, Object>(
        weight: 2,
        classification: 'cancel_group',
        machineOf: (h) => h.machine,
        groupOf: (h, _) => h.machine.group,
      ),
      StateMachinePbtActions.cancelToken<_AtomicSmHarness>(
        weight: 2,
        classification: 'cancel_token',
        guard: (h) => h.activeSource() != null,
        selectSource: (h, _) => h.activeSource(),
      ),
      StateMachinePbtActions.externalEvent<_AtomicSmHarness, int>(
        name: 'ext_event',
        weight: 2,
        classification: 'ext',
        sinkOf: (h) => h.machine,
        buildEvent: (_, ctx) => ctx.rng.nextInt(5) + 1,
      ),
      StateMachinePbtActions.pauseSubscription<_AtomicSmHarness>(
        weight: 2,
        subscriptionOf: (h) => h.sub,
      ),
      StateMachinePbtActions.resumeSubscription<_AtomicSmHarness>(
        weight: 2,
        subscriptionOf: (h) => h.sub,
      ),
      StateMachinePbtActions.cancelSubscription<_AtomicSmHarness>(
        weight: 1,
        subscriptionOf: (h) => h.sub,
        onAfter: (h) => h.sub = null,
      ),
      FuzzPbtActions.armToggle<_AtomicSmHarness, bool>(
        name: 'arm_flag',
        weight: 2,
        classification: 'arm',
        modeOf: (_, _) => true,
        apply: (h, value) => h.armed = value,
      ),
      FuzzPbtActions.completeOne<_AtomicSmHarness>(
        weight: 4,
        fuzzOf: (h) => h.fuzz,
        yieldMicrotask: false,
      ),
      FuzzPbtActions.completeAllPending<_AtomicSmHarness>(
        weight: 2,
        fuzzOf: (h) => h.fuzz,
      ),
      StateMachinePbtActions.dispose<_AtomicSmHarness>(
        weight: 1,
        classification: 'dispose',
        targetOf: (h) => h.machine,
      ),
    ];

    List<int> prefix(List<String> names) => [
      for (final name in names) actions.indexWhere((a) => a.name == name),
    ];

    final generator = TemporalGenerator<_AtomicSmHarness>(
      name: 'AtomicSmActionsTest',
      create: (_, fuzz) => _AtomicSmHarness(fuzz),
      dispose: (h) => h.dispose(),
      actions: actions,
      initialPrefixes: [
        prefix([
          'init',
          'dispatch_event',
          'run_plan',
          'pause_subscription',
          'resume_subscription',
          'cancel_token',
          'cancel_group',
          'ext_event',
          'arm_flag',
          'complete_one_fuzz',
          'drain_fuzz',
          'cancel_subscription',
          'dispose',
        ]),
      ],
    );

    final result = await runTemporalGenerator(
      generator,
      runs: 15,
      maxSteps: 16,
      seed: 42,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
    expect(
      result.report!.classifications.keys,
      containsAll([
        'init',
        'dispatch',
        'plan',
        'cancel_group',
        'cancel_token',
        'ext',
        'arm',
        'dispose',
      ]),
    );
  });

  test('SupervisorPbtActions cover init, transitionTo, tryTransitionTo, '
      'reboot, resync, mutateKeySource, and batchCoalesceKeySource', () async {
    final actions = <PbtAction<_AtomicSupHarness>>[
      SupervisorPbtActions.init<_AtomicSupHarness, _SupPhase, int, int>(
        weight: 3,
        supervisorOf: (h) => h.supervisor,
        onPending: (h, future) => h.pending.add(future),
      ),
      SupervisorPbtActions.transitionTo<_AtomicSupHarness, _SupPhase, int, int>(
        name: 'transition_strict',
        weight: 2,
        supervisorOf: (h) => h.supervisor,
        guard: (h) =>
            h.supervisor.isInitialized &&
            h.plan.targetsOf(h.supervisor.currentKey).isNotEmpty,
        targetOf: (h, ctx) {
          final choices = h.plan.targetsOf(h.supervisor.currentKey).toList();
          return choices[ctx.rng.nextInt(choices.length)];
        },
        onPending: (h, _, future) => h.pending.add(future),
        onError: (h, _, _) => h.errorCount++,
      ),
      SupervisorPbtActions.transitionTo<_AtomicSupHarness, _SupPhase, int, int>(
        name: 'transition_try',
        weight: 2,
        useTry: true,
        supervisorOf: (h) => h.supervisor,
        targetOf: (_, ctx) =>
            _SupPhase.values[ctx.rng.nextInt(_SupPhase.values.length)],
        onPending: (h, _, future) => h.pending.add(future),
      ),
      SupervisorPbtActions.reboot<_AtomicSupHarness, _SupPhase, int, int>(
        weight: 2,
        supervisorOf: (h) => h.supervisor,
        onPending: (h, future) => h.pending.add(future),
      ),
      SupervisorPbtActions.resync<_AtomicSupHarness, _SupPhase, int, int>(
        weight: 2,
        supervisorOf: (h) => h.supervisor,
        onPending: (h, future) => h.pending.add(future),
      ),
      SupervisorPbtActions.mutateKeySource<_AtomicSupHarness, _SupPhase>(
        weight: 2,
        sourceOf: (h) => h.source,
      ),
      SupervisorPbtActions.batchCoalesceKeySource<_AtomicSupHarness, _SupPhase>(
        weight: 2,
        sourceOf: (h) => h.source,
        guard: (h) => h.source.currentKey == _SupPhase.a,
        stepsOf: (_, _) => const [_SupPhase.b, _SupPhase.c],
      ),
    ];

    List<int> prefix(List<String> names) => [
      for (final name in names) actions.indexWhere((a) => a.name == name),
    ];

    final generator = TemporalGenerator<_AtomicSupHarness>(
      name: 'AtomicSupActionsTest',
      create: (_, fuzz) => _AtomicSupHarness(fuzz),
      dispose: (h) => h.dispose(),
      actions: actions,
      initialPrefixes: [
        prefix([
          'supervisor_init',
          'transition_strict',
          'transition_try',
          'supervisor_reboot',
          'batch_coalesce_key_signal',
          'supervisor_resync',
          'mutate_key_signal',
        ]),
      ],
    );

    final result = await runTemporalGenerator(
      generator,
      runs: 12,
      maxSteps: 10,
      seed: 7,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    final stats = result.report!.actionStats;
    for (final action in actions) {
      expect(stats[action.name]?.executed, greaterThan(0), reason: action.name);
    }
  });
}
