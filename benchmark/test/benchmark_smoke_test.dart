import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

Directory _workspaceRoot() {
  var root = Directory.current.absolute;
  while (!File('${root.path}/benchmark/dangular_benchmark.dart').existsSync() ||
      !File('${root.path}/.dart_tool/package_config.json').existsSync()) {
    if (root.parent.path == root.path) {
      throw StateError('Workspace root not found');
    }
    root = root.parent;
  }
  return root;
}

void main() {
  test('V-T-VR-DQL-004: quick JSON contains all benchmark metrics', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'benchmark/dangular_benchmark.dart',
      '--quick',
      '--json',
    ], workingDirectory: _workspaceRoot().path);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final report = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    expect(report['quick'], isTrue);
    const metrics = {
      'fpPathThroughput': ['iterations', 'elapsedMs', 'opsPerSec', 'usPerOp'],
      'stateMachineDispatch': [
        'iterations',
        'stateEmitterOpsPerSec',
        'inlineOpsPerSec',
        'sequentialOpsPerSec',
        'restartableOpsPerSec',
      ],
      'viewModelChannels': ['iterations', 'elapsedMs', 'opsPerSec', 'usPerOp'],
      'fpDiLifecycle': ['cycles', 'elapsedMs', 'cyclesPerSec'],
      'temporalAotZeroCost': [
        'baselineBytes',
        'temporalBytes',
        'baselineMs',
        'temporalMs',
      ],
    };
    for (final section in metrics.entries) {
      expect(report, contains(section.key));
      final data = report[section.key] as Map<String, dynamic>;
      for (final metric in section.value) {
        expect(data[metric], isA<num>(), reason: '${section.key}.$metric');
        expect((data[metric] as num).isFinite, isTrue);
        expect(data[metric], greaterThan(0), reason: '${section.key}.$metric');
      }
    }
    final aot = report['temporalAotZeroCost'] as Map<String, dynamic>;
    expect(aot['sentinelStripped'], isTrue);
    // Binary size deltas may be zero or negative across SDK versions.
    expect(
      aot['byteDelta'],
      (aot['temporalBytes'] as int) - (aot['baselineBytes'] as int),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('unknown arguments fail fast with usage on stderr', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'benchmark/dangular_benchmark.dart',
      '--unknown',
    ], workingDirectory: _workspaceRoot().path);
    expect(result.exitCode, 64);
    expect(result.stderr, contains('Usage:'));
    expect(result.stdout, isEmpty);
  });

  test('fp_benchmark quick JSON emits all fp_ metrics cleanly', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'benchmark/fp_benchmark.dart',
      '--quick',
      '--json',
    ], workingDirectory: _workspaceRoot().path);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final report = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    expect(report['quick'], isTrue);
    const metrics = {
      'fpDiDagLifecycle': [
        'cycles',
        'componentsPerCycle',
        'elapsedMs',
        'cyclesPerSec',
        'usPerCycle',
      ],
      'fpSignalDagBatch': [
        'batches',
        'nodesInGraph',
        'elapsedMs',
        'batchesPerSec',
        'usPerBatch',
      ],
      'fpPathMixedRoundTrip': [
        'iterations',
        'elapsedMs',
        'opsPerSec',
        'usPerOp',
        'matched',
        'missed',
      ],
    };
    for (final section in metrics.entries) {
      expect(report, contains(section.key));
      final data = report[section.key] as Map<String, dynamic>;
      for (final metric in section.value) {
        expect(data[metric], isA<num>(), reason: '${section.key}.$metric');
        expect((data[metric] as num).isFinite, isTrue);
        expect(data[metric], greaterThan(0), reason: '${section.key}.$metric');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('fp_benchmark unknown arguments fail fast with usage', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'benchmark/fp_benchmark.dart',
      '--unknown',
    ], workingDirectory: _workspaceRoot().path);
    expect(result.exitCode, 64);
    expect(result.stderr, contains('Usage:'));
    expect(result.stdout, isEmpty);
  });

  test(
    'signal_harness quick JSON emits all 8 workloads with verified oracle',
    () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'benchmark/signal_harness.dart',
        '--quick',
        '--json',
      ], workingDirectory: _workspaceRoot().path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final report =
          jsonDecode(result.stdout as String) as Map<String, dynamic>;
      expect(report['targetId'], 'fp_signal');
      expect(report['quick'], isTrue);
      expect(report['oracleVerified'], isTrue);
      final suite = report['suite'] as Map<String, dynamic>;
      final cases = suite['benchmarks'] as List<dynamic>;
      expect(cases.length, 8);
      for (final rawCase in cases) {
        final c = rawCase as Map<String, dynamic>;
        expect(c['passed'], isTrue, reason: '${c['name']}');
        expect((c['opsPerSec'] as num) > 0, isTrue, reason: '${c['name']}');
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'signal_compare runs fp_signal baseline cleanly without external targets',
    () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'benchmark/signal_compare.dart',
        '--targets',
        'fp_signal',
        '--quick',
        '--json',
      ], workingDirectory: _workspaceRoot().path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final report =
          jsonDecode(result.stdout as String) as Map<String, dynamic>;
      expect(report['quick'], isTrue);
      final targets = report['targets'] as List<dynamic>;
      expect(targets.length, 1);
      final first = targets.single as Map<String, dynamic>;
      expect(first['targetId'], 'fp_signal');
      expect(first['oracleVerified'], isTrue);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('signal_compare unknown arguments fail fast with usage', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'benchmark/signal_compare.dart',
      '--unknown',
    ], workingDirectory: _workspaceRoot().path);
    expect(result.exitCode, 64);
    expect(result.stderr, contains('Usage:'));
    expect(result.stdout, isEmpty);
  });
}
