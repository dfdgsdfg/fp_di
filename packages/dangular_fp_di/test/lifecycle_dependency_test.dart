import 'dart:async';

import 'package:dangular_fp_di/dangular_fp_di.dart';
import 'package:dangular_state_machine/view_model.dart';
import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

final class _Resource {}

final class _Machine extends CommandStateMachine<int, Object> {
  _Machine(this.events, {this.gate, this.failure}) : super(initialState: 0);
  final List<String> events;
  final Completer<void>? gate;
  final Object? failure;
  int initCount = 0;
  @override
  Future<void> onInit() async {
    initCount++;
    events.add('init');
    if (gate != null) await gate!.future;
    if (failure != null) {
      Error.throwWithStackTrace(failure!, StackTrace.current);
    }
  }

  @override
  void onDispose() => events.add('machine dispose');
}

final class _Vm extends CommandViewModel<int, String, Object> {
  _Vm() : super(initialState: 0);
}

void main() {
  group('V-T-BD-FPDI-002', () {
    test('awaits initialization before publication and releases before '
        'dependencies', () async {
      final events = <String>[];
      final gate = Completer<void>();
      final machine = _Machine(events, gate: gate);
      final key = DiKey<_Machine>(name: 'managed');
      final component = stateMachineComponent<_Machine>(
        key: key,
        debugLabel: 'managed machine',
        dependency: Dependency.require<_Resource>().map((_) => machine),
      );
      expect(component.key, key);
      expect(component.debugLabel, 'managed machine');
      final scope = Scope(
        module: Module(
          components: [
            component,
            Component<_Resource>(
              dependency: Dependency(
                create: _Resource.new,
                dispose: (_) => events.add('resource dispose'),
              ),
            ),
          ],
        ),
      );
      final initializing = scope.initialize();
      // Wait for asynchronous startup without a wall-clock delay.
      while (events.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(scope.maybeGet<_Machine>(key: key), isNull);
      gate.complete();
      await initializing;
      expect(scope.get<_Machine>(key: key).isInitialized, isTrue);
      await scope.dispose();
      expect(events, ['init', 'machine dispose', 'resource dispose']);
    });

    test(
      'failed init disposes before dependency rollback and preserves failure',
      () async {
        final events = <String>[];
        final failure = StateError('startup');
        final machine = _Machine(events, failure: failure);
        final scope = Scope(
          module: Module(
            components: [
              Component<_Resource>(
                dependency: Dependency(
                  create: _Resource.new,
                  dispose: (_) => events.add('resource dispose'),
                ),
              ),
              stateMachineComponent<_Machine>(
                dependency: Dependency.require<_Resource>().map((_) => machine),
              ),
            ],
          ),
        );
        await expectLater(
          scope.initialize(),
          throwsA(
            isA<ActivationException>().having(
              (e) => e.cause,
              'cause',
              same(failure),
            ),
          ),
        );
        expect(machine.isDisposed, isTrue);
        expect(scope.maybeGet<_Machine>(), isNull);
        expect(events, ['init', 'machine dispose', 'resource dispose']);
        await scope.dispose();
      },
    );

    test(
      'autoInit false skips startup but retains disposal ownership',
      () async {
        final events = <String>[];
        final machine = _Machine(events);
        final scope = Scope(
          module: Module(
            components: [
              Component<_Machine>(
                dependency: Dependency(
                  create: () => machine,
                ).withStateMachineLifecycle(autoInit: false),
              ),
            ],
          ),
        );
        await scope.initialize();
        expect(machine.isInitialized, isFalse);
        await scope.dispose();
        expect(events, ['machine dispose']);
      },
    );

    test('an initialized machine is not initialized twice', () async {
      final machine = _Machine([]);
      await machine.init();
      final scope = Scope(
        module: Module(
          components: [
            stateMachineComponent(
              dependency: Dependency(create: () => machine),
            ),
          ],
        ),
      );
      await scope.initialize();
      expect(machine.initCount, 1);
      await scope.dispose();
    });

    test(
      'view model helper manages the full lifecycle and a custom key',
      () async {
        final vm = _Vm();
        final key = DiKey<_Vm>(name: 'vm');
        final scope = Scope(
          module: Module(
            components: [
              viewModelComponent<_Vm>(
                key: key,
                debugLabel: 'vm',
                dependency: Dependency(create: () => vm),
              ),
            ],
          ),
        );
        await scope.initialize();
        expect(scope.get<_Vm>(key: key), same(vm));
        expect(vm.isInitialized, isTrue);
        await scope.dispose();
        expect(vm.isDisposed, isTrue);
      },
    );
  });
}
