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
  final CommandPolicy policy;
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
  _Machine(CommandPolicy policy) : super(initialState: 0) {
    command = _Command(policy, started, contexts);
    on(command);
    on(_Inline());
  }
  late final _Command command;
  final started = <int>[];
  final contexts = <CommandContext<int, _Event>>[];
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test('V-T-SM-CORE-002: inline has a synchronous fast path', () {
    final machine = _Machine(const CommandPolicy.inline())..init();
    machine.add(8);
    expect(machine.state.value, 8);
    machine.dispose();
  });

  for (final policy in [
    const CommandPolicy.inline(),
    const CommandPolicy.concurrent(),
  ]) {
    test('${policy.kind} allows overlapping command execution', () async {
      final machine = _Machine(policy);
      await machine.init();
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
    final machine = _Machine(const CommandPolicy.sequential());
    await machine.init();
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
      final machine = _Machine(const CommandPolicy.restartable());
      await machine.init();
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
    final machine = _Machine(const CommandPolicy.droppable());
    await machine.init();
    final first = _Event(1);
    final a = machine.addCompletable(first);
    await machine.addCompletable(_Event(2));
    expect(machine.started, [1]);
    first.release.complete();
    await a;
    await machine.dispose();
  });

  test('restartable isolates a failing cancellation listener', () async {
    final machine = _Machine(const CommandPolicy.restartable());
    await machine.init();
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

  test('re-entrant dispatch inside onCommandCancel preserves restartable and '
      'droppable exclusivity (SM-M6)', () async {
    var injectedRestart = false;
    final rMachine = _Machine(const CommandPolicy.restartable());
    rMachine.registerObserver(
      _ReentrantCancelObserver((sm, event) {
        if (!injectedRestart && event is _Event && event.value == 1) {
          injectedRestart = true;
          sm.add(_Event(3, immediate: true));
        }
      }),
    );
    await rMachine.init();
    final e1 = _Event(1);
    final f1 = rMachine.addCompletable(e1);
    await Future<void>.delayed(Duration.zero);
    final f2 = rMachine.addCompletable(_Event(2, immediate: true));
    e1.release.complete();
    await Future.wait([f1, f2]);
    expect(rMachine.started, [1, 3]);
    expect(rMachine.state.value, 3);
    await rMachine.dispose();

    final group = CancelGroup('g');
    final peerStarted = <int>[];
    final dropStarted = <int>[];
    var injectedDrop = false;
    final gMachine = _ReentrantGroupMachine(group, peerStarted, dropStarted);
    gMachine.registerObserver(
      _ReentrantCancelObserver((sm, event) {
        if (!injectedDrop && event is _PeerGroupEvent) {
          injectedDrop = true;
          sm.add(_DropWithCancelEvent(2));
        }
      }),
    );
    await gMachine.init();
    final peerGate = Completer<void>();
    final pf = gMachine.addCompletable(_PeerGroupEvent(1, peerGate));
    await Future<void>.delayed(Duration.zero);
    final df = gMachine.addCompletable(_DropWithCancelEvent(1));
    peerGate.complete();
    await Future.wait([pf, df]);
    expect(dropStarted, [1]);
    expect(gMachine.state.value, 1);
    await gMachine.dispose();
  });

  const debounce = Duration(milliseconds: 10);
  final policies = [
    const CommandPolicy.debounceSequential(debounce),
    const CommandPolicy.debounceRestartable(debounce),
    const CommandPolicy.debounceDroppable(debounce),
  ];
  for (final policy in policies) {
    test(
      'debounce ${policy.kind} keeps the last event in each burst',
      () async {
        final machine = _Machine(policy);
        await machine.init();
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
        final machine = _Machine(policy);
        await machine.init();
        final first = _Event(1);
        final a = machine.addCompletable(first);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(machine.started, [1]);
        final old = machine.contexts.single;
        final second = _Event(2, immediate: true);
        final b = machine.addCompletable(second);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        switch (policy.kind) {
          case CommandPolicyKind.sequential:
            expect(machine.started, [1]);
            expect(old.cancelToken.isCancelled, isFalse);
          case CommandPolicyKind.restartable:
            expect(machine.started, [1, 2]);
            expect(old.cancelToken.isCancelled, isTrue);
            expect(old.emit.isDone, isTrue);
          case CommandPolicyKind.droppable:
            expect(machine.started, [1]);
            expect(old.cancelToken.isCancelled, isFalse);
          case CommandPolicyKind.inline || CommandPolicyKind.concurrent:
            fail('Unexpected policy: ${policy.kind}');
        }
        first.release.complete();
        await Future.wait([a, b]);
        expect(
          machine.state.value,
          policy.kind == CommandPolicyKind.droppable ? 1 : 2,
        );
        await machine.dispose();
      },
    );
  }

  test('dispose settles active, queued and debounced events', () async {
    for (final policy in [const CommandPolicy.sequential(), ...policies]) {
      final machine = _Machine(policy);
      await machine.init();
      final a = machine.addCompletable(_Event(1));
      final b = machine.addCompletable(_Event(2));
      await machine.dispose();
      await Future.wait([a, b]);
      expect(machine.state.value, 0);
    }
  });

  test('throwing bindContext settles job and does not lock runner', () async {
    for (final policy in [
      const CommandPolicy.droppable(),
      const CommandPolicy.sequential(),
      const CommandPolicy.debounceSequential(Duration(milliseconds: 1)),
    ]) {
      final errors = <Object>[];
      final machine = _BindFailMachine(policy, errors);
      await machine.init();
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
      final machine = _ThreeStageMachine(observedEvents);
      await machine.init();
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

      await machine.init();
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
    final machine = _TransformingScheduleMachine();
    await machine.init();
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
  final CommandPolicy policy;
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
  CommandPolicy get policy => const CommandPolicy.sequential();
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
    : super(initialState: 0, observers: [_ThreeStageObserver(observedEvents)]) {
    on(_ExactSubCommand());
    on(_BaseEventCommand(baseStarted));
    on(_InnerExactCommand());
  }
  final baseStarted = <int>[];
}

final class _BindFailMachine extends CommandStateMachine<int, int> {
  _BindFailMachine(this.policy, this.errors) : super(initialState: 0) {
    on(_BindFailCommand(policy));
  }
  final CommandPolicy policy;
  final List<Object> errors;
  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

final class _UnwrapTestMachine extends CommandStateMachine<int, Object> {
  _UnwrapTestMachine(this.errors) : super(initialState: 0) {
    on(_InnerExactCommand());
  }
  final List<Object> errors;
  int unwrapCalls = 0;
  bool throwOnUnwrap = false;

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
  _TransformingScheduleMachine() : super(initialState: 0) {
    on(_InnerExactCommand());
  }
  _InnerExactCompletable? transformedInner;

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
  _WildcardCommandMachine(Command<int, dynamic> command)
    : super(initialState: 0) {
    onDelegated(command);
  }
}

final class _ReentrantCancelObserver implements CommandObserver {
  _ReentrantCancelObserver(this.onCancel);
  final void Function(StateMachine<dynamic, dynamic> sm, Object? event)
  onCancel;
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}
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
  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {}
  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {}
  @override
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  ) {}
  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) => onCancel(sm, event);
}

final class _ReentrantGroupMachine extends CommandStateMachine<int, Object> {
  _ReentrantGroupMachine(this.group, this.peerStarted, this.dropStarted)
    : super(initialState: 0) {
    on(
      _PeerGroupCmd(peerStarted),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
    on(
      _DropWithCancelGroupCmd(dropStarted),
      dispatch: DispatchPolicy.cancelAndAwaitGroups([group]),
    );
  }
  final CancelGroup group;
  final List<int> peerStarted;
  final List<int> dropStarted;
}

final class _PeerGroupEvent {
  _PeerGroupEvent(this.id, this.gate);
  final int id;
  final Completer<void> gate;
}

final class _DropWithCancelEvent {
  _DropWithCancelEvent(this.id);
  final int id;
}

final class _PeerGroupCmd extends Command<int, _PeerGroupEvent> {
  _PeerGroupCmd(this.started);
  final List<int> started;
  @override
  Future<void> execute(CommandContext<int, _PeerGroupEvent> context) {
    started.add(context.event.id);
    return context.event.gate.future;
  }
}

final class _DropWithCancelGroupCmd extends Command<int, _DropWithCancelEvent> {
  _DropWithCancelGroupCmd(this.started);
  final List<int> started;
  @override
  CommandPolicy get policy => const CommandPolicy.droppable();
  @override
  void execute(CommandContext<int, _DropWithCancelEvent> context) {
    started.add(context.event.id);
    context.emit(context.event.id);
  }
}
