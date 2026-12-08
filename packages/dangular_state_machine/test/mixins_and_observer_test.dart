import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

final class _Observer implements StateMachineObserver {
  final calls = <String>[];
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) => calls.add('create');
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) =>
      calls.add('event');
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) => calls.add('change:$previous:$next');
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => calls.add('error');
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) => calls.add('dispose');
}

final class _Tick {
  _Tick(this.value);
  final int value;
}

final class _TickCommand extends Command<int, _Tick> {
  @override
  Type get eventType => _Tick;
  @override
  void execute(CommandContext<int, _Tick> context) =>
      context.emit(context.event.value);
}

final class _Delegate extends Command<int, String> {
  _Delegate(this.aspects);
  final List<String> aspects;
  @override
  Type get eventType => String;
  @override
  void before(CommandContext<int, String> context) => aspects.add('before');
  @override
  void execute(CommandContext<int, String> context) {
    aspects.add('execute');
    if (context.event == 'fail') throw StateError('failure');
    final shadow = context.capability<ShadowStateAccess<String>>()!;
    shadow.shadowState = context.event;
    context
        .capability<ExternalNotificationEmitter<String>>()!
        .emitExternalNotification(context.event);
    expect(context.capability<int>(), 42);
  }

  @override
  void afterSuccess(CommandContext<int, String> context) =>
      aspects.add('success');
  @override
  void afterFailure(
    CommandContext<int, String> context,
    Object error,
    StackTrace stackTrace,
  ) => aspects.add('failure');
  @override
  void after(CommandContext<int, String> context) => aspects.add('after');
}

class _Machine extends CommandStateMachine<int, Object>
    with
        ShadowStateMixin<String, int, Object>,
        ExternalChannelMixin<String, String, int, Object>,
        PeriodicEventMixin<int, Object> {
  _Machine({super.observers}) : super(initialState: 0) {
    registerCapability<int>(42);
  }
  final aspects = <String>[];
  final ticks = <_Tick>[];
  @override
  List<Command<int, dynamic>> get commands => [_TickCommand()];
  @override
  List<Command<int, dynamic>> get delegatedCommands => [_Delegate(aspects)];
  @override
  void onExternalEvent(String event) {
    if (isDisposing || isDisposed) return;
    add(event);
  }

  @override
  Object periodicEvent() {
    final tick = _Tick(ticks.length + 1);
    ticks.add(tick);
    return tick;
  }

  // No mixin cleanup requires super.onDispose().
  @override
  void onDispose() {}
}

void main() {
  test("plain state machine class composes all capability mixins", () async {
    final machine = _Machine()..init();
    await machine.addCompletable(_Tick(2));
    machine.onExternalEvent("custom");
    expect(machine.state.value, 2);
    expect(machine.shadowState, "custom");
    expect(machine.periodicEvent(), isA<_Tick>());
    await machine.dispose();
  });

  test(
    'V-T-SM-CORE-005: shadow capability does not emit and channel is symmetric',
    () async {
      final machine = _Machine()..init();
      var notifications = 0;
      machine.state.listen((_) {
        notifications++;
      });
      final external = <String>[];
      final done = Completer<void>();
      machine.externalNotifications.listen(external.add, onDone: done.complete);
      machine.shadowState = 'seed';
      machine.onExternalEvent('inbound');
      await Future<void>.delayed(Duration.zero);
      expect(machine.shadowState, 'inbound');
      expect(external, ['inbound']);
      expect(notifications, 0);
      expect(machine.aspects, ['before', 'execute', 'success', 'after']);
      machine.add('fail');
      expect(machine.aspects.sublist(4), [
        'before',
        'execute',
        'failure',
        'after',
      ]);
      await machine.dispose();
      await done.future;
      machine.emitExternalNotification('late');
      machine.shadowState = 'late';
      machine.onExternalEvent('late');
      expect(machine.shadowState, 'inbound');
      expect(external, ['inbound']);
    },
  );

  test(
    'periodic timer uses fresh factories and stops without superclass hooks',
    () async {
      final machine = _Machine()..init();
      final reached = Completer<void>();
      machine.state.listen((value) {
        if (value >= 3 && !reached.isCompleted) reached.complete();
      });
      machine.startPeriodicEvent(const Duration(milliseconds: 2));
      await reached.future.timeout(const Duration(seconds: 2));
      machine.stopPeriodicEvent();
      final stopped = machine.ticks.length;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(machine.ticks.length, stopped);
      expect(machine.ticks.toSet().length, stopped);
      machine.startPeriodicEvent(const Duration(milliseconds: 2));
      await machine.dispose();
      final disposed = machine.ticks.length;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(machine.ticks.length, disposed);
      machine.startPeriodicEvent(const Duration(milliseconds: 1));
      expect(machine.ticks.length, disposed);
    },
  );

  test('observers receive lifecycle, events, changes and errors', () async {
    final observer = _Observer();
    final machine = _Machine(observers: [observer]);
    expect(observer.calls, ['create']);
    machine.init();
    machine.add(_Tick(7));
    machine.add('fail');
    await machine.dispose();
    expect(observer.calls, [
      'create',
      'event',
      'change:0:7',
      'event',
      'error',
      'dispose',
    ]);
  });

  test('observer registration is idempotent and removable', () async {
    final machine = _Machine()..init();
    final observer = _Observer();
    machine.registerObserver(observer);
    machine.registerObserver(observer);
    machine.unregisterObserver(observer);
    machine.add(_Tick(1));
    await machine.dispose();
    expect(observer.calls, ['create']);
  });

  test(
    'nullable state transitions to null without observer TypeError',
    () async {
      final observer = _Observer();
      final machine = _NullableMachine(observers: [observer])..init();
      await machine.addCompletable(null);
      expect(machine.state.value, isNull);
      await machine.addCompletable(1);
      expect(machine.state.value, 1);
      await machine.dispose();
      expect(observer.calls, [
        'create',
        'change:0:null',
        'event',
        'change:null:1',
        'dispose',
      ]);
    },
  );
}

final class _NullableSet extends Command<int?, int?> {
  @override
  Type get eventType => Null;
  @override
  void execute(CommandContext<int?, int?> context) => context.emit(null);
}

final class _NonNullSet extends Command<int?, int> {
  @override
  Type get eventType => int;
  @override
  void execute(CommandContext<int?, int> context) =>
      context.emit(context.event);
}

final class _NullableMachine extends CommandStateMachine<int?, int?> {
  _NullableMachine({super.observers}) : super(initialState: 0);
  @override
  List<Command<int?, dynamic>> get commands => [_NullableSet(), _NonNullSet()];
}
