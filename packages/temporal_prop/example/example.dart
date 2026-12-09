import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';

typedef _JobState = ({bool busy, int completed});
typedef _JobSpec = TemporalSpec<_JobState, void, String, void, void>;

final _JobSpec _jobSpec =
    (_JobSpec.invariant(
              'CompletedNonNegative',
              holds: (s) => s.state!.completed >= 0,
            ) +
            _JobSpec.transition(
              'MonotonicCompleted',
              (prev, next, _) => next.completed >= prev.completed,
            ) +
            _JobSpec.leadsTo(
              'BusyAlwaysSettles',
              trigger: (s) => s.state?.busy ?? false,
              target: (s) => !(s.state?.busy ?? true),
            ))
        .prefixed('', debugLabel: 'ExampleJobSpec');

TemporalSnapshot<_JobState, void, String, void, void> _projectJob(
  _JobState state, {
  _JobState? prevState,
  String? actionName,
}) => TemporalSnapshot<_JobState, void, String, void, void>(
  stepIndex: prevState == null ? 0 : 1,
  kind: prevState == null
      ? TemporalStepKind.create
      : TemporalStepKind.transition,
  prevState: prevState,
  state: state,
  hasState: true,
  event: actionName,
  status: TemporalTransitionStatus.init,
);

final class _JobHost {
  _JobHost() {
    monitor = _jobSpec.createMonitor(name: 'JobHost')
      ..onCreate(initialState: state);
  }

  late final TemporalMonitor<_JobState, void, String, void, void> monitor;
  bool busy = false;
  int completed = 0;

  _JobState get state => (busy: busy, completed: completed);

  void start() {
    if (busy) return;
    busy = true;
    monitor.onStateChange(state, event: 'Start');
  }

  void finish() {
    if (!busy) return;
    busy = false;
    completed++;
    monitor.onStateChange(state, event: 'Finish');
  }

  void dispose() => monitor.onDispose();
}

Future<void> main() async {
  // 1. Stateless Rose-tree generator property test.
  final additions = forAll(
    Gen.combine2(
      Gen.integer(min: -50, max: 50),
      Gen.integer(min: -50, max: 50),
    ),
    (pair) {
      final (a, b) = pair;
      if (a + b != b + a) {
        throw StateError('Expected commutativity for ($a, $b)');
      }
    },
    runs: 100,
    seed: 2026,
  );
  print('Stateless PBT passed (${additions.runsCompleted} runs).');

  // 2. Explicit-state BFS + Tarjan-SCC verification via TemporalSpecBridge.
  final model = TemporalModel<_JobState>(
    name: 'JobModel',
    initialStates: const [(busy: false, completed: 0)],
    actions: [
      ModelAction<_JobState>(
        name: 'Start',
        guard: (s) => !s.busy,
        step: (s) => [(busy: true, completed: s.completed)],
      ),
      ModelAction<_JobState>(
        name: 'Finish',
        guard: (s) => s.busy,
        step: (s) => [
          (busy: false, completed: s.completed < 2 ? s.completed + 1 : 2),
        ],
      ),
    ],
    fairness: [FairnessConstraint.weakFair('Finish')],
  );
  final mcResult = const ModelChecker().verifyWithSpec(
    model,
    _jobSpec,
    project: _projectJob,
  );
  if (!mcResult.passed) {
    throw StateError(mcResult.formatReport());
  }
  print(
    'ModelChecker passed (${mcResult.statesExplored} states, '
    '${mcResult.transitionsExplored} transitions).',
  );

  // 3. Stateful temporal PBT against the live host and shared spec.
  final report = await temporalPropertyTest<_JobHost>(
    create: (_, _) => _JobHost(),
    actions: [
      PbtAction<_JobHost>.guided(
        name: 'Start',
        guard: (vm) => !vm.busy,
        run: (vm, ctx) {
          vm.start();
          unawaited(
            ctx.fuzz
                .schedule<void>('finishJob', () {})
                .then((_) => vm.finish()),
          );
        },
      ),
    ],
    dispose: (vm) => vm.dispose(),
    runs: 30,
    maxSteps: 12,
    seed: 2026,
    drainBeforeCheck: true,
    checkQuiescence: true,
    requireTriggered: const [
      'CompletedNonNegative',
      'MonotonicCompleted',
      'BusyAlwaysSettles',
    ],
  );
  print(report.formatSummary());
}
