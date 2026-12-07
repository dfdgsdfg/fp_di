import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

final class _Binding extends Command<int, bool> {
  _Binding(this.source);
  final Stream<int> source;
  CommandContext<int, bool>? context;
  bool unawaitedBinding = false;
  @override
  Type get eventType => bool;
  @override
  Future<void> execute(CommandContext<int, bool> context) {
    this.context = context;
    if (unawaitedBinding) {
      unawaited(
        context.emit.onEach(source, onData: (data) => context.emit(data)),
      );
      return Future<void>.value();
    }
    if (context.event) {
      return context.emit.forEach(
        source,
        onData: (data) => data,
        onError: (error, stack) => -1,
      );
    }
    return context.emit.onEach(
      source,
      onData: (data) => context.emit(data * 2),
    );
  }
}

final class _Machine extends CommandStateMachine<int, bool> {
  _Machine(this.command, {super.parentCancelToken}) : super(initialState: 0);
  final _Binding command;
  final errors = <Object>[];
  @override
  List<Command<int, dynamic>> get commands => [command];
  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

void main() {
  test('command completion cancels an unawaited stream binding', () async {
    final source = StreamController<int>(sync: true);
    final command = _Binding(source.stream)..unawaitedBinding = true;
    final machine = _Machine(command)..init();
    await machine.addCompletable(true);
    expect(source.hasListener, isFalse);
    expect(command.context!.emit.isDone, isTrue);
    command.context!.emit(42);
    expect(machine.state.value, 0);
    await machine.dispose();
    await source.close();
  });

  test(
    'V-T-SM-CORE-003: token cancellation is immediate and mutation safe',
    () {
      final parent = CancelTokenController();
      final child = CancelTokenController(parent: parent.token);
      final calls = <String>[];
      late VoidCallback remove;
      child.addListener(() {
        expect(child.isCancelled, isTrue);
        calls.add('first');
        remove();
        child.cancel();
        child.addListener(() => calls.add('immediate'));
      });
      remove = child.addListener(() => calls.add('second'));
      parent.cancel();
      parent.cancel();
      expect(calls, ['first', 'immediate', 'second']);
      expect(child.token, isNot(isA<CancelTokenController>()));
      child.dispose();
    },
  );

  test('detaching a child preserves an independent token', () {
    final parent = CancelTokenController();
    final child = CancelTokenController(parent: parent);
    child.dispose();
    child.dispose();
    parent.cancel();
    expect(child.isCancelled, isFalse);
    final lateChild = CancelTokenController(parent: parent);
    expect(lateChild.isCancelled, isTrue);
    lateChild.dispose();
  });

  test('a failing token listener does not skip other listeners', () {
    final token = CancelTokenController();
    var called = false;
    token.addListener(() => throw StateError('listener'));
    token.addListener(() {
      called = true;
    });
    expect(token.cancel, throwsStateError);
    expect(called, isTrue);
    token.cancel();
  });

  for (final forEach in [false, true]) {
    for (final parentCancels in [false, true]) {
      test('${forEach ? 'forEach' : 'onEach'} cancels on '
          '${parentCancels ? 'parent' : 'dispose'}', () async {
        var cancellations = 0;
        final source = StreamController<int>(
          sync: true,
          onCancel: () {
            cancellations++;
          },
        );
        final parent = CancelTokenController();
        final command = _Binding(source.stream);
        final machine = _Machine(command, parentCancelToken: parent.token)
          ..init();
        final finished = machine.addCompletable(forEach);
        source.add(3);
        expect(machine.state.value, forEach ? 3 : 6);
        if (parentCancels) {
          parent.cancel();
        } else {
          machine.dispose();
        }
        expect(command.context!.cancelToken.isCancelled, isTrue);
        expect(command.context!.emit.isDone, isTrue);
        expect(cancellations, 1);
        command.context!.emit(99);
        source.add(9);
        await finished;
        expect(machine.state.value, forEach ? 3 : 6);
        await machine.dispose();
        await source.close();
      });
    }
  }

  test(
    'stream error callbacks recover and unhandled errors reach the machine',
    () async {
      final source = StreamController<int>(sync: true);
      final command = _Binding(source.stream);
      final machine = _Machine(command)..init();
      final finished = machine.addCompletable(true);
      source.addError(StateError('recover'));
      expect(machine.state.value, -1);
      await source.close();
      await finished;
      expect(command.context!.emit.isDone, isTrue);
      expect(machine.errors, isEmpty);
      await machine.dispose();

      final failedSource = StreamController<int>(sync: true);
      final failed = _Machine(_Binding(failedSource.stream))..init();
      final settled = failed.addCompletable(false);
      failedSource.addError(StateError('unhandled'));
      await settled;
      expect(failed.errors.single, isA<StateError>());
      await failed.dispose();
      await failedSource.close();
    },
  );
}
