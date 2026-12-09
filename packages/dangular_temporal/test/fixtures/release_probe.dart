import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_temporal/dangular_temporal.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class Machine extends CommandStateMachine<int, String> {
  Machine() : super(initialState: 0);
  int registrations = 0;
  @override
  void registerObserver(StateMachineObserver observer) {
    registrations++;
    super.registerObserver(observer);
  }
}

/// Compile to AOT and execute to verify that monitoring remains absent.
Future<void> main() async {
  final machine = Machine();
  final observer = TemporalStateMachineObserver<int, String, int, bool>(
    spec: () => throw StateError('A release build evaluated the spec factory.'),
  );
  observer.attachTo(machine);
  observer.onCreate(machine);
  observer.onEvent(machine, 'event');
  observer.onChange(machine, 0, 1);
  observer.onError(machine, StateError('domain'), StackTrace.current);
  recordTemporalExternalEvent<int, dynamic, String, int, bool>(machine, 1);
  recordTemporalExternalNotification<int, dynamic, String, int, bool>(
    machine,
    true,
  );
  if (machine.registrations != 0 ||
      temporalMonitorOf<int, dynamic, String, int, bool>(machine) != null ||
      TemporalRegistry.monitorOf<int, dynamic, String, int, bool>(machine) !=
          null) {
    throw StateError('A release build attached temporal instrumentation.');
  }
  observer.detachFrom(machine, recordDispose: true);
  observer.onDispose(machine);
  await machine.init();
  await machine.dispose();
}
