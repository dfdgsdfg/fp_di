import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:test/test.dart';

final class _FieldInitOrderMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _FieldInitOrderMachine() : super(initialState: 0) {
    on(_SetInt());
    builtBeforeConstructorFinished = buildCount > 0;
  }

  late final int _maxAllowed = 5;
  int buildCount = 0;
  late final bool builtBeforeConstructorFinished;

  @override
  StateMachineTemporalSpec<int, String>? get temporalSpec {
    buildCount++;
    return StateMachineTemporalSpecs.invariant<int, String>(
      'bounded',
      holds: (s) => !s.hasState || s.state! <= _maxAllowed,
    );
  }
}

final class _SetInt extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(int.parse(context.event));
}

final class _FullChannelVm extends CommandStateMachine<int, String>
    with ExternalChannelMixin<int, bool, int, String>
    implements StateMachineTemporalSpecifiable<int, String, String, int, bool> {
  _FullChannelVm() : super(initialState: 0) {
    registerCapability<_FullChannelVm>(this);
    on(_VmCmd());
  }

  @override
  TemporalSpec<int, String, String, int, bool>? get temporalSpec =>
      TemporalSpec<int, String, String, int, bool>.all([
        TemporalSpec<int, String, String, int, bool>.leadsTo(
          'ext-response',
          trigger: (s) => s.externalEvent != null,
          target: (s) => s.externalNotification == true,
        ),
      ], debugLabel: 'full-vm');

  @override
  void handleExternalEvent(int event) {
    emitExternalNotification(event > 0);
  }
}

final class _VmCmd extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) {
    final host = context.capability<_FullChannelVm>()!;
    if (context.event == 'fail') {
      host.notifyMachineTransition('failure');
      throw StateError('domain-failure');
    }
    host.notifyMachineTransition('busy');
    context.emit(context.currentState + 1);
    host.notifyMachineNotification('step:${context.currentState}');
    host.notifyMachineTransition('idle');
  }
}

final class _NullSpecMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _NullSpecMachine() : super(initialState: 0) {
    on(_SetInt());
  }

  @override
  StateMachineTemporalSpec<int, String>? get temporalSpec => null;
}

void main() {
  test('V-T-SM-TMP-001: attachHost evaluates temporalSpec lazily after '
      'constructor fields initialize', () async {
    await TemporalTestZone.capture(() async {
      final machine = _FieldInitOrderMachine();
      expect(machine.builtBeforeConstructorFinished, isFalse);
      expect(machine.buildCount, 0);
      expect(
        TemporalRegistry.monitorOf<int, Never, String, Never, Never>(machine),
        isNull,
      );

      final observer =
          StateMachineTemporalObserver.attachHost<
            int,
            Never,
            String,
            Never,
            Never
          >(machine, registerInRegistry: true);
      expect(observer, isNotNull);
      expect(machine.buildCount, 1);

      await machine.init();
      await machine.addCompletable('3');
      expect(machine.state.value, 3);

      await machine.dispose();
      expect(observer!.isDisposed, isTrue);
      expect(
        TemporalRegistry.monitorOf<int, Never, String, Never, Never>(machine),
        isNull,
      );
    });
  });

  test(
    'V-T-SM-TMP-001: preserves 5-type reification and records all 6+2 channels '
    'in order',
    () async {
      final violations = await TemporalTestZone.capture(() async {
        final vm = _FullChannelVm();
        final observer =
            StateMachineTemporalObserver.attachHost<
              int,
              String,
              String,
              int,
              bool
            >(vm, name: 'custom-vm', registerInRegistry: true)!;
        final monitor =
            TemporalRegistry.monitorOf<int, String, String, int, bool>(vm);
        expect(monitor, isNotNull);
        expect(monitor, same(observer.monitor));
        expect(monitor!.name, 'custom-vm');

        await vm.init();
        await vm.addCompletable('go');
        for (final status in const ['init', 'busy', 'idle', 'failure']) {
          vm.notifyMachineTransition(status);
        }
        vm.onExternalEvent(7);
        await vm.addCompletable('fail');

        expect(
          monitor.trace
              .where((s) => s.kind == TemporalStepKind.transitionStatus)
              .map((s) => s.status),
          [
            TemporalTransitionStatus.busy,
            TemporalTransitionStatus.idle,
            TemporalTransitionStatus.init,
            TemporalTransitionStatus.busy,
            TemporalTransitionStatus.idle,
            TemporalTransitionStatus.failure,
            TemporalTransitionStatus.failure,
          ],
        );
        expect(monitor.trace.map((s) => s.kind), [
          TemporalStepKind.create,
          TemporalStepKind.event,
          TemporalStepKind.transitionStatus,
          TemporalStepKind.stateChange,
          TemporalStepKind.notification,
          TemporalStepKind.transitionStatus,
          ...List.filled(4, TemporalStepKind.transitionStatus),
          TemporalStepKind.externalEvent,
          TemporalStepKind.externalNotification,
          TemporalStepKind.event,
          TemporalStepKind.transitionStatus,
          TemporalStepKind.failure,
        ]);
        expect(monitor.trace[4].notification, 'step:1');
        expect(monitor.trace[10].externalEvent, 7);
        expect(monitor.trace[11].externalNotification, isTrue);
        expect(monitor.trace.last.failure, isA<StateError>());

        await vm.dispose();
        expect(monitor.trace.last.kind, TemporalStepKind.dispose);
        expect(observer.isDisposed, isTrue);
        expect(
          TemporalRegistry.monitorOf<int, String, String, int, bool>(vm),
          isNull,
        );
      });
      expect(violations, isEmpty);
    },
  );

  test(
    'null-spec attachHost and core machine init allocate zero monitors',
    () async {
      await TemporalTestZone.capture(() async {
        final nullSpec = _NullSpecMachine();
        final nullObserver =
            StateMachineTemporalObserver.attachHost<
              int,
              Never,
              String,
              Never,
              Never
            >(nullSpec);
        expect(nullObserver, isNull);
        await nullSpec.init();
        expect(
          TemporalRegistry.monitorOf<
            dynamic,
            dynamic,
            dynamic,
            dynamic,
            dynamic
          >(nullSpec),
          isNull,
        );
        await nullSpec.addCompletable('10');
        await nullSpec.dispose();
      });

      final coreOnly = _FieldInitOrderMachine();
      await coreOnly.init();
      expect(coreOnly.buildCount, 0);
      expect(
        TemporalRegistry.monitorOf<int, Never, String, Never, Never>(coreOnly),
        isNull,
      );
      await coreOnly.dispose();
    },
  );

  test('dispose surfaces unresolved liveness obligations', () async {
    final violations = await TemporalTestZone.capture(() async {
      final vm = _FullChannelVm();
      StateMachineTemporalObserver.attachHost<int, String, String, int, bool>(
        vm,
      );
      await vm.init();
      vm.onExternalEvent(-1);
      await vm.dispose();
    });
    expect(violations.any((v) => v.propertyName == 'ext-response'), isTrue);
  });

  test('Never-channel spec attached with dynamic channel types drops unmatched '
      'notifications and external events without TypeError (F-02)', () async {
    final violations = await TemporalTestZone.capture(() async {
      final vm = _FullChannelVm();
      final narrowSpec = StateMachineTemporalSpecs.invariant<int, String>(
        'non-negative',
        holds: (s) => !s.hasState || s.state! >= 0,
      );
      final observer =
          StateMachineTemporalObserver.attach<
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(vm, spec: narrowSpec);
      await vm.init();
      await vm.addCompletable('go');
      vm.onExternalEvent(3);
      await vm.dispose();
      expect(observer.isDisposed, isTrue);
    });
    expect(violations, isEmpty);
  });

  test('SeededStateEmitter<int?>(initialState: null) records hasInitialState '
      'as true on monitor create (F-14)', () async {
    final violations = await TemporalTestZone.capture(() async {
      final machine = _NullableSeededMachine();
      final observer =
          StateMachineTemporalObserver.attach<
            int?,
            Never,
            String,
            Never,
            Never
          >(
            machine,
            spec: StateMachineTemporalSpecs.invariant<int?, String>(
              'seeded-at-create',
              holds: (s) => s.hasState,
            ),
          );
      await machine.init();
      expect(observer.monitor.trace.first.hasState, isTrue);
      expect(observer.monitor.trace.first.state, isNull);
      await machine.addCompletable('1');
      expect(observer.monitor.trace.last.prevState, isNull);
      await machine.dispose();
    });
    expect(violations, isEmpty);
  });

  test('CoordinationTemporalObserver.dispose preserves co-located SM monitor, '
      'pre-disposed attach stays inert, and attachHost rejects mismatched '
      'channel types (L8/F-14/F-15)', () async {
    await TemporalTestZone.capture(() async {
      final vm = _FullChannelVm();
      await vm.init();
      final smObs =
          StateMachineTemporalObserver.attachHost<
            int,
            String,
            String,
            int,
            bool
          >(vm, registerInRegistry: true)!;
      final coordObs = CoordinationTemporalObserver.attach(
        vm,
        registerInRegistry: true,
      );
      expect(
        TemporalRegistry.monitorOf<int, String, String, int, bool>(vm),
        same(smObs.monitor),
      );
      coordObs.dispose();
      expect(
        TemporalRegistry.monitorOf<int, String, String, int, bool>(vm),
        same(smObs.monitor),
      );

      // Mismatched type arguments on StateMachineTemporalSpecifiable throw.
      expect(
        () =>
            StateMachineTemporalObserver.attachHost<
              int,
              Never,
              String,
              Never,
              Never
            >(vm),
        throwsArgumentError,
      );

      smObs.dispose();
      await vm.dispose();

      // Attaching to a pre-disposed machine stays inert and pre-disposed.
      final deadSmObs =
          StateMachineTemporalObserver.attach<int, String, String, int, bool>(
            vm,
            spec: vm.temporalSpec!,
            registerInRegistry: true,
          );
      expect(deadSmObs.isDisposed, isTrue);
      expect(deadSmObs.monitor.trace, isEmpty);
      final deadCoordObs = CoordinationTemporalObserver.attach(
        vm,
        registerInRegistry: true,
      );
      expect(deadCoordObs.isDisposed, isTrue);
      expect(deadCoordObs.monitor.trace, isEmpty);
    });
  });

  _registerTypeInferenceMatrixTests();
}

final class _NullableSeededMachine extends CommandStateMachine<int?, String> {
  _NullableSeededMachine()
    : super(stateEmitter: SeededStateEmitter<int?>(initialState: null)) {
    on(_SetNullableInt());
  }
}

final class _SetNullableInt extends Command<int?, String> {
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<int?, String> context) =>
      context.emit(int.parse(context.event));
}

final class _NarrowBindingMachine extends CommandStateMachine<int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _NarrowBindingMachine() : super(initialState: 0) {
    on(_SetInt());
  }

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'narrow-max-five',
        holds: (s) => !s.hasState || s.state! <= 5,
      );
}

final class _NarrowExtBindingMachine extends CommandStateMachine<int, String>
    with ExternalChannelMixin<int, String, int, String>
    implements
        StateMachineTemporalSpecifiable<int, Never, String, Never, Never> {
  _NarrowExtBindingMachine() : super(initialState: 0) {
    on(_SetInt());
  }

  @override
  void handleExternalEvent(int event) => emitExternalNotification('ext:$event');

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'narrow-ext-max-five',
        holds: (s) => !s.hasState || s.state! <= 5,
      );
}

void _registerTypeInferenceMatrixTests() {
  group('Type-inference x Never-channel matrix', () {
    test('unannotated attachHost works on narrow Never-channel machines '
        'with and without ExternalChannelMixin', () async {
      final violations = await TemporalTestZone.capture(() async {
        final narrow = _NarrowBindingMachine();
        // ignore: inference_failure_on_function_invocation
        final observer = StateMachineTemporalObserver.attachHost(narrow)!;
        await narrow.init();
        await narrow.addCompletable('3');
        await narrow.addCompletable('6');
        await narrow.dispose();
        expect(observer.isDisposed, isTrue);
      });
      expect(
        violations.map((v) => v.propertyName),
        contains('narrow-max-five'),
      );

      final extViolations = await TemporalTestZone.capture(() async {
        final narrowExt = _NarrowExtBindingMachine();
        // ignore: inference_failure_on_function_invocation
        final observer = StateMachineTemporalObserver.attachHost(narrowExt)!;
        await narrowExt.init();
        await narrowExt.addCompletable('3');
        narrowExt.onExternalEvent(99);
        narrowExt.notifyMachineNotification('note');
        await narrowExt.addCompletable('6');
        await narrowExt.dispose();
        expect(observer.isDisposed, isTrue);
      });
      expect(
        extViolations.map((v) => v.propertyName),
        contains('narrow-ext-max-five'),
      );
    });
  });
}
