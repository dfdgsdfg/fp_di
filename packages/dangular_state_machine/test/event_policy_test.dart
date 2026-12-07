import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

final class _Event {
  _Event(this.value, {bool immediate = false}) {
    if (immediate) release.complete();
  }
  final int value;
  final release = Completer<void>();
}

final class _Command extends Command<int, _Event> {
  _Command(this.policy, this.started, this.contexts);
  @override
  final EventPolicy policy;
  final List<int> started;
  final List<CommandContext<int, _Event>> contexts;
  @override
  Type get eventType => _Event;
  @override
  Future<void> execute(CommandContext<int, _Event> context) async {
    started.add(context.event.value);
    contexts.add(context);
    await context.event.release.future;
    context.emit(context.event.value);
  }
}

final class _Inline extends Command<int, int> {
  @override
  Type get eventType => int;
  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}

final class _Machine extends CommandStateMachine<int, Object> {
  _Machine(EventPolicy policy) : super(initialState: 0) {
    command = _Command(policy, started, contexts);
  }
  late final _Command command;
  final started = <int>[];
  final contexts = <CommandContext<int, _Event>>[];
  @override
  List<Command<int, dynamic>> get commands => [command, _Inline()];
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test('V-T-SM-CORE-002: inline has a synchronous fast path', () {
    final machine = _Machine(const EventPolicy.inline())..init();
    machine.add(8);
    expect(machine.state.value, 8);
    machine.dispose();
  });

  for (final policy in [
    const EventPolicy.inline(),
    const EventPolicy.concurrent(),
  ]) {
    test('${policy.kind} allows overlapping command execution', () async {
      final machine = _Machine(policy)..init();
      final first = _Event(1);
      final second = _Event(2);
      final a = machine.addCompletable(first);
      final b = machine.addCompletable(second);
      expect(machine.started, [1, 2]);
      second.release.complete();
      await b;
      expect(machine.state.value, 2);
      first.release.complete();
      await a;
      expect(machine.state.value, 1);
      expect(machine.contexts.every((context) => context.emit.isDone), isTrue);
      await machine.dispose();
    });
  }

  test('sequential queues events until the active command finishes', () async {
    final machine = _Machine(const EventPolicy.sequential())..init();
    final first = _Event(1);
    final second = _Event(2);
    final a = machine.addCompletable(first);
    final b = machine.addCompletable(second);
    expect(machine.started, [1]);
    second.release.complete();
    await _flush();
    expect(machine.started, [1]);
    first.release.complete();
    await Future.wait([a, b]);
    expect(machine.started, [1, 2]);
    expect(machine.state.value, 2);
    await machine.dispose();
  });

  test(
    'restartable cancels immediately and suppresses stale emissions',
    () async {
      final machine = _Machine(const EventPolicy.restartable())..init();
      final first = _Event(1);
      final a = machine.addCompletable(first);
      final old = machine.contexts.single;
      final second = _Event(2);
      final b = machine.addCompletable(second);
      expect(old.cancelToken.isCancelled, isTrue);
      expect(old.emit.isDone, isTrue);
      await a;
      second.release.complete();
      await b;
      first.release.complete();
      await _flush();
      expect(machine.state.value, 2);
      await machine.dispose();
    },
  );

  test('droppable settles incoming events while busy', () async {
    final machine = _Machine(const EventPolicy.droppable())..init();
    final first = _Event(1);
    final a = machine.addCompletable(first);
    await machine.addCompletable(_Event(2));
    expect(machine.started, [1]);
    first.release.complete();
    await a;
    await machine.dispose();
  });

  test('restartable isolates a failing cancellation listener', () async {
    final machine = _Machine(const EventPolicy.restartable())..init();
    final first = _Event(1);
    final a = machine.addCompletable(first);
    machine.contexts.single.cancelToken.addListener(
      () => throw StateError('cancel'),
    );
    final b = machine.addCompletable(_Event(2, immediate: true));
    await b.timeout(const Duration(seconds: 1));
    await a.timeout(const Duration(seconds: 1));
    expect(machine.state.value, 2);
    first.release.complete();
    await machine.dispose();
  });

  const debounce = Duration(milliseconds: 10);
  final policies = [
    const EventPolicy.debounceSequential(debounce),
    const EventPolicy.debounceRestartable(debounce),
    const EventPolicy.debounceDroppable(debounce),
  ];
  for (final policy in policies) {
    test(
      'debounce ${policy.kind} keeps the last event in each burst',
      () async {
        final machine = _Machine(policy)..init();
        final a = machine.addCompletable(_Event(1));
        final b = machine.addCompletable(_Event(2, immediate: true));
        await a;
        expect(machine.started, isEmpty);
        await b;
        expect(machine.started, [2]);
        expect(machine.state.value, 2);
        await machine.dispose();
      },
    );

    test(
      'debounce ${policy.kind} applies its busy policy after the window',
      () async {
        final machine = _Machine(policy)..init();
        final first = _Event(1);
        final a = machine.addCompletable(first);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(machine.started, [1]);
        final old = machine.contexts.single;
        final second = _Event(2, immediate: true);
        final b = machine.addCompletable(second);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        switch (policy.kind) {
          case EventPolicyKind.sequential:
            expect(machine.started, [1]);
            expect(old.cancelToken.isCancelled, isFalse);
          case EventPolicyKind.restartable:
            expect(machine.started, [1, 2]);
            expect(old.cancelToken.isCancelled, isTrue);
            expect(old.emit.isDone, isTrue);
          case EventPolicyKind.droppable:
            expect(machine.started, [1]);
            expect(old.cancelToken.isCancelled, isFalse);
          default:
            fail('Unexpected debounce policy');
        }
        first.release.complete();
        await Future.wait([a, b]);
        expect(
          machine.state.value,
          policy.kind == EventPolicyKind.droppable ? 1 : 2,
        );
        await machine.dispose();
      },
    );
  }

  test('dispose settles active, queued and debounced events', () async {
    for (final policy in [const EventPolicy.sequential(), ...policies]) {
      final machine = _Machine(policy)..init();
      final a = machine.addCompletable(_Event(1));
      final b = machine.addCompletable(_Event(2));
      await machine.dispose();
      await Future.wait([a, b]);
      expect(machine.state.value, 0);
    }
  });

  test('throwing bindContext settles job and does not lock runner', () async {
    for (final policy in [
      const EventPolicy.droppable(),
      const EventPolicy.sequential(),
      const EventPolicy.debounceSequential(Duration(milliseconds: 1)),
    ]) {
      final errors = <Object>[];
      final machine = _BindFailMachine(policy, errors)..init();
      await machine.addCompletable(-1).timeout(const Duration(seconds: 1));
      expect(errors, hasLength(1));
      await machine.addCompletable(42).timeout(const Duration(seconds: 1));
      expect(machine.state.value, 42);
      await machine.dispose();
    }
  });
}

final class _BindFailCommand extends Command<int, int> {
  _BindFailCommand(this.policy);
  @override
  final EventPolicy policy;
  @override
  Type get eventType => int;
  @override
  CommandContext<int, int> bindContext(CommandContext<int, dynamic> context) {
    if (context.event == -1) throw StateError('bind failed');
    return super.bindContext(context);
  }

  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}

final class _BindFailMachine extends CommandStateMachine<int, int> {
  _BindFailMachine(this.policy, this.errors) : super(initialState: 0);
  final EventPolicy policy;
  final List<Object> errors;
  @override
  List<Command<int, dynamic>> get commands => [_BindFailCommand(policy)];
  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}
