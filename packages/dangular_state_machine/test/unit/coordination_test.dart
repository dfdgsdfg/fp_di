import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

final class _AsyncWork with CompletableEventMixin {
  _AsyncWork(this.tag, {Completer<void>? gate, this.afterGate})
    : gate = gate ?? Completer<void>();

  final String tag;
  final Completer<void> gate;
  final Completer<void>? afterGate;
}

final class _LaneEventA extends _AsyncWork {
  _LaneEventA(super.tag, {super.afterGate});
}

final class _LaneEventB extends _AsyncWork {
  _LaneEventB(super.tag, {super.gate});
}

final class _InlineLaneEvent {
  const _InlineLaneEvent(this.value);
  final int value;
}

final class _InlinePlainEvent {
  const _InlinePlainEvent(this.value);
  final int value;
}

final class _GroupBarrierEvent extends _AsyncWork {
  _GroupBarrierEvent(super.tag);
}

final class _ReplacementEvent extends _AsyncWork {
  _ReplacementEvent(super.tag, {super.gate});
}

final class _DropLaneEvent extends _AsyncWork {
  _DropLaneEvent(super.tag, {super.gate});
}

final class _DropGroupEvent extends _AsyncWork {
  _DropGroupEvent(super.tag, {super.gate});
}

final class _SeqGroupEvent extends _AsyncWork {
  _SeqGroupEvent(super.tag, {super.afterGate});
}

final class _RestartLaneEvent extends _AsyncWork {
  _RestartLaneEvent(super.tag, {super.afterGate});
}

final class _DebouncedGroupEvent with CompletableEventMixin {
  _DebouncedGroupEvent(this.tag);
  final String tag;
}

final class _RecordedCmd<Ev extends _AsyncWork> extends Command<String, Ev> {
  _RecordedCmd(
    this.log, {
    this.policy = const CommandPolicy.concurrent(),
    this.onOverlapChange,
  });

  final List<String> log;
  @override
  final CommandPolicy policy;
  final void Function(int delta)? onOverlapChange;

  @override
  Type get eventType => Ev;

  @override
  void before(CommandContext<String, Ev> context) {
    log.add('before:${context.event.tag}');
  }

  @override
  Future<void> execute(CommandContext<String, Ev> context) async {
    onOverlapChange?.call(1);
    log.add('start:${context.event.tag}');
    try {
      await context.event.gate.future;
      context.emit(context.event.tag);
    } finally {
      onOverlapChange?.call(-1);
    }
  }

  @override
  Future<void> after(CommandContext<String, Ev> context) async {
    log.add('after-enter:${context.event.tag}');
    final afterGate = context.event.afterGate;
    if (afterGate != null) {
      await afterGate.future;
    }
    log.add('after-exit:${context.event.tag}');
  }
}

final class _InlineCmd<Ev> extends Command<int, Ev> {
  _InlineCmd(this.extract);
  final int Function(Ev event) extract;

  @override
  Type get eventType => Ev;

  @override
  CommandPolicy get policy => const CommandPolicy.inline();

  @override
  void execute(CommandContext<int, Ev> context) {
    context.emit(extract(context.event));
  }
}

final class _DebouncedGroupCmd extends Command<String, _DebouncedGroupEvent> {
  _DebouncedGroupCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _DebouncedGroupEvent;

  @override
  CommandPolicy get policy =>
      const CommandPolicy.debounceSequential(Duration(milliseconds: 20));

  @override
  void execute(CommandContext<String, _DebouncedGroupEvent> context) {
    log.add('debounced:${context.event.tag}');
    context.emit(context.event.tag);
  }
}

final class _DelegatedBase {
  _DelegatedBase(this.tag);
  final String tag;
  final gate = Completer<void>();
}

final class _DelegatedCmd extends Command<Object?, _DelegatedBase> {
  _DelegatedCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _DelegatedBase;

  @override
  Future<void> execute(CommandContext<Object?, _DelegatedBase> context) async {
    log.add('delegated-start:${context.event.tag}');
    await context.event.gate.future;
    log.add('delegated-end:${context.event.tag}');
  }
}

final class _LaneSharedMachine extends CommandStateMachine<String, Object> {
  _LaneSharedMachine(this.lane, this.log, {this.onOverlapChange})
    : super(initialState: 'init') {
    on(
      _RecordedCmd<_LaneEventA>(log, onOverlapChange: onOverlapChange),
      dispatch: DispatchPolicy.onLane(lane),
    );
    on(
      _RecordedCmd<_LaneEventB>(log, onOverlapChange: onOverlapChange),
      dispatch: DispatchPolicy.onLane(lane),
    );
    onDelegated(_DelegatedCmd(log), dispatch: DispatchPolicy.onLane(lane));
  }

  final CommandLane lane;
  final List<String> log;
  final void Function(int delta)? onOverlapChange;
}

final class _SyncInlineMachine extends CommandStateMachine<int, Object> {
  _SyncInlineMachine(CommandLane lane) : super(initialState: 0) {
    on(_InlineCmd<_InlinePlainEvent>((e) => e.value));
    on(
      _InlineCmd<_InlineLaneEvent>((e) => e.value),
      dispatch: DispatchPolicy.onLane(lane),
    );
  }
}

final class _CyclicMachine extends CommandStateMachine<int, Object> {
  _CyclicMachine(void Function(_CyclicMachine self) configure)
    : super(initialState: 0) {
    configure(this);
  }
}

final class _DummyCmd<Ev> extends Command<int, Ev> {
  @override
  Type get eventType => Ev;
  @override
  void execute(CommandContext<int, Ev> context) {}
}

final class _CancelDuringHookCmd extends Command<String, int> {
  _CancelDuringHookCmd(
    this.log, {
    this.cancelInBindContext = false,
    required this.triggerCancel,
  });

  final List<String> log;
  final bool cancelInBindContext;
  final void Function() triggerCancel;

  @override
  Type get eventType => int;

  @override
  CommandContext<String, int> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    if (cancelInBindContext) {
      log.add('bind-cancel');
      triggerCancel();
    }
    return super.bindContext(context);
  }

  @override
  void before(CommandContext<String, int> context) {
    log.add('before');
  }

  @override
  void execute(CommandContext<String, int> context) {
    log.add('execute');
    context.emit('ran:${context.event}');
  }

  @override
  void after(CommandContext<String, int> context) {
    log.add('after');
  }
}

final class _CancellingStartObserver implements CommandObserver {
  _CancellingStartObserver(this.onStart);
  final void Function() onStart;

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
  ) => onStart();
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
  ) {}
}

final class _HookCancelMachine extends CommandStateMachine<String, int> {
  _HookCancelMachine(
    List<String> log, {
    required CancelGroup group,
    bool cancelInBindContext = false,
    super.observers,
  }) : super(initialState: 'init') {
    on(
      _CancelDuringHookCmd(
        log,
        cancelInBindContext: cancelInBindContext,
        triggerCancel: () => cancelGroup(group),
      ),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
  }
}

void main() {
  group('CommandLane and DispatchPolicy (V-T-SM-ORD-001..003)', () {
    test(
      'V-T-SM-ORD-001: shared CommandLane enforces FIFO mutual exclusion',
      () async {
        final lane = CommandLane('shared');
        final log = <String>[];
        var concurrent = 0;
        var maxConcurrent = 0;
        final machine = _LaneSharedMachine(
          lane,
          log,
          onOverlapChange: (delta) {
            concurrent += delta;
            if (concurrent > maxConcurrent) maxConcurrent = concurrent;
          },
        );
        await machine.init();

        final a1 = _LaneEventA('A1');
        final b1 = _LaneEventB('B1');
        final d1 = _DelegatedBase('D1');
        final a2 = _LaneEventA('A2');

        final f1 = machine.addCompletable(a1);
        final f2 = machine.addCompletable(b1);
        final f3 = machine.addCompletable(d1);
        final f4 = machine.addCompletable(a2);

        // Only A1 started while queued items wait in FIFO arrival order.
        await Future<void>.delayed(Duration.zero);
        expect(log, ['before:A1', 'start:A1']);
        expect(maxConcurrent, 1);

        // Completing gates out of order must still keep strict FIFO admission.
        b1.gate.complete();
        a2.gate.complete();
        d1.gate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(log, ['before:A1', 'start:A1']);

        a1.gate.complete();
        await Future.wait([f1, f2, f3, f4]);

        expect(maxConcurrent, 1);
        expect(log, [
          'before:A1',
          'start:A1',
          'after-enter:A1',
          'after-exit:A1',
          'before:B1',
          'start:B1',
          'after-enter:B1',
          'after-exit:B1',
          'delegated-start:D1',
          'delegated-end:D1',
          'before:A2',
          'start:A2',
          'after-enter:A2',
          'after-exit:A2',
        ]);
        expect(machine.state.value, 'A2');
        await machine.dispose();
      },
    );

    test(
      'V-T-SM-ORD-001: uncontended CommandPolicy.inline stays synchronous',
      () async {
        final lane = CommandLane('sync');
        final machine = _SyncInlineMachine(lane);
        await machine.init();

        machine.add(const _InlinePlainEvent(7));
        expect(machine.state.value, 7);

        machine.add(const _InlineLaneEvent(19));
        expect(machine.state.value, 19);

        await machine.dispose();
      },
    );

    test('V-T-SM-ORD-002: DispatchPolicy partial join-semilattice laws', () {
      final l1 = CommandLane('l1');
      final l2 = CommandLane('l2');
      final g1 = CancelGroup('g1');
      final g2 = CancelGroup('g2');

      final a =
          DispatchPolicy.onLane(l1) +
          DispatchPolicy.afterLanes([l2]) +
          DispatchPolicy.afterGroups([g1]) +
          DispatchPolicy.dropWhileGroups([g2]);
      final b =
          DispatchPolicy.onLane(l1) +
          DispatchPolicy.cancelAndAwaitGroups([g1]) +
          DispatchPolicy.dropWhileLanes([l2]);
      final c = DispatchPolicy.afterGroups([g2]);
      const none = DispatchPolicy.none();

      // Identity, idempotence, commutativity, associativity.
      expect(none.isNone, isTrue);
      expect(a.isNone, isFalse);
      expect(none + a, a);
      expect(a + none, a);
      expect(a + a, a);
      expect(a + b, b + a);
      expect((a + b) + c, a + (b + c));
      expect((a + b).hashCode, (b + a).hashCode);

      final withGroups =
          DispatchPolicy.cancelGroups([g1]) +
          DispatchPolicy.cancelsGroups([g2]);
      expect(withGroups.isNone, isFalse);
      expect(withGroups.cancelGroups, {g1});
      expect(withGroups.cancelsGroups, {g2});
      expect(
        withGroups,
        DispatchPolicy(cancelGroups: {g1}, cancelsGroups: {g2}),
      );
      expect(
        withGroups.hashCode,
        DispatchPolicy(cancelGroups: {g1}, cancelsGroups: {g2}).hashCode,
      );
      expect(withGroups + withGroups, withGroups);
      expect(withGroups.toString(), contains('DispatchPolicy('));
      expect(withGroups.toString(), contains('cancelGroups:'));
      expect(withGroups.toString(), contains('cancelsGroups:'));

      // Immutability of exposed sets.
      expect(() => withGroups.cancelGroups.add(g2), throwsUnsupportedError);
      expect(() => withGroups.cancelsGroups.add(g1), throwsUnsupportedError);
      expect(() => a.afterLanes.add(l1), throwsUnsupportedError);
      expect(() => a.afterGroups.add(g2), throwsUnsupportedError);
      expect(() => b.cancelAndAwaitGroups.add(g2), throwsUnsupportedError);
      expect(() => b.dropWhileLanes.add(l1), throwsUnsupportedError);
      expect(() => a.dropWhileGroups.add(g1), throwsUnsupportedError);

      // Distinct non-null lanes reject merge with ArgumentError.
      expect(
        () => DispatchPolicy.onLane(l1) + DispatchPolicy.onLane(l2),
        throwsArgumentError,
      );

      // Defensive copy: mutating caller sets before init does not leak.
      final mutableLanes = <CommandLane>{l2};
      final built = DispatchPolicy.afterLanes(mutableLanes);
      mutableLanes.add(l1);
      expect(built.afterLanes, {l2});

      final mutableCancel = <CancelGroup>{g1};
      final mutableCancels = <CancelGroup>{g2};
      final rawPolicy = DispatchPolicy(
        cancelGroups: mutableCancel,
        cancelsGroups: mutableCancels,
      );
      final frozenCancelReasons = <CancelReason>[];
      final frozenHost = CommandStateMachineTestHost(
        configure: (sm) {
          sm.registerObserver(_CancelReasonObserver(frozenCancelReasons));
          sm.on(
            _RecordedCmd<_GroupBarrierEvent>(<String>[]),
            dispatch: rawPolicy,
          );
        },
      );
      mutableCancel.add(g2);
      mutableCancels.add(g1);
      final groupFactory = DispatchPolicy.cancelGroups(mutableCancel);
      mutableCancel.clear();
      expect(groupFactory.cancelGroups, {g1, g2});
      frozenHost.init();
      final frozenEvent = _GroupBarrierEvent('frozen');
      final frozenFuture = frozenHost.addCompletable(frozenEvent);
      // g2 was mutated into mutableCancel after on(...); it must not cancel.
      frozenHost.cancelGroup(g2);
      expect(frozenCancelReasons, isEmpty);
      frozenEvent.gate.complete();
      return frozenFuture.then((_) => frozenHost.dispose());
    });

    test('V-T-SM-ORD-002: afterLanes and afterGroups snapshot at admission and '
        'avoid starvation', () async {
      final targetLane = CommandLane('target');
      final barrierGroup = CancelGroup('barrier');
      final log = <String>[];
      final machine = CommandStateMachineTestHost(
        configure: (sm) {
          sm.on(
            _RecordedCmd<_LaneEventA>(log),
            dispatch: DispatchPolicy.onLane(targetLane),
          );
          sm.on(
            _RecordedCmd<_GroupBarrierEvent>(log),
            dispatch: DispatchPolicy.cancelGroups([barrierGroup]),
          );
          sm.on(
            _RecordedCmd<_LaneEventB>(log),
            dispatch:
                DispatchPolicy.afterLanes([targetLane]) +
                DispatchPolicy.afterGroups([barrierGroup]),
          );
        },
      );
      await machine.init();

      // Idle fast pass: starts immediately with zero blocking.
      final bIdle = _LaneEventB('B-idle', gate: Completer<void>()..complete());
      await machine.addCompletable(bIdle);
      expect(log, contains('start:B-idle'));
      log.clear();

      // Start active A1 on targetLane and G1 in barrierGroup.
      final a1 = _LaneEventA('A1');
      final g1 = _GroupBarrierEvent('G1');
      final fa1 = machine.addCompletable(a1);
      final fg1 = machine.addCompletable(g1);

      // Admit B while A1 & G1 are active -> snapshots {A1, G1}.
      final b = _LaneEventB('B', gate: Completer<void>()..complete());
      final fb = machine.addCompletable(b);
      expect(log, ['before:A1', 'start:A1', 'before:G1', 'start:G1']);

      // Admit later A2 and G2 AFTER B's admission snapshot.
      final a2 = _LaneEventA('A2');
      final g2 = _GroupBarrierEvent('G2');
      final fa2 = machine.addCompletable(a2);
      final fg2 = machine.addCompletable(g2);

      // Finish G1 and A1 while G2 stays unfinished -> B must run BEFORE A2
      // and without waiting for G2!
      g1.gate.complete();
      a1.gate.complete();
      await Future.wait([fa1, fg1, fb]);
      expect(log.indexOf('start:B'), greaterThan(log.indexOf('after-exit:A1')));
      expect(log.indexOf('start:B'), greaterThan(log.indexOf('after-exit:G1')));
      expect(log.indexOf('start:B'), lessThan(log.indexOf('start:A2')));

      a2.gate.complete();
      g2.gate.complete();
      await Future.wait([fa2, fg2]);
      await machine.dispose();
    });

    test('V-T-SM-ORD-002: dropWhileLanes and dropWhileGroups settle dropped '
        'CompletableEvents immediately', () async {
      final lane = CommandLane('busy');
      final group = CancelGroup('busyGroup');
      final log = <String>[];
      final machine = CommandStateMachineTestHost(
        configure: (sm) {
          sm.on(
            _RecordedCmd<_LaneEventA>(log),
            dispatch: DispatchPolicy.onLane(lane),
          );
          sm.on(
            _RecordedCmd<_GroupBarrierEvent>(log),
            dispatch: DispatchPolicy.cancelGroups([group]),
          );
          sm.on(
            _RecordedCmd<_DropLaneEvent>(log),
            dispatch: DispatchPolicy.dropWhileLanes([lane]),
          );
          sm.on(
            _RecordedCmd<_DropGroupEvent>(log),
            dispatch: DispatchPolicy.dropWhileGroups([group]),
          );
        },
      );
      await machine.init();

      final a1 = _LaneEventA('A1');
      final fa1 = machine.addCompletable(a1);
      final droppedLane = _DropLaneEvent(
        'DL1',
        gate: Completer<void>()..complete(),
      );
      await machine.addCompletable(droppedLane);
      expect(droppedLane.completer.isCompleted, isTrue);
      expect(log.where((e) => e.contains('DL1')), isEmpty);

      a1.gate.complete();
      await fa1;
      await machine.addCompletable(
        _DropLaneEvent('DL2', gate: Completer<void>()..complete()),
      );
      expect(log, contains('start:DL2'));

      final g1 = _GroupBarrierEvent('G1');
      final fg1 = machine.addCompletable(g1);
      final droppedGroup = _DropGroupEvent(
        'DG1',
        gate: Completer<void>()..complete(),
      );
      await machine.addCompletable(droppedGroup);
      expect(droppedGroup.completer.isCompleted, isTrue);
      expect(log.where((e) => e.contains('DG1')), isEmpty);

      g1.gate.complete();
      await fg1;
      await machine.addCompletable(
        _DropGroupEvent('DG2', gate: Completer<void>()..complete()),
      );
      expect(log, contains('start:DG2'));
      await machine.dispose();
    });

    test('V-T-SM-ORD-003: cancelAndAwaitGroups cancels active/queued/'
        'debounced, rotates group with self-exclusion, and awaits async '
        'after()', () async {
      final sessionGroup = CancelGroup('session');
      final sharedLane = CommandLane('seq');
      final log = <String>[];
      final machine = CommandStateMachineTestHost(
        configure: (sm) {
          sm.on(
            _RecordedCmd<_LaneEventA>(log),
            dispatch:
                DispatchPolicy.cancelGroups([sessionGroup]) +
                DispatchPolicy.onLane(sharedLane),
          );
          sm.on(
            _DebouncedGroupCmd(log),
            dispatch: DispatchPolicy.cancelGroups([sessionGroup]),
          );
          sm.on(
            _RecordedCmd<_ReplacementEvent>(log),
            // Self-subscribed AND cancelAndAwaitGroups on sessionGroup.
            dispatch:
                DispatchPolicy.cancelGroups([sessionGroup]) +
                DispatchPolicy.cancelAndAwaitGroups([sessionGroup]) +
                DispatchPolicy.onLane(sharedLane),
          );
        },
      );
      await machine.init();

      final a1After = Completer<void>();
      final a1 = _LaneEventA('A1', afterGate: a1After);
      final a2Queued = _LaneEventA('A2-queued');
      final debounced = _DebouncedGroupEvent('D1');

      final fa1 = machine.addCompletable(a1);
      final fa2 = machine.addCompletable(a2Queued);
      final fd1 = machine.addCompletable(debounced);

      // Complete a1 execute so a1 enters async after(a1After) while a2Queued
      // sits in QueuedInLane behind a1.
      a1.gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(log, ['before:A1', 'start:A1', 'after-enter:A1']);

      // Admit Replacement: cancels a1, cancels & drops queued a2Queued and
      // debounced fd1, rotates sessionGroup excluding self, and waits for
      // a1's afterGate before entering before:R1!
      final r1Gate = Completer<void>();
      final r1 = _ReplacementEvent('R1', gate: r1Gate);
      final fr1 = machine.addCompletable(r1);

      await Future.wait([fa1, fa2, fd1]);
      expect(debounced.completer.isCompleted, isTrue);
      expect(a2Queued.completer.isCompleted, isTrue);
      expect(log.where((e) => e.contains('A2-queued')), isEmpty);
      expect(log.where((e) => e.contains('D1')), isEmpty);
      expect(log.where((e) => e.contains('R1')), isEmpty);

      // Finish A1's async after() -> R1 starts strictly afterward and stays
      // active (self-excluded from cancelling generation 1).
      a1After.complete();
      await Future<void>.delayed(Duration.zero);
      expect(log, [
        'before:A1',
        'start:A1',
        'after-enter:A1',
        'after-exit:A1',
        'before:R1',
        'start:R1',
      ]);

      // Rotated generation 2 token still cancels active R1 if cancelGroup hits.
      machine.cancelGroup(sessionGroup);
      r1Gate.complete();
      await fr1;
      await machine.dispose();
    });

    test('V-T-SM-ORD-003: wait-queue cancellation in WaitingBarriers and '
        'QueuedInLane across cancel vectors', () async {
      final barrierLane = CommandLane('barrier');
      final waitGroup = CancelGroup('waiters');
      final sharedLane = CommandLane('queue');
      final cancelsOtherGroup = CancelGroup('trigger');

      // 1. cancelGroup, cancelsGroups, and restartable while WaitingBarriers / QueuedInLane.
      final log1 = <String>[];
      final m1 = CommandStateMachineTestHost(
        configure: (sm) {
          sm.on(
            _RecordedCmd<_LaneEventA>(log1),
            dispatch: DispatchPolicy.onLane(barrierLane),
          );
          sm.on(
            _RecordedCmd<_GroupBarrierEvent>(log1),
            dispatch:
                DispatchPolicy.cancelGroups([waitGroup]) +
                DispatchPolicy.afterLanes([barrierLane]),
          );
          sm.on(
            _RecordedCmd<_LaneEventB>(log1),
            dispatch:
                DispatchPolicy.cancelGroups([waitGroup]) +
                DispatchPolicy.onLane(sharedLane),
          );
          sm.on(
            _RecordedCmd<_ReplacementEvent>(
              log1,
              policy: const CommandPolicy.restartable(),
            ),
            dispatch: DispatchPolicy.afterLanes([barrierLane]),
          );
          sm.on(
            _RecordedCmd<_DropGroupEvent>(log1),
            dispatch: DispatchPolicy.cancelsGroups([cancelsOtherGroup]),
          );
          sm.on(
            _RecordedCmd<_DropLaneEvent>(log1),
            dispatch:
                DispatchPolicy.cancelGroups([cancelsOtherGroup]) +
                DispatchPolicy.onLane(sharedLane),
          );
        },
      );
      await m1.init();

      final blocker = _LaneEventA('Blocker');
      final fBlocker = m1.addCompletable(blocker);
      final waitBarrierByGroup = _GroupBarrierEvent('WB-group');
      final fwb = m1.addCompletable(waitBarrierByGroup);
      final rWait1 = _ReplacementEvent('R-superseded');
      final fr1 = m1.addCompletable(rWait1);
      final rWait2 = _ReplacementEvent(
        'R-winner',
        gate: Completer<void>()..complete(),
      );
      final fr2 = m1.addCompletable(rWait2);

      // Cancel waitGroup -> cancels WB-group in WaitingBarriers immediately.
      m1.cancelGroup(waitGroup);
      await fwb;
      await fr1;
      expect(waitBarrierByGroup.completer.isCompleted, isTrue);
      expect(rWait1.completer.isCompleted, isTrue);

      // Queue B-queued and DL-cancelsGroups behind holder on sharedLane.
      final qHolder = _LaneEventB('Q-holder');
      final fqHolder = m1.addCompletable(qHolder);
      final qByCancelsGroup = _DropLaneEvent('Q-byCancelsGroups');
      final fqCg = m1.addCompletable(qByCancelsGroup);
      await m1.addCompletable(
        _DropGroupEvent('Trigger', gate: Completer<void>()..complete()),
      );
      await fqCg;
      expect(qByCancelsGroup.completer.isCompleted, isTrue);

      blocker.gate.complete();
      qHolder.gate.complete();
      await Future.wait([fBlocker, fqHolder, fr2]);

      expect(log1.where((e) => e.contains('WB-group')), isEmpty);
      expect(log1.where((e) => e.contains('R-superseded')), isEmpty);
      expect(log1.where((e) => e.contains('Q-byCancelsGroups')), isEmpty);
      expect(log1, contains('start:R-winner'));
      await m1.dispose();

      // 2. parentCancelToken and dispose cancel WaitingBarriers & QueuedInLane.
      for (final useDispose in [false, true]) {
        final parent = CancelSource();
        final log2 = <String>[];
        final m2 = CommandStateMachineTestHost(
          parentCancelToken: parent.token,
          configure: (sm) {
            sm.on(
              _RecordedCmd<_LaneEventA>(log2),
              dispatch: DispatchPolicy.onLane(barrierLane),
            );
            sm.on(
              _RecordedCmd<_LaneEventB>(log2),
              dispatch: DispatchPolicy.afterLanes([barrierLane]),
            );
          },
        );
        await m2.init();

        final first = _LaneEventA('First');
        final secondQueued = _LaneEventA('Second-queued');
        final waitingBarrier = _LaneEventB('Waiting-barrier');
        final f1 = m2.addCompletable(first);
        final f2 = m2.addCompletable(secondQueued);
        final f3 = m2.addCompletable(waitingBarrier);

        if (useDispose) {
          final future = m2.dispose();
          if (future is Future<void>) unawaited(future);
        } else {
          parent.cancel();
        }

        await Future.wait([f1, f2, f3]);
        expect(secondQueued.completer.isCompleted, isTrue);
        expect(waitingBarrier.completer.isCompleted, isTrue);
        expect(log2.where((e) => e.contains('Second-queued')), isEmpty);
        expect(log2.where((e) => e.contains('Waiting-barrier')), isEmpty);
        first.gate.complete();
        await m2.dispose();
      }
    });

    test('init() rejects self-lane waits and afterLanes cycles, keeps distinct '
        'CommandLane instances isolated', () {
      final l1 = CommandLane('same');
      final l2 = CommandLane('same');
      final l3 = CommandLane('third');
      expect(identical(l1, l2), isFalse);

      // Self-lane afterLanes throws StateError and keeps uninitialized.
      final selfCycle = _CyclicMachine((sm) {
        sm.on(
          _DummyCmd<int>(),
          dispatch: DispatchPolicy.onLane(l1) + DispatchPolicy.afterLanes([l1]),
        );
      });
      expect(selfCycle.init, throwsStateError);
      expect(selfCycle.isInitialized, isFalse);

      // 2-node cycle l1 -> l2 -> l1 throws StateError.
      final twoCycle = _CyclicMachine((sm) {
        sm.on(
          _DummyCmd<int>(),
          dispatch: DispatchPolicy.onLane(l1) + DispatchPolicy.afterLanes([l2]),
        );
        sm.on(
          _DummyCmd<String>(),
          dispatch: DispatchPolicy.onLane(l2) + DispatchPolicy.afterLanes([l1]),
        );
      });
      expect(twoCycle.init, throwsStateError);
      expect(twoCycle.isInitialized, isFalse);

      // 3-node cycle l1 -> l2 -> l3 -> l1 throws StateError.
      final threeCycle = _CyclicMachine((sm) {
        sm.on(
          _DummyCmd<int>(),
          dispatch: DispatchPolicy.onLane(l1) + DispatchPolicy.afterLanes([l2]),
        );
        sm.on(
          _DummyCmd<String>(),
          dispatch: DispatchPolicy.onLane(l2) + DispatchPolicy.afterLanes([l3]),
        );
        sm.on(
          _DummyCmd<bool>(),
          dispatch: DispatchPolicy.onLane(l3) + DispatchPolicy.afterLanes([l1]),
        );
      });
      expect(threeCycle.init, throwsStateError);

      // Distinct CommandLane('same') instances serialize independently.
      final log = <String>[];
      final isolated = CommandStateMachineTestHost(
        configure: (sm) {
          sm.on(
            _RecordedCmd<_LaneEventA>(log),
            dispatch: DispatchPolicy.onLane(l1),
          );
          sm.on(
            _RecordedCmd<_LaneEventB>(log),
            dispatch: DispatchPolicy.onLane(l2),
          );
        },
      )..init();
      final a = _LaneEventA('A');
      final b = _LaneEventB('B');
      final fa = isolated.addCompletable(a);
      final fb = isolated.addCompletable(b);
      expect(log, ['before:A', 'start:A', 'before:B', 'start:B']);
      a.gate.complete();
      b.gate.complete();
      return Future.wait([fa, fb]).then((_) => isolated.dispose());
    });

    test(
      'G-SM-CORE-003 regression: cancelled sequential command waits for async '
      'after() before starting queued successor',
      () async {
        final group = CancelGroup('seqGroup');
        final log = <String>[];
        final machine = CommandStateMachineTestHost(
          configure: (sm) {
            sm.on(
              _RecordedCmd<_SeqGroupEvent>(
                log,
                policy: const CommandPolicy.sequential(),
              ),
              dispatch: DispatchPolicy.cancelGroups([group]),
            );
          },
        );
        await machine.init();

        final after1 = Completer<void>();
        final e1 = _SeqGroupEvent('S1', afterGate: after1);
        final e2 = _SeqGroupEvent('S2');
        final f1 = machine.addCompletable(e1);

        // Let S1 finish execute() and block inside async after().
        e1.gate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(log, ['before:S1', 'start:S1', 'after-enter:S1']);

        // Cancel group and enqueue S2 while S1's after() is still running.
        machine.cancelGroup(group);
        await f1;
        final f2 = machine.addCompletable(e2);
        await Future<void>.delayed(Duration.zero);

        // S2 MUST wait until S1's after() exits.
        expect(log, ['before:S1', 'start:S1', 'after-enter:S1']);

        after1.complete();
        e2.gate.complete();
        await f2;
        expect(log, [
          'before:S1',
          'start:S1',
          'after-enter:S1',
          'after-exit:S1',
          'before:S2',
          'start:S2',
          'after-enter:S2',
          'after-exit:S2',
        ]);
        await machine.dispose();
      },
    );

    test('G-SM-CORE-003 regression: restartable command on CommandLane cancels '
        'synchronously and awaits async after()', () async {
      final lane = CommandLane('restartLane');
      final log = <String>[];
      final machine = CommandStateMachineTestHost(
        configure: (sm) {
          sm.on(
            _RecordedCmd<_RestartLaneEvent>(
              log,
              policy: const CommandPolicy.restartable(),
            ),
            dispatch: DispatchPolicy.onLane(lane),
          );
        },
      );
      await machine.init();

      final after1 = Completer<void>();
      final e1 = _RestartLaneEvent('R1', afterGate: after1);
      final e2 = _RestartLaneEvent('R2');
      final f1 = machine.addCompletable(e1);

      e1.gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(log, ['before:R1', 'start:R1', 'after-enter:R1']);

      final f2 = machine.addCompletable(e2);
      await f1;
      await Future<void>.delayed(Duration.zero);
      expect(log, ['before:R1', 'start:R1', 'after-enter:R1']);

      after1.complete();
      e2.gate.complete();
      await f2;
      expect(log, [
        'before:R1',
        'start:R1',
        'after-enter:R1',
        'after-exit:R1',
        'before:R2',
        'start:R2',
        'after-enter:R2',
        'after-exit:R2',
      ]);
      await machine.dispose();
    });

    test('G-SM-CORE-003 regression: cancellation inside onCommandStart or '
        'bindContext skips both before() and execute()', () async {
      final group = CancelGroup('hookCancel');
      final obsLog = <String>[];
      late _HookCancelMachine mObs;
      mObs = _HookCancelMachine(
        obsLog,
        group: group,
        observers: [_CancellingStartObserver(() => mObs.cancelGroup(group))],
      );
      await mObs.init();
      await mObs.addCompletable(1);
      expect(obsLog, ['after']);
      expect(mObs.state.value, 'init');
      await mObs.dispose();

      final bindLog = <String>[];
      final mBind = _HookCancelMachine(
        bindLog,
        group: group,
        cancelInBindContext: true,
      );
      await mBind.init();
      await mBind.addCompletable(2);
      expect(bindLog, ['bind-cancel', 'after']);
      expect(mBind.state.value, 'init');
      await mBind.dispose();
    });

    test('dropWhileLanes ignores barrier-waiting jobs and onCommandComplete '
        'cannot overtake barrier waiters (F-13, C6)', () async {
      final lane = CommandLane('target');
      final barrierGroup = CancelGroup('barrier');
      final log = <String>[];
      late CommandStateMachineTestHost machine;
      machine = CommandStateMachineTestHost(
        configure: (sm) {
          sm.on(
            _RecordedCmd<_GroupBarrierEvent>(log),
            dispatch: DispatchPolicy.cancelGroups([barrierGroup]),
          );
          sm.on(
            _RecordedCmd<_LaneEventA>(log),
            dispatch: DispatchPolicy.onLane(
              lane,
            ).merge(DispatchPolicy.afterGroups([barrierGroup])),
          );
          sm.on(
            _RecordedCmd<_DropLaneEvent>(log),
            dispatch: DispatchPolicy.dropWhileLanes([lane]),
          );
          sm.on(
            _RecordedCmd<_LaneEventB>(log),
            dispatch: DispatchPolicy.onLane(lane),
          );
        },
      );
      final overtakeOrder = <String>[];
      machine.registerObserver(
        _CompleteDispatchObserver(
          onComplete: (event) {
            if (event is _GroupBarrierEvent) {
              overtakeOrder.add('complete:${event.tag}');
              machine.add(
                _LaneEventB('B_OVER', gate: Completer<void>()..complete()),
              );
            } else if (event is _LaneEventA) {
              overtakeOrder.add('complete:${event.tag}');
            } else if (event is _LaneEventB) {
              overtakeOrder.add('complete:${event.tag}');
            }
          },
        ),
      );
      await machine.init();

      final g = _GroupBarrierEvent('G1');
      final fg = machine.addCompletable(g);
      final waiter = _LaneEventA('WAITER')..gate.complete();
      final fw = machine.addCompletable(waiter);

      // target lane has only a WaitingBarriers job; dropWhileLanes allows DL.
      final dl = _DropLaneEvent('DL', gate: Completer<void>()..complete());
      await machine.addCompletable(dl);
      expect(log, contains('start:DL'));

      g.gate.complete();
      await Future.wait([fg, fw]);
      await Future<void>.delayed(Duration.zero);
      expect(
        log.indexOf('start:WAITER'),
        lessThan(log.indexOf('start:B_OVER')),
      );
      await machine.dispose();
    });

    test('stale _LaneState removal during nested promote preserves lane mutual '
        'exclusion (H1)', () async {
      final laneL = CommandLane('L');
      final groupN = CancelGroup('GN');
      final groupB = CancelGroup('GB');
      var activeOnL = 0;
      var maxOverlapOnL = 0;
      final gateC = Completer<void>();
      final gateD = Completer<void>();
      final log = <String>[];

      void track(int delta) {
        activeOnL += delta;
        if (activeOnL > maxOverlapOnL) maxOverlapOnL = activeOnL;
      }

      final machine = CommandStateMachineTestHost(
        configure: (self) {
          self.on(
            _RecordedCmd<_LaneEventA>(log, onOverlapChange: track),
            dispatch: DispatchPolicy.onLane(laneL),
          );
          self.on(
            _SyncLaneBCmd(log, onOverlapChange: track),
            dispatch:
                DispatchPolicy.cancelGroups([groupN]) +
                DispatchPolicy.onLane(laneL),
          );
          self.on(
            _RecordedCmd<_DropLaneEvent>(log, onOverlapChange: track),
            dispatch:
                DispatchPolicy.cancelGroups([groupB]) +
                DispatchPolicy.onLane(laneL),
          );
          self.on(
            _RecordedCmd<_DropGroupEvent>(log, onOverlapChange: track),
            dispatch: DispatchPolicy.onLane(laneL),
          );
          self.on(
            _CancelBAndAddCCmd(self, log, groupB, gateC),
            dispatch: DispatchPolicy.afterGroups([groupN]),
          );
        },
      );
      await machine.init();

      final a = _LaneEventA('A');
      final fa = machine.addCompletable(a);
      final fn = machine.addCompletable(
        _LaneEventB('N', gate: Completer<void>()..complete()),
      );
      final fb = machine.addCompletable(_DropLaneEvent('B'));
      final fw = machine.addCompletable(_CancelBAndAddCEv('W'));
      await Future<void>.delayed(Duration.zero);

      a.gate.complete();
      // Wait for A->N->W to finish and launch C on lane L.
      await Future.wait([fa, fn, fb, fw]);
      final fd = machine.addCompletable(_DropGroupEvent('D', gate: gateD));
      await Future<void>.delayed(Duration.zero);
      expect(maxOverlapOnL, 1);

      gateC.complete();
      await Future<void>.delayed(Duration.zero);
      gateD.complete();
      await fd;
      expect(maxOverlapOnL, 1);
      expect(log.indexOf('after-exit:C'), lessThan(log.indexOf('start:D')));
      await machine.dispose();
    });

    test('cancelAndAwaitGroups snapshots members before cancel so re-entrant '
        'gen-2 job is neither settled early nor awaited (M3/F-05)', () async {
      final group = CancelGroup('G');
      final log = <String>[];
      final a = _GroupBarrierEvent('A');
      final gen2 = _GroupBarrierEvent('GEN2');
      var gen2Added = false;
      var gen2SettledEarly = false;
      Future<void>? gen2Future;

      late final CommandStateMachineTestHost machine;
      machine = CommandStateMachineTestHost(
        configure: (self) {
          self.on(
            _RecordedCmd<_GroupBarrierEvent>(log),
            dispatch: DispatchPolicy.cancelGroups([group]),
          );
          self.on(
            _RecordedCmd<_ReplacementEvent>(log),
            dispatch: DispatchPolicy.cancelAndAwaitGroups([group]),
          );
          self.registerObserver(
            _CancelSpawnObserver(
              onCancel: (ev) {
                if (ev is _GroupBarrierEvent && ev.tag == 'A' && !gen2Added) {
                  gen2Added = true;
                  gen2Future = machine.addCompletable(gen2);
                  unawaited(
                    gen2Future!.then((_) {
                      if (!gen2.gate.isCompleted) {
                        gen2SettledEarly = true;
                      }
                    }),
                  );
                }
              },
            ),
          );
        },
      );
      await machine.init();

      final fa = machine.addCompletable(a);
      await Future<void>.delayed(Duration.zero);
      final repl = machine.addCompletable(
        _ReplacementEvent('R', gate: Completer<void>()..complete()),
      );
      await Future<void>.delayed(Duration.zero);
      // Replacement R must not wait for GEN2 and must not settle GEN2.
      expect(gen2Added, isTrue);
      expect(gen2SettledEarly, isFalse);

      a.gate.complete();
      await Future.wait([fa, repl]);
      expect(log, contains('start:R'));
      expect(gen2SettledEarly, isFalse);

      gen2.gate.complete();
      await gen2Future!;
      await machine.dispose();
    });

    test('cancelsSelfGroups preserves concurrent cancellation from non-self '
        'group H (M2)', () async {
      final groupG = CancelGroup('G');
      final groupH = CancelGroup('H');
      final log = <String>[];
      final a = _GroupBarrierEvent('A');
      var cancelledH = false;

      late final CommandStateMachineTestHost machine;
      machine = CommandStateMachineTestHost(
        configure: (self) {
          self.on(
            _RecordedCmd<_GroupBarrierEvent>(log),
            dispatch: DispatchPolicy.cancelGroups([groupG]),
          );
          self.on(
            _RecordedCmd<_ReplacementEvent>(log),
            dispatch:
                DispatchPolicy.cancelGroups([groupG, groupH]) +
                DispatchPolicy.cancelsGroups([groupG]),
          );
          self.registerObserver(
            _CancelSpawnObserver(
              onCancel: (ev) {
                if (ev is _GroupBarrierEvent && ev.tag == 'A' && !cancelledH) {
                  cancelledH = true;
                  machine.cancelGroup(groupH);
                }
              },
            ),
          );
        },
      );
      await machine.init();

      final fa = machine.addCompletable(a);
      await Future<void>.delayed(Duration.zero);
      final fb = machine.addCompletable(
        _ReplacementEvent('B', gate: Completer<void>()..complete()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cancelledH, isTrue);
      expect(log, isNot(contains('start:B')));

      a.gate.complete();
      await Future.wait([fa, fb]);
      await machine.dispose();
    });
  });
}

final class _SyncLaneBCmd extends Command<String, _LaneEventB> {
  _SyncLaneBCmd(this.log, {required this.onOverlapChange});
  final List<String> log;
  final void Function(int delta) onOverlapChange;

  @override
  Type get eventType => _LaneEventB;

  @override
  void execute(CommandContext<String, _LaneEventB> context) {
    onOverlapChange(1);
    log.add('exec:${context.event.tag}');
    onOverlapChange(-1);
  }
}

final class _CancelBAndAddCEv with CompletableEventMixin {
  _CancelBAndAddCEv(this.tag);
  final String tag;
}

final class _CancelBAndAddCCmd extends Command<String, _CancelBAndAddCEv> {
  _CancelBAndAddCCmd(this.machine, this.log, this.groupB, this.gateC);
  final CommandStateMachineTestHost machine;
  final List<String> log;
  final CancelGroup groupB;
  final Completer<void> gateC;

  @override
  Type get eventType => _CancelBAndAddCEv;

  @override
  void execute(CommandContext<String, _CancelBAndAddCEv> context) {
    log.add('exec:${context.event.tag}');
    machine.cancelGroup(groupB);
    machine.add(_DropGroupEvent('C', gate: gateC));
  }
}

final class _CancelSpawnObserver with StateMachineObserver, CommandObserver {
  _CancelSpawnObserver({required this.onCancel});
  final void Function(Object? event) onCancel;

  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) => onCancel(event);
}

final class _CompleteDispatchObserver implements CommandObserver {
  _CompleteDispatchObserver({required this.onComplete});
  final void Function(Object? event) onComplete;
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
  ) => onComplete(event);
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
  ) {}
}

final class CommandStateMachineTestHost
    extends CommandStateMachine<String, Object> {
  CommandStateMachineTestHost({
    required void Function(CommandStateMachineTestHost self) configure,
    super.parentCancelToken,
  }) : super(initialState: 'init') {
    configure(this);
  }
}

final class _CancelReasonObserver with StateMachineObserver, CommandObserver {
  _CancelReasonObserver(this.reasons);
  final List<CancelReason> reasons;

  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) => reasons.add(reason);
}
