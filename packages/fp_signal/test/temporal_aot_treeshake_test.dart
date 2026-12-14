import 'dart:convert';
import 'dart:io';

import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop_core/runtime.dart';
import 'package:test/test.dart';

void main() {
  group('V-T-SG-TMP-002 Zero hot-path monitoring & AOT tree-shaking', () {
    test('signal construction and writes never touch TemporalRegistry', () {
      final previous = TemporalRegistry.enabled;
      TemporalRegistry.enabled = true;
      try {
        final source = MutableSignal<int>(1);
        final mapped = source.map((v) => v * 2);
        final gated = source
            .map((v) => v > 0)
            .choose(onTrue: mapped, onFalse: Signals.constant<int>(0));
        void listener() {}
        gated.addListener(listener);
        source.value = 3;
        expect(gated.value, 6);
        expect(
          TemporalRegistry.monitorOf<int, Never, Never, Never, Never>(source),
          isNull,
        );
        expect(
          TemporalRegistry.monitorOf<int, Never, Never, Never, Never>(
            source.readOnly,
          ),
          isNull,
        );
        expect(
          TemporalRegistry.monitorOf<int, Never, Never, Never, Never>(mapped),
          isNull,
        );
        expect(
          TemporalRegistry.monitorOf<int, Never, Never, Never, Never>(gated),
          isNull,
        );
        gated.removeListener(listener);
        source.dispose();
      } finally {
        TemporalRegistry.enabled = previous;
      }
    });

    test('release AOT binary strips unreferenced SignalTemporalSpec '
        'and getter ASTs', () async {
      const specSentinel = '__SIGNAL_TEMPORAL_SPEC_SENTINEL_749201__';
      const getterSentinel = '__SIGNAL_TEMPORAL_GETTER_SENTINEL_749201__';
      const usedSentinel = '__SIGNAL_USED_SPEC_SENTINEL_749201__';

      final tempDir = await Directory.systemTemp.createTemp(
        'fp_signal_temporal_aot_',
      );
      try {
        final scriptFile = File('${tempDir.path}/release_probe.dart');
        final exeFile = File('${tempDir.path}/release_probe.exe');
        final usedScriptFile = File('${tempDir.path}/used_probe.dart');
        final usedExeFile = File('${tempDir.path}/used_probe.exe');

        final workspaceRoot = _findWorkspaceRoot();
        final packageConfig =
            '${workspaceRoot.path}/.dart_tool/package_config.json';

        await scriptFile.writeAsString('''
import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/temporal.dart';

final SignalTemporalSpec<int> unreferencedSpec =
    SignalTemporalSpecs.invariant<int>(
      '$specSentinel',
      holds: (v) => v >= 0,
      label: '$specSentinel',
      debugLabel: '$specSentinel',
    );

final class DomainCounter implements SignalTemporalSpecifiable<int> {
  final MutableSignal<int> _count = MutableSignal<int>(1);
  Signal<int> get count => _count.readOnly;
  void setCount(int next) => _count.value = next;

  @override
  SignalTemporalSpec<int> get temporalSpec => SignalTemporalSpecs.invariant<int>(
    '$getterSentinel',
    holds: (v) => v >= 0,
    label: '$getterSentinel',
    debugLabel: '$getterSentinel',
  );
}

void main() {
  final counter = DomainCounter();
  counter.setCount(2);
  print('OK:\${counter.count.value}');
}
''');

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
              'dart compile exe failed:\n'
              '${compile.stdout}\n${compile.stderr}',
        );

        final run = await Process.run(exeFile.path, const []);
        expect(run.exitCode, 0, reason: 'Binary failed: ${run.stderr}');
        expect((run.stdout as String).trim(), 'OK:2');

        final binaryLatin1 = latin1.decode(
          await exeFile.readAsBytes(),
          allowInvalid: true,
        );
        expect(
          binaryLatin1.contains(specSentinel) ||
              binaryLatin1.contains(getterSentinel),
          isFalse,
          reason: 'Unreferenced SignalTemporalSpec survived AOT tree-shaking!',
        );
        expect(binaryLatin1.contains('TemporalMonitor'), isFalse);

        // Negative control: when directly referenced in runtime code, the
        // formula string survives AOT compilation.
        await usedScriptFile.writeAsString('''
import 'package:fp_signal/temporal.dart';

final SignalTemporalSpec<int> referencedSpec =
    SignalTemporalSpecs.invariant<int>(
      '$usedSentinel',
      holds: (v) => v >= 0,
    );

void main() {
  print(referencedSpec.propertyNames.single);
}
''');
        final usedCompile = await Process.run(Platform.resolvedExecutable, [
          'compile',
          'exe',
          '--packages=$packageConfig',
          usedScriptFile.path,
          '-o',
          usedExeFile.path,
        ]);
        expect(usedCompile.exitCode, 0);
        final usedLatin1 = latin1.decode(
          await usedExeFile.readAsBytes(),
          allowInvalid: true,
        );
        expect(usedLatin1.contains(usedSentinel), isTrue);
      } finally {
        await tempDir.delete(recursive: true);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}

Directory _findWorkspaceRoot() {
  var dir = Directory.current;
  while (dir.parent.path != dir.path) {
    if (File('${dir.path}/.dart_tool/package_config.json').existsSync() &&
        Directory('${dir.path}/packages/fp_signal').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Workspace root not found from ${Directory.current.path}');
}
