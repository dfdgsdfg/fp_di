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
}
