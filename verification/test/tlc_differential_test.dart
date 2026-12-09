// V-T-VR-FM-004: the pure-Dart ModelChecker and TLC agree on every shared
// safety, stuttering, WF, and SF scenario of
// verification/tla/differential/Differential.tla.
//
// Run: dart run agents/scripts/test_core.dart verification/test
//
// The Dart models below build the same state graphs as the TLA+ module, with
// the same action names, fairness, and property names. The first group
// compares ModelChecker verdicts with the expected TLC outcomes in
// scenarios.json. The second group runs the pinned TLC jar live and compares
// its classified outcome with ModelChecker directly; it is skipped, visibly,
// only when the jar or Java is absent. Run
// `dart run verification/check.dart --fetch` to install the jar.
import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import '../evidence.dart';

const _dir = 'verification/tla/differential';
const _module = 'Differential.tla';
const _lockPath = 'verification/toolchain.lock.json';

/// `CounterMax` in every Differential cfg.
const _counterMax = 5;

// ---- BoundedCounter --------------------------------------------------------

TemporalModel<int> _boundedCounter() => TemporalModel<int>(
  name: 'BoundedCounter',
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'Inc',
      guard: (s) => s < _counterMax,
      step: (s) => s + 1,
    ),
    ModelAction.deterministic(
      name: 'Jump',
      guard: (s) => s == 1,
      step: (_) => 4,
    ),
  ],
  invariants: [TemporalProperty.invariant('LessThan4', (s) => s < 4)],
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
};

/// A ModelChecker result in the outcome shape of scenarios.json and
/// `classify`: `'pass'`, `{'invariant': name}`, or `{'temporal': name}`.
Object _verdict(ModelCheckResult<Object?> result) {
  if (result.passed) return 'pass';
  final name = result.violatedProperty!;
  return switch (result.violationKind) {
    'Invariant' => {'invariant': name},
    'LeadsTo' || 'Eventually' => {'temporal': name},
    final kind => throw StateError('Unexpected violation kind $kind'),
  };
}

Map<String, Object?> _manifest() =>
    jsonDecode(File('$_dir/scenarios.json').readAsStringSync())
        as Map<String, Object?>;

Map<String, Object> _expectedOutcomes(Map<String, Object?> manifest) {
  return {
    for (final raw
        in (manifest['scenarios']! as List).cast<Map<String, Object?>>())
      raw['name']! as String: raw['expect']!,
  };
}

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

  test('scenarios.json and the Dart models declare the same scenarios', () {
    expect(manifest['module'], _module);
    expect(expected.keys.toSet(), _dartScenarios.keys.toSet());
    expect(expected, hasLength(6));
  });

  test('every Differential cfg pins the bound the Dart models use', () {
    for (final name in expected.keys) {
      final cfg = File('$_dir/$name.cfg').readAsStringSync();
      expect(section(cfg, 'CONSTANTS'), ['CounterMax = $_counterMax']);
    }
  });

  group('ModelChecker matches the TLC outcome in scenarios.json', () {
    for (final entry in _dartScenarios.entries) {
      test(entry.key, () {
        final result = entry.value();
        expect(result.truncated, isFalse, reason: 'bounded, not exhaustive');
        expect(_verdict(result), expected[entry.key], reason: '$result');
      });
    }
  });

  group('ModelChecker matches live TLC', () {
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
        expect(_verdict(dart), tlcOutcome, reason: '$dart\n---\n$log');
        expect(tlcOutcome, expected[name]);

        // A passing check explores the whole graph, so both tools must
        // agree on the number of distinct states as well.
        if (tlcOutcome == 'pass') {
          final distinct = RegExp(
            r'([\d,]+) distinct states found',
          ).allMatches(log).last.group(1)!.replaceAll(',', '');
          expect(dart.statesExplored, int.parse(distinct), reason: log);
        }
      });
    }
  });
}
