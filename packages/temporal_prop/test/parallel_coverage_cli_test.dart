import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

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
      throw StateError(
        'Unable to locate temporal_prop root from ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

void main() {
  test('V-T-TP-PAR-005 temporal_hunt.dart --coverage aggregates line hits '
      'executed inside spawned worker isolates', () async {
    final pkgRoot = _resolvePackageRoot();
    final result = await Process.run(Platform.resolvedExecutable, const [
      'run',
      'bin/temporal_hunt.dart',
      'run',
      '--target',
      'test/fixtures/parallel_cov_target.dart',
      '--scope',
      'parallel_cov_target',
      '--coverage',
      '--json',
    ], workingDirectory: pkgRoot);

    expect(
      result.exitCode,
      0,
      reason: 'stderr: ${result.stderr}\nstdout: ${result.stdout}',
    );

    final parsed = (jsonDecode(result.stdout as String) as Map<String, dynamic>)
        .cast<String, Object?>();
    final cov = (parsed['codeCoverage']! as Map).cast<String, Object?>();
    final files = (cov['files']! as Map).cast<String, Object?>();
    const targetRelPath = 'test/fixtures/parallel_cov_target.dart';
    expect(files.containsKey(targetRelPath), isTrue);

    final targetCov = (files[targetRelPath]! as Map).cast<String, Object?>();
    final hitLines = targetCov['hitLines']! as int;
    final totalExec = targetCov['totalExecutableLines']! as int;
    // Both branches in workerOnlyComputation and _workerOnlyProperty execute
    // strictly inside worker isolates; lineHitRate would miss them if only
    // the main isolate were sampled.
    expect(totalExec, greaterThan(0));
    expect(hitLines, totalExec);
  });

  group('Wave 2 Astra temporal_hunt CLI hardening', () {
    test(
      'H9: coverage completes without deadlock on worker onExit waits',
      () async {
        final pkgRoot = _resolvePackageRoot();
        final tempDir = await Directory.systemTemp.createTemp('hunt_h9_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final script = File('${tempDir.path}/h9_target.dart')
          ..writeAsStringSync('''
import 'dart:convert';
import 'dart:isolate';

Future<void> _worker(Object? _) async {
  var x = 1;
  x += 2;
  if (x == 0) print(x);
}

Future<void> main() async {
  final exitPort = ReceivePort();
  await Isolate.spawn(_worker, null, onExit: exitPort.sendPort);
  await exitPort.first;
  exitPort.close();
  print(jsonEncode({'status': 'passed', 'runsCompleted': 1, 'totalSteps': 1}));
}
''');

        final result = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'run',
          '--target',
          script.path,
          '--scope-root',
          tempDir.path,
          '--scope',
          'h9_target',
          '--coverage',
          '--timeout',
          '10',
          '--json',
        ], workingDirectory: pkgRoot);

        expect(
          result.exitCode,
          0,
          reason: 'stderr: ${result.stderr}\nstdout: ${result.stdout}',
        );
        final parsed =
            (jsonDecode(result.stdout as String) as Map<String, dynamic>)
                .cast<String, Object?>();
        expect(parsed['status'], 'passed');
        final cov = (parsed['codeCoverage']! as Map).cast<String, Object?>();
        expect(cov['hitLines']! as int, greaterThan(0));
      },
    );

    test(
      'H10: disconnected VM service fails promptly without timeout hang',
      () async {
        final pkgRoot = _resolvePackageRoot();
        final tempDir = await Directory.systemTemp.createTemp('hunt_h10_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final script = File('${tempDir.path}/h10_target.dart')
          ..writeAsStringSync('''
import 'dart:developer';
import 'dart:io';

Future<void> main() async {
  await Service.controlWebServer(enable: false, silenceOutput: true);
  sleep(const Duration(seconds: 10));
}
''');

        final sw = Stopwatch()..start();
        final result = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'run',
          '--target',
          script.path,
          '--coverage',
          '--timeout',
          '2',
        ], workingDirectory: pkgRoot);
        sw.stop();

        expect(result.exitCode, isNonZero);
        expect(sw.elapsedMilliseconds, lessThan(6000));
      },
    );

    test(
      'M16 & M17: target package config, decoded URIs, no sibling leak',
      () async {
        final pkgRoot = _resolvePackageRoot();
        final tempDir = await Directory.systemTemp.createTemp('hunt_m16_m17_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final projDir = Directory('${tempDir.path}/proj')..createSync();
        final siblingDir = Directory('${tempDir.path}/proj_extra')
          ..createSync();
        Directory('${projDir.path}/.dart_tool').createSync();
        Directory('${projDir.path}/lib').createSync();
        Directory('${projDir.path}/bin').createSync();

        File('${projDir.path}/pubspec.yaml').writeAsStringSync('''
name: sample_proj
environment:
  sdk: ^3.0.0
''');
        File(
          '${projDir.path}/.dart_tool/package_config.json',
        ).writeAsStringSync(
          jsonEncode({
            'configVersion': 2,
            'packages': [
              {
                'name': 'sample_proj',
                'rootUri': '../',
                'packageUri': 'lib/',
                'languageVersion': '3.5',
              },
            ],
          }),
        );
        File('${siblingDir.path}/other.dart').writeAsStringSync('''
int siblingFn(int x) => x + 10;
''');
        File('${projDir.path}/lib/uri source.dart').writeAsStringSync('''
int projFn(int x) => x * 2;
''');
        final target = File('${projDir.path}/bin/entry.dart')
          ..writeAsStringSync('''
import 'dart:convert';
import 'package:sample_proj/uri%20source.dart';
import '../../proj_extra/other.dart';

void main() {
  final a = projFn(3) + siblingFn(1);
  print(jsonEncode({'status': 'passed', 'val': a, 'runsCompleted': 1, 'totalSteps': 1}));
}
''');

        final result = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'run',
          '--target',
          target.path,
          '--coverage',
          '--json',
        ], workingDirectory: tempDir.path);

        expect(
          result.exitCode,
          0,
          reason: 'stderr: ${result.stderr}\nstdout: ${result.stdout}',
        );
        final parsed =
            (jsonDecode(result.stdout as String) as Map<String, dynamic>)
                .cast<String, Object?>();
        final files = ((parsed['codeCoverage']! as Map)['files']! as Map)
            .cast<String, Object?>();
        expect(files.containsKey('lib/uri source.dart'), isTrue);
        expect(
          files.keys.any(
            (k) => k.contains('extra') || k.contains('other.dart'),
          ),
          isFalse,
        );
      },
    );

    test(
      'M18, M19 & L22: nonzero exit diff, absent target, malformed args',
      () async {
        final pkgRoot = _resolvePackageRoot();
        final tempDir = await Directory.systemTemp.createTemp('hunt_l22_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        // M18: diff treats nonzero targetExitCode as regression.
        final beforeFile = File('${tempDir.path}/before.json')
          ..writeAsStringSync(
            jsonEncode({
              'status': 'passed',
              'temporalCoverage': {
                'p': {'triggers': 0, 'vacuous': true},
              },
            }),
          );
        final afterFile = File('${tempDir.path}/after.json')
          ..writeAsStringSync(
            jsonEncode({
              'status': 'passed',
              'targetExitCode': 4,
              'temporalCoverage': {
                'p': {'triggers': 3, 'vacuous': false},
              },
            }),
          );

        final diffBad = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'diff',
          beforeFile.path,
          afterFile.path,
          '--json',
        ], workingDirectory: pkgRoot);
        expect(diffBad.exitCode, 0);
        final diffJson =
            (jsonDecode(diffBad.stdout as String) as Map<String, dynamic>)
                .cast<String, Object?>();
        expect(diffJson['improved'], isFalse);
        expect(diffJson['targetExitCode'], 4);

        // L22: unknown option in diff exits 2.
        final diffUnknown = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'diff',
          beforeFile.path,
          afterFile.path,
          '--unknown',
        ], workingDirectory: pkgRoot);
        expect(diffUnknown.exitCode, 2);

        // L22: non-numeric timeout exits 2.
        final badTimeout = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'run',
          '--target',
          '$pkgRoot/test/fixtures/parallel_cov_target.dart',
          '--timeout',
          'abc',
        ], workingDirectory: pkgRoot);
        expect(badTimeout.exitCode, 2);

        // L22: non-object target JSON exits 1 cleanly.
        final arrayTarget = File('${tempDir.path}/array_target.dart')
          ..writeAsStringSync('void main() => print("[]");');
        final badJson = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'run',
          '--target',
          arrayTarget.path,
        ], workingDirectory: pkgRoot);
        expect(badJson.exitCode, 1);

        // M19: missing target fails immediately without 124 timeout.
        final sw = Stopwatch()..start();
        final missing = await Process.run(Platform.resolvedExecutable, [
          'run',
          '$pkgRoot/bin/temporal_hunt.dart',
          'run',
          '--target',
          '${tempDir.path}/absent.dart',
          '--coverage',
          '--timeout',
          '5',
        ], workingDirectory: pkgRoot);
        sw.stop();
        expect(missing.exitCode, isNot(0));
        expect(missing.exitCode, isNot(124));
        expect(sw.elapsedMilliseconds, lessThan(4000));
      },
    );
  });
}
