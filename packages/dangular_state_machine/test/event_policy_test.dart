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
          case EventPolicyKind.inline || EventPolicyKind.concurrent:
            fail('Unexpected policy: ${policy.kind}');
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

  test(
    'V-T-SM-CORE-002: three-stage event matching and DelegatableEvent',
    () async {
      final observedEvents = <Object>[];
      final machine = _ThreeStageMachine(observedEvents)..init();
      // Default Command.eventType => E matches exact _ExactSubEvent (Stage 1)
      // even though _BaseEventCommand also matches _BaseEvent.
      await machine.addCompletable(_ExactSubEvent(5));
      expect(machine.state.value, 105);

      // Stage 3 subtype fallback: _FallbackSubEvent -> _BaseEventCommand,
      // sharing its sequential runner.
      final subA = _FallbackSubEvent(10, gate: Completer<void>());
      final subB = _FallbackSubEvent(20);
      final first = machine.addCompletable(subA);
      final second = machine.addCompletable(subB);
      await Future<void>.delayed(Duration.zero);
      expect(machine.baseStarted, [10]);
      subA.gate!.complete();
      await Future.wait([first, second]);
      expect(machine.baseStarted, [10, 20]);
      expect(machine.state.value, 20);

      // Stage 2 DelegatableEvent unwrap passes inner event to context.event,
      // outer event to onEvent, and settles both outer and inner completers.
      final innerExact = _InnerExactCompletable(7);
      final wrappedExact = _OuterWrapper(innerExact);
      await machine.addCompletable(wrappedExact);
      expect(wrappedExact.completer.isCompleted, isTrue);
      expect(innerExact.completer.isCompleted, isTrue);
      expect(machine.state.value, 70);
      expect(observedEvents.last, same(wrappedExact));

      // Stage 3 unwrapped subtype fallback: wrapper around _FallbackSubEvent.
      final innerSub = _FallbackSubEvent(33);
      final wrappedSub = _OuterWrapper(innerSub);
      await machine.addCompletable(wrappedSub);
      expect(wrappedSub.completer.isCompleted, isTrue);
      expect(innerSub.completer.isCompleted, isTrue);
      expect(machine.state.value, 33);

      // Unwrapped CompletableEvent settles cleanly even when disposed inactive.
      await machine.dispose();
      final droppedInner = _FallbackSubEvent(1);
      final droppedOuter = _OuterWrapper(droppedInner);
      await machine.addCompletable(droppedOuter);
      expect(droppedOuter.completer.isCompleted, isTrue);
      expect(droppedInner.completer.isCompleted, isTrue);
    },
  );

  test(
    'unwrapEvent respects init/inactive guards, runs once, and reports errors',
    () async {
      final errors = <Object>[];
      final machine = _UnwrapTestMachine(errors);
      final innerBeforeInit = _InnerExactCompletable(1);
      final outerBeforeInit = _OuterWrapper(innerBeforeInit);

      expect(() => machine.addCompletable(outerBeforeInit), throwsStateError);
      expect(machine.unwrapCalls, 0);

      machine.init();
      final innerNormal = _InnerExactCompletable(2);
      final outerNormal = _OuterWrapper(innerNormal);
      await machine.addCompletable(outerNormal);
      expect(machine.unwrapCalls, 1);
      expect(machine.state.value, 20);
      expect(outerNormal.completer.isCompleted, isTrue);
      expect(innerNormal.completer.isCompleted, isTrue);

      machine.throwOnUnwrap = true;
      final innerThrow = _InnerExactCompletable(3);
      final outerThrow = _OuterWrapper(innerThrow);
      await machine.addCompletable(outerThrow);
      expect(errors.map((e) => e.toString()), [
        contains('unwrap failed'),
        contains('No command for _OuterWrapper'),
      ]);
      expect(outerThrow.completer.isCompleted, isTrue);
      expect(innerThrow.completer.isCompleted, isTrue);

      machine.throwOnUnwrap = false;
      final callsBeforeDispose = machine.unwrapCalls;
      await machine.dispose();
      final innerAfterDispose = _InnerExactCompletable(4);
      final outerAfterDispose = _OuterWrapper(innerAfterDispose);
      await machine.addCompletable(outerAfterDispose);
      expect(machine.unwrapCalls, callsBeforeDispose);
      expect(outerAfterDispose.completer.isCompleted, isTrue);
      expect(innerAfterDispose.completer.isCompleted, isTrue);
    },
  );

  test('scheduleEvent transformed wrapper settles original and transformed '
      'inner completers', () async {
    final machine = _TransformingScheduleMachine()..init();
    final originalInner = _InnerExactCompletable(1);
    final originalOuter = _OuterWrapper(originalInner);
    await machine.addCompletable(originalOuter);
    expect(originalOuter.completer.isCompleted, isTrue);
    expect(machine.transformedInner!.completer.isCompleted, isTrue);
    expect(machine.state.value, 90);
    await machine.dispose();
  });

  test('init asserts when command declares dynamic, Object, or nullable Object '
      'eventType', () {
    expect(
      () => _WildcardCommandMachine(_DynamicCommand()).init(),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => _WildcardCommandMachine(_ObjectCommand()).init(),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => _WildcardCommandMachine(_NullableObjectCommand()).init(),
      throwsA(isA<AssertionError>()),
    );
  });
}

final class _BindFailCommand extends Command<int, int> {
  _BindFailCommand(this.policy);
  @override
  final EventPolicy policy;
  @override
  Type get eventType => int;
  @override
  CommandContext<int, int> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    if (context.event == -1) throw StateError('bind failed');
    return super.bindContext(context);
  }

  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}

sealed class _BaseEvent {
  _BaseEvent(this.value);
  final int value;
}

final class _ExactSubEvent extends _BaseEvent {
  _ExactSubEvent(super.value);
}

final class _FallbackSubEvent extends _BaseEvent with CompletableEventMixin {
  _FallbackSubEvent(super.value, {this.gate});
  final Completer<void>? gate;
}

final class _InnerExactCompletable with CompletableEventMixin {
  _InnerExactCompletable(this.value);
  final int value;
}

final class _OuterWrapper
    with CompletableEventMixin
    implements DelegatableEvent<Object> {
  _OuterWrapper(this.event);
  @override
  final Object event;
}

final class _BaseEventCommand extends Command<int, _BaseEvent> {
  _BaseEventCommand(this.started);
  final List<int> started;
  @override
  EventPolicy get policy => const EventPolicy.sequential();
  @override
  Future<void> execute(CommandContext<int, _BaseEvent> context) async {
    started.add(context.event.value);
    final ev = context.event;
    if (ev is _FallbackSubEvent && ev.gate != null) {
      await ev.gate!.future;
    }
    context.emit(context.event.value);
  }
}

final class _ExactSubCommand extends Command<int, _ExactSubEvent> {
  @override
  void execute(CommandContext<int, _ExactSubEvent> context) =>
      context.emit(context.event.value + 100);
}

final class _InnerExactCommand extends Command<int, _InnerExactCompletable> {
  @override
  void execute(CommandContext<int, _InnerExactCompletable> context) =>
      context.emit(context.event.value * 10);
}

final class _ThreeStageObserver implements StateMachineObserver {
  _ThreeStageObserver(this.events);
  final List<Object> events;
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) =>
      events.add(event);
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
}

final class _ThreeStageMachine extends CommandStateMachine<int, Object> {
  _ThreeStageMachine(List<Object> observedEvents)
    : super(initialState: 0, observers: [_ThreeStageObserver(observedEvents)]);
  final baseStarted = <int>[];
  @override
  List<Command<int, dynamic>> get commands => [
    _ExactSubCommand(),
    _BaseEventCommand(baseStarted),
    _InnerExactCommand(),
  ];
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

final class _UnwrapTestMachine extends CommandStateMachine<int, Object> {
  _UnwrapTestMachine(this.errors) : super(initialState: 0);
  final List<Object> errors;
  int unwrapCalls = 0;
  bool throwOnUnwrap = false;

  @override
  List<Command<int, dynamic>> get commands => [_InnerExactCommand()];

  @override
  Object? unwrapEvent(Object event) {
    unwrapCalls++;
    if (throwOnUnwrap) {
      throw StateError('unwrap failed');
    }
    return super.unwrapEvent(event);
  }

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

final class _TransformingScheduleMachine
    extends CommandStateMachine<int, Object> {
  _TransformingScheduleMachine() : super(initialState: 0);
  _InnerExactCompletable? transformedInner;

  @override
  List<Command<int, dynamic>> get commands => [_InnerExactCommand()];

  @override
  FutureOr<void> scheduleEvent(
    Object event,
    FutureOr<void> Function(Object scheduled) run, {
    required bool shouldComplete,
  }) {
    final inner = _InnerExactCompletable(9);
    transformedInner = inner;
    return run(_OuterWrapper(inner));
  }
}

final class _DynamicCommand extends Command<int, dynamic> {
  @override
  void execute(CommandContext<int, dynamic> context) {}
}

final class _ObjectCommand extends Command<int, Object> {
  @override
  void execute(CommandContext<int, Object> context) {}
}

final class _NullableObjectCommand extends Command<int, Object?> {
  @override
  void execute(CommandContext<int, Object?> context) {}
}

final class _WildcardCommandMachine extends CommandStateMachine<int, Object?> {
  _WildcardCommandMachine(this.command) : super(initialState: 0);
  final Command<int, dynamic> command;
  @override
  List<Command<int, dynamic>> get commands => [command];
}
