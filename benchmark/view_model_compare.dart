import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

import 'view_model_harness.dart';

final class _ExternalVmTargetSpec {
  const _ExternalVmTargetSpec({
    required this.targetId,
    required this.pubPackages,
    required this.adapterRelFile,
  });

  final String targetId;
  final Map<String, String> pubPackages;
  final String adapterRelFile;
}

const List<_ExternalVmTargetSpec> _externalTargets = <_ExternalVmTargetSpec>[
  _ExternalVmTargetSpec(
    targetId: 'flutter_bloc',
    pubPackages: <String, String>{'flutter_bloc': '^9.0.0'},
    adapterRelFile: 'targets/flutter_bloc_vm_target_test.dart',
  ),
  _ExternalVmTargetSpec(
    targetId: 'flutter_riverpod',
    pubPackages: <String, String>{'flutter_riverpod': '^3.0.0'},
    adapterRelFile: 'targets/flutter_riverpod_vm_target_test.dart',
  ),
  _ExternalVmTargetSpec(
    targetId: 'provider',
    pubPackages: <String, String>{'provider': '^6.1.0'},
    adapterRelFile: 'targets/provider_vm_target_test.dart',
  ),
  _ExternalVmTargetSpec(
    targetId: 'command_it',
    pubPackages: <String, String>{'command_it': '^9.5.0'},
    adapterRelFile: 'targets/command_it_vm_target_test.dart',
  ),
];

const Set<String> _knownTargetIds = <String>{
  'dangular_view_model',
  'flutter_bloc',
  'flutter_riverpod',
  'provider',
  'command_it',
};

final class _VmCompareCliArgs {
  const _VmCompareCliArgs({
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

_VmCompareCliArgs? _parseArgs(List<String> args) {
  var quick = false;
  var json = false;
  var fetch = false;
  var samples = 5;
  var warmup = 2;
  var selected = Set<String>.of(_knownTargetIds);
  String? artifactDir;

  void printUsage() {
    stderr.writeln(
      'Usage: dart run benchmark/view_model_compare.dart [--quick] [--json] '
      '[--fetch] [--samples N] [--warmup N] '
      '[--targets dangular_view_model,flutter_bloc,flutter_riverpod,'
      'provider,command_it] [--artifact-dir PATH]',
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

  return _VmCompareCliArgs(
    quick: quick,
    json: json,
    fetch: fetch,
    samples: samples,
    warmupSamples: warmup,
    selectedTargets: selected,
    artifactDir: artifactDir,
  );
}

bool _runnerHasPackages(Directory root, List<_ExternalVmTargetSpec> targets) {
  final lockFile = File('${root.path}/benchmark/.vm_runner/pubspec.lock');
  final configFile = File(
    '${root.path}/benchmark/.vm_runner/.dart_tool/package_config.json',
  );
  if (!lockFile.existsSync() || !configFile.existsSync()) return false;
  final lockText = lockFile.readAsStringSync();
  for (final spec in targets) {
    for (final pkg in spec.pubPackages.keys) {
      if (!lockText.contains('  $pkg:')) return false;
    }
  }
  return true;
}

Future<void> _prepareRunnerWorkspace(
  Directory root,
  List<_ExternalVmTargetSpec> activeExternal,
) async {
  final runnerDir = Directory('${root.path}/benchmark/.vm_runner');
  final testDir = Directory('${runnerDir.path}/test')
    ..createSync(recursive: true);

  final mergedPackages = <String, String>{};
  for (final spec in activeExternal) {
    mergedPackages.addAll(spec.pubPackages);
  }

  final buf = StringBuffer()
    ..writeln('name: vm_compare_runner')
    ..writeln('publish_to: none')
    ..writeln()
    ..writeln('environment:')
    ..writeln('  sdk: ^3.10.0')
    ..writeln('  flutter: ">=3.38.1"')
    ..writeln()
    ..writeln('dependencies:')
    ..writeln('  flutter:')
    ..writeln('    sdk: flutter')
    ..writeln('  dangular_view_model:')
    ..writeln('    path: ../../packages/dangular_view_model')
    ..writeln('  temporal_prop:')
    ..writeln('    path: ../../packages/temporal_prop');

  for (final entry in mergedPackages.entries) {
    buf.writeln('  ${entry.key}: ${entry.value}');
  }

  buf
    ..writeln()
    ..writeln('dev_dependencies:')
    ..writeln('  flutter_test:')
    ..writeln('    sdk: flutter')
    ..writeln()
    ..writeln('dependency_overrides:')
    ..writeln('  fp_cancel:')
    ..writeln('    path: ../../packages/fp_cancel')
    ..writeln('  fp_signal:')
    ..writeln('    path: ../../packages/fp_signal')
    ..writeln('  fp_listenable:')
    ..writeln('    path: ../../packages/fp_listenable')
    ..writeln('  dangular_state_machine:')
    ..writeln('    path: ../../packages/dangular_state_machine')
    ..writeln('  dangular_view_model:')
    ..writeln('    path: ../../packages/dangular_view_model')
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

  final runnerAdapters = <(String id, String adapterRelFile)>[
    ('dangular_view_model', 'targets/dangular_view_model_target_test.dart'),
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
  required _VmCompareCliArgs cli,
  String? targetArtifactDir,
}) async {
  final outJsonFile = File('${runnerDir.path}/.out_$targetId.json');
  if (outJsonFile.existsSync()) {
    outJsonFile.deleteSync();
  }
  final env = <String, String>{
    'VM_BENCH_QUICK': cli.quick ? '1' : '0',
    'VM_BENCH_SAMPLES': '${cli.samples}',
    'VM_BENCH_WARMUP': '${cli.warmupSamples}',
    'VM_BENCH_OUT_JSON': outJsonFile.path,
    'VM_BENCH_ARTIFACT_DIR': ?targetArtifactDir,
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
  required List<Map<String, Object?>> skippedTargets,
  required _VmCompareCliArgs cli,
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
  final baseCases = indexedByTarget['dangular_view_model'];

  final buf = StringBuffer()
    ..writeln(
      'ViewModel Flutter Benchmark Comparison '
      '(${cli.quick ? 'quick' : 'full'}, '
      'samples=${cli.samples}, warmup=${cli.warmupSamples})',
    )
    ..writeln('Dart: ${Platform.version.split(' ').first}')
    ..writeln();

  final headers = <String>['Workload', 'Ops'];
  for (final id in targetOrder) {
    final version = byId[id]!['version']! as String;
    headers.add('$id ($version)');
    if (id != 'dangular_view_model' && baseCases != null) {
      headers.add('$id vs vm');
    }
  }
  buf.writeln('| ${headers.join(' | ')} |');
  buf.writeln('| ${headers.map((_) => '---').join(' | ')} |');

  for (final name in ViewModelWorkloadConfig.workloadOrder) {
    final baseCase = baseCases?[name];
    final refCase = baseCase ?? indexedByTarget[targetOrder.first]![name]!;
    final ops = (refCase['operations']! as num).toInt();
    final baseMedianMs = baseCase == null
        ? null
        : ((baseCase['elapsedMs']! as Map<String, Object?>)['median']! as num)
              .toDouble();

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
      if (id != 'dangular_view_model' && baseMedianMs != null) {
        final safeBase = baseMedianMs <= 0 ? 1e-6 : baseMedianMs;
        final ratio = medianMs / safeBase;
        final label = ratio >= 1.0
            ? 'vm ${ratio.toStringAsFixed(2)}x faster'
            : '$id ${(1.0 / ratio).toStringAsFixed(2)}x faster';
        row.add(label);
      }
    }
    buf.writeln('| ${row.join(' | ')} |');
  }

  buf.writeln();
  buf.writeln(
    'Note: command_it uses ValueListenable<T> Commands (without nested '
    'selector caching on multiSliceBatchFrame).',
  );

  if (skippedTargets.isNotEmpty) {
    buf.writeln();
    buf.writeln('Skipped external targets:');
    for (final skipped in skippedTargets) {
      buf.writeln('- ${skipped['targetId']}: ${skipped['reason']}');
    }
  }
  return buf.toString();
}

/// Runs normalized cross-library Flutter ViewModel comparisons for
/// `dangular_view_model`, `flutter_bloc`, `flutter_riverpod`, `provider`, and
/// `command_it`.
Future<void> main(List<String> args) async {
  final cli = _parseArgs(args);
  if (cli == null) {
    exitCode = 64;
    return;
  }

  final root = findVmWorkspaceRoot();
  final runnerDir = Directory('${root.path}/benchmark/.vm_runner');
  final resolvedArtifactDir = cli.artifactDir == null
      ? null
      : Directory(cli.artifactDir!).absolute.path;

  final requestedExternal = <_ExternalVmTargetSpec>[
    for (final spec in _externalTargets)
      if (cli.selectedTargets.contains(spec.targetId)) spec,
  ];
  final activeExternal = <_ExternalVmTargetSpec>[];
  final skippedTargets = <Map<String, Object?>>[];

  if (requestedExternal.isEmpty) {
    await _prepareRunnerWorkspace(root, const <_ExternalVmTargetSpec>[]);
  } else {
    var ready = _runnerHasPackages(root, requestedExternal);
    if (!ready && cli.fetch) {
      await _prepareRunnerWorkspace(root, requestedExternal);
      ready = true;
    } else if (ready) {
      await _prepareRunnerWorkspace(root, requestedExternal);
    }

    for (final spec in requestedExternal) {
      if (ready) {
        activeExternal.add(spec);
      } else {
        const reason =
            'Missing benchmark/.vm_runner external packages '
            '(pass --fetch to run flutter pub get)';
        stderr.writeln('Skipping ${spec.targetId}: $reason');
        skippedTargets.add(<String, Object?>{
          'targetId': spec.targetId,
          'reason': reason,
        });
      }
    }
    if (activeExternal.isEmpty &&
        cli.selectedTargets.contains('dangular_view_model')) {
      await _prepareRunnerWorkspace(root, const <_ExternalVmTargetSpec>[]);
    }
  }

  final targetIdsToRun = <String>[
    if (cli.selectedTargets.contains('dangular_view_model'))
      'dangular_view_model',
    for (final spec in activeExternal) spec.targetId,
  ];
  if (targetIdsToRun.isEmpty) {
    stderr.writeln('No selected ViewModel benchmark targets could run.');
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

  final baseReport = targetReports.cast<Map<String, Object?>?>().firstWhere(
    (r) => r?['targetId'] == 'dangular_view_model',
    orElse: () => null,
  );
  final diffsByTarget = <String, Map<String, Object?>>{};
  if (baseReport != null) {
    final baseSuite = baseReport['suite']! as Map<String, Object?>;
    for (final report in targetReports) {
      final id = report['targetId']! as String;
      if (id == 'dangular_view_model') continue;
      final candidateSuite = report['suite']! as Map<String, Object?>;
      diffsByTarget[id] = BenchmarkDiff.compare(
        baseSuite,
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
    if (diffsByTarget.isNotEmpty) 'diffsVsViewModel': diffsByTarget,
  };

  final markdown = _formatSummaryMarkdown(
    targetReports: targetReports,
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
