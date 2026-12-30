import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

sealed class _Ev {
  _Ev(this.id);
  final int id;
}

final class _CompletableEv extends _Ev with CompletableEventMixin {
  _CompletableEv(super.id);
}

final class _SeqEv extends _CompletableEv {
  _SeqEv(super.id, {this.gate, this.fail = false});
  final Completer<void>? gate;
  final bool fail;
}

final class _DropEv extends _CompletableEv {
  _DropEv(super.id, {this.gate});
  final Completer<void>? gate;
}

final class _DebounceEv extends _CompletableEv {
  _DebounceEv(super.id);
}

final class _UnhandledEv extends _CompletableEv {
  _UnhandledEv(super.id);
}

final class _LaneEv extends _CompletableEv {
  _LaneEv(super.id, {this.gate});
  final Completer<void>? gate;
}

final class _DropWhileLaneEv extends _CompletableEv {
  _DropWhileLaneEv(super.id);
}

final class _GroupEv extends _CompletableEv {
  _GroupEv(super.id, {this.gate});
  final Completer<void>? gate;
}

final class _DropWhileGroupEv extends _CompletableEv {
  _DropWhileGroupEv(super.id);
}

final class _CancelAndDropEv extends _CompletableEv {
  _CancelAndDropEv(super.id);
}

final class _SelfCancelEv extends _CompletableEv {
  _SelfCancelEv(super.id);
}

final class _BarrierEv extends _CompletableEv {
  _BarrierEv(super.id);
}

final class _PlanEv extends _CompletableEv {
  _PlanEv(super.id, this.plan);
  final CommandPlan<int, _Ev> plan;
}

final class _DelegateEv extends _Ev implements DelegatableEvent<_Ev> {
  _DelegateEv(super.id, this.event);
  @override
  final _Ev event;
}

final class _Cmd<E extends _Ev> extends Command<int, E> {
  const _Cmd(
    this.eventType, {
    this.policy = const CommandPolicy.concurrent(),
    this.onStart,
    this.gateOf,
    this.failOf,
    this.onBindThrow,
  });

  @override
  final Type eventType;
  @override
  final CommandPolicy policy;
  final void Function(E event)? onStart;
  final Completer<void>? Function(E event)? gateOf;
  final bool Function(E event)? failOf;
  final bool Function(E event)? onBindThrow;

  @override
  CommandContext<int, E> bindContext(CommandContext<dynamic, dynamic> source) {
    final ev = source.event as E;
    if (onBindThrow?.call(ev) ?? false) {
      throw StateError('bind-boom-${ev.id}');
    }
    return super.bindContext(source);
  }

  @override
  FutureOr<void> execute(CommandContext<int, E> context) async {
    onStart?.call(context.event);
    final gate = gateOf?.call(context.event);
    if (gate != null) {
      await gate.future;
    }
    if (failOf?.call(context.event) ?? false) {
      throw StateError('exec-boom-${context.event.id}');
    }
    if (!context.cancelToken.isCancelled) {
      context.emit(context.event.id);
    }
  }
}

final class _RecordingMachine extends CommandStateMachine<int, _Ev> {
  _RecordingMachine({
    super.parentCancelToken,
    super.observers,
    this.debounceDuration = const Duration(milliseconds: 25),
    this.onUnstarted,
    this.onBindThrow,
  }) : lane = CommandLane('test-lane'),
       group = CancelGroup('test-group'),
       otherGroup = CancelGroup('other-group'),
       super(initialState: 0) {
    on(
      _Cmd<_SeqEv>(
        _SeqEv,
        policy: const CommandPolicy.sequential(),
        onStart: (e) => _recordStart(e),
        gateOf: (e) => e.gate,
        failOf: (e) => e.fail,
        onBindThrow: onBindThrow,
      ),
    );
    on(
      _Cmd<_DropEv>(
        _DropEv,
        policy: const CommandPolicy.droppable(),
        onStart: (e) => _recordStart(e),
        gateOf: (e) => e.gate,
      ),
    );
    on(
      _Cmd<_DebounceEv>(
        _DebounceEv,
        policy: CommandPolicy.debounceSequential(debounceDuration),
        onStart: (e) => _recordStart(e),
      ),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
    on(
      _Cmd<_LaneEv>(
        _LaneEv,
        onStart: (e) => _recordStart(e),
        gateOf: (e) => e.gate,
      ),
      dispatch: DispatchPolicy.onLane(lane),
    );
    on(
      _Cmd<_DropWhileLaneEv>(_DropWhileLaneEv, onStart: (e) => _recordStart(e)),
      dispatch: DispatchPolicy.dropWhileLanes([lane]),
    );
    on(
      _Cmd<_GroupEv>(
        _GroupEv,
        onStart: (e) => _recordStart(e),
        gateOf: (e) => e.gate,
      ),
      dispatch: DispatchPolicy.cancelGroups([group]),
    );
    on(
      _Cmd<_DropWhileGroupEv>(
        _DropWhileGroupEv,
        onStart: (e) => _recordStart(e),
      ),
      dispatch: DispatchPolicy.dropWhileGroups([group]),
    );
    on(
      _Cmd<_CancelAndDropEv>(_CancelAndDropEv, onStart: (e) => _recordStart(e)),
      dispatch: DispatchPolicy(
        cancelAndAwaitGroups: {group},
        dropWhileLanes: {lane},
      ),
    );
    on(
      _Cmd<_SelfCancelEv>(_SelfCancelEv, onStart: (e) => _recordStart(e)),
      dispatch:
          DispatchPolicy.cancelGroups([group, otherGroup]) +
          DispatchPolicy.cancelsGroups([group]),
    );
    on(
      _Cmd<_BarrierEv>(_BarrierEv, onStart: (e) => _recordStart(e)),
      dispatch: DispatchPolicy.afterLanes([lane]),
    );
    onPlan<_PlanEv>((e) => e.plan);
  }

  final CommandLane lane;
  final CancelGroup group;
  final CancelGroup otherGroup;
  final Duration debounceDuration;
  final void Function(_Ev event, UnstartedEventReason reason)? onUnstarted;
  final bool Function(_Ev event)? onBindThrow;
  final unstarted = <(_Ev, UnstartedEventReason)>[];
  final started = <_Ev>[];
  final errors = <Object>[];

  void _recordStart(_Ev event) {
    started.add(event);
  }

  @override
  void onUnstartedEventSettled(_Ev event, UnstartedEventReason reason) {
    unstarted.add((event, reason));
    onUnstarted?.call(event, reason);
  }

  @override
  void onError(Object error, StackTrace stackTrace) {
    errors.add(error);
  }
}

final class _CustomScheduleMachine extends CommandStateMachine<int, _Ev> {
  _CustomScheduleMachine({required this.mode, this.onUnstarted})
    : super(initialState: 0) {
    on(_Cmd<_SeqEv>(_SeqEv, onStart: started.add));
  }

  final String mode;
  final void Function(_Ev event, UnstartedEventReason reason)? onUnstarted;
  final started = <_Ev>[];
  final unstarted = <(_Ev, UnstartedEventReason)>[];
  final errors = <Object>[];
  final queued = Queue<void Function()>();
  Completer<void>? asyncGate;

  @override
  FutureOr<void> scheduleEvent(
    _Ev event,
    FutureOr<void> Function(_Ev scheduled) run, {
    required bool shouldComplete,
  }) {
    switch (mode) {
      case 'syncDrop':
        return null;
      case 'asyncDrop':
        asyncGate = Completer<void>();
        return asyncGate!.future;
      case 'syncThrow':
        throw StateError('schedule-boom-${event.id}');
      case 'asyncThrow':
        asyncGate = Completer<void>();
        return asyncGate!.future;
      case 'queue':
        final done = Completer<void>();
        queued.add(() {
          final r = run(event);
          if (r is Future<void>) {
            unawaited(r.whenComplete(done.complete));
          } else {
            done.complete();
          }
        });
        return done.future;
      default:
        return run(event);
    }
  }

  @override
  void onUnstartedEventSettled(_Ev event, UnstartedEventReason reason) {
    unstarted.add((event, reason));
    onUnstarted?.call(event, reason);
  }

  @override
  void onError(Object error, StackTrace stackTrace) {
    errors.add(error);
  }
}

final class _NullableMachine extends CommandStateMachine<int, String?> {
  _NullableMachine() : super(initialState: 0) {
    on(_NullCmd(started.add));
  }

  final started = <String?>[];
  final unstarted = <(String?, UnstartedEventReason)>[];

  @override
  void onUnstartedEventSettled(String? event, UnstartedEventReason reason) {
    unstarted.add((event, reason));
  }
}

final class _NullCmd extends Command<int, String?> {
  const _NullCmd(this.onStart);
  final void Function(String? event) onStart;
  @override
  Type get eventType => String;
  @override
  bool matches(Object? event) => event is String?;
  @override
  void execute(CommandContext<int, String?> context) {
    onStart(context.event);
  }
}

final class _CallbackCommandObserver extends StateMachineObserver
    with CommandObserver {
  _CallbackCommandObserver({this.onStart, this.onCancel, this.onComplete});

  final void Function(Object? event)? onStart;
  final void Function(Object? event)? onCancel;
  final void Function(Object? event)? onComplete;

  @override
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => onStart?.call(event);

  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) => onCancel?.call(event);

  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) => onComplete?.call(event);
}

void main() {
  group('CommandStateMachine.onUnstartedEventSettled', () {
    test('fires inactive strictly before CompletableEvent completion on '
        'parent cancel and post-dispose', () async {
      final parent = CancelSource();
      addTearDown(parent.dispose);
      final order = <String>[];
      late final _RecordingMachine machine;
      machine = _RecordingMachine(
        parentCancelToken: parent.token,
        onUnstarted: (event, reason) {
          expect(
            (event as _CompletableEv).completer.isCompleted,
            isFalse,
            reason: 'hook must fire before completer settles',
          );
          order.add('hook:${event.id}:${reason.name}');
        },
      );
      await machine.init();

      parent.cancel(const ExternalCancelReason('stop'));
      final e1 = _SeqEv(1);
      await machine.addCompletable(e1);
      expect(e1.completer.isCompleted, isTrue);
      expect(order, ['hook:1:inactive']);

      await machine.dispose();
      final e2 = _SeqEv(2);
      unawaited(e2.completer.future.then((_) => order.add('done:2')));
      machine.add(e2);
      await Future<void>.delayed(Duration.zero);
      expect(order, ['hook:1:inactive', 'hook:2:inactive', 'done:2']);
    });

    test('covers custom scheduleEvent syncDrop, asyncDrop, syncThrow, '
        'asyncThrow, and queued dispose', () async {
      for (final mode in ['syncDrop', 'asyncDrop', 'syncThrow', 'asyncThrow']) {
        final machine = _CustomScheduleMachine(
          mode: mode,
          onUnstarted: (event, reason) {
            expect((event as _CompletableEv).completer.isCompleted, isFalse);
          },
        );
        await machine.init();
        final ev = _SeqEv(1);
        final done = machine.addCompletable(ev);
        if (mode == 'asyncDrop') {
          machine.asyncGate!.complete();
        } else if (mode == 'asyncThrow') {
          machine.asyncGate!.completeError(StateError('async-boom'));
        }
        await done;
        expect(machine.unstarted, [(ev, UnstartedEventReason.scheduleDropped)]);
        expect(machine.started, isEmpty);
        await machine.dispose();
      }

      final queued = _CustomScheduleMachine(
        mode: 'queue',
        onUnstarted: (event, reason) {
          expect((event as _CompletableEv).completer.isCompleted, isFalse);
        },
      );
      await queued.init();
      final ev = _SeqEv(42);
      final future = queued.addCompletable(ev);
      await queued.dispose();
      await future;
      expect(queued.unstarted, [(ev, UnstartedEventReason.cancelled)]);
      expect(queued.started, isEmpty);
    });

    test('reports unhandled events via add and CommandPlan.dispatch', () async {
      final machine = _RecordingMachine();
      await machine.init();

      final e1 = _UnhandledEv(1);
      await machine.addCompletable(e1);
      expect(machine.unstarted, [(e1, UnstartedEventReason.unhandled)]);

      final e2 = _UnhandledEv(2);
      final planOutcome = await machine.runPlan(CommandPlan.dispatch(e2));
      expect(planOutcome, PlanOutcome.failed);
      expect(machine.unstarted, [
        (e1, UnstartedEventReason.unhandled),
        (e2, UnstartedEventReason.unhandled),
      ]);
      // Internal _DirectPlanEvent must never leak into onUnstartedEventSettled.
      expect(machine.unstarted.every((entry) => entry.$1 is! _PlanEv), isTrue);
      await machine.dispose();
    });

    test('distinguishes debounced supersede from cancelGroup, parentPlanToken, '
        'and dispose cancellations', () async {
      final machine = _RecordingMachine(
        debounceDuration: const Duration(milliseconds: 40),
      );
      await machine.init();

      final d1 = _DebounceEv(1);
      final d2 = _DebounceEv(2);
      final f1 = machine.addCompletable(d1);
      final f2 = machine.addCompletable(d2);
      await f1;
      expect(machine.unstarted, [(d1, UnstartedEventReason.debounced)]);
      machine.cancelGroup(machine.group);
      await f2;
      expect(machine.unstarted, [
        (d1, UnstartedEventReason.debounced),
        (d2, UnstartedEventReason.cancelled),
      ]);

      final d3 = _DebounceEv(3);
      final planCancel = CancelSource();
      final planFuture = machine.runPlan(
        CommandPlan.dispatch(d3),
        cancelToken: planCancel.token,
      );
      await Future<void>.delayed(Duration.zero);
      planCancel.cancel(const ExternalCancelReason('plan-stop'));
      expect(await planFuture, PlanOutcome.cancelled);
      expect(machine.unstarted.last, (d3, UnstartedEventReason.cancelled));
      planCancel.dispose();

      final d4 = _DebounceEv(4);
      final f4 = machine.addCompletable(d4);
      await machine.dispose();
      await f4;
      expect(machine.unstarted.last, (d4, UnstartedEventReason.cancelled));
    });

    test('reports policyDropped for droppable, dropWhileLanes, '
        'dropWhileGroups, and post-cancelAndAwaitGroups dropWhile*', () async {
      final machine = _RecordingMachine();
      await machine.init();

      final dropGate = Completer<void>();
      final d1 = _DropEv(1, gate: dropGate);
      final d2 = _DropEv(2);
      final f1 = machine.addCompletable(d1);
      await machine.addCompletable(d2);
      expect(machine.unstarted.last, (d2, UnstartedEventReason.policyDropped));
      dropGate.complete();
      await f1;

      final laneGate = Completer<void>();
      final l1 = _LaneEv(3, gate: laneGate);
      final l2 = _DropWhileLaneEv(4);
      final fl1 = machine.addCompletable(l1);
      await machine.addCompletable(l2);
      expect(machine.unstarted.last, (l2, UnstartedEventReason.policyDropped));

      final groupGate = Completer<void>();
      final g1 = _GroupEv(5, gate: groupGate);
      final g2 = _DropWhileGroupEv(6);
      final fg1 = machine.addCompletable(g1);
      await machine.addCompletable(g2);
      expect(machine.unstarted.last, (g2, UnstartedEventReason.policyDropped));

      // cancelAndAwaitGroups cancels g1, then post-cancel dropWhileLanes drops.
      final c1 = _CancelAndDropEv(7);
      await machine.addCompletable(c1);
      expect(machine.unstarted.last, (c1, UnstartedEventReason.policyDropped));

      laneGate.complete();
      groupGate.complete();
      await Future.wait([fl1, fg1]);
      await machine.dispose();
    });

    test('reports cancelled on WaitingBarriers, QueuedInLane, '
        'deferredBarrierLaunches dispose, cancelsSelfGroups non-self cancel, '
        'and re-entrant dispose inside onCommandStart', () async {
      // 1. WaitingBarriers cancelled by dispose
      final m1 = _RecordingMachine();
      await m1.init();
      final g1 = Completer<void>();
      final l1 = _LaneEv(1, gate: g1);
      final b1 = _BarrierEv(2);
      final fl1 = m1.addCompletable(l1);
      final fb1 = m1.addCompletable(b1);
      final lQueued = _LaneEv(3);
      final flq = m1.addCompletable(lQueued);
      await m1.dispose();
      await Future.wait([fl1, fb1, flq]);
      expect(
        m1.unstarted.map((e) => (e.$1.id, e.$2)),
        unorderedEquals([
          (2, UnstartedEventReason.cancelled),
          (3, UnstartedEventReason.cancelled),
        ]),
      );
      g1.complete();

      // 2. deferredBarrierLaunches disposed inside onCommandComplete
      late final _RecordingMachine m2;
      final deferredObs = _CallbackCommandObserver(
        onComplete: (event) {
          if (event is _LaneEv && event.id == 10) {
            unawaited(Future<void>.sync(m2.dispose));
          }
        },
      );
      m2 = _RecordingMachine(observers: [deferredObs]);
      await m2.init();
      final g2 = Completer<void>();
      final l10 = _LaneEv(10, gate: g2);
      final b11 = _BarrierEv(11);
      final f10 = m2.addCompletable(l10);
      final f11 = m2.addCompletable(b11);
      g2.complete();
      await Future.wait([f10, f11]);
      expect(m2.unstarted, [(b11, UnstartedEventReason.cancelled)]);

      // 3. cancelsSelfGroups concurrent non-self group cancel
      late final _RecordingMachine m3;
      final cancelOtherObs = _CallbackCommandObserver(
        onCancel: (event) {
          if (event is _GroupEv && event.id == 20) {
            m3.cancelGroup(m3.otherGroup);
          }
        },
      );
      m3 = _RecordingMachine(observers: [cancelOtherObs]);
      await m3.init();
      final g3 = Completer<void>();
      final grp20 = _GroupEv(20, gate: g3);
      final self21 = _SelfCancelEv(21);
      final f20 = m3.addCompletable(grp20);
      final f21 = m3.addCompletable(self21);
      expect(m3.unstarted, [(self21, UnstartedEventReason.cancelled)]);
      g3.complete();
      await Future.wait([f20, f21]);
      await m3.dispose();

      // 4. Re-entrant dispose inside CommandObserver.onCommandStart
      late final _RecordingMachine m4;
      final disposeOnStart = _CallbackCommandObserver(
        onStart: (event) {
          if (event is _SeqEv && event.id == 30) {
            expect(m4.unstarted, isEmpty);
            unawaited(Future<void>.sync(m4.dispose));
          }
        },
      );
      m4 = _RecordingMachine(observers: [disposeOnStart]);
      await m4.init();
      final s30 = _SeqEv(30);
      final seenBeforeComplete = <String>[];
      final f30 = m4
          .addCompletable(s30)
          .then((_) => seenBeforeComplete.add('done'));
      await f30;
      expect(m4.unstarted, [(s30, UnstartedEventReason.cancelled)]);
      expect(m4.started, isEmpty);
    });

    test('preserves outer DelegatableEvent, handles nullable E, and never '
        'fires for started commands or plans', () async {
      final machine = _RecordingMachine(onBindThrow: (e) => e.id == 99);
      await machine.init();

      final gate = Completer<void>();
      final busy = _SeqEv(1, gate: gate);
      final busyFuture = machine.addCompletable(busy);
      final fail = _SeqEv(2, fail: true);
      final failFuture = machine.addCompletable(fail);
      final bindFail = _SeqEv(99);
      final bindFailFuture = machine.addCompletable(bindFail);
      final planEv = _PlanEv(3, CommandPlan.dispatch(_SeqEv(4)));
      final planFuture = machine.addCompletable(planEv);

      final inner = _DropEv(5);
      final wrapper = _DelegateEv(500, inner);
      final dropBusy = _DropEv(6, gate: Completer<void>());
      final dropBusyFuture = machine.addCompletable(dropBusy);
      await machine.addCompletable(wrapper);
      expect(machine.unstarted, [
        (wrapper, UnstartedEventReason.policyDropped),
      ]);
      expect(inner.completer.isCompleted, isTrue);

      dropBusy.gate!.complete();
      gate.complete();
      await Future.wait([
        busyFuture,
        failFuture,
        bindFailFuture,
        planFuture,
        dropBusyFuture,
      ]);
      // None of the started commands/plans (including bindContext throw) fired.
      expect(machine.unstarted, [
        (wrapper, UnstartedEventReason.policyDropped),
      ]);
      await machine.dispose();

      // Nullable E must safely pass null through onUnstartedEventSettled.
      final nullMachine = _NullableMachine();
      await nullMachine.init();
      await nullMachine.addCompletable(null);
      expect(nullMachine.started, [null]);
      expect(nullMachine.unstarted, isEmpty);
      await nullMachine.dispose();
      await nullMachine.addCompletable(null);
      expect(nullMachine.unstarted, [(null, UnstartedEventReason.inactive)]);
    });

    test('isolates throwing overrides and handles re-entrant add/dispose '
        'without wedging queue or double-firing', () async {
      late final _RecordingMachine machine;
      var reentered = false;
      machine = _RecordingMachine(
        onUnstarted: (event, reason) {
          if (event.id == 2 && !reentered) {
            reentered = true;
            machine.add(_SeqEv(999));
            throw StateError('hook-boom-${event.id}');
          }
          if (event.id == 3) {
            throw StateError('hook-boom-${event.id}');
          }
        },
      );
      await machine.init();

      final gate = Completer<void>();
      final l1 = _LaneEv(1, gate: gate);
      final l2 = _LaneEv(2);
      final l3 = _LaneEv(3);
      final f1 = machine.addCompletable(l1);
      final f2 = machine.addCompletable(l2);
      final f3 = machine.addCompletable(l3);

      await Future<void>.sync(
        machine.dispose,
      ).timeout(const Duration(seconds: 2));
      await Future.wait([f1, f2, f3]);
      expect(machine.isDisposed, isTrue);
      // Each unstarted event ID fired at most once.
      final ids = machine.unstarted.map((e) => e.$1.id).toList();
      expect(ids.toSet().length, ids.length);
      expect(ids, containsAll([2, 3, 999]));
      // Throwing hook while disposing still reports via onError.
      expect(machine.errors, isNotEmpty);
      gate.complete();
    });
  });
}
