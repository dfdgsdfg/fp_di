import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

import 'signal_harness.dart';

final class _ExternalTargetSpec {
  const _ExternalTargetSpec({
    required this.targetId,
    required this.displayName,
    required this.repoUrl,
    required this.tag,
    required this.cloneRelDir,
    required this.packageRelDir,
    required this.adapterRelScript,
    this.extraPathDeps = const <String, String>{},
  });

  final String targetId;
  final String displayName;
  final String repoUrl;
  final String tag;
  final String cloneRelDir;
  final String packageRelDir;
  final String adapterRelScript;
  final Map<String, String> extraPathDeps;
}

const List<_ExternalTargetSpec> _externalTargets = <_ExternalTargetSpec>[
  _ExternalTargetSpec(
    targetId: 'signals_core',
    displayName: 'signals_core (preact)',
    repoUrl: 'https://github.com/rodydavis/signals.dart.git',
    tag: 'v7.1.0',
    cloneRelDir: 'benchmark/signal',
    packageRelDir: 'benchmark/signal/packages/signals_core',
    adapterRelScript: 'benchmark/targets/signals_core_target.dart',
    extraPathDeps: <String, String>{
      'preact_signals': 'benchmark/signal/packages/preact_signals',
    },
  ),
  _ExternalTargetSpec(
    targetId: 'alien_signals',
    displayName: 'alien_signals',
    repoUrl: 'https://github.com/medz/alien-signals-dart.git',
    tag: '2.5.1',
    cloneRelDir: 'benchmark/alien_signals',
    packageRelDir: 'benchmark/alien_signals',
    adapterRelScript: 'benchmark/targets/alien_signals_target.dart',
  ),
];

const Set<String> _knownTargetIds = <String>{
  'fp_signal',
  'signals_core',
  'alien_signals',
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
  Set<String> selected = Set<String>.of(_knownTargetIds);
  String? artifactDir;

  void printUsage() {
    stderr.writeln(
      'Usage: dart run benchmark/signal_compare.dart [--quick] [--json] '
      '[--fetch] [--samples N] [--warmup N] '
      '[--targets fp_signal,signals_core,alien_signals] '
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

Future<bool> _ensureFetched(Directory root, _ExternalTargetSpec spec) async {
  final cloneDir = Directory('${root.path}/${spec.cloneRelDir}');
  final pubspec = File('${root.path}/${spec.packageRelDir}/pubspec.yaml');
  if (pubspec.existsSync()) return true;

  if (cloneDir.existsSync()) {
    cloneDir.deleteSync(recursive: true);
  }
  stderr.writeln(
    'Cloning ${spec.targetId} (${spec.tag}) into ${spec.cloneRelDir}...',
  );
  final result = await Process.run('git', <String>[
    'clone',
    '--depth',
    '1',
    '--branch',
    spec.tag,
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
  List<_ExternalTargetSpec> activeExternal,
) async {
  final runnerDir = Directory('${root.path}/benchmark/.signal_runner');
  runnerDir.createSync(recursive: true);

  final buf = StringBuffer()
    ..writeln('name: signal_compare_runner')
    ..writeln('publish_to: none')
    ..writeln()
    ..writeln('environment:')
    ..writeln('  sdk: ^3.10.0')
    ..writeln()
    ..writeln('dependencies:')
    ..writeln('  fp_signal:')
    ..writeln('    path: ../../packages/fp_signal')
    ..writeln('  temporal_prop:')
    ..writeln('    path: ../../packages/temporal_prop');

  for (final spec in activeExternal) {
    buf
      ..writeln('  ${spec.targetId}:')
      ..writeln('    path: ../../${spec.packageRelDir}');
  }

  final overrides = <String, String>{};
  for (final spec in activeExternal) {
    for (final entry in spec.extraPathDeps.entries) {
      overrides[entry.key] = '../../${entry.value}';
    }
  }
  if (overrides.isNotEmpty) {
    buf
      ..writeln()
      ..writeln('dependency_overrides:');
    for (final entry in overrides.entries) {
      buf
        ..writeln('  ${entry.key}:')
        ..writeln('    path: ${entry.value}');
    }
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
    final pubGet = await Process.run(Platform.resolvedExecutable, <String>[
      'pub',
      'get',
    ], workingDirectory: runnerDir.path);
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
  required _CompareCliArgs cli,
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
  final ns = medianMs * 1e6 / operations;
  if (ns < 1000.0) {
    return '${ns.toStringAsFixed(1)} ns';
  }
  final us = ns / 1000.0;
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
      'Signal Benchmark Comparison '
      '(${cli.quick ? 'quick' : 'full'}, '
      'samples=${cli.samples}, warmup=${cli.warmupSamples})',
    )
    ..writeln('Dart: ${Platform.version.split(' ').first}')
    ..writeln();

  final headers = <String>['Workload', 'Ops'];
  for (final id in targetOrder) {
    final version = byId[id]!['version']! as String;
    headers.add('$id ($version)');
    if (id != 'fp_signal' && diffsByTarget.containsKey(id)) {
      headers.add('$id/fp_signal');
    }
  }
  buf.writeln('| ${headers.join(' | ')} |');
  buf.writeln('| ${headers.map((_) => '---').join(' | ')} |');

  final firstCases = _indexCases(byId[targetOrder.first]!);
  for (final name in SignalWorkloadConfig.workloadOrder) {
    final refCase = firstCases[name];
    if (refCase == null) continue;
    final ops = (refCase['operations']! as num).toInt();
    final row = <String>[name, '$ops'];
    final fpCase = byId.containsKey('fp_signal')
        ? _indexCases(byId['fp_signal']!)[name]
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
      if (id != 'fp_signal' && fpMedianMs != null) {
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

  if (skippedTargets.isNotEmpty) {
    buf.writeln();
    buf.writeln('Skipped external targets:');
    for (final skipped in skippedTargets) {
      buf.writeln(
        '- ${skipped['targetId']} (${skipped['tag']}): '
        '${skipped['reason']}',
      );
    }
  }
  return buf.toString();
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

/// Runs normalized cross-library comparisons for `fp_signal`, `signals_core`,
/// and `alien_signals` through [BenchmarkRunner] and [BenchmarkDiff].
Future<void> main(List<String> args) async {
  final cli = _parseArgs(args);
  if (cli == null) {
    exitCode = 64;
    return;
  }

  final root = findWorkspaceRoot();
  final resolvedArtifactDir = cli.artifactDir == null
      ? null
      : Directory(cli.artifactDir!).absolute.path;

  final activeExternal = <_ExternalTargetSpec>[];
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
          '${spec.tag})';
      stderr.writeln('Skipping ${spec.targetId}: $msg');
      skippedTargets.add(<String, Object?>{
        'targetId': spec.targetId,
        'tag': spec.tag,
        'reason': msg,
      });
    }
  }

  if (activeExternal.isNotEmpty) {
    await _prepareRunnerWorkspace(root, activeExternal);
  }

  final targetReports = <Map<String, Object?>>[];

  if (cli.selectedTargets.contains('fp_signal')) {
    stderr.writeln('Running fp_signal benchmark...');
    targetReports.add(
      await _runSubprocessTarget(
        workingDirectory: root,
        scriptPath: 'benchmark/signal_harness.dart',
        cli: cli,
        targetArtifactDir: resolvedArtifactDir == null
            ? null
            : '$resolvedArtifactDir/fp_signal',
      ),
    );
  }

  final runnerDir = Directory('${root.path}/benchmark/.signal_runner');
  for (final spec in activeExternal) {
    stderr.writeln('Running ${spec.targetId} (${spec.tag}) benchmark...');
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
    stderr.writeln('No selected benchmark targets could be executed.');
    exitCode = 1;
    return;
  }

  final fpReport = targetReports.cast<Map<String, Object?>?>().firstWhere(
    (r) => r?['targetId'] == 'fp_signal',
    orElse: () => null,
  );
  final diffsByTarget = <String, Map<String, Object?>>{};
  if (fpReport != null) {
    final fpSuite = fpReport['suite']! as Map<String, Object?>;
    for (final report in targetReports) {
      final id = report['targetId']! as String;
      if (id == 'fp_signal') continue;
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
    if (diffsByTarget.isNotEmpty) 'diffsVsFpSignal': diffsByTarget,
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
