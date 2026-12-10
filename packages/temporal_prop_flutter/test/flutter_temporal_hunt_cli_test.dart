import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

void main() {
  test('V-T-RT-FL-002 temporal_hunt --flutter --coverage runs flutter test, '
      'parses LCOV coverage, and diffs shallow vs deep candidates', () async {
    final pkgDir = Directory.current.path.endsWith('temporal_prop_flutter')
        ? Directory.current
        : Directory('packages/temporal_prop_flutter');
    final repoRoot = pkgDir.parent.parent;
    final outDir = await Directory.systemTemp.createTemp(
      'temporal_flutter_hunt_e2e_',
    );
    try {
      final shallowOut = File('${outDir.path}/shallow.json');
      final deepOut = File('${outDir.path}/deep.json');
      final shallowArtifacts = '${outDir.path}/shallow_artifacts';
      final deepArtifacts = '${outDir.path}/deep_artifacts';
      final targetPath =
          '${pkgDir.path}/test/fixtures/widget_hunt_fixture.dart';

      final dartExe = Platform.isWindows ? 'dart.bat' : 'dart';
      final shallowProc = await Process.run(dartExe, [
        'run',
        'packages/temporal_prop/bin/temporal_hunt.dart',
        'run',
        '--flutter',
        '--coverage',
        '--scope',
        'temporal_widget_observer.dart',
        '--scope-root',
        pkgDir.path,
        '--target',
        targetPath,
        '--out',
        shallowOut.path,
        '--out-dir',
        shallowArtifacts,
        '--json',
        '--',
        '--dart-define=HUNT_PROFILE=shallow',
      ], workingDirectory: repoRoot.path);
      expect(
        shallowProc.exitCode,
        0,
        reason: 'stdout=${shallowProc.stdout}\nstderr=${shallowProc.stderr}',
      );

      final deepProc = await Process.run(dartExe, [
        'run',
        'packages/temporal_prop/bin/temporal_hunt.dart',
        'run',
        '--flutter',
        '--coverage',
        '--scope',
        'temporal_widget_observer.dart',
        '--scope-root',
        pkgDir.path,
        '--target',
        targetPath,
        '--out',
        deepOut.path,
        '--out-dir',
        deepArtifacts,
        '--json',
        '--',
        '--dart-define=HUNT_PROFILE=deep',
      ], workingDirectory: repoRoot.path);
      expect(
        deepProc.exitCode,
        0,
        reason: 'stdout=${deepProc.stdout}\nstderr=${deepProc.stderr}',
      );

      final shallowJson =
          jsonDecode(shallowOut.readAsStringSync()) as Map<String, dynamic>;
      final deepJson =
          jsonDecode(deepOut.readAsStringSync()) as Map<String, dynamic>;

      expect(
        (shallowJson['codeCoverage'] as Map<String, dynamic>)['hitLines']
            as int,
        greaterThan(0),
      );
      expect(
        (deepJson['codeCoverage'] as Map<String, dynamic>)['hitLines'] as int,
        greaterThan(
          (shallowJson['codeCoverage'] as Map<String, dynamic>)['hitLines']
              as int,
        ),
      );

      final diffProc = await Process.run(dartExe, [
        'run',
        'packages/temporal_prop/bin/temporal_hunt.dart',
        'diff',
        shallowOut.path,
        deepOut.path,
        '--json',
      ], workingDirectory: repoRoot.path);
      expect(
        diffProc.exitCode,
        0,
        reason: 'stdout=${diffProc.stdout}\nstderr=${diffProc.stderr}',
      );
      final diffJson =
          jsonDecode(diffProc.stdout as String) as Map<String, dynamic>;
      expect(diffJson['improved'], isTrue);
      final parsedDiff = TemporalPbtDiff.compare(
        shallowJson.cast<String, Object?>(),
        deepJson.cast<String, Object?>(),
      );
      expect(parsedDiff.improved, isTrue);
      expect(
        parsedDiff.resolvedVacuousProperties,
        contains('ReachedHighCount'),
      );
      expect(File('$deepArtifacts/manifest.json').existsSync(), isTrue);
      expect(File('$deepArtifacts/report.json').existsSync(), isTrue);
      expect(File('$deepArtifacts/report.md').existsSync(), isTrue);
      expect(File('$deepArtifacts/properties.csv').existsSync(), isTrue);
    } finally {
      if (outDir.existsSync()) {
        outDir.deleteSync(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
