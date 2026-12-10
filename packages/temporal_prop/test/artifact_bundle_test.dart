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
}
