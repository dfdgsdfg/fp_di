// V-T-VR-FM-004: the pure-Dart ModelChecker and TLC agree on every shared
// safety, stuttering, WF, SF, deadlock, constraint, view, symmetry, and witness
// scenario of verification/tla/differential/Differential.tla.
//
// Run: dart run agents/scripts/test_core.dart verification/test
import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import '../evidence.dart';

const _dir = 'verification/tla/differential';
const _module = 'Differential.tla';
const _lockPath = 'verification/toolchain.lock.json';

final class _SymState {
  final int a; // 0 = idle, 1 = busy
  final int b; // 0 = idle, 1 = busy

  const _SymState(this.a, this.b);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SymState && a == other.a && b == other.b;

  @override
  int get hashCode => Object.hash(a, b);

  @override
  String toString() => 'Sym($a,$b)';
}

// ---- BoundedCounter --------------------------------------------------------

TemporalModel<int> _boundedCounter({
  int counterMax = 5,
  bool Function(int state)? stateConstraint,
  bool Function(ModelStepContext<int> step)? actionConstraint,
}) => TemporalModel<int>(
  name: 'BoundedCounter',
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'Inc',
      guard: (s) => s < counterMax,
      step: (s) => s + 1,
    ),
    ModelAction.deterministic(
      name: 'Jump',
      guard: (s) => s == 1,
      step: (_) => 4,
    ),
  ],
  invariants: [TemporalProperty.invariant('LessThan4', (s) => s < 4)],
  stateConstraint: stateConstraint,
  actionConstraint: actionConstraint,
  checkDeadlock: false,
);

// ---- RequestLifecycle ------------------------------------------------------

TemporalModel<String> _requestLifecycle(List<FairnessConstraint> fairness) =>
    TemporalModel<String>(
      name: 'RequestLifecycle',
      initialStates: const ['idle'],
      actions: [
        ModelAction.deterministic(
          name: 'Submit',
          guard: (s) => s == 'idle',
          step: (_) => 'busy',
        ),
        ModelAction.deterministic(
          name: 'Finish',
          guard: (s) => s == 'busy',
          step: (_) => 'idle',
        ),
      ],
      fairness: fairness,
      liveness: [
        TemporalProperty.leadsTo(
          'BusyResolves',
          prop<String>((s) => s == 'busy', label: 'busy'),
          prop<String>((s) => s == 'idle', label: 'idle'),
        ),
      ],
      checkDeadlock: false,
    );

// ---- StrongVsWeakFairness --------------------------------------------------

TemporalModel<String> _oscillator(List<FairnessConstraint> fairness) =>
    TemporalModel<String>(
      name: 'StrongVsWeakFairness',
      initialStates: const ['ready'],
      actions: [
        ModelAction.deterministic(
          name: 'Pause',
          guard: (s) => s == 'ready',
          step: (_) => 'paused',
        ),
        ModelAction.deterministic(
          name: 'Resume',
          guard: (s) => s == 'paused',
          step: (_) => 'ready',
        ),
        ModelAction.deterministic(
          name: 'Complete',
          guard: (s) => s == 'ready',
          step: (_) => 'done',
        ),
      ],
      fairness: fairness,
      liveness: [
        TemporalProperty.eventually(
          'ReachesDone',
          prop<String>((s) => s == 'done', label: 'done'),
        ),
      ],
      checkDeadlock: false,
    );

// ---- RetrySelfLoop (TLA+ <<A>>_s state-changing WF semantics) -------------

TemporalModel<String> _retrySelfLoop() => TemporalModel<String>(
  name: 'RetrySelfLoop',
  initialStates: const ['busy'],
  actions: [
    ModelAction<String>(
      name: 'Retry',
      guard: (s) => s == 'busy',
      step: (_) => const ['busy', 'idle'],
    ),
  ],
  fairness: [FairnessConstraint.weakFair('Retry')],
  liveness: [
    TemporalProperty.eventually(
      'ReachesIdle',
      prop<String>((s) => s == 'idle', label: 'idle'),
    ),
  ],
  checkDeadlock: false,
);

// ---- DeadlockDetected & DeadlockFree ---------------------------------------

TemporalModel<String> _deadlockDetected() => TemporalModel<String>(
  name: 'DeadlockDetected',
  initialStates: const ['init'],
  actions: [
    ModelAction.deterministic(
      name: 'DeadlockAdvance',
      guard: (s) => s == 'init',
      step: (_) => 'stuck',
    ),
  ],
  invariants: [
    TemporalProperty.invariant(
      'DeadlockTypeOK',
      (s) => s == 'init' || s == 'stuck',
    ),
  ],
  checkDeadlock: true,
);

TemporalModel<String> _deadlockFree() => TemporalModel<String>(
  name: 'DeadlockFree',
  initialStates: const ['init'],
  actions: [
    ModelAction.deterministic(
      name: 'TermAdvance',
      guard: (s) => s == 'init',
      step: (_) => 'done',
    ),
  ],
  invariants: [
    TemporalProperty.invariant('TermTypeOK', (s) => s == 'init' || s == 'done'),
  ],
  isTerminalState: (s) => s == 'done',
  checkDeadlock: true,
);

// ---- StateView -------------------------------------------------------------

TemporalModel<(int, int)> _stateViewModel() => TemporalModel<(int, int)>(
  name: 'StateView',
  initialStates: const [(0, 0)],
  actions: [
    ModelAction.deterministic(
      name: 'ViewStep',
      guard: (s) => s.$2 < 3,
      step: (s) => ((s.$1 + 1) % 3, s.$2 + 1),
    ),
  ],
  invariants: [
    TemporalProperty.invariant(
      'ViewTypeOK',
      (s) => s.$1 >= 0 && s.$1 <= 2 && s.$2 >= 0 && s.$2 <= 3,
    ),
  ],
  stateView: (s) => s.$1,
  checkDeadlock: false,
);

// ---- SymmetryReduction -----------------------------------------------------

TemporalModel<_SymState> _symmetryModel() => TemporalModel<_SymState>(
  name: 'SymmetryReduction',
  initialStates: const [_SymState(0, 0)],
  actions: [
    ModelAction.deterministic(
      name: 'ToggleW1',
      step: (s) => _SymState(1 - s.a, s.b),
    ),
    ModelAction.deterministic(
      name: 'ToggleW2',
      step: (s) => _SymState(s.a, 1 - s.b),
    ),
  ],
  invariants: [TemporalProperty.invariant('SymTypeOK', (_) => true)],
  canonicalize: (s) => s.a <= s.b ? s : _SymState(s.b, s.a),
  checkDeadlock: false,
);

TemporalModel<int> _witnessCounter({
  bool Function(int state)? stateConstraint,
  bool Function(ModelStepContext<int> step)? actionConstraint,
}) => TemporalModel<int>(
  name: 'WitnessCounter',
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'WitnessInc',
      guard: (s) => s < 5,
      step: (s) => s + 1,
    ),
  ],
  invariants: [TemporalProperty.invariant('LessThan4', (s) => s < 4)],
  stateConstraint: stateConstraint,
  actionConstraint: actionConstraint,
  checkDeadlock: false,
);

// ---- WitnessReachable ------------------------------------------------------

TemporalModel<int> _witnessModel() => TemporalModel<int>(
  name: 'WitnessReachable',
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'WitnessInc',
      guard: (s) => s < 5,
      step: (s) => s + 1,
    ),
  ],
  invariants: [
    TemporalProperty.invariant('CounterTypeOK', (s) => s >= 0 && s <= 5),
  ],
  witnesses: [
    ModelWitness<int>(name: 'WitnessReached3', predicate: (s) => s == 3),
  ],
  checkDeadlock: false,
);

/// Each scenario of scenarios.json with its Dart model, keyed by name.
final Map<String, ModelCheckResult<Object?> Function()> _dartScenarios = {
  'DiffBoundedCounter': () =>
      const ModelChecker().verify<int>(_boundedCounter()),
  'DiffRequestNoFairness': () =>
      const ModelChecker().verify<String>(_requestLifecycle(const [])),
  'DiffRequestWeakFairness': () => const ModelChecker().verify<String>(
    _requestLifecycle([FairnessConstraint.weakFair('Finish')]),
  ),
  'DiffOscillatorWeakFairness': () => const ModelChecker().verify<String>(
    _oscillator([
      FairnessConstraint.weakFair('Complete'),
      FairnessConstraint.weakFair('Pause'),
      FairnessConstraint.weakFair('Resume'),
    ]),
  ),
  'DiffOscillatorStrongFairness': () => const ModelChecker().verify<String>(
    _oscillator([
      FairnessConstraint.strongFair('Complete'),
      FairnessConstraint.weakFair('Pause'),
      FairnessConstraint.weakFair('Resume'),
    ]),
  ),
  'DiffRetrySelfLoopWeakFairness': () =>
      const ModelChecker().verify<String>(_retrySelfLoop()),
  'DiffDeadlockDetected': () =>
      const ModelChecker().verify<String>(_deadlockDetected()),
  'DiffDeadlockFree': () =>
      const ModelChecker().verify<String>(_deadlockFree()),
  'DiffStateConstraint': () => const ModelChecker().verify<int>(
    _witnessCounter(stateConstraint: (s) => s <= 2),
  ),
  'DiffActionConstraint': () => const ModelChecker().verify<int>(
    _witnessCounter(actionConstraint: (step) => step.prevState < 2),
  ),
  'DiffStateView': () =>
      const ModelChecker().verify<(int, int)>(_stateViewModel()),
  'DiffSymmetryReduction': () =>
      const ModelChecker().verify<_SymState>(_symmetryModel()),
  'DiffWitnessReachable': () =>
      const ModelChecker().verify<int>(_witnessModel()),
};

/// A ModelChecker result in the outcome shape of scenarios.json and `classify`:
/// `'pass'`, `'deadlock'`, `{'invariant': name}`, or `{'temporal': name}`.
Object _verdict(String scenarioName, ModelCheckResult<Object?> result) {
  if (scenarioName == 'DiffWitnessReachable') {
    if (result.passed && result.witnesses.containsKey('WitnessReached3')) {
      return const {'invariant': 'WitnessReached3'};
    }
    throw StateError('Expected WitnessReached3 in $result');
  }
  if (result.passed) return 'pass';
  final name = result.violatedProperty!;
  return switch (result.violationKind) {
    'Invariant' => {'invariant': name},
    'LeadsTo' || 'Eventually' => {'temporal': name},
    'Deadlock' => 'deadlock',
    final kind => throw StateError('Unexpected violation kind $kind'),
  };
}

Map<String, Object?> _manifest() =>
    jsonDecode(File('$_dir/scenarios.json').readAsStringSync())
        as Map<String, Object?>;

Map<String, Object> _expectedOutcomes(Map<String, Object?> manifest) => {
  for (final raw
      in (manifest['scenarios']! as List).cast<Map<String, Object?>>())
    raw['name']! as String: raw['expect']!,
};

/// Why the live TLC group cannot run, or null when it can.
String? _liveSkipReason(File jar) {
  if (!jar.existsSync()) {
    return 'TLC jar missing at ${jar.path}; '
        'run `dart run verification/check.dart --fetch`';
  }
  try {
    final r = Process.runSync('java', ['-version']);
    if (r.exitCode != 0) return 'java -version failed';
  } on ProcessException {
    return 'java is not on PATH';
  }
  return null;
}

void main() {
  final manifest = _manifest();
  final expected = _expectedOutcomes(manifest);

  test('scenarios.json and the Dart models declare the same 13 scenarios', () {
    expect(manifest['module'], _module);
    expect(expected.keys.toSet(), _dartScenarios.keys.toSet());
    expect(expected, hasLength(13));
  });

  test(
    'every Differential cfg pins valid CounterMax and Workers constants',
    () {
      for (final name in expected.keys) {
        final cfg = File('$_dir/$name.cfg').readAsStringSync();
        final constants = section(cfg, 'CONSTANTS');
        expect(
          constants,
          anyOf(contains('CounterMax = 5'), contains('CounterMax = 3')),
          reason: name,
        );
        expect(constants, contains('Workers = {w1, w2}'), reason: name);
      }
    },
  );

  group('ModelChecker matches the TLC outcome in scenarios.json', () {
    for (final entry in _dartScenarios.entries) {
      test(entry.key, () {
        final result = entry.value();
        expect(result.truncated, isFalse, reason: 'bounded, not exhaustive');
        expect(
          _verdict(entry.key, result),
          expected[entry.key],
          reason: '$result',
        );
      });
    }
  });

  group('ModelChecker matches live TLC across all 13 features', () {
    final lock =
        jsonDecode(File(_lockPath).readAsStringSync()) as Map<String, Object?>;
    final jar = File((lock['tlc']! as Map<String, Object?>)['path']! as String);
    final skip = _liveSkipReason(jar);

    for (final entry in _dartScenarios.entries) {
      final name = entry.key;
      test(name, skip: skip ?? false, () async {
        final meta = Directory.systemTemp.createTempSync('tlc_diff_');
        addTearDown(() => meta.deleteSync(recursive: true));
        final run = await Process.run('java', [
          '-XX:+UseParallelGC',
          '-cp',
          jar.absolute.path,
          'tlc2.TLC',
          '-workers',
          '1',
          '-metadir',
          meta.path,
          '-config',
          '$name.cfg',
          _module,
        ], workingDirectory: _dir);
        final log = '${run.stdout}${run.stderr}';
        final cfg = File('$_dir/$name.cfg').readAsStringSync();
        final tlcOutcome = classify(
          log,
          run.exitCode,
          section(cfg, 'PROPERTIES'),
        );
        final dart = entry.value();

        expect(tlcOutcome, isNot('incomplete'), reason: log);
        expect(_verdict(name, dart), tlcOutcome, reason: '$dart\n---\n$log');
        expect(tlcOutcome, expected[name]);

        if (tlcOutcome == 'pass') {
          final distinct = RegExp(
            r'([\d,]+) distinct states found',
          ).allMatches(log).last.group(1)!.replaceAll(',', '');
          if (name == 'DiffStateConstraint' || name == 'DiffActionConstraint') {
            expect(dart.constrained, isTrue);
            expect(
              dart.statesExplored,
              lessThanOrEqualTo(int.parse(distinct)),
              reason: log,
            );
          } else {
            expect(dart.statesExplored, int.parse(distinct), reason: log);
          }
        }
        if (name == 'DiffWitnessReachable') {
          final tlcTraceLen = RegExp(
            r'^State \d+:',
            multiLine: true,
          ).allMatches(log).length;
          expect(
            dart.witnesses['WitnessReached3']!.length,
            tlcTraceLen,
            reason: log,
          );
        }
      });
    }
  });
}
