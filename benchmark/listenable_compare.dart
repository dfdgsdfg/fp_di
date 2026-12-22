import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

import 'listenable_harness.dart';

final class _ExternalListenableSpec {
  const _ExternalListenableSpec({
    required this.targetId,
    required this.repoUrl,
    required this.branchOrTag,
    required this.cloneRelDir,
    required this.packageRelDir,
    required this.adapterRelFile,
    this.extraOverrides = const <String, String>{},
  });

  final String targetId;
  final String repoUrl;
  final String branchOrTag;
  final String cloneRelDir;
  final String packageRelDir;
  final String adapterRelFile;
  final Map<String, String> extraOverrides;
}

const List<_ExternalListenableSpec> _externalTargets =
    <_ExternalListenableSpec>[
      _ExternalListenableSpec(
        targetId: 'listen_it',
        repoUrl: 'https://github.com/flutter-it/listen_it.git',
        branchOrTag: 'main',
        cloneRelDir: 'benchmark/listen_it',
        packageRelDir: 'benchmark/listen_it',
        adapterRelFile: 'targets/listen_it_target_test.dart',
      ),
      _ExternalListenableSpec(
        targetId: 'signals_flutter',
        repoUrl: 'https://github.com/rodydavis/signals.dart.git',
        branchOrTag: 'v7.1.0',
        cloneRelDir: 'benchmark/signal',
        packageRelDir: 'benchmark/signal/packages/signals_flutter',
        adapterRelFile: 'targets/signals_flutter_target_test.dart',
        extraOverrides: <String, String>{
          'signals_core': 'benchmark/signal/packages/signals_core',
          'preact_signals': 'benchmark/signal/packages/preact_signals',
        },
      ),
    ];

const Set<String> _knownTargetIds = <String>{
  'fp_listenable',
  'listen_it',
  'signals_flutter',
};

final class _CompareCliArgs {
  const _CompareCliArgs({
    required this.quick,
    required this.json,
    required this.fetch,
    required this.samples,
    required this.warmupSamples,
    required this.selectedTargets,
    required this.artifactDir,
  });

  final bool quick;
  final bool json;
  final bool fetch;
  final int samples;
  final int warmupSamples;
  final Set<String> selectedTargets;
  final String? artifactDir;
}

_CompareCliArgs? _parseArgs(List<String> args) {
  var quick = false;
  var json = false;
  var fetch = false;
  var samples = 5;
  var warmup = 2;
  var selected = Set<String>.of(_knownTargetIds);
  String? artifactDir;

  void printUsage() {
    stderr.writeln(
      'Usage: dart run benchmark/listenable_compare.dart [--quick] [--json] '
      '[--fetch] [--samples N] [--warmup N] '
      '[--targets fp_listenable,listen_it,signals_flutter] '
      '[--artifact-dir PATH]',
    );
  }

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--quick') {
      quick = true;
    } else if (arg == '--json') {
      json = true;
    } else if (arg == '--fetch') {
      fetch = true;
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
          .where((s) => s.isNotEmpty)
          .toSet();
      if (raw.isEmpty || !raw.every(_knownTargetIds.contains)) {
        printUsage();
        return null;
      }
      selected = raw;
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

  return _CompareCliArgs(
    quick: quick,
    json: json,
    fetch: fetch,
    samples: samples,
    warmupSamples: warmup,
    selectedTargets: selected,
    artifactDir: artifactDir,
  );
}

Future<bool> _ensureFetched(
  Directory root,
  _ExternalListenableSpec spec,
) async {
  final cloneDir = Directory('${root.path}/${spec.cloneRelDir}');
  final pubspec = File('${root.path}/${spec.packageRelDir}/pubspec.yaml');
  if (pubspec.existsSync()) return true;

  if (cloneDir.existsSync()) {
    cloneDir.deleteSync(recursive: true);
  }
  stderr.writeln(
    'Cloning ${spec.targetId} (${spec.branchOrTag}) into '
    '${spec.cloneRelDir}...',
  );
  final result = await Process.run('git', <String>[
    'clone',
    '--depth',
    '1',
    '--branch',
    spec.branchOrTag,
    spec.repoUrl,
    cloneDir.path,
  ], workingDirectory: root.path);
  if (result.exitCode != 0) {
    stderr.writeln('Failed to clone ${spec.targetId}: ${result.stderr}');
    return false;
  }
  return pubspec.existsSync();
}

Future<void> _prepareRunnerWorkspace(
  Directory root,
  List<_ExternalListenableSpec> activeExternal,
) async {
  final runnerDir = Directory('${root.path}/benchmark/.listenable_runner');
  final testDir = Directory('${runnerDir.path}/test')
    ..createSync(recursive: true);

  final buf = StringBuffer()
    ..writeln('name: listenable_compare_runner')
    ..writeln('publish_to: none')
    ..writeln()
    ..writeln('environment:')
    ..writeln('  sdk: ^3.10.0')
    ..writeln('  flutter: ">=3.38.1"')
    ..writeln()
    ..writeln('dependencies:')
    ..writeln('  flutter:')
    ..writeln('    sdk: flutter')
    ..writeln('  fp_listenable:')
    ..writeln('    path: ../../packages/fp_listenable')
    ..writeln('  temporal_prop: ^0.1.4');

  for (final spec in activeExternal) {
    buf
      ..writeln('  ${spec.targetId}:')
      ..writeln('    path: ../../${spec.packageRelDir}');
  }

  buf
    ..writeln()
    ..writeln('dev_dependencies:')
    ..writeln('  flutter_test:')
    ..writeln('    sdk: flutter')
    ..writeln()
    ..writeln('dependency_overrides:')
    ..writeln('  fp_key:')
    ..writeln('    path: ../../packages/fp_key')
    ..writeln('  fp_key_flutter:')
    ..writeln('    path: ../../packages/fp_key_flutter')
    ..writeln('  fp_signal:')
    ..writeln('    path: ../../packages/fp_signal');

  final overrides = <String, String>{};
  for (final spec in activeExternal) {
    for (final entry in spec.extraOverrides.entries) {
      overrides[entry.key] = '../../${entry.value}';
    }
  }
  for (final entry in overrides.entries) {
    buf
      ..writeln('  ${entry.key}:')
      ..writeln('    path: ${entry.value}');
  }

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

  final runnerAdapters = <(String id, String adapterRelFile)>[
    ('fp_listenable', 'targets/fp_listenable_target_test.dart'),
    for (final spec in activeExternal) (spec.targetId, spec.adapterRelFile),
  ];
  for (final (id, adapterRelFile) in runnerAdapters) {
    final file = File('${testDir.path}/${id}_runner_test.dart');
    final source =
        "import '../../$adapterRelFile' as target;\n\n"
        'void main() => target.main();\n';
    if (!file.existsSync() || file.readAsStringSync() != source) {
      file.writeAsStringSync(source);
    }
  }
}

Future<Map<String, Object?>> _runFlutterTarget({
  required Directory runnerDir,
  required String targetId,
  required _CompareCliArgs cli,
  String? targetArtifactDir,
}) async {
  final outJsonFile = File('${runnerDir.path}/.out_$targetId.json');
  if (outJsonFile.existsSync()) {
    outJsonFile.deleteSync();
  }
  final env = <String, String>{
    'LISTENABLE_BENCH_QUICK': cli.quick ? '1' : '0',
    'LISTENABLE_BENCH_SAMPLES': '${cli.samples}',
    'LISTENABLE_BENCH_WARMUP': '${cli.warmupSamples}',
    'LISTENABLE_BENCH_OUT_JSON': outJsonFile.path,
    'LISTENABLE_BENCH_ARTIFACT_DIR': ?targetArtifactDir,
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
  final ns = medianMs * 1e6 / operations;
  if (ns < 1000.0) {
    return '${ns.toStringAsFixed(1)} ns';
  }
  final us = ns / 1000.0;
  if (us < 1000.0) {
    return '${us.toStringAsFixed(2)} us';
  }
  final ms = us / 1000.0;
  return '${ms.toStringAsFixed(2)} ms';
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
  required Map<String, Map<String, Object?>> diffsByTarget,
  required List<Map<String, Object?>> skippedTargets,
  required _CompareCliArgs cli,
}) {
  final byId = <String, Map<String, Object?>>{
    for (final t in targetReports) t['targetId']! as String: t,
  };
  final targetOrder = <String>[
    for (final t in targetReports) t['targetId']! as String,
  ];

  final buf = StringBuffer()
    ..writeln(
      'Flutter Listenable Benchmark Comparison '
      '(${cli.quick ? 'quick' : 'full'}, '
      'samples=${cli.samples}, warmup=${cli.warmupSamples})',
    )
    ..writeln('Dart: ${Platform.version.split(' ').first}')
    ..writeln();

  final headers = <String>['Workload', 'Ops'];
  for (final id in targetOrder) {
    final version = byId[id]!['version']! as String;
    headers.add('$id ($version)');
    if (id != 'fp_listenable' && diffsByTarget.containsKey(id)) {
      headers.add('$id/fp_listenable');
    }
  }
  buf.writeln('| ${headers.join(' | ')} |');
  buf.writeln('| ${headers.map((_) => '---').join(' | ')} |');

  final firstCases = _indexCases(byId[targetOrder.first]!);
  for (final name in ListenableWorkloadConfig.workloadOrder) {
    final refCase = firstCases[name];
    if (refCase == null) continue;
    final ops = (refCase['operations']! as num).toInt();
    final row = <String>[name, '$ops'];
    final fpCase = byId.containsKey('fp_listenable')
        ? _indexCases(byId['fp_listenable']!)[name]
        : null;
    final fpMedianMs = fpCase == null
        ? null
        : ((fpCase['elapsedMs']! as Map<String, Object?>)['median']! as num)
              .toDouble();

    for (final id in targetOrder) {
      final caseData = _indexCases(byId[id]!)[name]!;
      final elapsed = caseData['elapsedMs']! as Map<String, Object?>;
      final medianMs = (elapsed['median']! as num).toDouble();
      final opsPerSec = (caseData['opsPerSec']! as num).toDouble();
      row.add(
        '${_formatLatencyPerOp(medianMs, ops)} '
        '(${_formatOpsPerSec(opsPerSec)})',
      );
      if (id != 'fp_listenable' && fpMedianMs != null) {
        final safeFp = fpMedianMs <= 0 ? 1e-6 : fpMedianMs;
        final ratio = medianMs / safeFp;
        final label = ratio >= 1.0
            ? 'fp ${ratio.toStringAsFixed(2)}x faster'
            : '$id ${(1.0 / ratio).toStringAsFixed(2)}x faster';
        row.add(label);
      }
    }
    buf.writeln('| ${row.join(' | ')} |');
  }

  buf
    ..writeln()
    ..writeln('Propagation & Rebuild Integrity:')
    ..writeln(
      '| Target | diamondGlitch notifications (glitches) | '
      'widgetRowSlice100 rebuilds | widgetBatchMultiWrite recomputes / rebuilds | '
      'selectiveInactiveWrite evals (notifs) | '
      'widgetSelectiveSwitch branchEvals / rebuilds |',
    )
    ..writeln('| --- | --- | --- | --- | --- | --- |');
  for (final id in targetOrder) {
    final cases = _indexCases(byId[id]!);
    final diamondMetrics =
        cases['diamondGlitch']!['metrics']! as Map<String, Object?>;
    final rowMetrics =
        cases['widgetRowSlice100']!['metrics']! as Map<String, Object?>;
    final batchMetrics =
        cases['widgetBatchMultiWrite']!['metrics']! as Map<String, Object?>;
    final inactiveMetrics =
        cases['selectiveInactiveWrite']!['metrics']! as Map<String, Object?>;
    final switchMetrics =
        cases['widgetSelectiveSwitch']!['metrics']! as Map<String, Object?>;
    buf.writeln(
      '| $id | '
      '${diamondMetrics['count']} (${diamondMetrics['glitches']} glitches) | '
      '${rowMetrics['rebuilds']} | '
      '${batchMetrics['recomputes']} / ${batchMetrics['rebuilds']} | '
      '${inactiveMetrics['inactiveEvals']} (${inactiveMetrics['count']}) | '
      '${switchMetrics['branchEvals']} / ${switchMetrics['rebuilds']} |',
    );
  }

  if (skippedTargets.isNotEmpty) {
    buf.writeln();
    buf.writeln('Skipped external targets:');
    for (final skipped in skippedTargets) {
      buf.writeln(
        '- ${skipped['targetId']} (${skipped['branchOrTag']}): '
        '${skipped['reason']}',
      );
    }
  }

  return buf.toString();
}

/// Runs normalized cross-library Flutter `ValueListenable` comparisons across
/// `fp_listenable`, `listen_it`, and `signals_flutter`.
Future<void> main(List<String> args) async {
  final cli = _parseArgs(args);
  if (cli == null) {
    exitCode = 64;
    return;
  }

  final root = findListenableWorkspaceRoot();
  final resolvedArtifactDir = cli.artifactDir == null
      ? null
      : Directory(cli.artifactDir!).absolute.path;

  final activeExternal = <_ExternalListenableSpec>[];
  final skippedTargets = <Map<String, Object?>>[];

  for (final spec in _externalTargets) {
    if (!cli.selectedTargets.contains(spec.targetId)) continue;
    var present = File(
      '${root.path}/${spec.packageRelDir}/pubspec.yaml',
    ).existsSync();
    if (!present && cli.fetch) {
      present = await _ensureFetched(root, spec);
    }
    if (present) {
      activeExternal.add(spec);
    } else {
      final msg =
          'Missing ${spec.packageRelDir}/pubspec.yaml (pass --fetch to clone '
          '${spec.branchOrTag})';
      stderr.writeln('Skipping ${spec.targetId}: $msg');
      skippedTargets.add(<String, Object?>{
        'targetId': spec.targetId,
        'branchOrTag': spec.branchOrTag,
        'reason': msg,
      });
    }
  }

  await _prepareRunnerWorkspace(root, activeExternal);
  final runnerDir = Directory('${root.path}/benchmark/.listenable_runner');

  final targetOrder = <String>[
    if (cli.selectedTargets.contains('fp_listenable')) 'fp_listenable',
    for (final spec in activeExternal) spec.targetId,
  ];
  if (targetOrder.isEmpty) {
    stderr.writeln('No selected benchmark targets could be executed.');
    exitCode = 1;
    return;
  }

  final targetReports = <Map<String, Object?>>[];
  for (final targetId in targetOrder) {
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

  final fpReport = targetReports.cast<Map<String, Object?>?>().firstWhere(
    (r) => r?['targetId'] == 'fp_listenable',
    orElse: () => null,
  );
  final diffsByTarget = <String, Map<String, Object?>>{};
  if (fpReport != null) {
    final fpSuite = fpReport['suite']! as Map<String, Object?>;
    for (final report in targetReports) {
      final id = report['targetId']! as String;
      if (id == 'fp_listenable') continue;
      final candidateSuite = report['suite']! as Map<String, Object?>;
      diffsByTarget[id] = BenchmarkDiff.compare(
        fpSuite,
        candidateSuite,
      ).toJson();
    }
  }

  final comparisonPayload = <String, Object?>{
    'quick': cli.quick,
    'samples': cli.samples,
    'warmupSamples': cli.warmupSamples,
    'dartVersion': Platform.version,
    'targets': targetReports,
    if (skippedTargets.isNotEmpty) 'skippedTargets': skippedTargets,
    if (diffsByTarget.isNotEmpty) 'diffsVsFpListenable': diffsByTarget,
  };

  final markdown = _formatSummaryMarkdown(
    targetReports: targetReports,
    diffsByTarget: diffsByTarget,
    skippedTargets: skippedTargets,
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
