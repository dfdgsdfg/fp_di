import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

Directory _workspaceRoot() {
  var root = Directory.current.absolute;
  while (!File(
        '${root.path}/packages/fp_di_fpdart/benchmark/compare_benchmark.dart',
      ).existsSync() ||
      !File('${root.path}/.dart_tool/package_config.json').existsSync()) {
    if (root.parent.path == root.path) {
      throw StateError('Workspace root not found');
    }
    root = root.parent;
  }
  return root;
}

void main() {
  test(
    'compare_benchmark --quick --json emits all 4 sections with parity',
    () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'packages/fp_di_fpdart/benchmark/compare_benchmark.dart',
        '--quick',
        '--json',
      ], workingDirectory: _workspaceRoot().path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final report =
          jsonDecode(result.stdout as String) as Map<String, dynamic>;
      expect(report['quick'], isTrue);
      for (final section in const [
        'dagLifecycle16',
        'chainScale500',
        'hotLookup',
        'reactiveReconcile',
      ]) {
        expect(report, contains(section));
        final data = report[section] as Map<String, dynamic>;
        expect(data['checksumMatch'], isTrue, reason: '$section checksumMatch');
        for (final metric in const [
          'iterations',
          'fpDiElapsedMs',
          'fpDartElapsedMs',
          'fpDiUsPerOp',
          'fpDartUsPerOp',
          'ratioFpDartOverFpDi',
        ]) {
          expect(data[metric], isA<num>(), reason: '$section.$metric');
          expect((data[metric] as num).isFinite, isTrue);
          expect(data[metric], greaterThan(0), reason: '$section.$metric');
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'compare_benchmark unknown arguments fail fast with exit code 64',
    () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'packages/fp_di_fpdart/benchmark/compare_benchmark.dart',
        '--unknown',
      ], workingDirectory: _workspaceRoot().path);
      expect(result.exitCode, 64);
      expect(result.stderr, contains('Usage:'));
      expect(result.stdout, isEmpty);
    },
  );
}
