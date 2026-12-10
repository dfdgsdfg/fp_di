import 'package:temporal_prop/temporal_prop.dart';

typedef _LockState = ({bool locked, int epoch});
typedef _LockSpec = TemporalSpec<_LockState, void, String, void, void>;

final _LockSpec _lockSpec = TemporalSpec.all([
  _LockSpec.invariant('NonNegativeEpoch', holds: (s) => s.state!.epoch >= 0),
  _LockSpec.transition(
    'MonotonicEpoch',
    (prev, next, _) => next.epoch >= prev.epoch,
  ),
  _LockSpec.leadsTo(
    'LockedAlwaysReleases',
    trigger: (s) => s.state!.locked,
    target: (s) => !s.state!.locked,
  ),
]);

TemporalSnapshot<_LockState, void, String, void, void> _projectLock(
  _LockState state, {
  _LockState? prevState,
  String? actionName,
}) => TemporalSnapshot<_LockState, void, String, void, void>(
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

final TemporalModel<_LockState> _lockModel = TemporalModel<_LockState>(
  name: 'EpochLockModel',
  initialStates: const [(locked: false, epoch: 0)],
  actions: [
    ModelAction<_LockState>.deterministic(
      name: 'Acquire',
      guard: (s) => !s.locked && s.epoch < 2,
      step: (s) => (locked: true, epoch: s.epoch + 1),
    ),
    ModelAction<_LockState>.deterministic(
      name: 'Release',
      guard: (s) => s.locked,
      step: (s) => (locked: false, epoch: s.epoch),
    ),
  ],
  fairness: [FairnessConstraint.weakFair('Release')],
).withSpec(_lockSpec, project: _projectLock);

final class _LockHost {
  _LockHost({this.buggyDropEpoch = false}) {
    monitor = _lockSpec.createMonitor(name: 'LockHost')
      ..onCreate(initialState: state);
  }

  final bool buggyDropEpoch;
  late final TemporalMonitor<_LockState, void, String, void, void> monitor;

  bool locked = false;
  int epoch = 0;

  _LockState get state => (locked: locked, epoch: epoch);

  _LockState get abstractState =>
      (locked: locked, epoch: epoch > 2 ? 2 : epoch);

  void acquire() {
    if (locked || epoch >= 2) return;
    locked = true;
    epoch++;
    monitor.onStateChange(state, event: 'Acquire');
  }

  void release() {
    if (!locked) return;
    locked = false;
    if (buggyDropEpoch) {
      epoch--;
    }
    monitor.onStateChange(state, event: 'Release');
  }

  void dispose() {
    if (locked) {
      release();
    }
    monitor.onDispose();
  }
}

TemporalRefinement<_LockHost, _LockState> _buildRefinement({
  bool buggyDropEpoch = false,
}) => TemporalRefinement<_LockHost, _LockState>(
  model: _lockModel,
  create: (_, _) => _LockHost(buggyDropEpoch: buggyDropEpoch),
  abstractOf: (h) => h.abstractState,
  dispose: (h) => h.dispose(),
  actions: {
    'Acquire': PbtAction<_LockHost>.sync(
      'Acquire',
      (h) => h.acquire(),
      guard: (h) => !h.locked && h.epoch < 2,
    ),
    'Release': PbtAction<_LockHost>.sync(
      'Release',
      (h) => h.release(),
      guard: (h) => h.locked,
    ),
  },
);

Future<void> main() async {
  // 1. Model-check the spec lifted via withSpec().
  final mcResult = const ModelChecker().verify(_lockModel);
  if (!mcResult.passed) {
    throw StateError(mcResult.formatReport());
  }
  print(mcResult.formatReport().trimRight());

  // 2. Extract shortest BFS prefixes from the model.
  final prefixes = const ModelChecker().extractShortestPrefixes<_LockState>(
    _lockModel,
    target: (s) => s.epoch >= 1,
    maxPrefixes: 4,
  );
  print('Extracted ${prefixes.length} BFS prefix(es): $prefixes');

  // 3. Check live host refinement against the abstract model.
  final safeRefinement = _buildRefinement();
  final refResult = await runRefinementCheck<_LockHost, _LockState>(
    safeRefinement,
    runs: 30,
    maxSteps: 10,
    seed: 2026,
  );
  if (!refResult.passed) {
    throw StateError('Refinement mismatch: $refResult');
  }
  print(
    'Refinement conformance passed (${refResult.runsCompleted} runs, '
    '${refResult.totalSteps} steps).',
  );

  // 4. Derive a BFS-seeded TemporalGenerator from the refinement.
  final seededGenerator = safeRefinement.toGenerator(
    name: 'SeededEpochLock',
    useBfsPrefixes: true,
    prefixTarget: (s) => s.locked,
    checkQuiescence: false,
    requireTriggered: const [
      'NonNegativeEpoch',
      'MonotonicEpoch',
      'LockedAlwaysReleases',
    ],
  );
  final pbtRun = await runTemporalGenerator(
    seededGenerator,
    runs: 30,
    maxSteps: 10,
    seed: 2026,
    throwOnFailure: true,
  );
  print(pbtRun.report!.formatSummary().trimRight());

  // 5. Serialize and replay a counterexample JSON record on a buggy host.
  final buggyGenerator = _buildRefinement(buggyDropEpoch: true).toGenerator(
    name: 'BuggyEpochLock',
    useBfsPrefixes: true,
    checkQuiescence: false,
  );
  final buggyRun = await runTemporalGenerator(
    buggyGenerator,
    runs: 30,
    maxSteps: 10,
    seed: 2026,
    throwOnFailure: false,
  );
  final jsonText = buggyRun.counterexample?.toJsonString();
  if (buggyRun.passed || jsonText == null) {
    throw StateError('Expected counterexample from buggy host.');
  }
  final parsed = TemporalCounterexampleRecord.fromJsonString(jsonText);
  final replayed = await replayCounterexample(buggyGenerator, parsed);
  if (replayed == null || replayed.propertyName != 'MonotonicEpoch') {
    throw StateError('Expected deterministic replay of MonotonicEpoch.');
  }
  print(
    'Serialized & replayed ${replayed.propertyName} '
    '(${parsed.steps.length} shrunk steps).',
  );
}
