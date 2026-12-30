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
  void onError(
    CommandContext<int, String> context,
    Object error,
    StackTrace stackTrace,
  ) => aspects.add('onError');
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
    on(_TickCommand());
    onDelegated(_Delegate(aspects));
  }
  final aspects = <String>[];
  final ticks = <_Tick>[];
  @override
  void handleExternalEvent(String event) {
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
    final machine = _Machine();
    await machine.init();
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
      final machine = _Machine();
      await machine.init();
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
      expect(machine.aspects, ['before', 'execute', 'after']);
      machine.add('fail');
      expect(machine.aspects.sublist(3), [
        'before',
        'execute',
        'onError',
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
      final machine = _Machine();
      await machine.init();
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
    await machine.init();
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
    final machine = _Machine();
    await machine.init();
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
      final machine = _NullableMachine(observers: [observer]);
      await machine.init();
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

  test('V-T-SM-CORE-005: ISP facets, supertype delegatedCommands, custom '
      'bindContext, and capability fallback', () async {
    final machine = _ExtendedMachine();
    await machine.init();
    final ShadowStateAccess<String> shadow = machine;
    final ExternalEventSink<String> extSink = machine;
    final ExternalNotificationSource<String> extSource = machine;
    final ExternalNotificationEmitter<String> extEmitter = machine;
    final PeriodicEventControllable periodic = machine;
    expect(shadow, isNotNull);
    expect(extSink, isNotNull);
    expect(extSource, isNotNull);
    expect(extEmitter, isNotNull);
    expect(periodic.periodicInterval, const Duration(seconds: 1));

    // Mixin capability fallback resolves base capability, never leaks `this`.
    expect(machine.capability<Object>(), isNull);
    expect(machine.capability<ShadowStateAccess<Object>>(), isNotNull);
    expect(
      machine.capability<ExternalNotificationEmitter<Object>>(),
      isNotNull,
    );
    expect(machine.capability<StateMachine<dynamic, dynamic>>(), isNull);

    // Subtype capability fallback vs exact override precedence.
    expect(machine.capability<_BaseCapability>(), isA<_SubCapability>());
    final exactAdapter = _ExactBaseCapability();
    machine.registerCapability<_BaseCapability>(exactAdapter);
    expect(machine.capability<_BaseCapability>(), same(exactAdapter));

    // Supertype delegatedCommand succeeds with custom bindContext + forEach.
    await machine.addCompletable(_BaseOpEvent(10));
    expect(machine.state.value, const _ConcreteState(20));
    expect(machine.recordedContexts, hasLength(2));
    expect(
      identical(machine.recordedContexts[0], machine.recordedContexts[1]),
      isTrue,
    );

    // Failure path passes identical custom context to onError and after.
    machine.recordedContexts.clear();
    await machine.addCompletable(_BaseOpEvent(-1));
    expect(machine.recordedContexts, hasLength(3));
    expect(
      identical(machine.recordedContexts[0], machine.recordedContexts[1]),
      isTrue,
    );
    expect(
      identical(machine.recordedContexts[1], machine.recordedContexts[2]),
      isTrue,
    );

    // emit.forEach on supertype Command<BaseState, E> works without TypeError.
    await machine.addCompletable(_StreamBaseEvent([1, 2]));
    expect(machine.state.value, const _ConcreteState(102));

    await machine.dispose();
    expect(machine.capability<ShadowStateAccess<String>>(), isNull);
    expect(machine.capability<ShadowStateAccess<Object>>(), isNull);
    expect(machine.capability<ExternalNotificationEmitter<String>>(), isNull);
    expect(machine.capability<ExternalNotificationEmitter<Object>>(), isNull);
    expect(machine.capability<_BaseCapability>(), isNull);
  });

  test('V-T-SM-CORE-005: CommandObserver boundaries, error deduplication, '
      'cancellation, and isolation', () async {
    final cmdObs = _RecordingCommandObserver();
    final smObs = _Observer();
    final trace = <String>[];
    final machine = _CommandObsMachine(
      trace: trace,
      observers: [cmdObs, smObs],
    );
    await machine.init();

    // 1. Clean DelegatableEvent unwrap: StateMachineObserver.onEvent gets
    // outer wrapper; CommandObserver gets unwrapped matchedEvent;
    // onCommandComplete fires only after async after completes.
    final inner = _InnerRun(value: 7);
    final wrapper = _OuterCmdWrapper(inner);
    await machine.addCompletable(wrapper);
    expect(cmdObs.events, [
      'smOnEvent:$_OuterCmdWrapper',
      'start:$_InnerRun',
      'complete:$_InnerRun',
    ]);
    expect(trace, ['before', 'execute', 'after-start', 'after-end']);

    // 2. bindContext failure fires onCommandStart before bindContext and
    // deduplicated onCommandError (no duplicate StateMachineObserver.onError
    // on cmdObs), while plain smObs receives onError and machine.onError
    // runs once.
    cmdObs.events.clear();
    smObs.calls.clear();
    machine.machineErrors.clear();
    await machine.addCompletable(_BindFailEvent());
    expect(cmdObs.events, [
      'smOnEvent:$_BindFailEvent',
      'start',
      'cmdError:bind-boom',
    ]);
    expect(smObs.calls.where((c) => c == 'error'), hasLength(1));
    expect(machine.machineErrors, hasLength(1));
    // Sequential runner remains unblocked after bindContext throw.
    await machine.addCompletable(_BindOkEvent());
    expect(machine.state.value, 99);

    // 3. Chained throws (execute -> command.onError -> command.after):
    // reporting precedes command.onError, no recursion, deduplicated per
    // throw.
    cmdObs.events.clear();
    smObs.calls.clear();
    machine.machineErrors.clear();
    trace.clear();
    await machine.addCompletable(
      _ChainFailEvent(throwOnError: true, throwAfter: true),
    );
    expect(trace, ['before', 'execute', 'command.onError', 'after']);
    expect(cmdObs.events, [
      'smOnEvent:$_ChainFailEvent',
      'start',
      'cmdError:exec-fail',
      'cmdError:recovery-fail',
      'cmdError:after-fail',
    ]);
    expect(smObs.calls.where((c) => c == 'error'), hasLength(3));
    expect(machine.machineErrors, hasLength(3));
    expect(
      machine.orderLog,
      containsAllInOrder(['machine.onError:exec-fail', 'hook:command.onError']),
    );

    // 4. after throws on otherwise clean run -> fires onCommandError, no
    // complete.
    cmdObs.events.clear();
    trace.clear();
    await machine.addCompletable(_AfterFailEvent());
    expect(cmdObs.events, [
      'smOnEvent:$_AfterFailEvent',
      'start',
      'cmdError:after-only-fail',
    ]);

    // 5. restartable supersession: synchronous single-shot onCommandCancel,
    // skips command.onError when cancelled run throws, coexists with
    // onCommandError, suppresses onCommandComplete.
    cmdObs.events.clear();
    trace.clear();
    final gate1 = Completer<void>();
    final gate2 = Completer<void>();
    final r1 = machine.addCompletable(
      _RestartEvent(gate: gate1, throwAfterCancel: true),
    );
    await Future<void>.delayed(Duration.zero);
    final newerRestart = _RestartEvent(gate: gate2);
    final r2 = machine.addCompletable(newerRestart);
    gate1.complete();
    await r1;
    gate2.complete();
    await r2;
    expect(
      cmdObs.events.where((e) => e == 'cancel:$_RestartEvent'),
      hasLength(1),
    );
    expect(cmdObs.cancelReasons, [SupersededCancelReason(newerRestart)]);
    expect(
      cmdObs.events.where((e) => e == 'complete:$_RestartEvent'),
      hasLength(1),
    );
    expect(
      cmdObs.events.where((e) => e.startsWith('cmdError:cancelled-throw')),
      hasLength(1),
    );
    expect(trace, isNot(contains('cancelled-command-onError')));

    // 6. Non-command error still invokes StateMachineObserver.onError on
    // CommandObserver instances.
    cmdObs.events.clear();
    machine.add('unregistered-string-event');
    expect(
      cmdObs.events,
      contains('smOnError:Bad state: No command for String.'),
    );

    // 7. dispose() fires onCommandCancel synchronously BEFORE clearing
    // observers, even when async after is pending.
    cmdObs.events.clear();
    cmdObs.cancelReasons.clear();
    final asyncAfterGate = Completer<void>();
    unawaited(machine.addCompletable(_DisposeCancelEvent(asyncAfterGate)));
    await Future<void>.delayed(Duration.zero);
    final disposeFuture = machine.dispose();
    expect(cmdObs.events, contains('cancel:$_DisposeCancelEvent'));
    expect(cmdObs.cancelReasons, contains(const DisposedCancelReason()));
    asyncAfterGate.complete();
    await disposeFuture;

    // 8. Throwing CommandObserver hooks stay isolated without breaking
    // execution, cleanup, or sibling CommandObservers.
    final healthyObs = _RecordingCommandObserver();
    final isolatedTrace = <String>[];
    final isolatedMachine = _CommandObsMachine(
      trace: isolatedTrace,
      observers: [_ThrowingCommandObserver(), healthyObs],
    );
    await isolatedMachine.init();
    await isolatedMachine.addCompletable(_OuterCmdWrapper(_InnerRun(value: 3)));
    await isolatedMachine.addCompletable(_ChainFailEvent());
    final isoAfterGate = Completer<void>();
    unawaited(
      isolatedMachine.addCompletable(_DisposeCancelEvent(isoAfterGate)),
    );
    await Future<void>.delayed(Duration.zero);
    final isoDispose = isolatedMachine.dispose();
    isoAfterGate.complete();
    await isoDispose;
    expect(healthyObs.events, [
      'smOnEvent:$_OuterCmdWrapper',
      'smOnError:Bad state: obs-start-boom',
      'start:$_InnerRun',
      'smOnError:Bad state: obs-complete-boom',
      'complete:$_InnerRun',
      'smOnEvent:$_ChainFailEvent',
      'smOnError:Bad state: obs-start-boom',
      'start',
      'cmdError:exec-fail',
      'smOnEvent:$_DisposeCancelEvent',
      'smOnError:Bad state: obs-start-boom',
      'start',
      'smOnError:Bad state: obs-cancel-boom',
      'cancel:$_DisposeCancelEvent',
    ]);
    expect(isolatedMachine.state.value, 3);
  });

  test('observer abstract mixin classes inherit defaults without shadowing '
      'StateMachineObserver overrides', () async {
    final smExt = _ExtendingSmObserver();
    final mixedCmd = _MixedCommandObserver();
    final mixedExt = _MixedExternalObserver();
    final subWithCmd = _SubSmWithCommandObserver();
    final machine = _Machine(
      observers: [smExt, mixedCmd, mixedExt, subWithCmd],
    );
    await machine.init();
    machine.onExternalEvent('hello');
    machine.reportError(StateError('boom'));
    await machine.addCompletable(_Tick(5));
    await machine.dispose();

    // _Machine's handleExternalEvent dispatches 'hello' before _Tick(5).
    expect(smExt.errors, hasLength(1));
    expect(mixedCmd.starts, hasLength(2));
    expect(mixedExt.externalEvents, ['hello']);
    expect(subWithCmd.errors, hasLength(1));
    expect(subWithCmd.starts, hasLength(2));
  });

  test(
    'ShadowStateMixin and ExternalChannelMixin capabilities resolve inside '
    'dispose CommandPlan.ensure while machine.capability stays null',
    () async {
      final machine = _EnsureMixinMachine();
      await machine.init();
      machine.shadowState = 42;
      final receivedExt = <String>[];
      final extSub = machine.externalNotifications.listen(receivedExt.add);
      final gate = Completer<void>();
      Object? externalShadowDuringDispose;
      Object? externalEmitterDuringDispose;
      ShadowStateAccess<int>? ensureShadow;
      ExternalNotificationEmitter<String>? ensureEmitter;
      int? shadowSeenInEnsure;
      int? shadowAfterCmdWrite;

      final run = machine.runPlan(
        CommandPlan.awaitEffect<int, Object, void>((_) => gate.future).ensure(
          CommandPlan.awaitEffect<int, Object, void>((ctx) {
            externalShadowDuringDispose = machine
                .capability<ShadowStateAccess<int>>();
            externalEmitterDuringDispose = machine
                .capability<ExternalNotificationEmitter<String>>();
            ensureShadow = ctx.capability<ShadowStateAccess<int>>();
            ensureEmitter = ctx
                .capability<ExternalNotificationEmitter<String>>();
            shadowSeenInEnsure = ensureShadow?.shadowState;
          }).then(
            const CommandPlan<int, Object>.dispatch(_EnsureCleanupCmdEvent()),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final disposing = machine.dispose();
      gate.complete();
      expect(await run, PlanOutcome.cancelled);
      await disposing;
      await Future<void>.delayed(Duration.zero);
      shadowAfterCmdWrite = machine.shadowState;

      expect(externalShadowDuringDispose, isNull);
      expect(externalEmitterDuringDispose, isNull);
      expect(ensureShadow, isNotNull);
      expect(ensureEmitter, isNotNull);
      expect(shadowSeenInEnsure, 42);
      expect(shadowAfterCmdWrite, 99);
      expect(receivedExt, ['bye']);
      await extSub.cancel();
    },
  );

  test('ExternalChannelMixin and PeriodicEventMixin route hook exceptions '
      'through reportError instead of escaping unhandled', () async {
    final observer = _ExtendingSmObserver();
    final errors = <Object>[];
    final machine = _ThrowingMixinMachine(errors, observers: [observer]);
    await machine.init();
    machine.onExternalEvent('boom');
    expect(errors, hasLength(1));
    expect(observer.errors, hasLength(1));

    // Throwing periodicEvent inside Timer.periodic routes to reportError.
    final errDone = Completer<void>();
    final periodicErrors = <Object>[];
    final periodicObs = _ExtendingSmObserver(
      onErrorSeen: () {
        if (!errDone.isCompleted) errDone.complete();
      },
    );
    final periodic = _ThrowingPeriodicMachine(
      periodicErrors,
      observers: [periodicObs],
    );
    await periodic.init();
    periodic.startPeriodicEvent(const Duration(milliseconds: 5));
    await errDone.future.timeout(const Duration(seconds: 2));
    periodic.stopPeriodicEvent();
    expect(periodicErrors, isNotEmpty);
    expect(periodicObs.errors, isNotEmpty);
    await periodic.dispose();

    // Pre-init periodic tick throwing StateError routes to reportError.
    final preInitErrors = <Object>[];
    final preInitDone = Completer<void>();
    final preInitObs = _ExtendingSmObserver(
      onErrorSeen: () {
        if (!preInitDone.isCompleted) preInitDone.complete();
      },
    );
    final preInit = _PreInitPeriodicMachine(
      preInitErrors,
      observers: [preInitObs],
    );
    preInit.startPeriodicEvent(const Duration(milliseconds: 5));
    await preInitDone.future.timeout(const Duration(seconds: 2));
    preInit.stopPeriodicEvent();
    expect(preInitErrors.first, isA<StateError>());
    expect(preInitObs.errors.first, isA<StateError>());
    await preInit.dispose();

    await machine.dispose();
  });
}

class _ExtendingSmObserver extends StateMachineObserver {
  _ExtendingSmObserver({this.onErrorSeen});
  final void Function()? onErrorSeen;
  final List<Object> errors = [];

  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {
    errors.add(error);
    onErrorSeen?.call();
  }
}

final class _MixedCommandObserver with StateMachineObserver, CommandObserver {
  final List<Object?> starts = [];

  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => starts.add(event);
}

final class _MixedExternalObserver
    with StateMachineObserver, ExternalChannelObserver {
  final List<Object> externalEvents = [];

  @override
  void onExternalEvent(
    StateMachine<dynamic, dynamic> sm,
    Object externalEvent,
  ) => externalEvents.add(externalEvent);
}

final class _SubSmWithCommandObserver extends _ExtendingSmObserver
    with CommandObserver {
  final List<Object?> starts = [];

  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => starts.add(event);
}

final class _EnsureCleanupCmdEvent {
  const _EnsureCleanupCmdEvent();
}

final class _EnsureCleanupCmd extends Command<int, _EnsureCleanupCmdEvent> {
  @override
  Type get eventType => _EnsureCleanupCmdEvent;

  @override
  void execute(CommandContext<int, _EnsureCleanupCmdEvent> context) {
    final shadow = context.capability<ShadowStateAccess<int>>();
    final ext = context.capability<ExternalNotificationEmitter<String>>();
    shadow?.shadowState = 99;
    ext?.emitExternalNotification('bye');
  }
}

final class _EnsureMixinMachine extends CommandStateMachine<int, Object>
    with
        ShadowStateMixin<int, int, Object>,
        ExternalChannelMixin<String, String, int, Object> {
  _EnsureMixinMachine() : super(initialState: 0) {
    shadowState = 0;
    on(_EnsureCleanupCmd());
  }

  @override
  void handleExternalEvent(String event) {}
}

final class _ThrowingMixinMachine extends CommandStateMachine<int, Object>
    with ExternalChannelMixin<String, String, int, Object> {
  _ThrowingMixinMachine(this.errors, {super.observers})
    : super(initialState: 0);
  final List<Object> errors;

  @override
  void handleExternalEvent(String event) => throw StateError('ext-$event');

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

final class _ThrowingPeriodicMachine extends CommandStateMachine<int, Object>
    with PeriodicEventMixin<int, Object> {
  _ThrowingPeriodicMachine(this.errors, {super.observers})
    : super(initialState: 0);
  final List<Object> errors;

  @override
  Object periodicEvent() => throw StateError('periodic-boom');

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

final class _PreInitPeriodicMachine extends CommandStateMachine<int, Object>
    with PeriodicEventMixin<int, Object> {
  _PreInitPeriodicMachine(this.errors, {super.observers})
    : super(initialState: 0);
  final List<Object> errors;

  @override
  Object periodicEvent() => 'tick';

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

sealed class _BaseState {
  const _BaseState(this.value);
  final int value;
}

final class _ConcreteState extends _BaseState {
  const _ConcreteState(super.value);
  @override
  bool operator ==(Object other) =>
      other is _ConcreteState && other.value == value;
  @override
  int get hashCode => value.hashCode;
}

final class _BaseOpEvent {
  _BaseOpEvent(this.amount);
  final int amount;
}

final class _StreamBaseEvent {
  _StreamBaseEvent(this.items);
  final List<int> items;
}

abstract interface class _BaseCapability {}

final class _SubCapability implements _BaseCapability {}

final class _ExactBaseCapability implements _BaseCapability {}

final class _CustomAppContext
    implements CommandContext<_BaseState, _BaseOpEvent> {
  _CustomAppContext(this.inner);
  final CommandContext<_BaseState, _BaseOpEvent> inner;
  @override
  _BaseOpEvent get event => inner.event;
  @override
  _BaseState get currentState => inner.currentState;
  @override
  _BaseState? get currentStateOrNull => inner.currentStateOrNull;
  @override
  bool get hasState => inner.hasState;
  @override
  CommandEmitter<_BaseState> get emit => inner.emit;
  @override
  CancelToken get cancelToken => inner.cancelToken;
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      inner.reportError(error, stackTrace);
  @override
  T? capability<T extends Object>() => inner.capability<T>();
}

final class _DelegatedBaseCommand extends Command<_BaseState, _BaseOpEvent> {
  _DelegatedBaseCommand(this.contexts);
  final List<_CustomAppContext> contexts;

  @override
  _CustomAppContext bindContext(CommandContext<dynamic, dynamic> context) =>
      _CustomAppContext(super.bindContext(context));

  @override
  void before(covariant _CustomAppContext context) => contexts.add(context);

  @override
  void execute(covariant _CustomAppContext context) {
    if (context.event.amount < 0) throw StateError('negative');
    context.emit(
      _ConcreteState(context.currentState.value + context.event.amount),
    );
  }

  @override
  void onError(
    covariant _CustomAppContext context,
    Object error,
    StackTrace stackTrace,
  ) => contexts.add(context);

  @override
  void after(covariant _CustomAppContext context) => contexts.add(context);
}

final class _DelegatedForEachCommand
    extends Command<_BaseState, _StreamBaseEvent> {
  _BaseState _toBase(int item) => _ConcreteState(100 + item);

  @override
  Future<void> execute(CommandContext<_BaseState, _StreamBaseEvent> context) =>
      context.emit.forEach<int>(
        Stream.fromIterable(context.event.items),
        onData: _toBase,
      );
}

final class _ExtendedMachine extends CommandStateMachine<_ConcreteState, Object>
    with
        ShadowStateMixin<String, _ConcreteState, Object>,
        ExternalChannelMixin<String, String, _ConcreteState, Object>,
        PeriodicEventMixin<_ConcreteState, Object> {
  _ExtendedMachine() : super(initialState: const _ConcreteState(10)) {
    registerCapability<_SubCapability>(_SubCapability());
    onDelegated(_DelegatedBaseCommand(recordedContexts));
    onDelegated(_DelegatedForEachCommand());
  }

  final recordedContexts = <_CustomAppContext>[];

  @override
  void handleExternalEvent(String event) {}

  @override
  Object periodicEvent() => _BaseOpEvent(1);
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
  _NullableMachine({super.observers}) : super(initialState: 0) {
    on(_NullableSet());
    on(_NonNullSet());
  }
}

final class _InnerRun {
  _InnerRun({required this.value});
  final int value;
}

final class _OuterCmdWrapper
    with CompletableEventMixin
    implements DelegatableEvent<_InnerRun> {
  _OuterCmdWrapper(this.event);
  @override
  final _InnerRun event;
}

final class _InnerRunCommand extends Command<int, _InnerRun> {
  _InnerRunCommand(this.trace);
  final List<String> trace;
  @override
  void before(CommandContext<int, _InnerRun> context) => trace.add('before');
  @override
  void execute(CommandContext<int, _InnerRun> context) {
    trace.add('execute');
    context.emit(context.event.value);
  }

  @override
  Future<void> after(CommandContext<int, _InnerRun> context) async {
    trace.add('after-start');
    await Future<void>.delayed(Duration.zero);
    trace.add('after-end');
  }
}

sealed class _BindEvent {}

final class _BindFailEvent extends _BindEvent {}

final class _BindOkEvent extends _BindEvent {}

final class _BindSequenceCommand extends Command<int, _BindEvent> {
  @override
  CommandPolicy get policy => const CommandPolicy.sequential();
  @override
  CommandContext<int, _BindEvent> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    if (context.event is _BindFailEvent) throw StateError('bind-boom');
    return super.bindContext(context);
  }

  @override
  void execute(CommandContext<int, _BindEvent> context) {
    if (context.event is _BindOkEvent) context.emit(99);
  }
}

final class _ChainFailEvent {
  _ChainFailEvent({this.throwOnError = false, this.throwAfter = false});
  final bool throwOnError;
  final bool throwAfter;
}

final class _ChainFailCommand extends Command<int, _ChainFailEvent> {
  _ChainFailCommand(this.trace, this.orderLog);
  final List<String> trace;
  final List<String> orderLog;

  @override
  void before(CommandContext<int, _ChainFailEvent> context) =>
      trace.add('before');

  @override
  void execute(CommandContext<int, _ChainFailEvent> context) {
    trace.add('execute');
    throw StateError('exec-fail');
  }

  @override
  void onError(
    CommandContext<int, _ChainFailEvent> context,
    Object error,
    StackTrace stackTrace,
  ) {
    trace.add('command.onError');
    orderLog.add('hook:command.onError');
    if (context.event.throwOnError) throw StateError('recovery-fail');
  }

  @override
  void after(CommandContext<int, _ChainFailEvent> context) {
    trace.add('after');
    if (context.event.throwAfter) throw StateError('after-fail');
  }
}

final class _AfterFailEvent {}

final class _AfterFailCommand extends Command<int, _AfterFailEvent> {
  @override
  void execute(CommandContext<int, _AfterFailEvent> context) {}
  @override
  void after(CommandContext<int, _AfterFailEvent> context) =>
      throw StateError('after-only-fail');
}

final class _RestartEvent {
  _RestartEvent({required this.gate, this.throwAfterCancel = false});
  final Completer<void> gate;
  final bool throwAfterCancel;
}

final class _RestartCmd extends Command<int, _RestartEvent> {
  _RestartCmd(this.trace);
  final List<String> trace;
  @override
  CommandPolicy get policy => const CommandPolicy.restartable();
  @override
  Future<void> execute(CommandContext<int, _RestartEvent> context) async {
    await context.event.gate.future;
    if (context.event.throwAfterCancel) throw StateError('cancelled-throw');
  }

  @override
  void onError(
    CommandContext<int, _RestartEvent> context,
    Object error,
    StackTrace stackTrace,
  ) => trace.add('cancelled-command-onError');
}

final class _DisposeCancelEvent {
  _DisposeCancelEvent(this.afterGate);
  final Completer<void> afterGate;
}

final class _DisposeCancelCommand extends Command<int, _DisposeCancelEvent> {
  @override
  Future<void> execute(CommandContext<int, _DisposeCancelEvent> context) async {
    await Completer<void>().future;
  }

  @override
  Future<void> after(CommandContext<int, _DisposeCancelEvent> context) =>
      context.event.afterGate.future;
}

final class _CommandObsMachine extends CommandStateMachine<int, Object> {
  _CommandObsMachine({required this.trace, super.observers})
    : super(initialState: 0) {
    on(_InnerRunCommand(trace));
    on(_BindSequenceCommand());
    on(_ChainFailCommand(trace, orderLog));
    on(_AfterFailCommand());
    on(_RestartCmd(trace));
    on(_DisposeCancelCommand());
  }
  final List<String> trace;
  final List<Object> machineErrors = [];
  final List<String> orderLog = [];

  @override
  void onError(Object error, StackTrace stackTrace) {
    machineErrors.add(error);
    if (error is StateError) orderLog.add('machine.onError:${error.message}');
  }
}

final class _RecordingCommandObserver implements CommandObserver {
  final List<String> events = [];
  final List<CancelReason> cancelReasons = [];
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) =>
      events.add('smOnEvent:${event.runtimeType}');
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
  ) => events.add('smOnError:$error');
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {
    final label = event is _InnerRun || event is _RestartEvent
        ? ':${event.runtimeType}'
        : '';
    events.add('start$label');
  }

  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => events.add('complete:${event.runtimeType}');

  @override
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  ) => events.add('cmdError:${error is StateError ? error.message : error}');

  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) {
    events.add('cancel:${event.runtimeType}');
    cancelReasons.add(reason);
  }
}

final class _ThrowingCommandObserver implements CommandObserver {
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
  ) => throw StateError('obs-start-boom');
  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => throw StateError('obs-complete-boom');
  @override
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  ) => throw StateError('obs-error-boom');
  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) => throw StateError('obs-cancel-boom');
}
