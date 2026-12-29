import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

final class _Event with CompletableEventMixin {
  _Event(this.value, {this.fail = false, this.drop = false});
  final int value;
  final bool fail;
  final bool drop;
}

final class _Command extends Command<int, _Event> {
  @override
  Type get eventType => _Event;
  @override
  void execute(CommandContext<int, _Event> context) {
    if (context.event.fail) throw StateError('command');
    context.emit(context.event.value);
  }
}

final class _Queued extends CommandStateMachine<int, _Event> {
  _Queued() : super(initialState: 0) {
    on(_Command());
  }
  final scheduled = <bool>[];
  final errors = <Object>[];
  final gates = <Completer<void>>[];
  bool asynchronousDrop = false;
  bool schedulerFailure = false;
  Future<void> _tail = Future<void>.value();
  @override
  FutureOr<void> scheduleEvent(
    _Event event,
    FutureOr<void> Function(_Event) run, {
    required bool shouldComplete,
  }) {
    scheduled.add(shouldComplete);
    if (schedulerFailure) return Future<void>.error(StateError('scheduler'));
    if (asynchronousDrop) return Future<void>.delayed(Duration.zero);
    if (event.drop) return null;
    final gate = Completer<void>();
    gates.add(gate);
    final next = _tail.then((_) async {
      await gate.future;
      await run(event);
    });
    _tail = next;
    return next;
  }

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

void main() {
  test(
    'asynchronous scheduler drops and failures settle and report errors',
    () async {
      final machine = _Queued();
      await machine.init();
      machine.asynchronousDrop = true;
      final dropped = _Event(1);
      await machine.addCompletable(dropped).timeout(const Duration(seconds: 1));
      await dropped.completer.future;
      machine.asynchronousDrop = false;
      machine.schedulerFailure = true;
      final failed = _Event(2);
      await machine.addCompletable(failed).timeout(const Duration(seconds: 1));
      await failed.completer.future;
      expect(machine.errors.single, isA<StateError>());
      await machine.dispose();
    },
  );

  test('V-T-SM-CORE-004: both dispatch APIs use the scheduler', () async {
    final machine = _Queued();
    await machine.init();
    final first = _Event(1);
    machine.add(first);
    final second = _Event(2);
    final done = machine.addCompletable(second);
    expect(machine.scheduled, [false, true]);
    expect(machine.state.value, 0);
    machine.gates[1].complete();
    await Future<void>.delayed(Duration.zero);
    expect(machine.state.value, 0);
    machine.gates[0].complete();
    await done;
    await first.completer.future;
    await second.completer.future;
    expect(machine.state.value, 2);
    await machine.dispose();
  });

  test('success, command failure and synchronous drop all settle', () async {
    final machine = _Queued();
    await machine.init();
    final failed = _Event(1, fail: true);
    final failedFuture = machine.addCompletable(failed);
    machine.gates.single.complete();
    await failedFuture.timeout(const Duration(seconds: 1));
    await failed.completer.future;
    expect(machine.errors.single, isA<StateError>());
    final dropped = _Event(2, drop: true);
    await machine.addCompletable(dropped).timeout(const Duration(seconds: 1));
    await dropped.completer.future;
    await machine.dispose();
  });

  test(
    'disposal settles queued events even when the custom queue never drains',
    () async {
      final machine = _Queued();
      await machine.init();
      final events = [_Event(1), _Event(2)];
      final futures = events.map(machine.addCompletable).toList();
      await machine.dispose();
      await Future.wait(futures).timeout(const Duration(seconds: 1));
      await Future.wait(events.map((event) => event.completer.future));
      for (final gate in machine.gates) {
        gate.complete();
      }
      await Future<void>.delayed(Duration.zero);
      expect(machine.state.value, 0);
      final late = _Event(3);
      await machine.addCompletable(late);
      await late.completer.future;
    },
  );
}
