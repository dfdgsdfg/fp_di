import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart'
    show CoordinationTemporalObserver;
import 'package:flutter_test/flutter_test.dart';

import '../support/test_routes.dart';

final class _AwaitedPush extends RouterEvent with CompletableEventMixin {
  _AwaitedPush(this.route, {this.gate, this.fail = false, super.policy});
  final NavigationRoute route;
  final Completer<void>? gate;
  final bool fail;
}

final class _GatedCommand extends Command<RouterState, _AwaitedPush> {
  _GatedCommand(this.started);
  final List<IdentityKey> started;
  @override
  Type get eventType => _AwaitedPush;
  @override
  Future<void> execute(
    CommandContext<RouterState, _AwaitedPush> context,
  ) async {
    started.add(context.event.route.key);
    if (context.event.gate != null) await context.event.gate!.future;
    if (context.event.fail) throw StateError('Command failed');
    context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
  }
}

class CustomRouterEvent extends RouterEvent {
  CustomRouterEvent(this.route, {this.gate});
  final NavigationRoute route;
  final Completer<void>? gate;
}

class CustomRouterCommand extends Command<RouterState, CustomRouterEvent> {
  @override
  Type get eventType => CustomRouterEvent;
  @override
  Future<void> execute(CommandContext<RouterState, CustomRouterEvent> c) async {
    await c.event.gate?.future;
    c.emit(RouterState(stack: [...c.currentState.stack, c.event.route]));
  }
}

class ExtendedRouter extends RouterStateMachine {
  ExtendedRouter({required super.initialRoutes, super.extraCommands});
}

void main() {
  test(
    "V-T-NV-RTR-005 custom events and plain router subclass share FIFO",
    () async {
      final gate = Completer<void>();
      final router = ExtendedRouter(
        initialRoutes: [TestRoute("root")],
        extraCommands: [CustomRouterCommand()],
      );
      await router.init();
      addTearDown(router.dispose);
      var settled = false;
      final custom = router
          .addCompletable(CustomRouterEvent(TestRoute("custom"), gate: gate))
          .then((_) => settled = true);
      final builtIn = router.pushRoute(TestRoute("built-in"));
      await Future<void>.delayed(Duration.zero);
      expect(settled, isFalse);
      expect(router.currentState.length, 1);
      gate.complete();
      await Future.wait([custom, builtIn]);
      expect(settled, isTrue);
      expect(router.currentState.stack.map((route) => route.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('custom'),
        ValueIdentityKey<String>('built-in'),
      ]);
    },
  );

  test(
    'V-T-NV-RTR-001 mutations preserve stack invariants and deduplicate',
    () async {
      final root = TestRoute('root');
      final router = ObservedRouter(initialRoutes: [root]);
      await router.init();
      addTearDown(router.dispose);
      expect(() => RouterState(stack: []), throwsArgumentError);
      expect(() => router.currentState.stack.clear(), throwsUnsupportedError);
      await router.pop();
      expect(router.currentState.length, 1);
      final a = TestRoute('a');
      await router.pushRoute(a);
      await router.pushRoute(TestRoute('another-key', path: a.path));
      expect(router.currentState.length, 2);
      await router.pushRoute(a, allowDuplicate: true);
      expect(router.currentState.length, 3);
      await router.replaceTop(TestRoute('b'));
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('b'),
      );
      await router.popUntil(
        (route) => route.key == const ValueIdentityKey<String>('a'),
      );
      expect(router.currentState.length, 2);
      await router.popUntil((route) => false);
      expect(router.currentState.stack, [root]);
      await router.setStack([root, a]);
      await router.setStack([]);
      expect(router.errors.single, isArgumentError);
      expect(router.currentState.stack, [root, a]);
      expect(router.currentState.currentPath, a.path);
      expect(router.currentState.currentPatternPath, a.patternPath);
    },
  );

  test('V-T-NV-RTR-001 FIFO queue serializes different event types', () async {
    final gate = Completer<void>();
    final started = <IdentityKey>[];
    final router = ObservedRouter(
      initialRoutes: [TestRoute('root')],
      extraCommands: [_GatedCommand(started)],
    );
    await router.init();
    addTearDown(router.dispose);
    final event = _AwaitedPush(TestRoute('a'), gate: gate);
    final first = router.addCompletable(event);
    final second = router.pushRoute(TestRoute('b'));
    final third = router.pop();
    expect(started, const [ValueIdentityKey<String>('a')]);
    expect(router.currentState.length, 1);
    gate.complete();
    await Future.wait([first, second, third, event.completer.future]);
    expect(router.currentState.stack.map((r) => r.key), const [
      ValueIdentityKey<String>('root'),
      ValueIdentityKey<String>('a'),
    ]);
  });

  test(
    'V-T-NV-RTR-001 restartable supersedes queued same-type work only',
    () async {
      final gate = Completer<void>();
      final started = <IdentityKey>[];
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand(started)],
      );
      await router.init();
      addTearDown(router.dispose);
      final active = _AwaitedPush(TestRoute('active'), gate: gate);
      final stale = _AwaitedPush(TestRoute('stale'));
      final latest = _AwaitedPush(
        TestRoute('latest'),
        policy: RouterQueuePolicy.restartable,
      );
      final first = router.addCompletable(active);
      final staleFuture = router.addCompletable(stale);
      final other = router.pushRoute(TestRoute('other'));
      final last = router.addCompletable(latest);
      await Future.wait([staleFuture, stale.completer.future]);
      expect(started, const [ValueIdentityKey<String>('active')]);
      gate.complete();
      await Future.wait([
        first,
        other,
        last,
        active.completer.future,
        latest.completer.future,
      ]);
      expect(started, const [
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('latest'),
      ]);
      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('other'),
        ValueIdentityKey<String>('latest'),
      ]);
    },
  );

  test(
    'V-T-NV-RTR-001 droppable settles while same type is active or queued',
    () async {
      final gate = Completer<void>();
      final started = <IdentityKey>[];
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand(started)],
      );
      await router.init();
      addTearDown(router.dispose);
      final first = router.addCompletable(
        _AwaitedPush(TestRoute('active'), gate: gate),
      );
      final dropped = _AwaitedPush(
        TestRoute('dropped'),
        policy: RouterQueuePolicy.droppable,
      );
      await router.addCompletable(dropped);
      await dropped.completer.future;
      final queued = router.pushRoute(TestRoute('queued'));
      await router.pushRoute(
        TestRoute('drop-queued'),
        policy: RouterQueuePolicy.droppable,
      );
      gate.complete();
      await Future.wait([first, queued]);
      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('queued'),
      ]);
    },
  );

  test(
    'V-T-NV-RTR-001 errors and disposal settle active and pending futures',
    () async {
      final gate = Completer<void>();
      final router = ObservedRouter(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand([])],
      );
      await router.init();
      final bad = _AwaitedPush(TestRoute('bad'), fail: true);
      await router.addCompletable(bad);
      await bad.completer.future;
      expect(router.errors.single, isStateError);
      final active = _AwaitedPush(TestRoute('late'), gate: gate);
      final queued = _AwaitedPush(TestRoute('queued'));
      final futures = [
        router.addCompletable(active),
        router.addCompletable(queued),
      ];
      await router.dispose();
      await Future.wait([
        ...futures,
        active.completer.future,
        queued.completer.future,
      ]);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      await router.pushRoute(TestRoute('disposed'));
      expect(router.currentState.length, 1);
    },
  );

  test('parentCancelToken cancellation settles active and queued futures '
      'without dispose', () async {
    final parent = CancelSource();
    final gate = Completer<void>();
    final router = RouterStateMachine(
      initialRoutes: [TestRoute('root')],
      parentCancelToken: parent.token,
      extraCommands: [_GatedCommand([])],
    );
    await router.init();
    addTearDown(router.dispose);
    final active = _AwaitedPush(TestRoute('active'), gate: gate);
    final queued = _AwaitedPush(TestRoute('queued'));
    final futures = [
      router.addCompletable(active),
      router.addCompletable(queued),
    ];
    parent.cancel(const ExternalCancelReason('logout'));
    await Future.wait([
      ...futures,
      active.completer.future,
      queued.completer.future,
    ]);
    expect(router.isDisposed, isFalse);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(router.currentState.stack.map((r) => r.key), const [
      ValueIdentityKey<String>('root'),
    ]);
  });

  test(
    're-entrant pushRoute inside state listener keeps strict FIFO order',
    () async {
      final router = ObservedRouter(initialRoutes: [TestRoute('root')]);
      await router.init();
      addTearDown(router.dispose);
      var pushedFollowUp = false;
      final observedTops = <IdentityKey>[];
      final unlisten = router.state.listen((state) {
        observedTops.add(state.currentRoute.key);
        if (!pushedFollowUp &&
            state.currentRoute.key == const ValueIdentityKey<String>('first')) {
          pushedFollowUp = true;
          router.add(PushRouterEvent(TestRoute('second')));
        }
      });
      addTearDown(unlisten);
      await router.pushRoute(TestRoute('first'));
      expect(observedTops, const [
        ValueIdentityKey<String>('first'),
        ValueIdentityKey<String>('second'),
      ]);
      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('first'),
        ValueIdentityKey<String>('second'),
      ]);
    },
  );

  group('SM OOP contracts, overrides, and shared CommandLane', () {
    test(
      'subclass overrides PushRouterEvent via on(), runs onPlan child '
      'dispatch on commandLane, and forwards SM constructor options',
      () async {
        final emitter = SeededStateEmitter<RouterState>(
          initialState: RouterState(stack: [TestRoute('root')]),
        );
        addTearDown(emitter.close);
        final router = _OopRouter(
          initialRoutes: [TestRoute('root')],
          stateEmitter: emitter,
        );
        await router.init();
        addTearDown(router.dispose);

        expect(router.capability<NavigationRouter>(), same(router));

        await router.pushRoute(TestRoute('a'));
        expect(router.interceptedPushes, const [ValueIdentityKey<String>('a')]);

        // Re-entrant onPlan child dispatch shares commandLane without
        // deadlocking RouterStateMachine.
        await router.addCompletable(_PlanPushRouterEvent(TestRoute('b')));
        expect(router.currentState.stack.map((r) => r.key), const [
          ValueIdentityKey<String>('root'),
          ValueIdentityKey<String>('a'),
          ValueIdentityKey<String>('b'),
        ]);

        // CancelGuardedRouterEvent unwraps subclass-registered commands.
        final liveToken = CancelSource();
        addTearDown(liveToken.dispose);
        await router.addCompletable(
          CancelGuardedRouterEvent(
            _PlanPushRouterEvent(TestRoute('c')),
            cancelToken: liveToken.token,
          ),
        );
        expect(router.currentState.stack.map((r) => r.key), const [
          ValueIdentityKey<String>('root'),
          ValueIdentityKey<String>('a'),
          ValueIdentityKey<String>('b'),
          ValueIdentityKey<String>('c'),
        ]);
      },
    );

    test('commandLane coordinates runPlan (onLane and afterLanes) with '
        'active router commands', () async {
      final gate = Completer<void>();
      final order = <String>[];
      final router = RouterStateMachine(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand(<IdentityKey>[])],
      );
      await router.init();
      addTearDown(router.dispose);

      // 1) runPlan on commandLane blocks pushRoute until plan finishes.
      final planGate = Completer<void>();
      final planFuture = router.runPlan(
        CommandPlan.awaitEffect<RouterState, RouterEvent, void>((_) async {
          order.add('plan:start');
          await planGate.future;
          order.add('plan:end');
        }),
        dispatch: DispatchPolicy.onLane(router.commandLane),
      );
      final pushDuringPlan = router
          .pushRoute(TestRoute('after-plan'))
          .then((_) => order.add('push:done'));

      await Future<void>.delayed(Duration.zero);
      expect(order, ['plan:start']);
      expect(router.currentState.length, 1);

      planGate.complete();
      await Future.wait([planFuture, pushDuringPlan]);
      expect(order, ['plan:start', 'plan:end', 'push:done']);
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey('after-plan'),
      );

      // 2) afterLanes waits for an active async router command to commit.
      order.clear();
      IdentityKey? observedTopInAfterPlan;
      final activeRouter = router.addCompletable(
        _AwaitedPush(TestRoute('gated'), gate: gate),
      );
      final afterPlan = router.runPlan(
        CommandPlan<RouterState, RouterEvent>.branch((context) {
          observedTopInAfterPlan = context.currentState.currentRoute.key;
          order.add('after-lane:ran');
          return const CommandPlan.empty();
        }),
        dispatch: DispatchPolicy.afterLanes([router.commandLane]),
      );

      await Future<void>.delayed(Duration.zero);
      expect(order, isEmpty);

      gate.complete();
      await Future.wait([activeRouter, afterPlan]);
      expect(observedTopInAfterPlan, const ValueIdentityKey<String>('gated'));
      expect(order, ['after-lane:ran']);
    });

    test('CoordinationTemporalObserver verifies event_conservation and '
        'onUnstartedEventSettled across droppable, restartable, '
        'CancelGuardedRouterEvent, and dispose', () async {
      final violations = <Object>[];
      final gate = Completer<void>();
      final router = _UnstartedTrackingRouter(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand(<IdentityKey>[])],
      );
      final temporal = CoordinationTemporalObserver.attach(
        router,
        includeLiveness: true,
        onTemporalViolation: (v, _) => violations.add(v),
      );
      await router.init();

      final active = _AwaitedPush(TestRoute('active'), gate: gate);
      final activeFuture = router.addCompletable(active);
      // Dropped by RouterQueuePolicy.droppable while same type is active.
      await router.addCompletable(
        _AwaitedPush(TestRoute('dropped'), policy: RouterQueuePolicy.droppable),
      );
      // Superseded in queue by RouterQueuePolicy.restartable.
      final supersededFuture = router.pushRoute(TestRoute('stale'));
      final latestFuture = router.pushRoute(
        TestRoute('latest'),
        policy: RouterQueuePolicy.restartable,
      );
      // Cancelled before dequeue via CancelGuardedRouterEvent.
      final guard = CancelSource();
      addTearDown(guard.dispose);
      final guardedFuture = router.addCompletable(
        CancelGuardedRouterEvent(
          PushRouterEvent(TestRoute('guarded')),
          cancelToken: guard.token,
        ),
      );
      guard.cancel(const ExternalCancelReason('stale-scope'));

      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await Future.wait([
        activeFuture,
        supersededFuture,
        latestFuture,
        guardedFuture,
      ]);

      // Dispatched after dispose triggers UnstartedEventReason.inactive.
      await router.dispose();
      await router.pushRoute(TestRoute('post-dispose'));
      temporal.dispose();

      expect(router.unstartedReasons, [
        UnstartedEventReason.policyDropped,
        UnstartedEventReason.policyDropped,
        UnstartedEventReason.cancelled,
        UnstartedEventReason.inactive,
      ]);
      expect(violations, isEmpty);
    });

    test('single commandLane FIFO prevents runPlan from overtaking queued '
        'pushRoute', () async {
      final gate = Completer<void>();
      final order = <String>[];
      final router = RouterStateMachine(
        initialRoutes: [TestRoute('root')],
        extraCommands: [_GatedCommand(<IdentityKey>[])],
      );
      await router.init();
      addTearDown(router.dispose);

      final active = router.addCompletable(
        _AwaitedPush(TestRoute('active'), gate: gate),
      );
      final unlisten = router.state.listen((state) {
        if (state.currentRoute.key ==
            const ValueIdentityKey<String>('queued-push')) {
          order.add('push:queued');
        }
      });
      addTearDown(unlisten);
      final queuedPush = router.pushRoute(TestRoute('queued-push'));
      IdentityKey? topWhenPlanRan;
      final queuedPlan = router.runPlan(
        CommandPlan.awaitEffect<RouterState, RouterEvent, void>((context) {
          topWhenPlanRan = context.currentState.currentRoute.key;
          order.add('plan:queued');
        }),
        dispatch: DispatchPolicy.onLane(router.commandLane),
      );

      await Future<void>.delayed(Duration.zero);
      expect(order, isEmpty);

      gate.complete();
      await Future.wait([active, queuedPush, queuedPlan]);
      expect(order, ['push:queued', 'plan:queued']);
      expect(topWhenPlanRan, const ValueIdentityKey<String>('queued-push'));
    });

    test('CancelGuardedRouterEvent queued behind active runPlan cancels and '
        'settles before execution', () async {
      final planGate = Completer<void>();
      final guard = CancelSource();
      addTearDown(guard.dispose);
      final router = _UnstartedTrackingRouter(
        initialRoutes: [TestRoute('root')],
      );
      await router.init();
      addTearDown(router.dispose);

      final activePlan = router.runPlan(
        CommandPlan.awaitEffect<RouterState, RouterEvent, void>(
          (_) => planGate.future,
        ),
        dispatch: DispatchPolicy.onLane(router.commandLane),
      );
      await Future<void>.delayed(Duration.zero);

      final guarded = router.addCompletable(
        CancelGuardedRouterEvent(
          PushRouterEvent(TestRoute('cancelled-behind-plan')),
          cancelToken: guard.token,
        ),
      );
      guard.cancel(const ExternalCancelReason('scope-closed'));
      await guarded;

      expect(router.unstartedReasons, [UnstartedEventReason.cancelled]);
      expect(router.currentState.length, 1);

      planGate.complete();
      expect(await activePlan, PlanOutcome.completed);
      expect(router.currentState.length, 1);
    });

    test('CancelGuardedRouterEvent cancels an in-flight async custom command '
        'cooperatively', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      final cancelledObserved = Completer<void>();
      final guard = CancelSource();
      addTearDown(guard.dispose);
      final router = RouterStateMachine(
        initialRoutes: [TestRoute('root')],
        extraCommands: [
          _CancellableAsyncCommand(
            gate: gate,
            started: started,
            onCancelled: () {
              if (!cancelledObserved.isCompleted) cancelledObserved.complete();
            },
          ),
        ],
      );
      await router.init();
      addTearDown(router.dispose);

      final future = router.addCompletable(
        CancelGuardedRouterEvent(
          _AwaitedPush(TestRoute('inflight'), gate: gate),
          cancelToken: guard.token,
        ),
      );
      await started.future;
      guard.cancel(const ExternalCancelReason('abort-inflight'));
      await cancelledObserved.future;
      gate.complete();
      await future;

      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
      ]);
    });
  });
}

final class _PlanPushRouterEvent extends RouterEvent {
  const _PlanPushRouterEvent(this.route);
  final NavigationRoute route;
}

final class _OopRouter extends RouterStateMachine {
  _OopRouter({required super.initialRoutes, super.stateEmitter}) {
    on(
      _InterceptingPushRouterCommand(this),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
    onPlan<_PlanPushRouterEvent>(
      (event) => CommandPlan.dispatch(PushRouterEvent(event.route)),
      dispatch: DispatchPolicy.onLane(commandLane),
    );
  }

  final interceptedPushes = <IdentityKey>[];
}

final class _InterceptingPushRouterCommand
    extends Command<RouterState, PushRouterEvent> {
  const _InterceptingPushRouterCommand(this.owner);
  final _OopRouter owner;

  @override
  Type get eventType => PushRouterEvent;

  @override
  void execute(CommandContext<RouterState, PushRouterEvent> context) {
    owner.interceptedPushes.add(context.event.route.key);
    owner.applyDefaultRouterEvent(context);
  }
}

final class _UnstartedTrackingRouter extends RouterStateMachine {
  _UnstartedTrackingRouter({required super.initialRoutes, super.extraCommands});

  final unstartedReasons = <UnstartedEventReason>[];

  @override
  void onUnstartedEventSettled(RouterEvent event, UnstartedEventReason reason) {
    unstartedReasons.add(reason);
  }
}

final class _CancellableAsyncCommand
    extends Command<RouterState, _AwaitedPush> {
  const _CancellableAsyncCommand({
    required this.gate,
    required this.started,
    required this.onCancelled,
  });

  final Completer<void> gate;
  final Completer<void> started;
  final VoidCallback onCancelled;

  @override
  Type get eventType => _AwaitedPush;

  @override
  Future<void> execute(
    CommandContext<RouterState, _AwaitedPush> context,
  ) async {
    started.complete();
    final detach = context.cancelToken.addListener(onCancelled);
    try {
      await gate.future;
      if (context.cancelToken.isCancelled) return;
      context.emit(
        RouterState(
          stack: [...context.currentState.stack, context.event.route],
        ),
      );
    } finally {
      detach();
    }
  }
}
