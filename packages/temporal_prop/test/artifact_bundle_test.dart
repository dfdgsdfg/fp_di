import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

typedef _Spec = TemporalSpec<int, void, String, void, void>;

final class _CounterVM with TemporalHostMixin<int, void, String, void, void> {
  final bool allowNegative;
  int value = 0;

  _CounterVM({this.allowNegative = false}) {
    initTemporalMonitor(initialState: value);
  }

  @override
  _Spec get temporalSpec => _Spec.invariant(
    'NonNegativeCount',
    when: (s) => (s.state ?? 0) != 0,
    holds: (s) => (s.state ?? 0) >= 0,
  );

  void inc() {
    value++;
    recordTemporal((m) => m.onStateChange(value, event: 'Inc'));
  }

  void dec() {
    if (!allowNegative && value == 0) return;
    value--;
    recordTemporal((m) => m.onStateChange(value, event: 'Dec'));
  }

  void dispose() => disposeTemporalMonitor();
}

TemporalGenerator<_CounterVM> _buildSafeParallelGenerator() =>
    TemporalGenerator<_CounterVM>(
      name: 'ParallelSafeCounter',
      create: (_, _) => _CounterVM(),
      actions: [
        PbtAction.sync('Inc', (vm) => vm.inc()),
        PbtAction.sync('Dec', (vm) => vm.dec(), guard: (vm) => vm.value > 0),
      ],
      dispose: (vm) => vm.dispose(),
      requireTriggered: const ['NonNegativeCount'],
    );

TemporalModel<int> _buildSafeModel() => TemporalModel<int>(
  name: 'SafeBoundedCounter',
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'Inc',
      guard: (s) => s < 3,
      step: (s) => s + 1,
    ),
    ModelAction.deterministic(
      name: 'Dec',
      guard: (s) => s > 0,
      step: (s) => s - 1,
    ),
  ],
  invariants: [
    TemporalProperty.invariant<int>('NonNegative', (s) => s >= 0 && s <= 3),
  ],
);

TemporalModel<int> _buildBuggyModel() => TemporalModel<int>(
  name: 'BuggyCounterModel',
  initialStates: const [0],
  actions: [ModelAction.deterministic(name: 'Dec', step: (s) => s - 1)],
  invariants: [TemporalProperty.invariant<int>('NonNegative', (s) => s >= 0)],
);

String _resolvePackageRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (File('${dir.path}/bin/temporal_hunt.dart').existsSync() &&
        File('${dir.path}/pubspec.yaml').existsSync()) {
      return dir.path;
    }
    final nested = Directory('${dir.path}/packages/temporal_prop');
    if (File('${nested.path}/bin/temporal_hunt.dart').existsSync() &&
        File('${nested.path}/pubspec.yaml').existsSync()) {
      return nested.path;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('Unable to locate temporal_prop package root');
    }
    dir = parent;
  }
}

void main() {
  test('default artifact path sits under gitignored build/temporal_prop', () {
    expect(defaultTemporalArtifactRoot, 'build/temporal_prop');
    expect(
      temporalArtifactPathFor('Checkout Flow (Seed 1)!'),
      'build/temporal_prop/checkout_flow_seed_1',
    );
  });

  test(
    'TemporalArtifactBundle formats manifest, report, CSVs, and counterexample',
    () {
      final bundle = TemporalArtifactBundle.fromReportJson(
        <String, Object?>{
          'generatorName': 'StreamSession',
          'status': 'violation',
          'seed': 42,
          'runsCompleted': 3,
          'totalSteps': 9,
          'temporalCoverage': <String, Object?>{
            'Rule, "One"': <String, Object?>{
              'evaluations': 10,
              'triggers': 4,
              'resolutions': 3,
              'violations': 1,
              'vacuous': false,
            },
          },
          'actionStats': <String, Object?>{
            'Emit': <String, Object?>{
              'attempts': 5,
              'executed': 4,
              'guardBlocked': 1,
            },
          },
          'counterexample': <String, Object?>{
            'propertyName': 'Rule, "One"',
            'reason': 'failed invariant',
            'originalStepCount': 5,
            'shrunkStepCount': 1,
            'minimalSteps': <Object?>[],
          },
        },
        startedAt: DateTime.utc(2026, 12, 10, 12),
        completedAt: DateTime.utc(2026, 12, 10, 12, 0, 1),
        provenance: const {'sdk': '3.x', 'os': 'macos'},
      );

      expect(
        bundle.manifest.schemaVersion,
        TemporalArtifactManifest.currentSchemaVersion,
      );
      expect(bundle.manifest.status, 'violation');
      expect(bundle.manifest.provenance['sdk'], '3.x');
      expect(
        bundle.manifest.files,
        equals([
          'counterexample.json',
          'manifest.json',
          'properties.csv',
          'report.json',
          'report.md',
        ]),
      );

      expect(bundle.propertiesCsv, contains('"Rule, ""One""",10,4,3,1,false'));
      expect(bundle.transitionsCsv, isNull);
      expect(bundle.counterexampleJson, isNotNull);
      expect(bundle.reportMarkdown, contains('## Property Coverage'));
      expect(bundle.reportMarkdown, contains('## Counterexample'));
    },
  );

  test(
    'runTemporalGenerator writes standard artifact bundle on pass & failure',
    () async {
      final tmp = await Directory.systemTemp.createTemp('tp_artifact_runner_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final passingGen = TemporalGenerator<_CounterVM>(
        name: 'SafeCounter',
        create: (_, _) => _CounterVM(),
        actions: [
          PbtAction.sync('Inc', (vm) => vm.inc()),
          PbtAction.sync('Dec', (vm) => vm.dec(), guard: (vm) => vm.value > 0),
        ],
        dispose: (vm) => vm.dispose(),
        requireTriggered: const ['NonNegativeCount'],
      );
      final passDir = '${tmp.path}/pass';
      final passRes = await runTemporalGenerator(
        passingGen,
        runs: 4,
        maxSteps: 6,
        seed: 11,
        artifactDir: passDir,
      );
      expect(passRes.passed, isTrue);
      expect(File('$passDir/manifest.json').existsSync(), isTrue);
      expect(File('$passDir/report.json').existsSync(), isTrue);
      expect(File('$passDir/report.md').existsSync(), isTrue);
      expect(File('$passDir/properties.csv').existsSync(), isTrue);
      expect(File('$passDir/counterexample.json').existsSync(), isFalse);

      final failingGen = TemporalGenerator<_CounterVM>(
        name: 'BuggyCounter',
        create: (_, _) => _CounterVM(allowNegative: true),
        actions: [PbtAction.sync('Dec', (vm) => vm.dec())],
        dispose: (vm) => vm.dispose(),
      );
      final failDir = '${tmp.path}/fail';
      final failRes = await runTemporalGenerator(
        failingGen,
        runs: 2,
        maxSteps: 3,
        seed: 22,
        artifactDir: failDir,
      );
      expect(failRes.passed, isFalse);
      final manifest =
          jsonDecode(File('$failDir/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(manifest['status'], 'violation');
      expect(
        (manifest['files'] as List<dynamic>),
        contains('counterexample.json'),
      );
      expect(File('$failDir/counterexample.json').existsSync(), isTrue);
      expect(
        File('$failDir/report.md').readAsStringSync(),
        contains('## Counterexample'),
      );
    },
  );

  test(
    'temporal_hunt run --out-dir writes manifest, report.md, and CSV',
    () async {
      final pkgRoot = _resolvePackageRoot();
      final tmp = await Directory.systemTemp.createTemp('tp_hunt_bundle_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final target = File('${tmp.path}/hunt_target.dart')
        ..writeAsStringSync('''
import 'dart:convert';
import 'package:temporal_prop/temporal_prop.dart';

void main() {
  final cov = TemporalPropertyCoverage(
    propertyName: 'NoLeak',
    propertyKind: 'Always',
  )
    ..evaluations = 4
    ..triggers = 2
    ..resolutions = 2;
  final result = TemporalGeneratorRunResult(
    generatorName: 'CliTarget',
    passed: true,
    report: TemporalPropertyTestReport(
      seed: 7,
      runsCompleted: 2,
      totalSteps: 4,
      coverage: {'NoLeak': cov},
      actionStats: const {},
    ),
  );
  print(jsonEncode(result.toJson()));
}
''');

      final bundleDir = '${tmp.path}/bundle';
      final proc = await Process.run(Platform.resolvedExecutable, [
        'run',
        '$pkgRoot/bin/temporal_hunt.dart',
        'run',
        '--target',
        target.path,
        '--out-dir',
        bundleDir,
        '--json',
      ], workingDirectory: pkgRoot);

      expect(proc.exitCode, 0, reason: '${proc.stdout}\n${proc.stderr}');
      final outputJson =
          jsonDecode(proc.stdout as String) as Map<String, dynamic>;
      expect(outputJson['artifactDir'], bundleDir);
      expect(outputJson['manifestPath'], '$bundleDir/manifest.json');

      expect(File('$bundleDir/manifest.json').existsSync(), isTrue);
      expect(File('$bundleDir/report.json').existsSync(), isTrue);
      expect(File('$bundleDir/report.md').existsSync(), isTrue);
      expect(File('$bundleDir/properties.csv').existsSync(), isTrue);
      expect(
        File('$bundleDir/properties.csv').readAsStringSync(),
        contains('NoLeak,4,2,2,0,false'),
      );
    },
  );

  test(
    'temporalPropertyTest, withInitialState, and parallel write artifactDir',
    () async {
      final tmp = await Directory.systemTemp.createTemp('tp_pbt_runners_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final pbtDir = '${tmp.path}/pbt_pass';
      await temporalPropertyTest<_CounterVM>(
        create: (_, _) => _CounterVM(),
        actions: [
          PbtAction.sync('Inc', (vm) => vm.inc()),
          PbtAction.sync('Dec', (vm) => vm.dec(), guard: (vm) => vm.value > 0),
        ],
        dispose: (vm) => vm.dispose(),
        runs: 4,
        maxSteps: 6,
        seed: 31,
        requireTriggered: const ['NonNegativeCount'],
        artifactDir: pbtDir,
        artifactName: 'PlainPbtPass',
      );
      expect(File('$pbtDir/manifest.json').existsSync(), isTrue);
      expect(File('$pbtDir/properties.csv').existsSync(), isTrue);

      final failDir = '${tmp.path}/pbt_fail';
      await expectLater(
        () => temporalPropertyTest<_CounterVM>(
          create: (_, _) => _CounterVM(allowNegative: true),
          actions: [PbtAction.sync('Dec', (vm) => vm.dec())],
          dispose: (vm) => vm.dispose(),
          runs: 2,
          maxSteps: 3,
          seed: 32,
          artifactDir: failDir,
          artifactName: 'PlainPbtFail',
        ),
        throwsA(isA<TemporalPropertyFailure>()),
      );
      expect(File('$failDir/counterexample.json').existsSync(), isTrue);
      final failManifest =
          jsonDecode(File('$failDir/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(failManifest['status'], 'violation');

      final initDir = '${tmp.path}/init_state';
      await temporalPropertyTestWithInitialState<_CounterVM, int>(
        initialState: Gen.integer(min: 1, max: 3),
        create: (initial, _, _) {
          final vm = _CounterVM();
          for (var i = 0; i < initial; i++) {
            vm.inc();
          }
          return vm;
        },
        actions: [
          PbtAction.sync('Dec', (vm) => vm.dec(), guard: (vm) => vm.value > 0),
        ],
        dispose: (vm) => vm.dispose(),
        runs: 3,
        maxSteps: 4,
        seed: 33,
        requireTriggered: const ['NonNegativeCount'],
        artifactDir: initDir,
        artifactName: 'InitStatePass',
      );
      expect(File('$initDir/manifest.json').existsSync(), isTrue);
      expect(File('$initDir/report.md').existsSync(), isTrue);

      final parGenDir = '${tmp.path}/par_gen';
      final parRes = await runTemporalGeneratorParallel<_CounterVM>(
        buildGenerator: _buildSafeParallelGenerator,
        runs: 4,
        maxSteps: 5,
        seed: 34,
        workers: 2,
        artifactDir: parGenDir,
      );
      expect(parRes.passed, isTrue);
      expect(File('$parGenDir/manifest.json').existsSync(), isTrue);

      final parTestDir = '${tmp.path}/par_test';
      await temporalPropertyTestParallel<_CounterVM>(
        buildGenerator: _buildSafeParallelGenerator,
        runs: 4,
        maxSteps: 5,
        seed: 35,
        workers: 2,
        artifactDir: parTestDir,
      );
      expect(File('$parTestDir/manifest.json').existsSync(), isTrue);
      expect(File('$parTestDir/properties.csv').existsSync(), isTrue);
    },
  );

  test(
    'ModelChecker verify, verifySuite, and verifySuiteParallel write artifacts',
    () async {
      final tmp = await Directory.systemTemp.createTemp('tp_mc_bundle_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final passDir = '${tmp.path}/mc_pass';
      final passRes = const ModelChecker().verify<int>(
        _buildSafeModel(),
        artifactDir: passDir,
      );
      expect(passRes.passed, isTrue);
      expect(File('$passDir/manifest.json').existsSync(), isTrue);
      expect(File('$passDir/scenarios.csv').existsSync(), isTrue);
      expect(
        File('$passDir/scenarios.csv').readAsStringSync(),
        contains('SafeBoundedCounter,SafeBoundedCounter,pass,true,true'),
      );
      expect(File('$passDir/properties.csv').existsSync(), isFalse);

      final failDir = '${tmp.path}/mc_fail';
      final failRes = const ModelChecker().verify<int>(
        _buildBuggyModel(),
        artifactDir: failDir,
      );
      expect(failRes.passed, isFalse);
      expect(File('$failDir/counterexample.json').existsSync(), isTrue);
      expect(
        File('$failDir/report.md').readAsStringSync(),
        contains('## Counterexample'),
      );

      final suiteDir = '${tmp.path}/mc_suite';
      final suite = const ModelChecker().verifySuite<int>('CounterSuite', [
        ModelScenario.pass(name: 'Safe', buildModel: _buildSafeModel),
        ModelScenario.negative(
          name: 'BuggyNeg',
          buildModel: _buildBuggyModel,
          expectation: ModelExpectation.violatesInvariant('NonNegative'),
        ),
      ], artifactDir: suiteDir)..assertAllMatched();
      expect(suite.allMatched, isTrue);
      expect(File('$suiteDir/manifest.json').existsSync(), isTrue);
      expect(File('$suiteDir/scenarios.csv').existsSync(), isTrue);
      expect(
        File('$suiteDir/report.md').readAsStringSync(),
        contains('## Scenarios (2)'),
      );

      final parSuiteDir = '${tmp.path}/mc_suite_parallel';
      final parSuite = await const ModelChecker().verifySuiteParallel<int>(
        'ParallelCounterSuite',
        [
          ModelScenario.pass(name: 'Safe', buildModel: _buildSafeModel),
          ModelScenario.negative(
            name: 'BuggyNeg',
            buildModel: _buildBuggyModel,
            expectation: ModelExpectation.violatesInvariant('NonNegative'),
          ),
        ],
        workers: 2,
        artifactDir: parSuiteDir,
      );
      expect(parSuite.allMatched, isTrue);
      expect(File('$parSuiteDir/manifest.json').existsSync(), isTrue);
      expect(File('$parSuiteDir/scenarios.csv').existsSync(), isTrue);
    },
  );

  test(
    'running manifest written first, sourceHashes recorded, and crash/timeout finalized',
    () async {
      final tmp = await Directory.systemTemp.createTemp('tp_two_phase_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final runningManifest = TemporalArtifactManifest.running(
        name: 'EarlyRun',
        startedAt: DateTime.utc(2026, 12, 10, 12),
        sourceHashes: const {'lib/a.dart': 'sha256:111'},
      ).toJson();
      expect(runningManifest['status'], 'running');
      expect(runningManifest.containsKey('completedAt'), isFalse);
      expect(
        (runningManifest['sourceHashes'] as Map<String, Object?>)['lib/a.dart'],
        'sha256:111',
      );

      // Observe `status == running` inside create() BEFORE first step.
      final pbtDir = '${tmp.path}/pbt_running_obs';
      String? statusObservedDuringRun;
      const sampleHashes = <String, String>{'lib/vm.dart': 'sha256:aaa111'};
      await temporalPropertyTest<_CounterVM>(
        create: (_, _) {
          statusObservedDuringRun ??=
              (jsonDecode(File('$pbtDir/manifest.json').readAsStringSync())
                      as Map<String, dynamic>)['status']
                  as String?;
          return _CounterVM();
        },
        actions: [PbtAction.sync('Inc', (vm) => vm.inc())],
        dispose: (vm) => vm.dispose(),
        runs: 2,
        maxSteps: 2,
        seed: 51,
        artifactDir: pbtDir,
        sourceHashes: sampleHashes,
      );
      expect(statusObservedDuringRun, 'running');
      final pbtFinal =
          jsonDecode(File('$pbtDir/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(pbtFinal['status'], 'passed');
      expect(pbtFinal['sourceHashes'], equals(sampleHashes));

      // Unhandled exception during create() finalizes manifest as failed.
      final crashDir = '${tmp.path}/pbt_crash';
      await expectLater(
        () => temporalPropertyTest<_CounterVM>(
          create: (_, _) => throw StateError('boom in setup'),
          actions: [PbtAction.sync('Inc', (vm) => vm.inc())],
          artifactDir: crashDir,
          sourceHashes: sampleHashes,
        ),
        throwsStateError,
      );
      final crashManifest =
          jsonDecode(File('$crashDir/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(crashManifest['status'], 'failed');
      expect(crashManifest['sourceHashes'], equals(sampleHashes));

      // CLI: --source-hash & --source-hashes-file + timeout + crash.
      final pkgRoot = _resolvePackageRoot();
      final okTarget = File('${tmp.path}/ok_target.dart')
        ..writeAsStringSync('''
import 'dart:convert';
void main() => print(jsonEncode({
  'generatorName': 'CliHashes',
  'status': 'passed',
  'runsCompleted': 1,
  'totalSteps': 1,
}));
''');
      final hashFile = File(
        '${tmp.path}/hashes.json',
      )..writeAsStringSync(jsonEncode({'lib/from_file.dart': 'sha256:bbb222'}));
      final cliHashDir = '${tmp.path}/cli_hashes';
      final cliHashProc = await Process.run(Platform.resolvedExecutable, [
        'run',
        '$pkgRoot/bin/temporal_hunt.dart',
        'run',
        '--target',
        okTarget.path,
        '--out-dir',
        cliHashDir,
        '--source-hash',
        'lib/cli.dart=sha256:ccc333',
        '--source-hashes-file',
        hashFile.path,
        '--json',
      ], workingDirectory: pkgRoot);
      expect(cliHashProc.exitCode, 0, reason: cliHashProc.stderr as String);
      final cliHashManifest =
          jsonDecode(File('$cliHashDir/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(
        cliHashManifest['sourceHashes'],
        equals({
          'lib/from_file.dart': 'sha256:bbb222',
          'lib/cli.dart': 'sha256:ccc333',
        }),
      );

      final hangTarget = File('${tmp.path}/hang_target.dart')
        ..writeAsStringSync('''
import 'dart:async';
Future<void> main() async => await Future<void>.delayed(const Duration(seconds: 30));
''');
      final hangDir = '${tmp.path}/cli_timeout';
      final hangProc = await Process.run(Platform.resolvedExecutable, [
        'run',
        '$pkgRoot/bin/temporal_hunt.dart',
        'run',
        '--target',
        hangTarget.path,
        '--out-dir',
        hangDir,
        '--timeout',
        '1',
        '--source-hash',
        'lib/hang.dart=sha256:ddd444',
      ], workingDirectory: pkgRoot);
      expect(hangProc.exitCode, 124);
      final hangManifest =
          jsonDecode(File('$hangDir/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(hangManifest['status'], 'incomplete');
      expect(
        (hangManifest['sourceHashes'] as Map<String, dynamic>)['lib/hang.dart'],
        'sha256:ddd444',
      );

      final emptyTarget = File('${tmp.path}/crash_target.dart')
        ..writeAsStringSync('''
import 'dart:io';
void main() => exit(3);
''');
      final emptyDir = '${tmp.path}/cli_crash';
      final emptyProc = await Process.run(Platform.resolvedExecutable, [
        'run',
        '$pkgRoot/bin/temporal_hunt.dart',
        'run',
        '--target',
        emptyTarget.path,
        '--out-dir',
        emptyDir,
      ], workingDirectory: pkgRoot);
      expect(emptyProc.exitCode, 3);
      final emptyManifest =
          jsonDecode(File('$emptyDir/manifest.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(emptyManifest['status'], 'failed');
    },
  );
}
