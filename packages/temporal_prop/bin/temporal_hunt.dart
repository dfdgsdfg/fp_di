// Pure-Dart Ephyra-style inductive PBT runner with Dart VM native line
// coverage, run-to-run hill-climbing diffs, and counterexample corpus saving.
//
// Usage:
//   dart run temporal_prop:temporal_hunt run \
//     --target <dart-entrypoint> \
//     [--coverage] [--scope <path-substring>] [--scope-root <dir>] \
//     [--timeout <seconds>] [--out <report.json>] [--out-dir <dir>] \
//     [--no-artifacts] [--source-hash <path=hash>] \
//     [--source-hashes-file <path.json>] [--corpus <dir>] [--json] \
//     [-- <target-args...>]
//
//   dart run temporal_prop:temporal_hunt diff before.json after.json [--json]
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/pbt.dart';

/// CLI entrypoint for `temporal_prop:temporal_hunt`.
Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first == '-h' || args.first == '--help') {
    _printUsage();
    return;
  }

  final command = args.first;
  final rest = args.sublist(1);

  switch (command) {
    case 'run':
      await _runCommand(rest);
    case 'diff':
      await _diffCommand(rest);
    default:
      stderr.writeln('ERROR: unknown subcommand "$command"');
      _printUsage();
      exitCode = 2;
  }
}

void _printUsage() {
  stdout.writeln('''
temporal_hunt — Pure-Dart & Flutter inductive PBT & coverage CLI

Commands:
  run   --target <script_or_test.dart> [--flutter] [--coverage]
        [--scope <substring>] [--scope-root <dir>] [--timeout <seconds>]
        [--out <report.json>] [--out-dir <dir>] [--no-artifacts]
        [--source-hash <path=hash>] [--source-hashes-file <path.json>]
        [--corpus <dir>] [--json] [-- <target-args...>]
  diff  <before.json> <after.json> [--json]
''');
}

File? _findPackageConfigFrom(Directory startDir) {
  var dir = startDir.absolute;
  while (true) {
    final candidate = File('${dir.path}/.dart_tool/package_config.json');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) return null;
    dir = parent;
  }
}

Map<String, Object?> _readJsonObjectFile(String path) {
  final decoded = jsonDecode(File(path).readAsStringSync());
  if (decoded is! Map<String, dynamic>) {
    throw FormatException('Expected a JSON object in $path');
  }
  return decoded.cast<String, Object?>();
}

Future<void> _diffCommand(List<String> args) async {
  var asJson = false;
  final paths = <String>[];
  for (final a in args) {
    if (a == '--json') {
      asJson = true;
    } else if (a.startsWith('-')) {
      stderr.writeln('ERROR: unknown option "$a"');
      exitCode = 2;
      return;
    } else {
      paths.add(a);
    }
  }
  if (paths.length != 2) {
    stderr.writeln('ERROR: diff requires <before.json> <after.json>');
    exitCode = 2;
    return;
  }

  final Map<String, Object?> before;
  final Map<String, Object?> after;
  try {
    before = _readJsonObjectFile(paths[0]);
    after = _readJsonObjectFile(paths[1]);
  } on Object catch (e) {
    stderr.writeln('ERROR: failed to read diff inputs: $e');
    exitCode = 2;
    return;
  }
  final diff = TemporalPbtDiff.compare(before, after);

  if (asJson) {
    stdout.writeln(diff.toJsonString());
  } else {
    stdout.write(diff.formatSummary());
  }
}

Future<void> _runCommand(List<String> args) async {
  String? target;
  String? scope;
  String? scopeRootArg;
  String? outPath;
  String? outDirArg;
  String? corpusDir;
  var isFlutter = false;
  var withCoverage = false;
  var noArtifacts = false;
  var asJson = false;
  var timeoutSeconds = 120;
  final sourceHashes = <String, String>{};
  final targetArgs = <String>[];

  String? readFlagValue(String flag, int index) {
    if (index + 1 >= args.length) {
      stderr.writeln('ERROR: $flag requires a value');
      exitCode = 2;
      return null;
    }
    return args[index + 1];
  }

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--') {
      targetArgs.addAll(args.sublist(i + 1));
      break;
    } else if (arg == '--target') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      target = val;
    } else if (arg == '--scope') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      scope = val;
    } else if (arg == '--scope-root') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      scopeRootArg = val;
    } else if (arg == '--out') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      outPath = val;
    } else if (arg == '--out-dir') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      outDirArg = val;
    } else if (arg == '--no-artifacts') {
      noArtifacts = true;
    } else if (arg == '--source-hash') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      final eq = val.indexOf('=');
      if (eq <= 0 || eq >= val.length - 1) {
        stderr.writeln('ERROR: --source-hash expects <path=hash> (got "$val")');
        exitCode = 2;
        return;
      }
      sourceHashes[val.substring(0, eq)] = val.substring(eq + 1);
    } else if (arg == '--source-hashes-file') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      try {
        final decoded = _readJsonObjectFile(val);
        for (final entry in decoded.entries) {
          if (entry.value is! String) {
            throw FormatException(
              'Expected string hash for "${entry.key}", '
              'got ${entry.value.runtimeType}',
            );
          }
          sourceHashes[entry.key] = entry.value! as String;
        }
      } on Object catch (e) {
        stderr.writeln('ERROR: failed to read --source-hashes-file "$val": $e');
        exitCode = 2;
        return;
      }
    } else if (arg == '--corpus') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      corpusDir = val;
    } else if (arg == '--timeout') {
      final val = readFlagValue(arg, i++);
      if (val == null) return;
      final parsed = int.tryParse(val);
      if (parsed == null || parsed <= 0) {
        stderr.writeln(
          'ERROR: --timeout must be a positive integer (got "$val")',
        );
        exitCode = 2;
        return;
      }
      timeoutSeconds = parsed;
    } else if (arg == '--flutter') {
      isFlutter = true;
    } else if (arg == '--coverage') {
      withCoverage = true;
    } else if (arg == '--json') {
      asJson = true;
    } else {
      stderr.writeln('ERROR: unknown option "$arg"');
      exitCode = 2;
      return;
    }
  }

  if (target == null) {
    stderr.writeln('ERROR: --target <script.dart> is required');
    exitCode = 2;
    return;
  }

  final targetFile = File(target).absolute;
  final config =
      _findPackageConfigFrom(targetFile.parent) ??
      _findPackageConfigFrom(Directory.current.absolute);
  if (!isFlutter && config == null) {
    stderr.writeln(
      'ERROR: Missing .dart_tool/package_config.json. '
      'Run `dart pub get` or `flutter pub get` first.',
    );
    exitCode = 2;
    return;
  }

  final packageRoot = _resolvePackageRoot(targetFile, config);
  final scopeRoot = scopeRootArg != null
      ? Directory(scopeRootArg).absolute.path
      : packageRoot;
  final startedAt = DateTime.now().toUtc();
  final resolvedOutDir = noArtifacts
      ? null
      : (outDirArg ??
            '$packageRoot/${temporalArtifactPathFor(_targetSlug(targetFile))}');
  final targetSlug = _targetSlug(targetFile);
  final immutableSourceHashes = Map<String, String>.unmodifiable(sourceHashes);
  final baseProvenance = <String, Object?>{
    ...collectDefaultTemporalProvenance(),
    'target': targetFile.path,
  };
  if (resolvedOutDir != null) {
    final gitHead = await _tryReadGitHead(packageRoot);
    if (gitHead != null) {
      baseProvenance['gitHead'] = gitHead;
    }
    writeTemporalArtifactManifestSync(
      TemporalArtifactManifest.running(
        name: targetSlug,
        startedAt: startedAt,
        provenance: baseProvenance,
        sourceHashes: immutableSourceHashes,
      ),
      directoryPath: resolvedOutDir,
    );
  }

  if (isFlutter) {
    await _runFlutterHunt(
      targetFile: targetFile,
      targetSlug: targetSlug,
      packageRoot: packageRoot,
      scopeRoot: scopeRoot,
      scope: scope,
      withCoverage: withCoverage,
      hasPackageConfig: config != null,
      timeoutSeconds: timeoutSeconds,
      outPath: outPath,
      outDir: resolvedOutDir,
      startedAt: startedAt,
      baseProvenance: baseProvenance,
      sourceHashes: immutableSourceHashes,
      corpusDir: corpusDir,
      asJson: asJson,
      targetArgs: targetArgs,
    );
    return;
  }

  final vmArgs = <String>[
    '--enable-asserts',
    '--packages=${config!.path}',
    if (withCoverage) ...[
      '--enable-vm-service=0',
      '--pause-isolates-on-exit',
      '--disable-service-auth-codes',
    ],
    targetFile.path,
    ...targetArgs,
  ];

  final process = await Process.start(
    Platform.resolvedExecutable,
    vmArgs,
    environment: resolvedOutDir != null
        ? {'TEMPORAL_HUNT_OUT_DIR': resolvedOutDir}
        : null,
  );
  final stdoutLines = <String>[];
  final stderrBuf = StringBuffer();
  final vmServiceUriCompleter = Completer<Uri?>();
  var processHasExited = false;

  final processExited = process.exitCode.then((code) {
    processHasExited = true;
    if (!vmServiceUriCompleter.isCompleted) {
      vmServiceUriCompleter.complete(null);
    }
    return code;
  });

  final vmServicePattern = RegExp(r'listening on (http://[^\s]+)');

  final stdoutSub = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) {
        final match = vmServicePattern.firstMatch(line);
        if (match != null && !vmServiceUriCompleter.isCompleted) {
          vmServiceUriCompleter.complete(Uri.parse(match.group(1)!));
          return;
        }
        if (line.startsWith('The Dart DevTools debugger')) return;
        stdoutLines.add(line);
      });

  final stderrSub = process.stderr
      .transform(utf8.decoder)
      .listen(stderrBuf.write);
  final stdoutDone = stdoutSub.asFuture<void>();
  final stderrDone = stderrSub.asFuture<void>();

  final timeout = Duration(seconds: timeoutSeconds);
  final deadline = DateTime.now().add(timeout);

  Duration remaining() {
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) {
      throw TimeoutException('Timed out after ${timeoutSeconds}s');
    }
    return left;
  }

  Future<void> terminateAndReap() async {
    process.kill(ProcessSignal.sigkill);
    try {
      await processExited.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // Best-effort wait after SIGKILL.
    }
    await stdoutSub.cancel();
    await stderrSub.cancel();
  }

  Map<String, Object?>? coverageJson;
  try {
    if (withCoverage) {
      final serviceUri = await vmServiceUriCompleter.future.timeout(
        remaining(),
      );
      if (serviceUri != null) {
        coverageJson = await _collectVmLineCoverage(
          serviceUri,
          configFile: config,
          scopeRoot: scopeRoot,
          scopeFilter: scope,
          deadline: deadline,
          timeoutSeconds: timeoutSeconds,
          processExited: processExited,
          hasProcessExited: () => processHasExited,
        );
      }
    }
  } on TimeoutException catch (e) {
    await terminateAndReap();
    if (resolvedOutDir != null) {
      await _writeTerminalManifest(
        outDir: resolvedOutDir,
        name: targetSlug,
        status: 'incomplete',
        startedAt: startedAt,
        baseProvenance: baseProvenance,
        sourceHashes: immutableSourceHashes,
        reason: 'Timed out after ${timeoutSeconds}s: $e',
      );
    }
    stderr.writeln('ERROR: target timed out after ${timeoutSeconds}s: $e');
    if (stderrBuf.isNotEmpty) stderr.writeln(stderrBuf);
    exitCode = 124;
    return;
  } on Object catch (e) {
    await terminateAndReap();
    if (resolvedOutDir != null) {
      await _writeTerminalManifest(
        outDir: resolvedOutDir,
        name: targetSlug,
        status: 'failed',
        startedAt: startedAt,
        baseProvenance: baseProvenance,
        sourceHashes: immutableSourceHashes,
        reason: 'Coverage collection failed: $e',
      );
    }
    stderr.writeln('ERROR: coverage collection failed: $e');
    if (stderrBuf.isNotEmpty) stderr.writeln(stderrBuf);
    exitCode = 1;
    return;
  }

  final int procExitCode;
  try {
    procExitCode = await processExited.timeout(remaining());
    await stdoutDone.timeout(const Duration(seconds: 2), onTimeout: () {});
    await stderrDone.timeout(const Duration(seconds: 2), onTimeout: () {});
  } on TimeoutException {
    await terminateAndReap();
    if (resolvedOutDir != null) {
      await _writeTerminalManifest(
        outDir: resolvedOutDir,
        name: targetSlug,
        status: 'incomplete',
        startedAt: startedAt,
        baseProvenance: baseProvenance,
        sourceHashes: immutableSourceHashes,
        reason: 'Target process did not exit within ${timeoutSeconds}s',
      );
    }
    stderr.writeln(
      'ERROR: target process did not exit within ${timeoutSeconds}s.',
    );
    if (stderrBuf.isNotEmpty) stderr.writeln(stderrBuf);
    exitCode = 124;
    return;
  }
  await stdoutSub.cancel();
  await stderrSub.cancel();

  final rawStdout = stdoutLines.join('\n').trim();
  await _finalizeHuntOutput(
    rawStdout: rawStdout,
    stderrBuf: stderrBuf,
    procExitCode: procExitCode,
    coverageJson: coverageJson,
    corpusDir: corpusDir,
    outPath: outPath,
    outDir: resolvedOutDir,
    targetName: targetSlug,
    baseProvenance: baseProvenance,
    sourceHashes: immutableSourceHashes,
    startedAt: startedAt,
    asJson: asJson,
  );
}

String _resolvePackageRoot(File targetFile, File? config) {
  var dir = targetFile.parent.absolute;
  while (true) {
    if (File('${dir.path}/pubspec.yaml').existsSync()) {
      return dir.path;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  if (config != null) {
    final configParent = config.parent.parent;
    if (configParent.existsSync()) return configParent.path;
  }
  return Directory.current.absolute.path;
}

Future<void> _runFlutterHunt({
  required File targetFile,
  required String targetSlug,
  required String packageRoot,
  required String scopeRoot,
  required String? scope,
  required bool withCoverage,
  required bool hasPackageConfig,
  required int timeoutSeconds,
  required String? outPath,
  required String? outDir,
  required DateTime startedAt,
  required Map<String, Object?> baseProvenance,
  required Map<String, String> sourceHashes,
  required String? corpusDir,
  required bool asJson,
  required List<String> targetArgs,
}) async {
  Directory? tempDir;
  File? lcovFile;
  if (withCoverage) {
    tempDir = await Directory.systemTemp.createTemp('temporal_hunt_lcov_');
    lcovFile = File('${tempDir.path}/lcov.info');
  }

  final flutterCmd = Platform.isWindows ? 'flutter.bat' : 'flutter';
  final flutterArgs = <String>[
    'test',
    if (hasPackageConfig && !targetArgs.contains('--no-pub')) '--no-pub',
    '--reporter',
    'expanded',
    if (lcovFile != null) ...['--coverage', '--coverage-path', lcovFile.path],
    ...targetArgs,
    targetFile.path,
  ];

  final process = await Process.start(
    flutterCmd,
    flutterArgs,
    workingDirectory: packageRoot,
    environment: outDir != null ? {'TEMPORAL_HUNT_OUT_DIR': outDir} : null,
  );
  final stdoutLines = <String>[];
  final stderrBuf = StringBuffer();
  final stdoutDone = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(stdoutLines.add)
      .asFuture<void>();
  final stderrDone = process.stderr
      .transform(utf8.decoder)
      .listen(stderrBuf.write)
      .asFuture<void>();

  final int procExitCode;
  try {
    procExitCode = await process.exitCode.timeout(
      Duration(seconds: timeoutSeconds),
    );
    await stdoutDone.timeout(const Duration(seconds: 2), onTimeout: () {});
    await stderrDone.timeout(const Duration(seconds: 2), onTimeout: () {});

    Map<String, Object?>? coverageJson;
    if (lcovFile != null && lcovFile.existsSync()) {
      coverageJson = _parseLcovCoverage(
        lcovFile,
        packageRoot: packageRoot,
        scopeRoot: scopeRoot,
        scopeFilter: scope,
      );
    }

    await _finalizeHuntOutput(
      rawStdout: stdoutLines.join('\n').trim(),
      stderrBuf: stderrBuf,
      procExitCode: procExitCode,
      coverageJson: coverageJson,
      corpusDir: corpusDir,
      outPath: outPath,
      outDir: outDir,
      targetName: targetSlug,
      baseProvenance: baseProvenance,
      sourceHashes: sourceHashes,
      startedAt: startedAt,
      asJson: asJson,
    );
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () => -1,
    );
    if (outDir != null) {
      await _writeTerminalManifest(
        outDir: outDir,
        name: targetSlug,
        status: 'incomplete',
        startedAt: startedAt,
        baseProvenance: baseProvenance,
        sourceHashes: sourceHashes,
        reason: 'flutter test did not exit within ${timeoutSeconds}s',
      );
    }
    stderr.writeln(
      'ERROR: flutter test did not exit within ${timeoutSeconds}s.',
    );
    if (stderrBuf.isNotEmpty) stderr.writeln(stderrBuf);
    exitCode = 124;
  } finally {
    if (tempDir != null && tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } on FileSystemException {
        // Best-effort temp directory cleanup.
      }
    }
  }
}

Map<String, Object?> _extractReportJson(String rawStdout) {
  const beginMarker = 'TEMPORAL_HUNT_JSON_BEGIN';
  const endMarker = 'TEMPORAL_HUNT_JSON_END';
  String payload = rawStdout;
  final markerStart = rawStdout.lastIndexOf(beginMarker);
  if (markerStart >= 0) {
    final afterBegin = markerStart + beginMarker.length;
    final markerEnd = rawStdout.indexOf(endMarker, afterBegin);
    if (markerEnd > afterBegin) {
      payload = rawStdout.substring(afterBegin, markerEnd).trim();
    }
  }
  final jsonStart = payload.indexOf('{');
  final jsonEnd = payload.lastIndexOf('}');
  if (jsonStart >= 0 && jsonEnd > jsonStart) {
    payload = payload.substring(jsonStart, jsonEnd + 1);
  }
  final decoded = jsonDecode(payload);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Expected a JSON object from target stdout');
  }
  return decoded.cast<String, Object?>();
}

Future<void> _writeTerminalManifest({
  required String outDir,
  required String name,
  required String status,
  required DateTime startedAt,
  required Map<String, Object?> baseProvenance,
  required Map<String, String> sourceHashes,
  required String reason,
}) async {
  await writeTemporalArtifactManifest(
    TemporalArtifactManifest(
      name: name,
      status: status,
      startedAt: startedAt,
      completedAt: DateTime.now().toUtc(),
      provenance: <String, Object?>{...baseProvenance, 'error': reason},
      sourceHashes: sourceHashes,
      files: const <String>['manifest.json'],
    ),
    directoryPath: outDir,
  );
}

Future<void> _finalizeHuntOutput({
  required String rawStdout,
  required StringBuffer stderrBuf,
  required int procExitCode,
  required Map<String, Object?>? coverageJson,
  required String? corpusDir,
  required String? outPath,
  required String? outDir,
  required String targetName,
  required Map<String, Object?> baseProvenance,
  required Map<String, String> sourceHashes,
  required DateTime startedAt,
  required bool asJson,
}) async {
  if (rawStdout.isEmpty) {
    if (outDir != null) {
      await _writeTerminalManifest(
        outDir: outDir,
        name: targetName,
        status: 'failed',
        startedAt: startedAt,
        baseProvenance: baseProvenance,
        sourceHashes: sourceHashes,
        reason: 'Target exited ($procExitCode) without JSON output',
      );
    }
    stderr.writeln('ERROR: target exited ($procExitCode) without JSON output.');
    if (stderrBuf.isNotEmpty) stderr.writeln(stderrBuf);
    exitCode = procExitCode == 0 ? 1 : procExitCode;
    return;
  }

  final Map<String, Object?> report;
  try {
    report = _extractReportJson(rawStdout);
  } on FormatException catch (e) {
    if (outDir != null) {
      await _writeTerminalManifest(
        outDir: outDir,
        name: targetName,
        status: 'failed',
        startedAt: startedAt,
        baseProvenance: baseProvenance,
        sourceHashes: sourceHashes,
        reason: 'Failed to parse target JSON output: $e',
      );
    }
    stderr.writeln('ERROR: failed to parse target JSON output: $e');
    stderr.writeln(rawStdout);
    exitCode = 1;
    return;
  }

  if (coverageJson != null) {
    report['codeCoverage'] = coverageJson;
  }

  if (corpusDir != null && report['counterexample'] is Map) {
    final ce = (report['counterexample']! as Map).cast<String, Object?>();
    final dir = Directory(corpusDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final genName = _sanitize(ce['generatorName'] as String? ?? 'gen');
    final propName = _sanitize(ce['propertyName'] as String? ?? 'prop');
    final seed = ce['seed'] ?? 0;
    final ceFile = File('${dir.path}/${genName}_${propName}_seed$seed.json');
    await ceFile.writeAsString(const JsonEncoder.withIndent('  ').convert(ce));
    report['savedCounterexamplePath'] = ceFile.path;
  }

  if (procExitCode != 0) {
    report['targetExitCode'] = procExitCode;
    if (stderrBuf.isNotEmpty) {
      stderr.writeln(stderrBuf);
    }
  }

  if (outDir != null) {
    final stateGraphRaw = report['stateGraph'] ?? report['observedStateGraph'];
    final existingScreenshots = stateGraphRaw is Map
        ? ((stateGraphRaw['screenshotFiles'] as Map?)?.cast<String, String>() ??
              const <String, String>{})
        : const <String, String>{};
    final ceRaw = report['counterexample'];
    final existingFilmstrip = <int, String>{};
    if (ceRaw is Map && ceRaw['filmstrip'] is List) {
      for (final raw in ceRaw['filmstrip'] as List) {
        if (raw is Map) {
          final step = (raw['stepIndex'] as num?)?.toInt();
          final file = raw['file'] as String?;
          if (step != null && file != null) {
            existingFilmstrip[step] = file;
          }
        }
      }
    }
    final bundle = TemporalArtifactBundle.fromReportJson(
      report,
      startedAt: startedAt,
      provenance: baseProvenance,
      sourceHashes: sourceHashes,
      existingScreenshotPaths: existingScreenshots,
      existingFilmstripPaths: existingFilmstrip,
    );
    final writtenDir = await writeTemporalArtifactBundle(
      bundle,
      directoryPath: outDir,
    );
    report['artifactDir'] = writtenDir;
    report['manifestPath'] = '$writtenDir/manifest.json';
  }

  final formatted = const JsonEncoder.withIndent('  ').convert(report);
  if (outPath != null) {
    final file = File(outPath);
    if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
    await file.writeAsString(formatted);
  }

  if (asJson) {
    stdout.writeln(formatted);
  } else {
    _printHumanSummary(report);
  }

  if (procExitCode != 0) {
    exitCode = procExitCode;
  } else if (report['status'] != 'passed') {
    exitCode = 1;
  }
}

String _targetSlug(File targetFile) {
  final normalized = _normalizeSeparators(targetFile.path);
  final slash = normalized.lastIndexOf('/');
  final base = slash >= 0 ? normalized.substring(slash + 1) : normalized;
  return base.endsWith('.dart') ? base.substring(0, base.length - 5) : base;
}

Future<String?> _tryReadGitHead(String workingDirectory) async {
  try {
    final proc = await Process.run('git', const [
      'rev-parse',
      'HEAD',
    ], workingDirectory: workingDirectory).timeout(const Duration(seconds: 2));
    if (proc.exitCode != 0) return null;
    final out = (proc.stdout as String).trim();
    return out.isEmpty ? null : out;
  } on Object {
    return null;
  }
}

void _printHumanSummary(Map<String, Object?> report) {
  stdout.writeln(
    '[temporal_hunt] ${report['generatorName']} :: status=${report['status']} '
    '(seed=${report['seed']}, runs=${report['runsCompleted']}, '
    'steps=${report['totalSteps']})',
  );
  final cov = report['codeCoverage'];
  if (cov is Map) {
    final rate = ((cov['lineHitRate'] as num?)?.toDouble() ?? 0) * 100;
    stdout.writeln(
      '  Code Coverage: ${rate.toStringAsFixed(1)}% '
      '(${cov['hitLines']}/${cov['totalExecutableLines']} lines)',
    );
    final hotspots = cov['uncoveredHotspots'];
    if (hotspots is List && hotspots.isNotEmpty) {
      stdout.writeln('  Uncovered Hotspots:');
      for (final h in hotspots.take(10)) {
        stdout.writeln('    - $h');
      }
    }
  }
  final vacuous = report['vacuousProperties'];
  if (vacuous is List && vacuous.isNotEmpty) {
    stdout.writeln('  Vacuous Properties: ${vacuous.join(', ')}');
  }
  final saved = report['savedCounterexamplePath'];
  if (saved != null) {
    stdout.writeln('  Saved Counterexample: $saved');
  }
  final artifactDir = report['artifactDir'];
  if (artifactDir != null) {
    stdout.writeln(
      '  Artifacts: $artifactDir (manifest.json, report.md, *.csv)',
    );
  }
}

String _sanitize(String raw) => raw.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

// ---------------------------------------------------------------------------
// Zero-dependency Dart VM Service Coverage Collector (JSON-RPC 2.0)
// ---------------------------------------------------------------------------

typedef _RpcCall =
    Future<Map<String, Object?>> Function(
      String method, [
      Map<String, Object?> params,
    ]);

Future<Map<String, Object?>> _collectVmLineCoverage(
  Uri httpServiceUri, {
  required File configFile,
  required String scopeRoot,
  String? scopeFilter,
  required DateTime deadline,
  required int timeoutSeconds,
  required Future<int> processExited,
  required bool Function() hasProcessExited,
}) async {
  Duration remaining([Duration? cap]) {
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) {
      throw TimeoutException('Timed out after ${timeoutSeconds}s');
    }
    if (cap != null && left > cap) return cap;
    return left;
  }

  final wsUri = httpServiceUri.replace(
    scheme: 'ws',
    path: httpServiceUri.path.endsWith('/')
        ? '${httpServiceUri.path}ws'
        : '${httpServiceUri.path}/ws',
  );
  final socket = await WebSocket.connect(wsUri.toString()).timeout(remaining());
  var nextId = 1;
  var socketClosed = false;
  final pending = <int, Completer<Map<String, Object?>>>{};

  void failPending(Object err, [StackTrace? st]) {
    socketClosed = true;
    final items = pending.values.toList(growable: false);
    pending.clear();
    for (final c in items) {
      if (!c.isCompleted) {
        c.completeError(err, st ?? StackTrace.current);
      }
    }
  }

  final sub = socket.listen(
    (raw) {
      final msg = (jsonDecode(raw as String) as Map<String, dynamic>)
          .cast<String, Object?>();
      final id = msg['id'] as int?;
      if (id != null && pending.containsKey(id)) {
        final completer = pending.remove(id)!;
        if (msg.containsKey('error')) {
          completer.completeError(
            StateError('VM service error: ${msg['error']}'),
          );
        } else {
          completer.complete(
            (msg['result'] as Map<String, dynamic>).cast<String, Object?>(),
          );
        }
      }
    },
    onError: (Object err, StackTrace st) => failPending(err, st),
    onDone: () => failPending(StateError('VM service WebSocket disconnected')),
    cancelOnError: true,
  );

  Future<Map<String, Object?>> rpc(
    String method, [
    Map<String, Object?> params = const {},
  ]) {
    if (socketClosed) {
      return Future<Map<String, Object?>>.error(
        StateError('VM service WebSocket disconnected'),
      );
    }
    final id = nextId++;
    final completer = Completer<Map<String, Object?>>();
    pending[id] = completer;
    try {
      socket.add(
        jsonEncode(<String, Object?>{
          'jsonrpc': '2.0',
          'id': id,
          'method': method,
          'params': params,
        }),
      );
    } on Object catch (err, st) {
      pending.remove(id);
      return Future<Map<String, Object?>>.error(err, st);
    }
    return completer.future.timeout(
      remaining(),
      onTimeout: () {
        pending.remove(id);
        throw TimeoutException(
          'VM service RPC "$method" timed out after ${timeoutSeconds}s',
        );
      },
    );
  }

  final collectedIsolates = <String>{};
  String? mainIsolateId;
  final fileHits = <String, Set<int>>{};
  final fileMisses = <String, Set<int>>{};
  final canonicalRoot = _canonicalDirPath(Directory(scopeRoot));
  final packageUriMap = _loadPackageUriMap(configFile);

  Future<bool> confirmExitedOnDisconnect() async {
    if (collectedIsolates.isEmpty) return false;
    try {
      await processExited.timeout(const Duration(milliseconds: 500));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  try {
    // Poll until every exiting isolate has been collected and resumed so
    // parent/child isolate teardown never deadlocks on PauseExit, keeping the
    // main isolate paused until all worker isolates finish exiting.
    while (!hasProcessExited()) {
      final Map<String, Object?> vm;
      try {
        vm = await rpc('getVM');
      } on TimeoutException {
        rethrow;
      } on Object {
        if (await confirmExitedOnDisconnect()) break;
        rethrow;
      }

      final isolates = (vm['isolates'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      if (isolates.isEmpty) {
        if (collectedIsolates.isNotEmpty) break;
        await Future<void>.delayed(remaining(const Duration(milliseconds: 25)));
        continue;
      }

      if (mainIsolateId == null) {
        final namedMain = isolates.where((r) => r['name'] == 'main');
        mainIsolateId =
            (namedMain.isNotEmpty ? namedMain.first : isolates.first)['id']
                as String;
      }

      var madeProgress = false;
      for (final isoRef in isolates) {
        final isoId = isoRef['id'] as String;
        if (collectedIsolates.contains(isoId)) continue;

        final Map<String, Object?> iso;
        try {
          iso = await rpc('getIsolate', {'isolateId': isoId});
        } on TimeoutException {
          rethrow;
        } on Object {
          if (socketClosed) {
            if (await confirmExitedOnDisconnect()) {
              return _buildCoverageReport(fileHits, fileMisses);
            }
            rethrow;
          }
          continue;
        }

        final pauseEvent = iso['pauseEvent'] as Map<String, dynamic>?;
        final kind = pauseEvent?['kind'] as String?;
        if (kind != 'PauseExit') continue;

        await _recordIsolateCoverage(
          isoId: isoId,
          rpc: rpc,
          canonicalRoot: canonicalRoot,
          packageUriMap: packageUriMap,
          scopeFilter: scopeFilter,
          fileHits: fileHits,
          fileMisses: fileMisses,
        );
        collectedIsolates.add(isoId);
        madeProgress = true;

        if (isoId != mainIsolateId) {
          try {
            await rpc('resume', {'isolateId': isoId});
          } on TimeoutException {
            rethrow;
          } on Object {
            // Ignore resume error if the worker finished right after step.
          }
        }
      }

      if (collectedIsolates.contains(mainIsolateId) &&
          isolates.every((r) => r['id'] == mainIsolateId)) {
        try {
          await rpc('resume', {'isolateId': mainIsolateId});
        } on TimeoutException {
          rethrow;
        } on Object {
          // Ignore resume disconnect race once final isolate resumes.
        }
        break;
      }

      if (hasProcessExited()) break;
      if (!madeProgress) {
        await Future<void>.delayed(remaining(const Duration(milliseconds: 30)));
      }
    }
  } finally {
    if (!hasProcessExited() && !socketClosed) {
      try {
        final vm = await rpc(
          'getVM',
        ).timeout(const Duration(milliseconds: 500));
        final isolates = (vm['isolates'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        for (final isoRef in isolates) {
          final isoId = isoRef['id'] as String;
          final iso = await rpc('getIsolate', {
            'isolateId': isoId,
          }).timeout(const Duration(milliseconds: 500));
          final kind =
              (iso['pauseEvent'] as Map<String, dynamic>?)?['kind'] as String?;
          if (kind == 'PauseExit' || kind == 'PauseStart') {
            await rpc('resume', {
              'isolateId': isoId,
            }).timeout(const Duration(milliseconds: 500));
          }
        }
      } on Object {
        // Best-effort cleanup resume before closing socket.
      }
    }
    await sub.cancel();
    await socket.close();
  }

  return _buildCoverageReport(fileHits, fileMisses);
}

Map<String, Object?> _buildCoverageReport(
  Map<String, Set<int>> fileHits,
  Map<String, Set<int>> fileMisses,
) {
  var totalExec = 0;
  var totalHit = 0;
  final filesOut = <String, Object?>{};
  final uncoveredHotspots = <String>[];

  final sortedFiles = <String>{...fileHits.keys, ...fileMisses.keys}.toList()
    ..sort();
  for (final relPath in sortedFiles) {
    final hits = fileHits[relPath] ?? const <int>{};
    final rawMisses = fileMisses[relPath] ?? const <int>{};
    final misses = rawMisses.difference(hits);
    final exec = hits.length + misses.length;
    if (exec == 0) continue;

    totalExec += exec;
    totalHit += hits.length;

    final missRanges = _compressLineRanges(misses);
    filesOut[relPath] = <String, Object?>{
      'hitLines': hits.length,
      'totalExecutableLines': exec,
      'lineHitRate': double.parse((hits.length / exec).toStringAsFixed(4)),
      'uncoveredRanges': missRanges,
    };
    for (final r in missRanges) {
      uncoveredHotspots.add('$relPath:$r');
    }
  }

  final overallRate = totalExec == 0 ? 0.0 : totalHit / totalExec;
  return <String, Object?>{
    'totalExecutableLines': totalExec,
    'hitLines': totalHit,
    'lineHitRate': double.parse(overallRate.toStringAsFixed(4)),
    'uncoveredHotspots': uncoveredHotspots,
    'files': filesOut,
  };
}

bool _matchesScope(String relPath, String? scopeFilter) {
  if (scopeFilter != null) return relPath.contains(scopeFilter);
  return !(relPath.startsWith('agents/') ||
      relPath.contains('/test/') ||
      relPath.startsWith('test/') ||
      relPath.contains('/bin/') ||
      relPath.startsWith('bin/'));
}

Map<String, Object?> _parseLcovCoverage(
  File lcovFile, {
  required String packageRoot,
  required String scopeRoot,
  required String? scopeFilter,
}) {
  final canonicalScopeRoot = _canonicalDirPath(Directory(scopeRoot));
  final prefix = canonicalScopeRoot == '/' ? '/' : '$canonicalScopeRoot/';
  final pkgDir = Directory(packageRoot).absolute;

  final fileHits = <String, Set<int>>{};
  final fileMisses = <String, Set<int>>{};
  String? currentRelPath;

  for (final rawLine in lcovFile.readAsLinesSync()) {
    final line = rawLine.trim();
    if (line.startsWith('SF:')) {
      final sfRaw = line.substring(3);
      final candidate = File(sfRaw).isAbsolute
          ? _canonicalFilePath(sfRaw)
          : _canonicalFilePath('${pkgDir.path}/$sfRaw');
      if (!candidate.startsWith(prefix)) {
        currentRelPath = null;
        continue;
      }
      final relPath = candidate.substring(prefix.length);
      currentRelPath = _matchesScope(relPath, scopeFilter) ? relPath : null;
    } else if (line == 'end_of_record') {
      currentRelPath = null;
    } else if (currentRelPath != null && line.startsWith('DA:')) {
      final parts = line.substring(3).split(',');
      if (parts.length < 2) continue;
      final lineNum = int.tryParse(parts[0]);
      final hits = int.tryParse(parts[1]);
      if (lineNum == null || hits == null) continue;
      if (hits > 0) {
        fileHits.putIfAbsent(currentRelPath, () => <int>{}).add(lineNum);
      } else {
        fileMisses.putIfAbsent(currentRelPath, () => <int>{}).add(lineNum);
      }
    }
  }

  return _buildCoverageReport(fileHits, fileMisses);
}

Future<void> _recordIsolateCoverage({
  required String isoId,
  required _RpcCall rpc,
  required String canonicalRoot,
  required Map<String, Uri> packageUriMap,
  required String? scopeFilter,
  required Map<String, Set<int>> fileHits,
  required Map<String, Set<int>> fileMisses,
}) async {
  final report = await rpc('getSourceReport', {
    'isolateId': isoId,
    'reports': ['Coverage'],
    'forceCompile': true,
  });

  final scripts = (report['scripts'] as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final ranges = (report['ranges'] as List<dynamic>)
      .cast<Map<String, dynamic>>();

  final resolvedScripts = <int, ({String id, String relPath})>{};
  for (var idx = 0; idx < scripts.length; idx++) {
    final script = scripts[idx];
    final uri = script['uri'] as String;
    final relPath = _resolveScopePath(uri, canonicalRoot, packageUriMap);
    if (relPath == null || !_matchesScope(relPath, scopeFilter)) continue;
    resolvedScripts[idx] = (id: script['id'] as String, relPath: relPath);
  }

  final tokenLineMaps = <int, Map<int, int>>{};
  for (final entry in resolvedScripts.entries) {
    final obj = await rpc('getObject', {
      'isolateId': isoId,
      'objectId': entry.value.id,
    });
    final table = obj['tokenPosTable'] as List<dynamic>?;
    if (table == null) continue;
    final map = <int, int>{};
    for (final row in table) {
      final ints = (row as List<dynamic>).cast<int>();
      if (ints.length < 2) continue;
      final line = ints.first;
      for (var j = 1; j < ints.length; j += 2) {
        map[ints[j]] = line;
      }
    }
    tokenLineMaps[entry.key] = map;
  }

  for (final range in ranges) {
    final scriptIndex = range['scriptIndex'] as int;
    final info = resolvedScripts[scriptIndex];
    if (info == null) continue;
    final cov = range['coverage'] as Map<String, dynamic>?;
    if (cov == null) continue;
    final lineMap = tokenLineMaps[scriptIndex];
    if (lineMap == null) continue;

    final hits = fileHits.putIfAbsent(info.relPath, () => <int>{});
    final misses = fileMisses.putIfAbsent(info.relPath, () => <int>{});

    for (final pos in (cov['hits'] as List<dynamic>? ?? const <dynamic>[])) {
      final line = lineMap[pos as int];
      if (line != null) hits.add(line);
    }
    for (final pos in (cov['misses'] as List<dynamic>? ?? const <dynamic>[])) {
      final line = lineMap[pos as int];
      if (line != null) misses.add(line);
    }
  }
}

Map<String, Uri> _loadPackageUriMap(File configFile) {
  if (!configFile.existsSync()) return const {};
  final json =
      jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
  final packages = (json['packages'] as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final result = <String, Uri>{};
  for (final pkg in packages) {
    final name = pkg['name'] as String;
    final rootUri = pkg['rootUri'] as String;
    final pkgUri = pkg['packageUri'] as String? ?? 'lib/';
    final resolvedRoot = configFile.parent.uri.resolve(
      rootUri.endsWith('/') ? rootUri : '$rootUri/',
    );
    result[name] = resolvedRoot.resolve(
      pkgUri.endsWith('/') ? pkgUri : '$pkgUri/',
    );
  }
  return result;
}

String _normalizeSeparators(String path) => path.replaceAll('\\', '/');

String _canonicalDirPath(Directory dir) {
  try {
    if (dir.existsSync()) {
      var p = _normalizeSeparators(dir.resolveSymbolicLinksSync());
      while (p.length > 1 && p.endsWith('/')) {
        p = p.substring(0, p.length - 1);
      }
      return p;
    }
  } on FileSystemException {
    // Fall back to absolute path if link resolution fails.
  }
  var p = _normalizeSeparators(dir.absolute.path);
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

String _canonicalFilePath(String rawPath) {
  final file = File(rawPath).absolute;
  try {
    if (file.existsSync()) {
      return _normalizeSeparators(file.resolveSymbolicLinksSync());
    }
    final resolvedParent = _canonicalDirPath(file.parent);
    final name = _normalizeSeparators(file.uri.pathSegments.last);
    return resolvedParent == '/' ? '/$name' : '$resolvedParent/$name';
  } on FileSystemException {
    return _normalizeSeparators(file.path);
  }
}

String? _resolveScopePath(
  String scriptUri,
  String canonicalRoot,
  Map<String, Uri> packageMap,
) {
  String? absPath;
  if (scriptUri.startsWith('package:')) {
    final body = scriptUri.substring('package:'.length);
    final slash = body.indexOf('/');
    if (slash < 0) return null;
    final pkg = body.substring(0, slash);
    final rest = body.substring(slash + 1);
    final libUri = packageMap[pkg];
    if (libUri == null) return null;
    try {
      final resolved = libUri.resolve(rest);
      if (!resolved.isScheme('file')) return null;
      absPath = _canonicalFilePath(resolved.toFilePath());
    } on FormatException {
      return null;
    }
  } else if (scriptUri.startsWith('file://')) {
    absPath = _canonicalFilePath(Uri.parse(scriptUri).toFilePath());
  }
  if (absPath == null) return null;
  final prefix = canonicalRoot == '/' ? '/' : '$canonicalRoot/';
  if (!absPath.startsWith(prefix)) return null;
  return absPath.substring(prefix.length);
}

List<String> _compressLineRanges(Set<int> lines) {
  if (lines.isEmpty) return const [];
  final sorted = lines.toList()..sort();
  final ranges = <String>[];
  var start = sorted.first;
  var end = sorted.first;
  for (var i = 1; i < sorted.length; i++) {
    final line = sorted[i];
    if (line == end + 1) {
      end = line;
    } else {
      ranges.add(start == end ? '$start' : '$start-$end');
      start = line;
      end = line;
    }
  }
  ranges.add(start == end ? '$start' : '$start-$end');
  return ranges;
}
