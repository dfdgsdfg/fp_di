import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

final class _Set extends Command<int, int> {
  @override
  Type get eventType => int;
  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}

base class _Machine extends StateMachineBase<int, int> {
  _Machine({super.stateCell});
  final calls = <String>[];
  Completer<void>? initialization;
  Completer<void>? cleanup;
  bool duplicate = false;
  @override
  List<Command<int, dynamic>> get commands => [_Set(), if (duplicate) _Set()];
  @override
  FutureOr<void> onInit() {
    calls.add('init');
    registerDisposer(() => calls.add('first'));
    registerDisposer(() async {
      calls.add('second');
      await cleanup?.future;
    });
    return initialization?.future;
  }

  @override
  void onDispose() => calls.add('dispose');
  void disposer(FutureOr<void> Function() callback) =>
      registerDisposer(callback);
}

void main() {
  test('V-T-SM-CORE-001: pure construction and idempotent lifecycle', () async {
    final machine = _Machine();
    expect(machine.calls, isEmpty);
    expect(machine.isInitialized, isFalse);
    machine.init();
    machine.init();
    expect(machine.calls, ['init']);
    machine.add(4);
    expect(machine.state.value, 4);
    final first = machine.dispose();
    final second = machine.dispose();
    expect(machine.isDisposing, isTrue);
    await first;
    await second;
    expect(machine.calls, ['init', 'second', 'first', 'dispose']);
    expect(machine.isDisposed, isTrue);
    machine.add(9);
    await machine.addCompletable(10);
    expect(machine.state.value, 4);
  });

  test('duplicate concrete event types reject registration atomically', () {
    final machine = _Machine()..duplicate = true;
    expect(machine.init, throwsStateError);
    expect(machine.isInitialized, isFalse);
    machine.duplicate = false;
    machine.init();
    expect(machine.calls, ['init']);
    machine.dispose();
  });

  test('dispose before asynchronous initialization completes', () async {
    final machine = _Machine()..initialization = Completer<void>();
    final initialized = machine.init();
    expect(machine.init(), same(initialized));
    await machine.dispose();
    machine.initialization!.complete();
    await initialized;
    machine.add(1);
    expect(machine.state.hasValue, isFalse);
  });

  test('all cleanup runs after a throwing disposer', () async {
    final machine = _Machine();
    machine.init();
    machine.disposer(() => throw StateError('cleanup'));
    await machine.dispose();
    expect(machine.calls, ['init', 'second', 'first', 'dispose']);
  });

  test('dispose before init and reject events before init', () async {
    final machine = _Machine();
    expect(() => machine.add(1), throwsStateError);
    await machine.dispose();
    await machine.init();
    expect(machine.calls, ['dispose']);
    expect(machine.isInitialized, isFalse);
  });

  test(
    'StateCell supports reads, safe listener mutation and lazy stream',
    () async {
      final cell = StateCell<int>();
      expect(cell.valueOrNull, isNull);
      expect(cell.hasValue, isFalse);
      expect(() => cell.value, throwsStateError);
      final calls = <String>[];
      late VoidCallback removeSecond;
      cell.listen((value) {
        calls.add('first:$value');
        removeSecond();
        cell.listen((value) => calls.add('late:$value'));
      });
      removeSecond = cell.listen((value) => calls.add('second:$value'));
      final streamed = <int>[];
      final done = Completer<void>();
      cell.stream.listen(streamed.add, onDone: done.complete);
      cell.emit(1);
      expect(calls, ['first:1']);
      cell.emit(2);
      expect(calls, ['first:1', 'first:2', 'late:2']);
      expect(cell.value, 2);
      cell.close();
      cell.close();
      cell.emit(3);
      await done.future;
      expect(streamed, [1, 2]);
      expect(cell.value, 2);
      await StateCell<int>().stream.take(0).drain<void>();
      final closed = StateCell<int>()..close();
      expect(await closed.stream.toList(), isEmpty);
    },
  );

  test('injected state cell stays open after machine disposal', () async {
    final cell = StateCell<int>(initialState: 1);
    final machine = _Machine(stateCell: cell);
    await machine.dispose();
    cell.emit(2);
    expect(cell.value, 2);
    cell.close();
  });
}
