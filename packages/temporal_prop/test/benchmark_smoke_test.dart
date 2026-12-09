import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// V-T-VR-QL-003: `benchmark/temporal_benchmark.dart --quick --json` exits 0
/// and emits valid JSON with positive metrics for all four suites.
void main() {
  test(
    'benchmark --quick --json emits positive metrics for all suites',
    () async {
      final root = _tryFindWorkspaceRoot();
      if (root == null) {
        markTestSkipped(
          'Workspace benchmark/temporal_benchmark.dart is absent outside '
          'the workspace.',
        );
        return;
      }
      final result = await Process.run(Platform.resolvedExecutable, [
        '--enable-asserts',
        '--packages=${root.path}/.dart_tool/package_config.json',
        'benchmark/temporal_benchmark.dart',
        '--quick',
        '--json',
      ], workingDirectory: root.path);
      expect(
        result.exitCode,
        0,
        reason: 'benchmark failed:\n${result.stdout}\n${result.stderr}',
      );

      final decoded = jsonDecode(result.stdout as String);
      expect(decoded, isA<Map<String, Object?>>());
      final report = decoded as Map<String, Object?>;

      expect(report['quick'], isTrue);
      expect(report['assertsEnabled'], isTrue);
      expect(report['timestampUtc'], isA<String>());
      expect(report['dartVersion'], isA<String>());
      for (final key in const [
        'debugMonitor',
        'releaseAot',
        'modelCheckerScaling',
        'pbtThroughput',
      ]) {
        expect(report, contains(key));
      }

      final debug = report['debugMonitor']! as Map<String, Object?>;
      expect(debug['steps'], greaterThan(0));
      expect(debug['usPerStep'], greaterThan(0));
      expect(debug['stepsPerSec'], greaterThan(0));

      final aot = report['releaseAot']! as Map<String, Object?>;
      expect(aot['baselineBytes'], greaterThan(0));
      expect(aot['temporalBytes'], greaterThan(0));
      expect(
        aot['byteDelta'],
        (aot['temporalBytes']! as int) - (aot['baselineBytes']! as int),
      );
      expect(aot['sentinelAbsent'], isTrue);
      expect(aot['baselineMs'], isA<num>());
      expect(aot['temporalMs'], isA<num>());

      final scaling = (report['modelCheckerScaling']! as List)
          .cast<Map<String, Object?>>();
      expect(scaling, isNotEmpty);
      for (final entry in scaling) {
        expect(entry['passed'], isTrue, reason: '$entry');
        expect(entry['statesExplored'], entry['targetStates']);
        expect(entry['transitionsExplored'], greaterThan(0));
        expect(entry['statesPerSec'], greaterThan(0));
      }

      final pbt = report['pbtThroughput']! as Map<String, Object?>;
      expect(pbt['runs'], greaterThan(0));
      expect(pbt['totalSteps'], greaterThan(0));
      expect(pbt['stepsPerSec'], greaterThan(0));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Directory? _tryFindWorkspaceRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (File('${dir.path}/.dart_tool/package_config.json').existsSync() &&
        File('${dir.path}/benchmark/temporal_benchmark.dart').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      return null;
    }
    dir = parent;
  }
}
