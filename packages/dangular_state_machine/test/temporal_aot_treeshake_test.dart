import 'dart:convert';
import 'dart:io';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:temporal_prop_core/runtime.dart';
import 'package:test/test.dart';

final class _IncCmd extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(context.currentState + 1);
}

final class _CoreMachine extends CommandStateMachine<int, String> {
  _CoreMachine() : super(initialState: 0) {
    on(_IncCmd());
  }
}

void main() {
  group('V-T-SM-TMP-007 Zero hot-path monitoring & AOT tree-shaking', () {
    test('core CommandStateMachine never writes to TemporalRegistry', () async {
      final previous = TemporalRegistry.enabled;
      TemporalRegistry.enabled = true;
      try {
        final machine = _CoreMachine();
        await machine.init();
        await machine.addCompletable('inc');
        expect(machine.state.value, 1);
        expect(
          TemporalRegistry.monitorOf<
            dynamic,
            dynamic,
            dynamic,
            dynamic,
            dynamic
          >(machine),
          isNull,
        );
        await machine.dispose();
      } finally {
        TemporalRegistry.enabled = previous;
      }
    });

    test('release AOT binary strips unreferenced StateMachineTemporalSpec '
        'and getter ASTs', () async {
      const specSentinel = '__SM_TEMPORAL_SPEC_SENTINEL_847291__';
      const getterSentinel = '__SM_TEMPORAL_GETTER_SENTINEL_847291__';
      const coordSentinel = '__SM_COORD_SPEC_SENTINEL_847291__';
      const usedSentinel = '__SM_USED_SPEC_SENTINEL_847291__';

      final tempDir = await Directory.systemTemp.createTemp(
        'dangular_sm_temporal_aot_',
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
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/temporal.dart';

final StateMachineTemporalSpec<int, String> unreferencedSpec =
    StateMachineTemporalSpecs.invariant<int, String>(
      '$specSentinel',
      holds: (s) => !s.hasState || s.state! >= 0,
      label: '$specSentinel',
      debugLabel: '$specSentinel',
    );

Object unreferencedCoordSpec(StateMachine<dynamic, dynamic> machine) {
  final spec = buildCoordinationTemporalSpec(machine, includeLiveness: true);
  return '$coordSentinel:\${spec.propertyNames}';
}

final class _Bump extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(context.currentState + 1);
}

final class DomainCounter extends CommandStateMachine<int, Object>
    implements StateMachineTemporalSpecifiable<int, Never, Object, Never, Never> {
  DomainCounter() : super(initialState: 0) {
    on(_Bump());
    onPlan<int>(
      (ev) => CommandPlan<int, Object>.sequence([
        CommandPlan.when(
          (ctx) => ctx.hasState,
          thenPlan: const CommandPlan.empty(),
        ),
      ]).ensure(const CommandPlan.empty()),
    );
  }

  @override
  StateMachineTemporalSpec<int, Object> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, Object>(
        '$getterSentinel',
        holds: (s) => !s.hasState || s.state! >= 0,
        label: '$getterSentinel',
        debugLabel: '$getterSentinel',
      );
}

Future<void> main() async {
  final counter = DomainCounter();
  await counter.init();
  await counter.addCompletable('go');
  await counter.runPlan(const CommandPlan.empty());
  print('OK:\${counter.state.value}');
  await counter.dispose();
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
        expect((run.stdout as String).trim(), 'OK:1');

        final binaryLatin1 = latin1.decode(
          await exeFile.readAsBytes(),
          allowInvalid: true,
        );
        expect(
          binaryLatin1.contains(specSentinel) ||
              binaryLatin1.contains(getterSentinel) ||
              binaryLatin1.contains(coordSentinel),
          isFalse,
          reason:
              'Unreferenced StateMachineTemporalSpec survived AOT '
              'tree-shaking!',
        );
        expect(binaryLatin1.contains('TemporalMonitor'), isFalse);
        expect(binaryLatin1.contains('CoordinationTraceState'), isFalse);
        expect(binaryLatin1.contains('CoordinationTemporalObserver'), isFalse);

        // Negative control: referenced spec string survives release AOT.
        await usedScriptFile.writeAsString('''
import 'package:dangular_state_machine/temporal.dart';

final StateMachineTemporalSpec<int, String> referencedSpec =
    StateMachineTemporalSpecs.invariant<int, String>(
      '$usedSentinel',
      holds: (s) => !s.hasState || s.state! >= 0,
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
        Directory('${dir.path}/packages/dangular_state_machine').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Workspace root not found from ${Directory.current.path}');
}
