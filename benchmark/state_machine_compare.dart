import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

import 'state_machine_harness.dart';

final class _ExternalSmTargetSpec {
  const _ExternalSmTargetSpec({
    required this.targetId,
    required this.displayName,
    required this.pubPackages,
    required this.adapterRelScript,
  });

  final String targetId;
  final String displayName;
  final Map<String, String> pubPackages;
  final String adapterRelScript;
}

const List<_ExternalSmTargetSpec> _externalTargets = <_ExternalSmTargetSpec>[
  _ExternalSmTargetSpec(
    targetId: 'bloc',
    displayName: 'bloc',
    pubPackages: <String, String>{
      'bloc': '^9.0.0',
      'bloc_concurrency': '^0.3.0',
    },
    adapterRelScript: 'benchmark/targets/bloc_sm_target.dart',
  ),
  _ExternalSmTargetSpec(
    targetId: 'cubit',
    displayName: 'cubit',
    pubPackages: <String, String>{'bloc': '^9.0.0'},
    adapterRelScript: 'benchmark/targets/cubit_sm_target.dart',
  ),
  _ExternalSmTargetSpec(
    targetId: 'riverpod',
    displayName: 'riverpod',
    pubPackages: <String, String>{'riverpod': '^3.5.0'},
    adapterRelScript: 'benchmark/targets/riverpod_sm_target.dart',
  ),
];

const Set<String> _knownTargetIds = <String>{
  'dangular_state_machine',
  'bloc',
  'cubit',
  'riverpod',
};

final class _SmCompareCliArgs {
  const _SmCompareCliArgs({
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

_SmCompareCliArgs? _parseArgs(List<String> args) {
  var quick = false;
  var json = false;
  var fetch = false;
  var samples = 5;
  var warmup = 2;
  var selected = Set<String>.of(_knownTargetIds);
  String? artifactDir;

  void printUsage() {
    stderr.writeln(
      'Usage: dart run benchmark/state_machine_compare.dart [--quick] [--json] '
      '[--fetch] [--samples N] [--warmup N] '
      '[--targets dangular_state_machine,bloc,cubit,riverpod] '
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

  return _SmCompareCliArgs(
    quick: quick,
    json: json,
    fetch: fetch,
    samples: samples,
    warmupSamples: warmup,
    selectedTargets: selected,
    artifactDir: artifactDir,
  );
}

bool _runnerHasPackages(Directory root, List<_ExternalSmTargetSpec> targets) {
  final lockFile = File('${root.path}/benchmark/.sm_runner/pubspec.lock');
  final configFile = File(
    '${root.path}/benchmark/.sm_runner/.dart_tool/package_config.json',
  );
  if (!lockFile.existsSync() || !configFile.existsSync()) return false;
  final lockText = lockFile.readAsStringSync();
  if (!lockText.contains('  temporal_prop_core:')) return false;
  for (final spec in targets) {
    for (final pkg in spec.pubPackages.keys) {
      if (!lockText.contains('  $pkg:')) return false;
    }
  }
  return true;
}

Future<void> _prepareRunnerWorkspace(
  Directory root,
  List<_ExternalSmTargetSpec> activeExternal,
) async {
  final runnerDir = Directory('${root.path}/benchmark/.sm_runner')
    ..createSync(recursive: true);

  final mergedPackages = <String, String>{};
  for (final spec in activeExternal) {
    mergedPackages.addAll(spec.pubPackages);
  }

  final buf = StringBuffer()
    ..writeln('name: sm_compare_runner')
    ..writeln('publish_to: none')
    ..writeln()
    ..writeln('environment:')
    ..writeln('  sdk: ^3.10.0')
    ..writeln()
    ..writeln('dependencies:')
    ..writeln('  dangular_state_machine:')
    ..writeln('    path: ../../packages/dangular_state_machine')
    ..writeln('  temporal_prop:')
    ..writeln('    path: ../../packages/temporal_prop');

  for (final entry in mergedPackages.entries) {
    buf.writeln('  ${entry.key}: ${entry.value}');
  }

  buf
    ..writeln()
    ..writeln('dependency_overrides:')
    ..writeln('  fp_cancel:')
    ..writeln('    path: ../../packages/fp_cancel')
    ..writeln('  fp_signal:')
    ..writeln('    path: ../../packages/fp_signal')
    ..writeln('  temporal_prop:')
    ..writeln('    path: ../../packages/temporal_prop')
    ..writeln('  temporal_prop_core:')
    ..writeln('    path: ../../packages/temporal_prop_core')
    ..writeln('  dangular_state_machine:')
    ..writeln('    path: ../../packages/dangular_state_machine');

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
    final pubGet = await Process.run(
      Platform.resolvedExecutable,
      const <String>['pub', 'get'],
      workingDirectory: runnerDir.path,
    );
    if (pubGet.exitCode != 0) {
      throw ProcessException(
        Platform.resolvedExecutable,
        const <String>['pub', 'get'],
        '${pubGet.stdout}\n${pubGet.stderr}',
        pubGet.exitCode,
      );
    }
  }
}

Future<Map<String, Object?>> _runSubprocessTarget({
  required Directory workingDirectory,
  required String scriptPath,
  required _SmCompareCliArgs cli,
  String? packagesFile,
  String? targetArtifactDir,
}) async {
  final args = <String>[
    if (packagesFile != null) '--packages=$packagesFile' else 'run',
    scriptPath,
    '--json',
    '--samples',
    '${cli.samples}',
    '--warmup',
    '${cli.warmupSamples}',
    if (cli.quick) '--quick',
    if (targetArtifactDir != null) ...<String>[
      '--artifact-dir',
      targetArtifactDir,
    ],
  ];
  final result = await Process.run(
    Platform.resolvedExecutable,
    args,
    workingDirectory: workingDirectory.path,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      Platform.resolvedExecutable,
      args,
      '${result.stdout}\n${result.stderr}',
      result.exitCode,
    );
  }
  final decoded = jsonDecode(result.stdout as String);
  if (decoded is! Map<String, Object?>) {
    throw FormatException('Expected JSON object from $scriptPath');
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
  required _SmCompareCliArgs cli,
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
  final baselineCases = indexedByTarget['dangular_state_machine'];

  final buf = StringBuffer()
    ..writeln(
      'State Machine Benchmark Comparison '
      '(${cli.quick ? 'quick' : 'full'}, '
      'samples=${cli.samples}, warmup=${cli.warmupSamples})',
    )
    ..writeln('Dart: ${Platform.version.split(' ').first}')
    ..writeln();

  final headers = <String>['Workload', 'Ops'];
  for (final id in targetOrder) {
    final version = byId[id]!['version']! as String;
    headers.add('$id ($version)');
    if (id != 'dangular_state_machine' && baselineCases != null) {
      headers.add('$id vs sm');
    }
  }
  buf.writeln('| ${headers.join(' | ')} |');
  buf.writeln('| ${headers.map((_) => '---').join(' | ')} |');

  for (final name in StateMachineWorkloadConfig.workloadOrder) {
    Map<String, Object?>? refCase;
    for (final id in targetOrder) {
      refCase = indexedByTarget[id]![name];
      if (refCase != null) break;
    }
    if (refCase == null) continue;
    final ops = (refCase['operations']! as num).toInt();
    final baseCase = baselineCases?[name];
    final baseMedianMs = baseCase == null
        ? null
        : ((baseCase['elapsedMs']! as Map<String, Object?>)['median']! as num)
              .toDouble();

    final row = <String>[name, '$ops'];
    for (final id in targetOrder) {
      final caseData = indexedByTarget[id]![name];
      if (caseData == null) {
        row.add('N/A');
        if (id != 'dangular_state_machine' && baselineCases != null) {
          row.add('—');
        }
        continue;
      }
      final elapsed = caseData['elapsedMs']! as Map<String, Object?>;
      final medianMs = (elapsed['median']! as num).toDouble();
      final opsPerSec = (caseData['opsPerSec']! as num).toDouble();
      row.add(
        '${_formatLatencyPerOp(medianMs, ops)} '
        '(${_formatOpsPerSec(opsPerSec)})',
      );
      if (id != 'dangular_state_machine' && baseMedianMs != null) {
        final safeBase = baseMedianMs <= 0 ? 1e-6 : baseMedianMs;
        final ratio = medianMs / safeBase;
        final label = ratio >= 1.0
            ? 'sm ${ratio.toStringAsFixed(2)}x faster'
            : '$id ${(1.0 / ratio).toStringAsFixed(2)}x faster';
        row.add(label);
      }
    }
    buf.writeln('| ${row.join(' | ')} |');
  }

  buf.writeln();
  buf.writeln(
    'Guarantees note: dangular_state_machine executes EventPolicy.inline '
    'synchronously and provides native Command concurrency + CancelToken '
    'propagation + Signal selector caching; cubit and riverpod model async '
    'policies with manual Future/generation guards.',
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

/// Runs normalized cross-library state machine comparisons for
/// `dangular_state_machine`, `bloc`, `cubit`, and `riverpod`.
Future<void> main(List<String> args) async {
  final cli = _parseArgs(args);
  if (cli == null) {
    exitCode = 64;
    return;
  }

  final root = findSmWorkspaceRoot();
  final resolvedArtifactDir = cli.artifactDir == null
      ? null
      : Directory(cli.artifactDir!).absolute.path;

  final requestedExternal = <_ExternalSmTargetSpec>[
    for (final spec in _externalTargets)
      if (cli.selectedTargets.contains(spec.targetId)) spec,
  ];
  final activeExternal = <_ExternalSmTargetSpec>[];
  final skippedTargets = <Map<String, Object?>>[];

  if (requestedExternal.isNotEmpty) {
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
            'Missing benchmark/.sm_runner dependencies '
            '(pass --fetch to run dart pub get)';
        stderr.writeln('Skipping ${spec.targetId}: $reason');
        skippedTargets.add(<String, Object?>{
          'targetId': spec.targetId,
          'reason': reason,
        });
      }
    }
  }

  final targetReports = <Map<String, Object?>>[];

  if (cli.selectedTargets.contains('dangular_state_machine')) {
    stderr.writeln('Running dangular_state_machine benchmark...');
    targetReports.add(
      await _runSubprocessTarget(
        workingDirectory: root,
        scriptPath: 'benchmark/state_machine_harness.dart',
        cli: cli,
        targetArtifactDir: resolvedArtifactDir == null
            ? null
            : '$resolvedArtifactDir/dangular_state_machine',
      ),
    );
  }

  final runnerDir = Directory('${root.path}/benchmark/.sm_runner');
  for (final spec in activeExternal) {
    stderr.writeln('Running ${spec.targetId} benchmark...');
    targetReports.add(
      await _runSubprocessTarget(
        workingDirectory: runnerDir,
        scriptPath: '../../${spec.adapterRelScript}',
        packagesFile: '.dart_tool/package_config.json',
        cli: cli,
        targetArtifactDir: resolvedArtifactDir == null
            ? null
            : '$resolvedArtifactDir/${spec.targetId}',
      ),
    );
  }

  if (targetReports.isEmpty) {
    stderr.writeln('No selected state machine benchmark targets could run.');
    exitCode = 1;
    return;
  }

  final baseReport = targetReports.cast<Map<String, Object?>?>().firstWhere(
    (r) => r?['targetId'] == 'dangular_state_machine',
    orElse: () => null,
  );
  final diffsByTarget = <String, Map<String, Object?>>{};
  if (baseReport != null) {
    final baseSuite = baseReport['suite']! as Map<String, Object?>;
    for (final report in targetReports) {
      final id = report['targetId']! as String;
      if (id == 'dangular_state_machine') continue;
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
    if (diffsByTarget.isNotEmpty) 'diffsVsStateMachine': diffsByTarget,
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
