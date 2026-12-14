import 'dart:convert';
import 'dart:io';

import 'package:fp_di/fp_di.dart';
import 'package:temporal_prop_core/runtime.dart' show TemporalRegistry;
import 'package:test/test.dart';

void main() {
  group('V-L-DI-TMP-001 Zero-cost AOT tree-shaking & non-pollution', () {
    test('core Scope creation never populates TemporalRegistry', () {
      final previous = TemporalRegistry.enabled;
      TemporalRegistry.enabled = true;
      try {
        final s = Scope(
          module: Module(
            components: [
              Component.value(value: 1, key: const DiKey<int>(name: 'v')),
            ],
          ),
        );
        expect(
          TemporalRegistry.monitorOf<
            Object?,
            Object?,
            Object?,
            Object?,
            Object?
          >(s),
          isNull,
        );
      } finally {
        TemporalRegistry.enabled = previous;
      }
    });

    test('release AOT binary strips TemporalScope.wrap and unreferenced '
        'DiTemporalSpec strings', () async {
      const wrapSentinel = '__DI_WRAP_SENTINEL_481920__';
      const specSentinel = '__DI_UNREFERENCED_SPEC_SENTINEL_481920__';
      const getterSentinel = '__DI_SPECIFIABLE_GETTER_SENTINEL_481920__';

      final tempDir = await Directory.systemTemp.createTemp('fp_di_temporal_');
      try {
        final scriptFile = File('${tempDir.path}/release_probe.dart');
        final releaseExe = File('${tempDir.path}/release_probe.exe');
        final debugExe = File('${tempDir.path}/debug_probe.exe');
        final workspaceRoot = _findWorkspaceRoot();
        final packageConfig =
            '${workspaceRoot.path}/.dart_tool/package_config.json';

        await scriptFile.writeAsString('''
import 'package:fp_di/fp_di.dart';
import 'package:fp_di/temporal.dart';
import 'package:fp_di/testing.dart';

final DiTemporalSpec unusedSpec = DiTemporalSpecs.invariant(
  '$specSentinel',
  holds: (_) => true,
  label: '$specSentinel',
  debugLabel: '$specSentinel',
);

final class _Host implements DiTemporalSpecifiable {
  @override
  DiTemporalSpec get temporalSpec => DiTemporalSpecs.invariant(
    '$getterSentinel',
    holds: (_) => true,
    label: '$getterSentinel',
    debugLabel: '$getterSentinel',
  );
}

Future<void> main() async {
  const key = DiKey<int>(name: 'n');
  final scope = TemporalScope.wrap(
    Scope(module: Module(components: [Component.value(value: 7, key: key)])),
    spec: () => DiTemporalSpecs.invariant(
      '$wrapSentinel',
      holds: (_) => true,
      label: '$wrapSentinel',
      debugLabel: '$wrapSentinel',
    ),
    name: '$wrapSentinel',
  );
  await scope.initialize();
  final v = scope.get<int>(key: key);
  await scope.dispose();
  // Ensure _Host class itself is live while its getter remains uncalled.
  final hostType = const <Type>[_Host].single;
  print('RELEASE_OK:\$v:\${hostType == _Host}');
}
''');

        final releaseCompile = await Process.run(Platform.resolvedExecutable, [
          'compile',
          'exe',
          '--packages=$packageConfig',
          scriptFile.path,
          '-o',
          releaseExe.path,
        ]);
        expect(
          releaseCompile.exitCode,
          0,
          reason:
              'dart compile exe failed:\n'
              '${releaseCompile.stdout}\n${releaseCompile.stderr}',
        );

        final releaseRun = await Process.run(releaseExe.path, const []);
        expect(
          releaseRun.exitCode,
          0,
          reason: 'Release binary failed: ${releaseRun.stderr}',
        );
        expect((releaseRun.stdout as String).trim(), 'RELEASE_OK:7:true');

        final releaseLatin1 = latin1.decode(
          await releaseExe.readAsBytes(),
          allowInvalid: true,
        );
        expect(releaseLatin1.contains(wrapSentinel), isFalse);
        expect(releaseLatin1.contains(specSentinel), isFalse);
        expect(releaseLatin1.contains(getterSentinel), isFalse);
        expect(releaseLatin1.contains('TemporalMonitor'), isFalse);

        // Negative control: with assertions and TEMPORAL_PROP_ENABLED enabled,
        // wrapSentinel survives AOT compilation.
        final debugCompile = await Process.run(Platform.resolvedExecutable, [
          'compile',
          'exe',
          '--enable-asserts',
          '-DTEMPORAL_PROP_ENABLED=true',
          '--packages=$packageConfig',
          scriptFile.path,
          '-o',
          debugExe.path,
        ]);
        expect(
          debugCompile.exitCode,
          0,
          reason:
              'dart compile exe --enable-asserts failed:\n'
              '${debugCompile.stdout}\n${debugCompile.stderr}',
        );
        final debugLatin1 = latin1.decode(
          await debugExe.readAsBytes(),
          allowInvalid: true,
        );
        expect(debugLatin1.contains(wrapSentinel), isTrue);
      } finally {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}

Directory _findWorkspaceRoot() {
  var dir = Directory.current;
  while (dir.parent.path != dir.path) {
    if (Directory('${dir.path}/specs').existsSync() &&
        File('${dir.path}/.dart_tool/package_config.json').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Workspace root not found from ${Directory.current}');
}
