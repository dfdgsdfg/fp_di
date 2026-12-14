// Lean 4 formal verification runner: pinned toolchain, lake build, axiom audit.
//
// Usage: dart run verification/check_lean.dart
//
// Exits non-zero unless every theorem in Verification/Audit.lean builds cleanly
// with zero `sorryAx` and only standard Lean axioms. See
// specs/verification/formal/spec.md (R-UC-VR-FORM-004, V-T-VR-FORM-005).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'lean_evidence.dart';

const _lockPath = 'verification/toolchain.lock.json';
const _timeout = Duration(minutes: 5);

Future<void> main(List<String> args) async {
  if (args.isNotEmpty) {
    stderr.writeln('ERROR: unknown arguments: ${args.join(' ')}');
    exit(2);
  }

  final lockFile = File(_lockPath);
  if (!lockFile.existsSync()) {
    _incomplete('Missing $_lockPath.');
  }
  final lock = jsonDecode(lockFile.readAsStringSync()) as Map<String, Object?>;
  final leanLock = lock['lean'] as Map<String, Object?>?;
  if (leanLock == null) {
    _incomplete('Missing "lean" entry in $_lockPath.');
  }

  final expectedToolchain = leanLock['toolchain']! as String;
  final expectedVersion = leanLock['version']! as String;
  final projectDir = leanLock['projectDir']! as String;
  final toolchainPath = leanLock['toolchainFile']! as String;

  final toolchainFile = File(toolchainPath);
  if (!toolchainFile.existsSync()) {
    _incomplete('Missing Lean toolchain file at $toolchainPath.');
  }
  final actualToolchain = toolchainFile.readAsStringSync().trim();
  if (actualToolchain != expectedToolchain) {
    _incomplete(
      'Toolchain mismatch in $toolchainPath: '
      '$actualToolchain != $expectedToolchain',
    );
  }

  final env = _augmentedEnv();
  final leanBin = await _resolveTool('lean', env);
  final lakeBin = await _resolveTool('lake', env);

  final versionResult = await Process.run(
    leanBin,
    const ['--version'],
    workingDirectory: projectDir,
    environment: env,
  );
  if (versionResult.exitCode != 0) {
    _incomplete('lean --version failed: ${versionResult.stderr}');
  }
  final leanVersionLine = (versionResult.stdout as String).split('\n').first;
  if (!leanVersionLine.contains(expectedVersion)) {
    _incomplete(
      'Pinned Lean $expectedVersion required; found "$leanVersionLine".',
    );
  }

  final auditSourceFile = File('$projectDir/Verification/Audit.lean');
  if (!auditSourceFile.existsSync()) {
    _incomplete('Missing ${auditSourceFile.path}.');
  }
  final expectedTheorems = extractExpectedTheorems(
    auditSourceFile.readAsStringSync(),
  );

  final buildRun = await _runWithTimeout(
    lakeBin,
    const ['build'],
    workingDirectory: projectDir,
    environment: env,
  );

  final auditRun = buildRun.exitCode == 0
      ? await _runWithTimeout(
          lakeBin,
          const ['env', 'lean', 'Verification/Audit.lean'],
          workingDirectory: projectDir,
          environment: env,
        )
      : (exitCode: 1, output: '');

  final classification = classifyLeanAudit(
    buildExitCode: buildRun.exitCode,
    buildLog: buildRun.output,
    auditExitCode: auditRun.exitCode,
    auditLog: auditRun.output,
    expectedTheorems: expectedTheorems,
  );

  final runId = DateTime.now().toUtc().toIso8601String().replaceAll(':', '');
  final outDir = Directory('output/verification/lean-$runId')
    ..createSync(recursive: true);
  File('${outDir.path}/build.log').writeAsStringSync(buildRun.output);
  File('${outDir.path}/audit.log').writeAsStringSync(auditRun.output);

  final sourceHashes = await _collectSourceHashes(projectDir, toolchainPath);
  final usedAxioms = <String>{
    for (final list in classification.theorems.values) ...list,
  }.toList()..sort();

  final report = <String, Object?>{
    'runId': runId,
    'status': classification.status,
    'toolchain': expectedToolchain,
    'leanVersion': leanVersionLine.trim(),
    'sourceHashes': sourceHashes,
    'expectedTheorems': expectedTheorems,
    'theorems': classification.theorems,
    'axioms': usedAxioms,
    'disallowedAxioms': classification.disallowedAxioms,
    'missingTheorems': classification.missingTheorems,
    'problems': classification.problems,
  };

  final reportErrors = leanReportProblems(report);
  if (reportErrors.isNotEmpty) {
    report['status'] = 'incomplete';
    report['reportProblems'] = reportErrors;
  }

  final reportPath = '${outDir.path}/report.json';
  File(
    reportPath,
  ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));

  stdout.writeln(
    'Lean ${classification.status}: '
    '${classification.theorems.length}/${expectedTheorems.length} theorems audited '
    '(axioms: ${usedAxioms.join(', ')}) -> $reportPath',
  );
  if (classification.problems.isNotEmpty) {
    for (final problem in classification.problems) {
      stderr.writeln('FAIL: $problem');
    }
  }
  if (reportErrors.isNotEmpty) {
    for (final error in reportErrors) {
      stderr.writeln('REPORT ERROR: $error');
    }
  }

  exit(classification.status == 'pass' && reportErrors.isEmpty ? 0 : 1);
}

Map<String, String> _augmentedEnv() {
  final env = Map<String, String>.of(Platform.environment);
  final home = env['HOME'];
  if (home != null && home.isNotEmpty) {
    final elanBin = '$home/.elan/bin';
    final currentPath = env['PATH'] ?? '';
    if (!currentPath.split(Platform.pathSeparator).contains(elanBin)) {
      env['PATH'] = currentPath.isEmpty
          ? elanBin
          : '$elanBin${Platform.pathSeparator}$currentPath';
    }
  }
  return env;
}

Future<String> _resolveTool(String tool, Map<String, String> env) async {
  try {
    final result = await Process.run(tool, const [
      '--version',
    ], environment: env);
    if (result.exitCode == 0) return tool;
  } on ProcessException {
    // Fall through to explicit error message.
  }
  _incomplete(
    '$tool is not available on PATH or \$HOME/.elan/bin. '
    'Install elan with toolchain from $_lockPath.',
  );
}

Future<({int? exitCode, String output})> _runWithTimeout(
  String executable,
  List<String> args, {
  required String workingDirectory,
  required Map<String, String> environment,
}) async {
  final process = await Process.start(
    executable,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
  );
  final output = StringBuffer();
  final done = Future.wait([
    process.stdout.transform(utf8.decoder).forEach(output.write),
    process.stderr.transform(utf8.decoder).forEach(output.write),
  ]);
  int? exitCode;
  try {
    exitCode = await process.exitCode.timeout(_timeout);
    await done;
  } on TimeoutException {
    process.kill();
  }
  return (exitCode: exitCode, output: output.toString());
}

Future<Map<String, String>> _collectSourceHashes(
  String projectDir,
  String toolchainPath,
) async {
  final paths = <String>[
    _lockPath,
    toolchainPath,
    '$projectDir/lakefile.toml',
    ...Directory(projectDir)
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => !p.contains('/.lake/') && p.endsWith('.lean')),
  ]..sort();

  final hashes = <String, String>{};
  for (final path in paths) {
    hashes[path] = await _sha256(path);
  }
  return hashes;
}

Future<String> _sha256(String path) async {
  for (final cmd in [
    ['shasum', '-a', '256', path],
    ['sha256sum', path],
  ]) {
    try {
      final result = await Process.run(cmd.first, cmd.sublist(1));
      if (result.exitCode == 0) {
        return (result.stdout as String).split(' ').first;
      }
    } on ProcessException {
      continue;
    }
  }
  _incomplete('Neither shasum nor sha256sum is available.');
}

Never _incomplete(String message) {
  stderr.writeln('INCOMPLETE: $message');
  exit(2);
}
