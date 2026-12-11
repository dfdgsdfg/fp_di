import 'package:dangular_state_machine/view_model.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _FieldInitOrderMachine extends CommandStateMachine<int, String> {
  _FieldInitOrderMachine() : super(initialState: 0) {
    builtBeforeConstructorFinished = buildCount > 0;
  }

  late final int _maxAllowed = 5;
  int buildCount = 0;
  late final bool builtBeforeConstructorFinished;

  @override
  TemporalSpec<int, dynamic, String, dynamic, dynamic>? buildTemporalSpec() {
    buildCount++;
    return TemporalSpec<int, dynamic, String, dynamic, dynamic>.invariant(
      'bounded',
      holds: (s) => !s.hasState || s.state! <= _maxAllowed,
    );
  }

  @override
  List<Command<int, dynamic>> get commands => [_SetInt()];
}

final class _SetInt extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(int.parse(context.event));
}

final class _FullChannelVm extends CommandViewModel<int, String, String>
    with ExternalChannelMixin<int, bool, int, String> {
  _FullChannelVm({super.temporalMonitorName}) : super(initialState: 0);

  @override
  TemporalSpec<int, String, String, int, bool>? buildTemporalSpec() =>
      TemporalSpec<int, String, String, int, bool>.all([
        TemporalSpec<int, String, String, int, bool>.leadsTo(
          'ext-response',
          trigger: (s) => s.externalEvent != null,
          target: (s) => s.externalNotification == true,
        ),
      ], debugLabel: 'full-vm');

  @override
  List<Command<int, dynamic>> get commands => [_VmCmd()];

  @override
  void handleExternalEvent(int event) {
    emitExternalNotification(event > 0);
  }
}

final class _VmCmd extends ViewCommand<int, String, String> {
  @override
  Type get eventType => String;

  @override
  void execute(ViewCommandContext<int, String, String> context) {
    if (context.event == 'fail') {
      context.emitTransition(TransitionStatus.failure);
      throw StateError('domain-failure');
    }
    context.emitTransition(TransitionStatus.busy);
    context.emit(context.currentState + 1);
    context.emitNotification('step:${context.currentState}');
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _ConstructorSpecMachine extends CommandStateMachine<int, String> {
  _ConstructorSpecMachine({super.temporalSpec}) : super(initialState: 0);

  @override
  List<Command<int, dynamic>> get commands => [_SetInt()];
}

final class _NullSpecMachine extends CommandStateMachine<int, String> {
  _NullSpecMachine() : super(initialState: 0);

  @override
  List<Command<int, dynamic>> get commands => [_SetInt()];
}

void main() {
  test(
    'V-T-SM-TMP-001: lazy attachment defers buildTemporalSpec until init and '
    'is idempotent',
    () async {
      await TemporalTestZone.capture(() async {
        final machine = _FieldInitOrderMachine();
        expect(machine.builtBeforeConstructorFinished, isFalse);
        expect(machine.buildCount, 0);
        expect(machine.hasOwnTemporalMonitor, isFalse);
        expect(
          TemporalRegistry.monitorOf<int, dynamic, String, dynamic, dynamic>(
            machine,
          ),
          isNull,
        );

        await machine.init();
        expect(machine.buildCount, 1);
        expect(machine.hasOwnTemporalMonitor, isTrue);

        // Repeated explicit attachTemporalMonitor() is a no-op.
        machine.attachTemporalMonitor();
        expect(machine.buildCount, 1);

        await machine.addCompletable('3');
        expect(machine.state.value, 3);

        await machine.dispose();
        expect(machine.hasOwnTemporalMonitor, isFalse);
        expect(
          TemporalRegistry.monitorOf<int, dynamic, String, dynamic, dynamic>(
            machine,
          ),
          isNull,
        );
      });
    },
  );

  test('constructor temporalSpec attaches immediately when enabled and lazily '
      'when enabled later', () async {
    await TemporalTestZone.capture(() async {
      final immediate = _ConstructorSpecMachine(
        temporalSpec: () => const TemporalSpec.empty(debugLabel: 'ctor'),
      );
      expect(immediate.hasOwnTemporalMonitor, isTrue);
      final mon =
          TemporalRegistry.monitorOf<int, dynamic, String, dynamic, dynamic>(
            immediate,
          );
      expect(mon, isNotNull);
      expect(mon!.name, 'ctor');
      await immediate.dispose();
      expect(immediate.hasOwnTemporalMonitor, isFalse);
    });

    TemporalRegistry.enabled = false;
    final deferred = _ConstructorSpecMachine(
      temporalSpec: () => const TemporalSpec.empty(debugLabel: 'deferred'),
    );
    expect(deferred.hasOwnTemporalMonitor, isFalse);

    await TemporalTestZone.capture(() async {
      await deferred.init();
      expect(deferred.hasOwnTemporalMonitor, isTrue);
      await deferred.dispose();
    });
  });

  test(
    'V-T-SM-TMP-001: preserves 5-type reification and records all 6+2 channels '
    'in order',
    () async {
      final violations = await TemporalTestZone.capture(() async {
        final vm = _FullChannelVm(temporalMonitorName: 'custom-vm');
        await vm.init();
        final monitor =
            TemporalRegistry.monitorOf<int, String, String, int, bool>(vm);
        expect(monitor, isNotNull);
        expect(monitor!.name, 'custom-vm');

        await vm.addCompletable('go');
        for (final status in TransitionStatus.values) {
          vm.emitTransition(status);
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
        expect(vm.hasOwnTemporalMonitor, isFalse);
      });
      expect(violations, isEmpty);
    },
  );

  test('null-spec and disabled registry allocate zero monitors', () async {
    await TemporalTestZone.capture(() async {
      final nullSpec = _NullSpecMachine();
      await nullSpec.init();
      expect(nullSpec.hasOwnTemporalMonitor, isFalse);
      expect(
        TemporalRegistry.monitorOf<dynamic, dynamic, dynamic, dynamic, dynamic>(
          nullSpec,
        ),
        isNull,
      );
      await nullSpec.addCompletable('10');
      await nullSpec.dispose();
    });

    TemporalRegistry.enabled = false;
    final disabled = _FieldInitOrderMachine();
    await disabled.init();
    expect(disabled.buildCount, 0);
    expect(disabled.hasOwnTemporalMonitor, isFalse);
    await disabled.dispose();
  });

  test('dispose surfaces unresolved liveness obligations', () async {
    final violations = await TemporalTestZone.capture(() async {
      final vm = _FullChannelVm();
      await vm.init();
      vm.onExternalEvent(-1);
      await vm.dispose();
    });
    expect(violations.any((v) => v.propertyName == 'ext-response'), isTrue);
  });
}
