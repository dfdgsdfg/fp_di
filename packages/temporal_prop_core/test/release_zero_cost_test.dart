import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Proves that `TemporalHostMixin` + `TemporalSpec` + `TemporalRegistry` incur
/// ZERO runtime and ZERO binary-size overhead in Dart release AOT binaries
/// (`dart compile exe` strips `assert(...)` and tree-shakes the entire spec).
void main() {
  test('release AOT binary strips temporal monitor and sentinel strings '
      'completely', () async {
    const sentinel = '__TEMPORAL_PROP_ZERO_COST_SENTINEL_918273__';
    const getterSentinel = '__GETTER_SENTINEL_918273__';
    final tempDir = await Directory.systemTemp.createTemp('temporal_prop_aot_');
    try {
      final scriptFile = File('${tempDir.path}/release_probe.dart');
      final exeFile = File('${tempDir.path}/release_probe.exe');

      // Use workspace package_config so `package:temporal_prop_core` resolves.
      final workspaceRoot = _findWorkspaceRoot();
      final packageConfig =
          '${workspaceRoot.path}/.dart_tool/package_config.json';

      await scriptFile.writeAsString('''
import 'package:temporal_prop_core/temporal_prop_core.dart';

final class ProbeVM with TemporalHostMixin<int, void, String, void, void> {
  ProbeVM() {
    initTemporalMonitor(initialState: 1);
  }

  @override
  String get temporalMonitorName {
    print('$getterSentinel');
    return '$getterSentinel';
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        '$sentinel',
        holds: (s) => !s.hasState || s.state! > 0,
        label: '$sentinel',
        debugLabel: '$sentinel',
      );

  void emitInvalid() {
    recordTemporal((m) => m.onStateChange(-999));
  }

  void dispose() => disposeTemporalMonitor();
}

void main() {
  final vm = ProbeVM();
  // Would throw TemporalViolation in debug; must be no-op in AOT release!
  vm.emitInvalid();
  vm.dispose();
  print('RELEASE_OK');
}
''');

      // 1. Compile release AOT executable.
      final compile = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        '--packages=$packageConfig',
        scriptFile.path,
        '-o',
        exeFile.path,
      ]);
      expect(
        compile.exitCode,
        0,
        reason:
            'dart compile exe failed:\n${compile.stdout}\n${compile.stderr}',
      );

      // 2. Run release executable: must succeed cleanly (monitor stripped!).
      final run = await Process.run(exeFile.path, const []);
      expect(run.exitCode, 0, reason: 'Release binary failed: ${run.stderr}');
      expect((run.stdout as String).trim(), 'RELEASE_OK');

      // 3. Inspect compiled AOT binary bytes: sentinel strings must be 0
      // bytes!
      final binaryBytes = await exeFile.readAsBytes();
      final binaryLatin1 = latin1.decode(binaryBytes, allowInvalid: true);
      expect(
        binaryLatin1.contains(sentinel) ||
            binaryLatin1.contains(getterSentinel),
        isFalse,
        reason:
            'Sentinel string was found in release AOT binary — '
            'tree-shaking failed!',
      );

      // 4. Negative control: with --enable-asserts the sentinel must survive.
      final debugExeFile = File('${tempDir.path}/debug_probe.exe');
      final debugCompile = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        '--enable-asserts',
        '--packages=$packageConfig',
        scriptFile.path,
        '-o',
        debugExeFile.path,
      ]);
      expect(
        debugCompile.exitCode,
        0,
        reason:
            'dart compile exe --enable-asserts failed:\n'
            '${debugCompile.stdout}\n${debugCompile.stderr}',
      );
      final debugLatin1 = latin1.decode(
        await debugExeFile.readAsBytes(),
        allowInvalid: true,
      );
      expect(
        debugLatin1.contains(sentinel),
        isTrue,
        reason: 'Sentinel must survive when assertions are enabled.',
      );
    } finally {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('TEMPORAL_PROP_ENABLED defaults to false outside TemporalTestZone and '
      'opts in with -DTEMPORAL_PROP_ENABLED=true', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'temporal_prop_optin_',
    );
    try {
      final scriptFile = File('${tempDir.path}/optin_probe.dart');
      final workspaceRoot = _findWorkspaceRoot();
      final packageConfig =
          '${workspaceRoot.path}/.dart_tool/package_config.json';

      await scriptFile.writeAsString('''
import 'package:temporal_prop_core/temporal_prop_core.dart';

final class OptInProbeVM
    with TemporalHostMixin<int, void, String, void, void> {
  int specReads = 0;

  OptInProbeVM() {
    initTemporalMonitor(initialState: 1);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec {
    specReads++;
    return TemporalSpec.invariant(
      'positive',
      holds: (s) => !s.hasState || s.state! > 0,
    );
  }

  void emitInvalid() => recordTemporal((m) => m.onStateChange(-999));

  void dispose() => disposeTemporalMonitor();
}

void main() {
  final vm = OptInProbeVM();
  var violated = false;
  try {
    vm.emitInvalid();
  } on TemporalViolation {
    violated = true;
  } finally {
    TemporalRegistry.detach(vm);
  }
  print(
    'enabled=\${TemporalRegistry.enabled} '
    'specReads=\${vm.specReads} '
    'violated=\$violated',
  );
}
''');

      final defaultRun = await Process.run(Platform.resolvedExecutable, [
        '--enable-asserts',
        '--packages=$packageConfig',
        scriptFile.path,
      ]);
      expect(
        defaultRun.exitCode,
        0,
        reason:
            'Default probe failed:\n${defaultRun.stdout}\n${defaultRun.stderr}',
      );
      expect(
        (defaultRun.stdout as String).trim(),
        'enabled=false specReads=0 violated=false',
      );

      final optInRun = await Process.run(Platform.resolvedExecutable, [
        '--enable-asserts',
        '-DTEMPORAL_PROP_ENABLED=true',
        '--packages=$packageConfig',
        scriptFile.path,
      ]);
      expect(
        optInRun.exitCode,
        0,
        reason: 'Opt-in probe failed:\n${optInRun.stdout}\n${optInRun.stderr}',
      );
      expect(
        (optInRun.stdout as String).trim(),
        'enabled=true specReads=1 violated=true',
      );
    } finally {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}

Directory _findWorkspaceRoot() {
  var dir = Directory.current;
  while (true) {
    final config = File('${dir.path}/.dart_tool/package_config.json');
    if (config.existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'Could not locate workspace .dart_tool/package_config.json',
      );
    }
    dir = parent;
  }
}
