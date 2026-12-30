import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:test/test.dart';

final class _LaneEv with CompletableEventMixin {
  _LaneEv(
    this.id, {
    this.gate,
    this.token,
    this.behavior = LaneQueueBehavior.enqueue,
    this.onCancel,
  });

  final String id;
  final Completer<void>? gate;
  final CancelToken? token;
  final LaneQueueBehavior behavior;
  final void Function(CancelReason? reason)? onCancel;
}

final class _OtherLaneEv extends _LaneEv {
  _OtherLaneEv(super.id, {super.behavior});
}

final class _NoLaneEv extends _LaneEv {
  _NoLaneEv(super.id, {super.gate, super.token, super.behavior});
}

final class _DebouncedEv extends _LaneEv {
  _DebouncedEv(super.id, {super.token});
}

final class _BarrierEv extends _LaneEv {
  _BarrierEv(super.id, {super.token, super.behavior});
}

final class _PlanEv extends _LaneEv {
  _PlanEv(super.id, {required this.plan});

  final CommandPlan<List<String>, Object> plan;
}

final class _UnhandledEv {
  const _UnhandledEv(this.token);
  final CancelToken token;
}

final class _RecordCmd<Ev extends _LaneEv> extends Command<List<String>, Ev> {
  const _RecordCmd(this.log, {this.policy = const CommandPolicy.concurrent()});

  final List<String> log;
  @override
  final CommandPolicy policy;

  @override
  Type get eventType => Ev;

  @override
  Future<void> execute(CommandContext<List<String>, Ev> context) async {
    final ev = context.event;
    log.add('start:${ev.id}');
    final detach = ev.onCancel == null
        ? null
        : context.cancelToken.addListener(
            () => ev.onCancel!(context.cancelToken.reason),
          );
    try {
      await ev.gate?.future;
      if (context.cancelToken.isCancelled) {
        log.add('cancelled:${ev.id}');
        return;
      }
      log.add('done:${ev.id}');
      context.emit(<String>[...context.currentState, ev.id]);
    } finally {
      detach?.call();
    }
  }
}

final class _HookMachine extends CommandStateMachine<List<String>, Object> {
  _HookMachine.custom({
    this.throwInToken = false,
    this.throwInBehavior = false,
    this.onUnstarted,
    bool useImplicitSequential = false,
    super.observers,
  }) : super(initialState: const <String>[]) {
    if (useImplicitSequential) {
      on(_RecordCmd<_LaneEv>(log, policy: const CommandPolicy.sequential()));
    } else {
      on(
        _RecordCmd<_LaneEv>(log),
        dispatch:
            DispatchPolicy.onLane(lane) + DispatchPolicy.cancelGroups([group]),
      );
    }
    on(_RecordCmd<_OtherLaneEv>(log), dispatch: DispatchPolicy.onLane(lane));
    on(_RecordCmd<_NoLaneEv>(log));
    on(
      _RecordCmd<_DebouncedEv>(
        log,
        policy: const CommandPolicy.debounceSequential(
          Duration(milliseconds: 25),
        ),
      ),
    );
    on(
      _RecordCmd<_BarrierEv>(log),
      dispatch:
          DispatchPolicy.onLane(lane) + DispatchPolicy.afterGroups([group]),
    );
    onPlan<_PlanEv>(
      (event) => event.plan,
      dispatch: DispatchPolicy.onLane(lane),
    );
  }

  final CommandLane lane = CommandLane('hook.lane');
  final CancelGroup group = CancelGroup('hook.group');
  final log = <String>[];
  final errors = <Object>[];
  final unstarted = <(Object, UnstartedEventReason)>[];
  final bool throwInToken;
  final bool throwInBehavior;
  final void Function(Object event, UnstartedEventReason reason)? onUnstarted;

  @override
  CancelToken? eventCancelToken(Object event) {
    if (throwInToken) throw StateError('token-hook-boom');
    if (event is _LaneEv) return event.token;
    if (event is _UnhandledEv) return event.token;
    return null;
  }

  @override
  LaneQueueBehavior laneQueueBehavior(Object event) {
    if (throwInBehavior) throw StateError('behavior-hook-boom');
    return event is _LaneEv ? event.behavior : LaneQueueBehavior.enqueue;
  }

  @override
  void onUnstartedEventSettled(Object event, UnstartedEventReason reason) {
    unstarted.add((event, reason));
    onUnstarted?.call(event, reason);
  }

  @override
  void onError(Object error, StackTrace stackTrace) {
    errors.add(error);
  }
}

final class _SuperHookMachine extends _HookMachine {
  _SuperHookMachine(this.extraToken) : super.custom();
  final CancelToken extraToken;

  @override
  CancelToken? eventCancelToken(Object event) {
    final base = super.eventCancelToken(event);
    if (event is _NoLaneEv && event.id == 'composed') {
      return base == null ? extraToken : (base | extraToken);
    }
    return base;
  }

  @override
  LaneQueueBehavior laneQueueBehavior(Object event) {
    if (event is _LaneEv && event.id == 'override-drop') {
      return LaneQueueBehavior.dropIfBusy;
    }
    return super.laneQueueBehavior(event);
  }
}

void main() {
  group('LaneQueueBehavior', () {
    test(
      'enqueue preserves strict FIFO across slots on one CommandLane',
      () async {
        final gate = Completer<void>();
        final m = _HookMachine.custom();
        await m.init();
        addTearDown(m.dispose);

        final f1 = m.addCompletable(_LaneEv('a1', gate: gate));
        final f2 = m.addCompletable(_OtherLaneEv('b1'));
        final f3 = m.addCompletable(_LaneEv('a2'));
        expect(m.log, ['start:a1']);

        gate.complete();
        await Future.wait([f1, f2, f3]);
        expect(m.state.value, ['a1', 'b1', 'a2']);
      },
    );

    test('dropIfBusy drops when holder, queued, or barrier waiter shares slot '
        'but allows other slots and no-lane slots', () async {
      final gate = Completer<void>();
      final m = _HookMachine.custom();
      await m.init();
      addTearDown(m.dispose);

      final active = _LaneEv('a1', gate: gate);
      final droppedOnHolder = _LaneEv(
        'a-drop-holder',
        behavior: LaneQueueBehavior.dropIfBusy,
      );
      final f1 = m.addCompletable(active);
      await m.addCompletable(droppedOnHolder);
      expect(droppedOnHolder.completer.isCompleted, isTrue);

      // Other slot shares the lane and must still enqueue.
      final fOther = m.addCompletable(
        _OtherLaneEv('b1', behavior: LaneQueueBehavior.dropIfBusy),
      );

      // Same slot queued behind holder also drops.
      final droppedOnQueued = _LaneEv(
        'a-drop-queued',
        behavior: LaneQueueBehavior.dropIfBusy,
      );
      await m.addCompletable(droppedOnQueued);

      // No-lane slot ignores dropIfBusy completely.
      final noLaneGate = Completer<void>();
      final fn1 = m.addCompletable(_NoLaneEv('n1', gate: noLaneGate));
      final fn2 = m.addCompletable(
        _NoLaneEv('n2', behavior: LaneQueueBehavior.dropIfBusy),
      );
      noLaneGate.complete();
      await Future.wait([fn1, fn2]);
      expect(m.log, containsAll(['done:n1', 'done:n2']));

      // Barrier waiter on the same slot drops a second barrier arrival.
      final barrierWaiter = _BarrierEv('bar1');
      final fBar1 = m.addCompletable(barrierWaiter);
      final barDropped = _BarrierEv(
        'bar2',
        behavior: LaneQueueBehavior.dropIfBusy,
      );
      await m.addCompletable(barDropped);

      gate.complete();
      await Future.wait([f1, fOther, fBar1]);

      expect(m.unstarted.map((e) => (e.$1 as _LaneEv).id), [
        'a-drop-holder',
        'a-drop-queued',
        'bar2',
      ]);
      expect(
        m.unstarted.every((e) => e.$2 == UnstartedEventReason.policyDropped),
        isTrue,
      );
      expect(m.state.value, containsAllInOrder(['a1', 'b1', 'bar1']));
    });

    test(
      'dropIfBusy applies to implicit CommandPolicy.sequential() lane',
      () async {
        final gate = Completer<void>();
        final m = _HookMachine.custom(useImplicitSequential: true);
        await m.init();
        addTearDown(m.dispose);

        final f1 = m.addCompletable(_LaneEv('s1', gate: gate));
        await m.addCompletable(
          _LaneEv('s2', behavior: LaneQueueBehavior.dropIfBusy),
        );
        gate.complete();
        await f1;

        expect(m.state.value, ['s1']);
        expect(m.unstarted.single.$2, UnstartedEventReason.policyDropped);
      },
    );

    test('replaceQueued evicts queued same-slot waiters only, preserves active '
        'holder and other slots, and protects ensure cleanup', () async {
      final gate = Completer<void>();
      final violations = <Object>[];
      final m = _HookMachine.custom();
      final obs = CoordinationTemporalObserver.attach(
        m,
        includeLiveness: true,
        onTemporalViolation: (v, _) => violations.add(v),
      );
      await m.init();
      addTearDown(() async {
        await m.dispose();
        obs.dispose();
      });

      final f1 = m.addCompletable(_LaneEv('active', gate: gate));
      final stale1 = _LaneEv('stale1');
      final stale2 = _LaneEv('stale2');
      final other = _OtherLaneEv('other');
      final fStale1 = m.addCompletable(stale1);
      final fOther = m.addCompletable(other);
      final fStale2 = m.addCompletable(stale2);

      final latest = _LaneEv(
        'latest',
        behavior: LaneQueueBehavior.replaceQueued,
      );
      final fLatest = m.addCompletable(latest);

      await Future.wait([fStale1, fStale2]);
      expect(stale1.completer.isCompleted, isTrue);
      expect(stale2.completer.isCompleted, isTrue);
      expect(m.log, ['start:active']);

      gate.complete();
      await Future.wait([f1, fOther, fLatest]);

      expect(m.state.value, ['active', 'other', 'latest']);
      expect(m.unstarted.map((e) => ((e.$1 as _LaneEv).id, e.$2)), [
        ('stale1', UnstartedEventReason.policyDropped),
        ('stale2', UnstartedEventReason.policyDropped),
      ]);
      expect(violations, isEmpty);
    });

    test('replaceQueued protects queued ensure cleanup child and bypasses '
        'dropIfBusy inside ensure', () async {
      final hold = Completer<void>();
      final cleanupStarted = Completer<void>();
      final cleanupDone = <String>[];
      final m = _HookMachine.custom();
      await m.init();
      addTearDown(m.dispose);

      // Ancestor plan holds lane and dispatches a child on the same lane
      // during ensure cleanup; even dropIfBusy/replaceQueued are bypassed.
      final fPlan = m.runPlan(
        CommandPlan.awaitEffect<List<String>, Object, void>(
          (_) => hold.future,
        ).ensure(
          CommandPlan<List<String>, Object>.dispatch(
            _LaneEv('ensure-child', behavior: LaneQueueBehavior.dropIfBusy),
          ).then(
            CommandPlan.awaitEffect<List<String>, Object, void>((_) {
              cleanupStarted.complete();
              cleanupDone.add('ensure-finished');
            }),
          ),
        ),
        dispatch: DispatchPolicy.onLane(m.lane),
      );
      await Future<void>.delayed(Duration.zero);

      // Incoming replaceQueued must not preempt active plan or drop ensure.
      final fQueued = m.addCompletable(
        _LaneEv('after-ensure', behavior: LaneQueueBehavior.replaceQueued),
      );

      hold.complete();
      await cleanupStarted.future;
      expect(await fPlan, PlanOutcome.completed);
      await fQueued;

      expect(cleanupDone, ['ensure-finished']);
      expect(m.state.value, ['ensure-child', 'after-ensure']);
    });

    test('re-entrant add and dispose inside onUnstartedEventSettled of evicted '
        'waiter stay safe', () async {
      final gate = Completer<void>();
      late final _HookMachine m;
      var triggered = false;
      m = _HookMachine.custom(
        onUnstarted: (event, reason) {
          if (!triggered &&
              event is _LaneEv &&
              event.id == 'evict-me' &&
              reason == UnstartedEventReason.policyDropped) {
            triggered = true;
            m.add(_OtherLaneEv('reentrant'));
            unawaited(Future<void>.sync(m.dispose));
          }
        },
      );
      await m.init();

      final f1 = m.addCompletable(_LaneEv('holder', gate: gate));
      final fEvict = m.addCompletable(_LaneEv('evict-me'));
      final fReplacer = m.addCompletable(
        _LaneEv('replacer', behavior: LaneQueueBehavior.replaceQueued),
      );

      gate.complete();
      await Future.wait([f1, fEvict, fReplacer]);
      expect(triggered, isTrue);
      expect(m.isDisposed, isTrue);
    });
  });

  group('eventCancelToken', () {
    test('pre-cancelled event settles before onEvent and _resolveRunner '
        'without unhandled error', () async {
      final source = CancelSource()..cancel(const ExternalCancelReason('pre'));
      addTearDown(source.dispose);
      final m = _HookMachine.custom();
      await m.init();
      addTearDown(m.dispose);

      await m.addCompletable(_UnhandledEv(source.token));
      expect(m.errors, isEmpty);
      expect(m.unstarted.single.$2, UnstartedEventReason.cancelled);
    });

    test('cancels debounced event immediately and clears timer', () async {
      final source = CancelSource();
      addTearDown(source.dispose);
      final m = _HookMachine.custom();
      await m.init();
      addTearDown(m.dispose);

      final ev = _DebouncedEv('deb1', token: source.token);
      final f = m.addCompletable(ev);
      source.cancel(const ExternalCancelReason('stop-debounce'));
      await f;

      expect(m.unstarted.single.$2, UnstartedEventReason.cancelled);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(m.log, isEmpty);
    });

    test(
      'cancels queued, barrier-waiting, and in-flight events cooperatively',
      () async {
        final gate = Completer<void>();
        final qSrc = CancelSource();
        final bSrc = CancelSource();
        final rSrc = CancelSource();
        addTearDown(() {
          qSrc.dispose();
          bSrc.dispose();
          rSrc.dispose();
        });
        CancelReason? inflightReason;
        final m = _HookMachine.custom();
        await m.init();
        addTearDown(m.dispose);

        final fActive = m.addCompletable(
          _LaneEv(
            'run',
            gate: gate,
            token: rSrc.token,
            onCancel: (r) => inflightReason = r,
          ),
        );
        final fQueued = m.addCompletable(_LaneEv('queued', token: qSrc.token));
        final fBarrier = m.addCompletable(
          _BarrierEv('barrier', token: bSrc.token),
        );

        qSrc.cancel(const ExternalCancelReason('cancel-queued'));
        bSrc.cancel(const ExternalCancelReason('cancel-barrier'));
        await Future.wait([fQueued, fBarrier]);

        rSrc.cancel(const ExternalCancelReason('cancel-running'));
        gate.complete();
        await fActive;

        expect(inflightReason, isA<ExternalCancelReason>());
        expect(m.log, ['start:run', 'cancelled:run']);
        expect(m.unstarted.map((e) => ((e.$1 as _LaneEv).id, e.$2)), [
          ('queued', UnstartedEventReason.cancelled),
          ('barrier', UnstartedEventReason.cancelled),
        ]);
      },
    );

    test('honors eventCancelToken in CommandPlan.dispatch and bypasses inside '
        'ensure cleanup', () async {
      final pre = CancelSource()..cancel(const ExternalCancelReason('pre'));
      final cleanupToken = CancelSource()
        ..cancel(const ExternalCancelReason('closed'));
      addTearDown(() {
        pre.dispose();
        cleanupToken.dispose();
      });
      final m = _HookMachine.custom();
      await m.init();
      addTearDown(m.dispose);

      final cancelledOutcome = await m.runPlan(
        CommandPlan<List<String>, Object>.dispatch(
          _NoLaneEv('plan-pre', token: pre.token),
        ),
      );
      expect(cancelledOutcome, PlanOutcome.cancelled);

      final ensureOutcome = await m.runPlan(
        const CommandPlan<List<String>, Object>.empty().ensure(
          CommandPlan<List<String>, Object>.dispatch(
            _NoLaneEv('plan-ensure', token: CancelToken.cancelled()),
          ),
        ),
      );
      expect(ensureOutcome, PlanOutcome.completed);
      expect(m.state.value, ['plan-ensure']);
    });
  });

  group('OOP extensibility and error isolation', () {
    test('throwing eventCancelToken and laneQueueBehavior isolate errors and '
        'fall back cleanly', () async {
      final m = _HookMachine.custom(throwInToken: true, throwInBehavior: true);
      await m.init();
      addTearDown(m.dispose);

      await m.addCompletable(_LaneEv('ok'));
      expect(m.state.value, ['ok']);
      expect(m.errors, hasLength(2));
    });

    test('subclass composes with super.eventCancelToken and '
        'super.laneQueueBehavior', () async {
      final extra = CancelSource()..cancel(const ExternalCancelReason('sub'));
      addTearDown(extra.dispose);
      final gate = Completer<void>();
      final m = _SuperHookMachine(extra.token);
      await m.init();
      addTearDown(m.dispose);

      await m.addCompletable(_NoLaneEv('composed'));
      expect(m.unstarted.single.$2, UnstartedEventReason.cancelled);

      final f1 = m.addCompletable(_LaneEv('hold', gate: gate));
      await m.addCompletable(_LaneEv('override-drop'));
      gate.complete();
      await f1;

      expect(m.state.value, ['hold']);
      expect(m.unstarted.last.$2, UnstartedEventReason.policyDropped);
    });
  });
}
