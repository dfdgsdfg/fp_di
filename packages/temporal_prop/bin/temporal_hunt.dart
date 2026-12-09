// Pure-Dart Ephyra-style inductive PBT runner with Dart VM native line
// coverage, run-to-run hill-climbing diffs, and counterexample corpus saving.
//
// Usage:
//   dart run temporal_prop:temporal_hunt run \
//     --target <dart-entrypoint> \
//     [--coverage] [--scope <path-substring>] \
//     [--out <report.json>] [--corpus <dir>] [--json] [-- <target-args...>]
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
temporal_hunt — Pure-Dart Ephyra-style inductive PBT & coverage CLI

Commands:
  run   --target <script.dart> [--coverage] [--scope <substring>]
        [--out <report.json>] [--corpus <dir>] [--json] [-- <target-args...>]
  diff  <before.json> <after.json> [--json]
''');
}

File? _findPackageConfig() {
  var dir = Directory.current.absolute;
  while (true) {
    final candidate = File('${dir.path}/.dart_tool/package_config.json');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) return null;
    dir = parent;
  }
}

Future<void> _diffCommand(List<String> args) async {
  final asJson = args.contains('--json');
  final paths = [
    for (final a in args)
      if (!a.startsWith('--')) a,
  ];
  if (paths.length != 2) {
    stderr.writeln('ERROR: diff requires <before.json> <after.json>');
    exitCode = 2;
    return;
  }

  final before =
      (jsonDecode(await File(paths[0]).readAsString()) as Map<String, dynamic>)
          .cast<String, Object?>();
  final after =
      (jsonDecode(await File(paths[1]).readAsString()) as Map<String, dynamic>)
          .cast<String, Object?>();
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
  String? outPath;
  String? corpusDir;
  var withCoverage = false;
  var asJson = false;
  var timeoutSeconds = 120;
  final targetArgs = <String>[];

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--') {
      targetArgs.addAll(args.sublist(i + 1));
      break;
    } else if (arg == '--target' && i + 1 < args.length) {
      target = args[++i];
    } else if (arg == '--scope' && i + 1 < args.length) {
      scope = args[++i];
    } else if (arg == '--out' && i + 1 < args.length) {
      outPath = args[++i];
    } else if (arg == '--corpus' && i + 1 < args.length) {
      corpusDir = args[++i];
    } else if (arg == '--timeout' && i + 1 < args.length) {
      timeoutSeconds = int.parse(args[++i]);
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

  final config = _findPackageConfig();
  if (config == null) {
    stderr.writeln(
      'ERROR: Missing .dart_tool/package_config.json. '
      'Run `dart pub get` or `flutter pub get` first.',
    );
    exitCode = 2;
    return;
  }

  final vmArgs = <String>[
    '--enable-asserts',
    '--packages=${config.path}',
    if (withCoverage) ...[
      '--enable-vm-service=0',
      '--pause-isolates-on-exit',
      '--disable-service-auth-codes',
    ],
    target,
    ...targetArgs,
  ];

  final process = await Process.start(Platform.resolvedExecutable, vmArgs);
  final stdoutLines = <String>[];
  final stderrBuf = StringBuffer();
  final vmServiceUriCompleter = Completer<Uri>();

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

  final timeout = Duration(seconds: timeoutSeconds);
  final processExited = process.exitCode;
  var processHasExited = false;
  unawaited(processExited.then((_) => processHasExited = true));

  Map<String, Object?>? coverageJson;
  try {
    if (withCoverage) {
      final serviceUri = await vmServiceUriCompleter.future.timeout(timeout);
      coverageJson = await _collectVmLineCoverage(
        serviceUri,
        configFile: config,
        scopeRoot: Directory.current.absolute.path,
        scopeFilter: scope,
        timeout: timeout,
        hasProcessExited: () => processHasExited,
      );
    }
  } on TimeoutException catch (e) {
    process.kill(ProcessSignal.sigkill);
    await stdoutSub.cancel();
    await stderrSub.cancel();
    stderr.writeln('ERROR: target timed out after ${timeoutSeconds}s: $e');
    if (stderrBuf.isNotEmpty) stderr.writeln(stderrBuf);
    exitCode = 124;
    return;
  }

  final int procExitCode;
  try {
    procExitCode = await processExited.timeout(timeout);
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    await stdoutSub.cancel();
    await stderrSub.cancel();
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
  if (rawStdout.isEmpty) {
    stderr.writeln('ERROR: target exited ($procExitCode) without JSON output.');
    if (stderrBuf.isNotEmpty) stderr.writeln(stderrBuf);
    exitCode = procExitCode == 0 ? 1 : procExitCode;
    return;
  }

  final Map<String, Object?> report;
  try {
    final jsonStart = rawStdout.indexOf('{');
    final jsonEnd = rawStdout.lastIndexOf('}');
    final payload = (jsonStart >= 0 && jsonEnd > jsonStart)
        ? rawStdout.substring(jsonStart, jsonEnd + 1)
        : rawStdout;
    report = (jsonDecode(payload) as Map<String, dynamic>)
        .cast<String, Object?>();
  } on FormatException catch (e) {
    stderr.writeln('ERROR: failed to parse target JSON output: $e');
    stderr.writeln(rawStdout);
    exitCode = 1;
    return;
  }

  if (coverageJson != null) {
    report['codeCoverage'] = coverageJson;
  }

  // Save shrunk counterexample corpus artifact when a violation occurred.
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
}

String _sanitize(String raw) => raw.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

// ---------------------------------------------------------------------------
// Zero-dependency Dart VM Service Coverage Collector (JSON-RPC 2.0)
// ---------------------------------------------------------------------------

Future<Map<String, Object?>> _collectVmLineCoverage(
  Uri httpServiceUri, {
  required File configFile,
  required String scopeRoot,
  String? scopeFilter,
  required Duration timeout,
  required bool Function() hasProcessExited,
}) async {
  final wsUri = httpServiceUri.replace(
    scheme: 'ws',
    path: httpServiceUri.path.endsWith('/')
        ? '${httpServiceUri.path}ws'
        : '${httpServiceUri.path}/ws',
  );
  final socket = await WebSocket.connect(wsUri.toString());
  var nextId = 1;
  final pending = <int, Completer<Map<String, Object?>>>{};

  final sub = socket.listen((raw) {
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
  });

  Future<Map<String, Object?>> rpc(
    String method, [
    Map<String, Object?> params = const {},
  ]) {
    final id = nextId++;
    final completer = Completer<Map<String, Object?>>();
    pending[id] = completer;
    socket.add(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return completer.future;
  }

  var allPausedAtExit = false;
  final Map<String, Object?> reportOut;
  Object? resumeError;
  try {
    // Wait until every isolate pauses at exit (bounded by --timeout).
    final deadline = DateTime.now().add(timeout);
    final isolateIds = <String>[];
    while (true) {
      if (hasProcessExited()) break;
      final vm = await rpc('getVM');
      final isolates = (vm['isolates'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final currentIds = <String>[];
      allPausedAtExit = isolates.isNotEmpty;
      for (final isoRef in isolates) {
        final isoId = isoRef['id'] as String;
        currentIds.add(isoId);
        final iso = await rpc('getIsolate', {'isolateId': isoId});
        final pauseEvent = iso['pauseEvent'] as Map<String, dynamic>?;
        final kind = pauseEvent?['kind'] as String?;
        if (kind != 'PauseExit') {
          allPausedAtExit = false;
        }
      }
      if (allPausedAtExit) {
        isolateIds.addAll(currentIds);
        break;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException(
          'Target isolate did not reach PauseExit within '
          '${timeout.inSeconds}s',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    if (isolateIds.isEmpty) {
      return <String, Object?>{
        'totalExecutableLines': 0,
        'hitLines': 0,
        'lineHitRate': 0.0,
        'uncoveredHotspots': const <String>[],
        'files': const <String, Object?>{},
      };
    }

    final packageUriMap = _loadPackageUriMap(configFile, scopeRoot);
    final fileHits = <String, Set<int>>{};
    final fileMisses = <String, Set<int>>{};

    for (final isoId in isolateIds) {
      final report = await rpc('getSourceReport', {
        'isolateId': isoId,
        'reports': ['Coverage'],
        'forceCompile': true,
      });

      final scripts = (report['scripts'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final ranges = (report['ranges'] as List<dynamic>)
          .cast<Map<String, dynamic>>();

      // Map scriptIndex -> file path if within scopeRoot and matching scope.
      final resolvedScripts = <int, ({String id, String relPath})>{};
      for (var idx = 0; idx < scripts.length; idx++) {
        final script = scripts[idx];
        final uri = script['uri'] as String;
        final relPath = _resolveScopePath(uri, scopeRoot, packageUriMap);
        if (relPath == null) continue;
        if (scopeFilter != null && !relPath.contains(scopeFilter)) continue;
        if (scopeFilter == null &&
            (relPath.startsWith('agents/') ||
                relPath.contains('/test/') ||
                relPath.startsWith('test/') ||
                relPath.contains('/bin/') ||
                relPath.startsWith('bin/'))) {
          continue;
        }
        resolvedScripts[idx] = (id: script['id'] as String, relPath: relPath);
      }

      // Fetch tokenPos -> line tables for each matching script in this isolate.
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

        for (final pos
            in (cov['hits'] as List<dynamic>? ?? const <dynamic>[])) {
          final line = lineMap[pos as int];
          if (line != null) hits.add(line);
        }
        for (final pos
            in (cov['misses'] as List<dynamic>? ?? const <dynamic>[])) {
          final line = lineMap[pos as int];
          if (line != null) misses.add(line);
        }
      }
    }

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
    reportOut = <String, Object?>{
      'totalExecutableLines': totalExec,
      'hitLines': totalHit,
      'lineHitRate': double.parse(overallRate.toStringAsFixed(4)),
      'uncoveredHotspots': uncoveredHotspots,
      'files': filesOut,
    };
  } finally {
    // Resume all paused isolates so the child Dart VM exits cleanly.
    if (!hasProcessExited()) {
      try {
        final vm = await rpc('getVM');
        final isolates = (vm['isolates'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        for (final isoRef in isolates) {
          final isoId = isoRef['id'] as String;
          final iso = await rpc('getIsolate', {'isolateId': isoId});
          final kind =
              (iso['pauseEvent'] as Map<String, dynamic>?)?['kind'] as String?;
          if (kind == 'PauseExit' || kind == 'PauseStart') {
            await rpc('resume', {'isolateId': isoId});
          }
        }
      } catch (e) {
        if (allPausedAtExit && !hasProcessExited()) {
          resumeError = e;
        }
      }
    }
    await sub.cancel();
    await socket.close();
  }
  if (resumeError != null) {
    throw StateError(
      'Failed to resume paused target isolate after coverage collection: '
      '$resumeError',
    );
  }
  return reportOut;
}

Map<String, String> _loadPackageUriMap(File configFile, String scopeRoot) {
  if (!configFile.existsSync()) return const {};
  final json =
      jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
  final packages = (json['packages'] as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final result = <String, String>{};
  for (final pkg in packages) {
    final name = pkg['name'] as String;
    final rootUri = pkg['rootUri'] as String;
    final pkgUri = pkg['packageUri'] as String? ?? 'lib/';
    final resolvedRoot = configFile.parent.uri.resolve(
      rootUri.endsWith('/') ? rootUri : '$rootUri/',
    );
    final libDir = resolvedRoot.resolve(
      pkgUri.endsWith('/') ? pkgUri : '$pkgUri/',
    );
    final absPath = libDir.toFilePath();
    if (absPath.startsWith(scopeRoot)) {
      var rel = absPath.substring(scopeRoot.length);
      if (rel.startsWith('/')) rel = rel.substring(1);
      result[name] = rel;
    }
  }
  return result;
}

String? _resolveScopePath(
  String scriptUri,
  String scopeRoot,
  Map<String, String> packageMap,
) {
  if (scriptUri.startsWith('package:')) {
    final body = scriptUri.substring('package:'.length);
    final slash = body.indexOf('/');
    if (slash < 0) return null;
    final pkg = body.substring(0, slash);
    final rest = body.substring(slash + 1);
    final relLib = packageMap[pkg];
    if (relLib == null) return null;
    return '$relLib$rest';
  }
  if (scriptUri.startsWith('file://')) {
    final abs = Uri.parse(scriptUri).toFilePath();
    if (!abs.startsWith(scopeRoot)) return null;
    var rel = abs.substring(scopeRoot.length);
    if (rel.startsWith('/')) rel = rel.substring(1);
    return rel;
  }
  return null;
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
