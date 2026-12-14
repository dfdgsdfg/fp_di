import 'dart:convert';
import 'dart:io';

import 'router_harness.dart';

const Set<String> _knownTargetIds = <String>{'dangular_router'};

final class _RouterCompareCliArgs {
  const _RouterCompareCliArgs({
    required this.quick,
    required this.json,
    required this.samples,
    required this.warmupSamples,
    required this.selectedTargets,
    required this.artifactDir,
  });

  final bool quick;
  final bool json;
  final int samples;
  final int warmupSamples;
  final Set<String> selectedTargets;
  final String? artifactDir;
}

_RouterCompareCliArgs? _parseArgs(List<String> args) {
  var quick = false;
  var json = false;
  var samples = 5;
  var warmup = 2;
  var selected = Set<String>.of(_knownTargetIds);
  String? artifactDir;

  void printUsage() {
    stderr.writeln(
      'Usage: dart run benchmark/router_compare.dart [--quick] [--json] '
      '[--samples N] [--warmup N] [--targets dangular_router] '
      '[--artifact-dir PATH]',
    );
  }

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--quick') {
      quick = true;
    } else if (arg == '--json') {
      json = true;
    } else if (arg == '--samples') {
      if (i + 1 >= args.length) {
        printUsage();
        return null;
      }
      final v = int.tryParse(args[++i]);
      if (v == null || v < 1) {
        printUsage();
        return null;
      }
      samples = v;
    } else if (arg == '--warmup') {
      if (i + 1 >= args.length) {
        printUsage();
        return null;
      }
      final v = int.tryParse(args[++i]);
      if (v == null || v < 0) {
        printUsage();
        return null;
      }
      warmup = v;
    } else if (arg == '--targets') {
      if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
        printUsage();
        return null;
      }
      final raw = args[++i]
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);
      final parsed = raw.toSet();
      if (parsed.isEmpty || parsed.any((id) => !_knownTargetIds.contains(id))) {
        printUsage();
        return null;
      }
      selected = parsed;
    } else if (arg == '--artifact-dir') {
      if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
        printUsage();
        return null;
      }
      artifactDir = args[++i];
    } else {
      printUsage();
      return null;
    }
  }

  return _RouterCompareCliArgs(
    quick: quick,
    json: json,
    samples: samples,
    warmupSamples: warmup,
    selectedTargets: selected,
    artifactDir: artifactDir,
  );
}

Future<void> _prepareRunnerWorkspace(Directory root) async {
  final runnerDir = Directory('${root.path}/benchmark/.router_runner');
  final testDir = Directory('${runnerDir.path}/test')
    ..createSync(recursive: true);

  final buf = StringBuffer()
    ..writeln('name: router_compare_runner')
    ..writeln('publish_to: none')
    ..writeln()
    ..writeln('environment:')
    ..writeln('  sdk: ^3.10.0')
    ..writeln('  flutter: ">=3.38.1"')
    ..writeln()
    ..writeln('dependencies:')
    ..writeln('  flutter:')
    ..writeln('    sdk: flutter')
    ..writeln('  dangular_router:')
    ..writeln('    path: ../../packages/dangular_router')
    ..writeln('  temporal_prop:')
    ..writeln('    path: ../../packages/temporal_prop')
    ..writeln()
    ..writeln('dev_dependencies:')
    ..writeln('  flutter_test:')
    ..writeln('    sdk: flutter')
    ..writeln()
    ..writeln('dependency_overrides:')
    ..writeln('  fp_cancel:')
    ..writeln('    path: ../../packages/fp_cancel')
    ..writeln('  fp_path:')
    ..writeln('    path: ../../packages/fp_path')
    ..writeln('  fp_signal:')
    ..writeln('    path: ../../packages/fp_signal')
    ..writeln('  dangular_state_machine:')
    ..writeln('    path: ../../packages/dangular_state_machine')
    ..writeln('  dangular_router:')
    ..writeln('    path: ../../packages/dangular_router')
    ..writeln('  temporal_prop:')
    ..writeln('    path: ../../packages/temporal_prop')
    ..writeln('  temporal_prop_core:')
    ..writeln('    path: ../../packages/temporal_prop_core');

  final pubspecFile = File('${runnerDir.path}/pubspec.yaml');
  final desired = buf.toString();
  final existing = pubspecFile.existsSync()
      ? pubspecFile.readAsStringSync()
      : '';
  final packageConfig = File(
    '${runnerDir.path}/.dart_tool/package_config.json',
  );

  if (existing != desired || !packageConfig.existsSync()) {
    pubspecFile.writeAsStringSync(desired);
    final pubGet = await Process.run('flutter', const <String>[
      'pub',
      'get',
    ], workingDirectory: runnerDir.path);
    if (pubGet.exitCode != 0) {
      throw ProcessException(
        'flutter',
        const <String>['pub', 'get'],
        '${pubGet.stdout}\n${pubGet.stderr}',
        pubGet.exitCode,
      );
    }
  }

  final file = File('${testDir.path}/dangular_router_runner_test.dart');
  const source =
      "import '../../targets/dangular_router_target_test.dart' as target;\n\n"
      'void main() => target.main();\n';
  if (!file.existsSync() || file.readAsStringSync() != source) {
    file.writeAsStringSync(source);
  }
}

Future<Map<String, Object?>> _runFlutterTarget({
  required Directory runnerDir,
  required String targetId,
  required _RouterCompareCliArgs cli,
  String? targetArtifactDir,
}) async {
  final outJsonFile = File('${runnerDir.path}/.out_$targetId.json');
  if (outJsonFile.existsSync()) {
    outJsonFile.deleteSync();
  }
  final env = <String, String>{
    'ROUTER_BENCH_QUICK': cli.quick ? '1' : '0',
    'ROUTER_BENCH_SAMPLES': '${cli.samples}',
    'ROUTER_BENCH_WARMUP': '${cli.warmupSamples}',
    'ROUTER_BENCH_OUT_JSON': outJsonFile.path,
    'ROUTER_BENCH_ARTIFACT_DIR': ?targetArtifactDir,
  };
  final args = <String>[
    'test',
    '--no-pub',
    'test/${targetId}_runner_test.dart',
  ];
  final result = await Process.run(
    'flutter',
    args,
    workingDirectory: runnerDir.path,
    environment: env,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      'flutter',
      args,
      '${result.stdout}\n${result.stderr}',
      result.exitCode,
    );
  }
  if (!outJsonFile.existsSync()) {
    throw StateError(
      'Benchmark target $targetId did not write ${outJsonFile.path}',
    );
  }
  final decoded = jsonDecode(outJsonFile.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw FormatException('Expected JSON object from ${outJsonFile.path}');
  }
  return decoded;
}

String _formatLatencyPerOp(double medianMs, int operations) {
  final us = medianMs * 1000.0 / operations;
  if (us < 1.0) {
    return '${(us * 1000.0).toStringAsFixed(1)} ns';
  }
  if (us >= 1000.0) {
    return '${(us / 1000.0).toStringAsFixed(2)} ms';
  }
  return '${us.toStringAsFixed(2)} us';
}

String _formatOpsPerSec(double opsPerSec) {
  if (opsPerSec >= 1e6) {
    return '${(opsPerSec / 1e6).toStringAsFixed(2)}M/s';
  }
  if (opsPerSec >= 1e3) {
    return '${(opsPerSec / 1e3).toStringAsFixed(1)}k/s';
  }
  return '${opsPerSec.toStringAsFixed(1)}/s';
}

Map<String, Map<String, Object?>> _indexCases(
  Map<String, Object?> targetPayload,
) {
  final suite = targetPayload['suite']! as Map<String, Object?>;
  final benchmarks = suite['benchmarks']! as List<Object?>;
  final map = <String, Map<String, Object?>>{};
  for (final raw in benchmarks) {
    final entry = raw! as Map<String, Object?>;
    map[entry['name']! as String] = entry;
  }
  return map;
}

String _formatSummaryMarkdown({
  required List<Map<String, Object?>> targetReports,
  required _RouterCompareCliArgs cli,
}) {
  final byId = <String, Map<String, Object?>>{
    for (final t in targetReports) t['targetId']! as String: t,
  };
  final targetOrder = <String>[
    for (final t in targetReports) t['targetId']! as String,
  ];
  final indexedByTarget = <String, Map<String, Map<String, Object?>>>{
    for (final id in targetOrder) id: _indexCases(byId[id]!),
  };

  final buf = StringBuffer()
    ..writeln(
      'Router Flutter Benchmark '
      '(${cli.quick ? 'quick' : 'full'}, '
      'samples=${cli.samples}, warmup=${cli.warmupSamples})',
    )
    ..writeln('Dart: ${Platform.version.split(' ').first}')
    ..writeln();

  final headers = <String>['Workload', 'Ops'];
  for (final id in targetOrder) {
    final version = byId[id]!['version']! as String;
    headers.add('$id ($version)');
  }
  buf.writeln('| ${headers.join(' | ')} |');
  buf.writeln('| ${headers.map((_) => '---').join(' | ')} |');

  for (final name in RouterWorkloadConfig.workloadOrder) {
    final refCase = indexedByTarget[targetOrder.first]![name]!;
    final ops = (refCase['operations']! as num).toInt();

    final row = <String>[name, '$ops'];
    for (final id in targetOrder) {
      final caseData = indexedByTarget[id]![name]!;
      final elapsed = caseData['elapsedMs']! as Map<String, Object?>;
      final medianMs = (elapsed['median']! as num).toDouble();
      final opsPerSec = (caseData['opsPerSec']! as num).toDouble();
      row.add(
        '${_formatLatencyPerOp(medianMs, ops)} '
        '(${_formatOpsPerSec(opsPerSec)})',
      );
    }
    buf.writeln('| ${row.join(' | ')} |');
  }
  return buf.toString();
}

/// Runs normalized Flutter router benchmarks for `dangular_router`.
Future<void> main(List<String> args) async {
  final cli = _parseArgs(args);
  if (cli == null) {
    exitCode = 64;
    return;
  }

  final root = findRouterWorkspaceRoot();
  final runnerDir = Directory('${root.path}/benchmark/.router_runner');
  final resolvedArtifactDir = cli.artifactDir == null
      ? null
      : Directory(cli.artifactDir!).absolute.path;

  await _prepareRunnerWorkspace(root);

  final targetIdsToRun = <String>[
    if (cli.selectedTargets.contains('dangular_router')) 'dangular_router',
  ];
  if (targetIdsToRun.isEmpty) {
    stderr.writeln('No selected router benchmark targets could run.');
    exitCode = 1;
    return;
  }

  final targetReports = <Map<String, Object?>>[];
  for (final targetId in targetIdsToRun) {
    stderr.writeln('Running $targetId benchmark...');
    targetReports.add(
      await _runFlutterTarget(
        runnerDir: runnerDir,
        targetId: targetId,
        cli: cli,
        targetArtifactDir: resolvedArtifactDir == null
            ? null
            : '$resolvedArtifactDir/$targetId',
      ),
    );
  }

  final comparisonPayload = <String, Object?>{
    'quick': cli.quick,
    'samples': cli.samples,
    'warmupSamples': cli.warmupSamples,
    'dartVersion': Platform.version,
    'targets': targetReports,
  };

  final markdown = _formatSummaryMarkdown(
    targetReports: targetReports,
    cli: cli,
  );

  if (resolvedArtifactDir != null) {
    final outDir = Directory(resolvedArtifactDir)..createSync(recursive: true);
    File('${outDir.path}/comparison.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(comparisonPayload),
    );
    File('${outDir.path}/comparison.md').writeAsStringSync(markdown);
  }

  if (cli.json) {
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert(comparisonPayload),
    );
  } else {
    stdout.write(markdown);
  }
}
