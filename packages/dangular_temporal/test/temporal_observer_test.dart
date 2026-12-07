import 'package:dangular_temporal/dangular_temporal.dart';
import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:fp_temporal/fp_temporal.dart';
import 'package:test/test.dart';

final class Machine extends CommandStateMachine<int, String> {
  Machine({super.observers}) : super(initialState: 0);
  @override
  List<Command<int, dynamic>> get commands => [Increment()];
}

final class Increment extends Command<int, String> {
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<int, String> context) =>
      context.emit(context.currentState + 1);
}

final class Vm extends CommandViewModel<int, String, String> {
  Vm({super.observers}) : super(initialState: 0);
  @override
  List<Command<int, dynamic>> get commands => [Increment()];
}

void main() {
  test(
    'state machine constructor observer and repeated attachment record once',
    () async {
      await TemporalTestZone.capture(() async {
        var builds = 0;
        final observer =
            TemporalStateMachineObserver<int, String, String, String>(
              spec: () {
                builds++;
                return const TemporalSpec.empty();
              },
            );
        final machine = Machine(observers: [observer]);
        observer.attachTo(machine);
        observer.attachTo(machine);
        final monitor = temporalMonitorOf<int, dynamic, String, String, String>(
          machine,
        )!;
        expect(builds, 1);
        expect(monitor.trace.single.state, 0);
        await machine.init();
        await machine.addCompletable('increment');
        expect(monitor.trace.map((s) => s.kind), [
          TemporalStepKind.create,
          TemporalStepKind.event,
          TemporalStepKind.stateChange,
        ]);
        expect(monitor.trace.last.state, 1);
        await machine.dispose();
        expect(monitor.trace.last.kind, TemporalStepKind.dispose);
        expect(
          temporalMonitorOf<int, dynamic, String, String, String>(machine),
          isNull,
        );
      });
    },
  );

  test('typed VM channels share the monitor and transition mapping', () async {
    await TemporalTestZone.capture(() async {
      final observer =
          TemporalViewModelObserver<int, String, String, int, bool>(
            spec: () => const TemporalSpec.empty(),
          );
      final vm = Vm();
      observer.attachTo(vm);
      final monitor = temporalMonitorOf<int, String, String, int, bool>(vm)!;
      await vm.init();
      await vm.addCompletable('increment');
      for (final status in TransitionStatus.values) {
        vm.emitTransition(status);
      }
      vm.emitNotification('done');
      recordTemporalExternalEvent<int, String, String, int, bool>(
        vm,
        42,
        label: 'input',
      );
      recordTemporalExternalNotification<int, String, String, int, bool>(
        vm,
        true,
        label: 'output',
      );
      expect(
        monitor.trace
            .where((s) => s.kind == TemporalStepKind.transitionStatus)
            .map((s) => s.status),
        TemporalTransitionStatus.values,
      );
      expect(monitor.trace.map((s) => s.kind), [
        TemporalStepKind.create,
        TemporalStepKind.event,
        TemporalStepKind.stateChange,
        ...List.filled(4, TemporalStepKind.transitionStatus),
        TemporalStepKind.notification,
        TemporalStepKind.externalEvent,
        TemporalStepKind.externalNotification,
      ]);
      expect(monitor.trace[7].notification, 'done');
      expect(monitor.trace[8].externalEvent, 42);
      expect(monitor.trace.last.externalNotification, true);
      observer.detachFrom(vm, recordDispose: true);
      final length = monitor.trace.length;
      vm.emitNotification('ignored');
      expect(monitor.trace.length, length);
      expect(temporalMonitorOf<int, String, String, int, bool>(vm), isNull);
      await vm.dispose();
    });
  });

  test('constructor VM observer reifies N for inherited channels', () async {
    await TemporalTestZone.capture(() async {
      final observer =
          TemporalViewModelObserver<int, String, String, int, bool>(
            spec: () => const TemporalSpec.empty(),
          );
      final vm = Vm(observers: [observer]);
      final monitor = temporalMonitorOf<int, String, String, int, bool>(vm)!;
      await vm.init();
      await vm.addCompletable('increment');
      vm.emitNotification('typed');
      await vm.dispose();
      expect(monitor.trace.last.kind, TemporalStepKind.dispose);
      expect(monitor.trace.any((s) => s.notification == 'typed'), isTrue);
    });
  });

  test('resolved liveness obligations pass quiescence and disposal', () async {
    final violations = await TemporalTestZone.capture(() async {
      final observer =
          TemporalViewModelObserver<int, String, String, int, bool>(
            spec: () => TemporalSpec.build(
              (b) => b.leadsTo(
                'response',
                trigger: (s) => s.event == 'increment',
                target: (s) => s.notification == 'done',
              ),
            ),
          );
      final vm = Vm();
      observer.attachTo(vm);
      await vm.init();
      await vm.addCompletable('increment');
      vm.emitNotification('done');
      temporalMonitorOf<int, String, String, int, bool>(vm)!.checkQuiescence();
      await vm.dispose();
    });
    expect(violations, isEmpty);
  });

  test('helpers on unattached hosts are harmless', () {
    final host = Object();
    recordTemporalExternalEvent<int, String, String, int, bool>(host, 1);
    recordTemporalExternalNotification<int, String, String, int, bool>(
      host,
      true,
    );
    expect(temporalMonitorOf<int, String, String, int, bool>(host), isNull);
  });

  for (final quiescence in [true, false]) {
    test(
      'pending liveness fails on ${quiescence ? 'quiescence' : 'dispose'}',
      () async {
        final violations = await TemporalTestZone.capture(() async {
          final observer =
              TemporalStateMachineObserver<int, String, String, String>(
                spec: () => TemporalSpec.build(
                  (b) => b.leadsTo(
                    'finish',
                    trigger: (s) => s.event == 'increment',
                    target: (s) => s.state == 99,
                  ),
                ),
              );
          final machine = Machine();
          observer.attachTo(machine);
          await machine.init();
          await machine.addCompletable('increment');
          if (quiescence) {
            temporalMonitorOf<int, dynamic, String, String, String>(
              machine,
            )!.checkQuiescence();
          }
          await machine.dispose();
        });
        expect(violations, isNotEmpty);
      },
    );
  }
}
