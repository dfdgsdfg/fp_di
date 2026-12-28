import 'dart:async';

import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

import 'router_overlay_mediator_test.dart' show TestAppRoute;

final class _FlowEvent with CompletableEventMixin {
  _FlowEvent(this.tag);
  final String tag;
}

final class _FlowMachine extends CommandStateMachine<String, Object> {
  _FlowMachine({OverlayNavigator? navigator}) : super(initialState: 'idle') {
    if (navigator != null) {
      registerCapability<OverlayNavigator>(navigator);
    }
    on(_RecordCmd(log));
  }

  final log = <String>[];
  final errors = <Object>[];

  @override
  void onError(Object error, StackTrace stackTrace) {
    errors.add(error);
  }
}

final class _RecordCmd extends Command<String, _FlowEvent> {
  _RecordCmd(this.log);
  final List<String> log;

  @override
  Type get eventType => _FlowEvent;

  @override
  void execute(CommandContext<String, _FlowEvent> context) {
    log.add(context.event.tag);
    context.emit(context.event.tag);
  }
}

final class _StubPageTarget implements PageOverlayTarget {
  final pushed = <PageOverlayRoute<dynamic>>[];
  final popped = <IdentityKey>[];
  @override
  bool isAlive = true;

  @override
  void pushPageOverlay(PageOverlayRoute<dynamic> route) {
    pushed.add(route);
  }

  @override
  void popPageOverlay(IdentityKey key, [Object? result]) {
    popped.add(key);
    for (final route in List<PageOverlayRoute<dynamic>>.of(pushed)) {
      if (route.key == key) {
        pushed.remove(route);
        route.onDismiss(result);
      }
    }
  }

  @override
  void popPageOverlaysByPrefix(IdentityKey prefix) {}

  @override
  void popAllPageOverlays() {
    for (final route in List<PageOverlayRoute<dynamic>>.of(pushed)) {
      route.onDismiss(null);
    }
    pushed.clear();
  }
}

IdentityKey _k(String id) => ValueIdentityKey<String>(id);

OverlayRoute<bool> _dialog(String id) => DialogOverlayRoute<bool>(
  key: _k(id),
  builder: (_) => const SizedBox.shrink(),
);

PageOverlayRoute<String> _pageDialog(String id) => PageOverlayRoute<String>(
  key: _k(id),
  builder: (_) => const SizedBox.shrink(),
);

void main() {
  group('V-T-SM-ORD-006 OverlayPlanSteps & OverlayScheduler.cancel', () {
    test('show works with explicit navigator, capability lookup, and fails '
        'when missing', () async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();

      // Missing navigator fails with StateError.
      final unprovided = _FlowMachine();
      await unprovided.init();
      final missingOutcome = await unprovided.runPlan(
        OverlayPlanSteps.show<String, Object, bool>(
          buildRoute: (_) => _dialog('missing'),
        ),
      );
      expect(missingOutcome, PlanOutcome.failed);
      expect(unprovided.errors.single, isA<StateError>());
      await unprovided.dispose();

      // Capability lookup forwards dismissal result to next step.
      final withCap = _FlowMachine(navigator: nav);
      await withCap.init();
      late OverlayRoute<bool> shownCap;
      final capFuture = withCap.runPlan(
        OverlayPlanSteps.show<String, Object, bool>(
          buildRoute: (_) => shownCap = _dialog('cap'),
          next: (result, _) => CommandPlan.dispatch(_FlowEvent('cap:$result')),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(nav.currentState.stack.single.key, _k('cap'));
      await nav.pop(shownCap.key, true);
      expect(await capFuture, PlanOutcome.completed);
      expect(withCap.log, ['cap:true']);

      // Explicit navigator works identically.
      late OverlayRoute<bool> shownExplicit;
      final explicitFuture = withCap.runPlan(
        OverlayPlanSteps.show<String, Object, bool>(
          navigator: nav,
          buildRoute: (_) => shownExplicit = _dialog('explicit'),
          next: (result, _) =>
              CommandPlan.dispatch(_FlowEvent('explicit:$result')),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await nav.pop(shownExplicit.key, false);
      expect(await explicitFuture, PlanOutcome.completed);
      expect(withCap.log, ['cap:true', 'explicit:false']);

      await withCap.dispose();
      await nav.dispose();
    });

    test('show cancels mid-display on CancelToken and dispose, skipping tail '
        'steps', () async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      final machine = _FlowMachine(navigator: nav);
      await machine.init();
      final cancel = CancelSource();

      late OverlayRoute<bool> route;
      final runFuture = machine.runPlan(
        OverlayPlanSteps.show<String, Object, bool>(
          buildRoute: (_) => route = _dialog('cancel-me'),
          next: (_, _) => CommandPlan.dispatch(_FlowEvent('tail')),
        ),
        cancelToken: cancel.token,
      );
      await Future<void>.delayed(Duration.zero);
      expect(nav.currentState.stack, hasLength(1));

      cancel.cancel(const ExternalCancelReason('abort'));
      expect(await runFuture, PlanOutcome.cancelled);
      await Future<void>.delayed(Duration.zero);
      expect(route.isDismissed, isTrue);
      expect(nav.currentState.stack, isEmpty);
      expect(machine.log, isEmpty);

      // Dispose cancels active overlay step too.
      late OverlayRoute<bool> disposeRoute;
      final disposeRun = machine.runPlan(
        OverlayPlanSteps.show<String, Object, bool>(
          buildRoute: (_) => disposeRoute = _dialog('on-dispose'),
          next: (_, _) => CommandPlan.dispatch(_FlowEvent('tail2')),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await machine.dispose();
      expect(await disposeRun, PlanOutcome.cancelled);
      expect(disposeRoute.isDismissed, isTrue);
      expect(machine.log, isEmpty);

      await nav.dispose();
    });

    test(
      'schedule cancels pending entries with zero promotion flicker and falls '
      'back to pop when active',
      () async {
        final router = RouterStateMachine(
          initialRoutes: [TestAppRoute('home')],
        );
        await router.init();
        final nav = OverlayNavigatorStateMachine();
        await nav.init();
        final scheduler = PriorityOverlayScheduler();
        final mediator = RouterOverlayMediator(
          router: router,
          overlayNavigator: nav,
          scheduler: scheduler,
        )..initialize();
        final machine = _FlowMachine(navigator: nav);
        await machine.init();

        final pushedKeys = <IdentityKey>[];
        final unlisten = nav.state.listen((state) {
          for (final route in state.stack) {
            if (!pushedKeys.contains(route.key)) {
              pushedKeys.add(route.key);
            }
          }
        });

        // Hold active overlay #1.
        final activeEntry = AppOverlaySchedulerRoute(_dialog('active-1'));
        scheduler.enqueue(activeEntry);
        await Future<void>.delayed(Duration.zero);
        expect(scheduler.currentState.active, same(activeEntry));

        // Schedule #2 (pending) and cancel it before promotion.
        final cancelPending = CancelSource();
        late OverlayRoute<bool> pendingRoute;
        final pendingFuture = machine.runPlan(
          OverlayPlanSteps.schedule<String, Object, bool>(
            scheduler: scheduler,
            buildEntry: (_) =>
                AppOverlaySchedulerRoute(pendingRoute = _dialog('pending-2')),
            extractRoute: (entry) => entry.route as OverlayRoute<bool>,
            next: (_, _) => CommandPlan.dispatch(_FlowEvent('never')),
          ),
          cancelToken: cancelPending.token,
        );
        await Future<void>.delayed(Duration.zero);
        expect(scheduler.currentState.pendingCount, 1);

        cancelPending.cancel(const ExternalCancelReason('skip-pending'));
        expect(await pendingFuture, PlanOutcome.cancelled);
        expect(pendingRoute.isDismissed, isTrue);
        expect(scheduler.currentState.pendingCount, 0);
        expect(pushedKeys, [_k('active-1')]);

        // Cancel active app entry after enqueuing #3 -> falls back to nav.pop
        // and promotes #3 cleanly.
        final thirdEntry = AppOverlaySchedulerRoute(_dialog('next-3'));
        final cancelActive = CancelSource();
        late OverlayRoute<bool> activePlanRoute;
        final activePlanFuture = machine.runPlan(
          OverlayPlanSteps.schedule<String, Object, bool>(
            scheduler: scheduler,
            buildEntry: (_) => AppOverlaySchedulerRoute(
              activePlanRoute = _dialog('active-plan'),
            ),
            extractRoute: (entry) => entry.route as OverlayRoute<bool>,
          ),
          cancelToken: cancelActive.token,
        );
        await Future<void>.delayed(Duration.zero);
        scheduler.enqueue(thirdEntry);
        await nav.pop(activeEntry.route.key);
        await Future<void>.delayed(Duration.zero);
        expect(scheduler.currentState.active?.route, same(activePlanRoute));

        cancelActive.cancel(const ExternalCancelReason('cancel-active'));
        expect(await activePlanFuture, PlanOutcome.cancelled);
        await Future<void>.delayed(Duration.zero);
        expect(activePlanRoute.isDismissed, isTrue);
        expect(scheduler.currentState.active, same(thirdEntry));

        // PageOverlaySchedulerRoute active cancel falls back to
        // target.popPageOverlay.
        final pageTarget = _StubPageTarget();
        mediator.registerPageTarget(pageTarget);
        final pageCancel = CancelSource();
        late PageOverlayRoute<String> pageRoute;
        final pageFuture = machine.runPlan(
          OverlayPlanSteps.schedule<String, Object, String>(
            scheduler: scheduler,
            buildEntry: (_) => PageOverlaySchedulerRoute(
              target: pageTarget,
              route: pageRoute = _pageDialog('page-1'),
            ),
            extractRoute: (entry) => entry.route as OverlayRoute<String>,
          ),
          cancelToken: pageCancel.token,
        );
        await nav.pop(thirdEntry.route.key);
        await Future<void>.delayed(Duration.zero);
        expect(pageTarget.pushed, contains(pageRoute));
        pageCancel.cancel(const ExternalCancelReason('cancel-page'));
        expect(await pageFuture, PlanOutcome.cancelled);
        expect(pageTarget.popped, contains(pageRoute.key));
        expect(pageRoute.isDismissed, isTrue);

        unlisten();
        mediator.dispose();
        scheduler.dispose();
        await machine.dispose();
        await nav.dispose();
        await router.dispose();
      },
    );

    test('constructed plan is stateless and reusable across runs', () async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      final machine = _FlowMachine(navigator: nav);
      await machine.init();
      var seq = 0;
      final routes = <OverlayRoute<bool>>[];
      final reusable = OverlayPlanSteps.show<String, Object, bool>(
        buildRoute: (_) {
          final route = _dialog('reuse-${++seq}');
          routes.add(route);
          return route;
        },
        next: (result, _) => CommandPlan.dispatch(_FlowEvent('r$seq:$result')),
      );

      final f1 = machine.runPlan(reusable);
      await Future<void>.delayed(Duration.zero);
      await nav.pop(routes[0].key, true);
      expect(await f1, PlanOutcome.completed);

      final f2 = machine.runPlan(reusable);
      await Future<void>.delayed(Duration.zero);
      await nav.pop(routes[1].key, false);
      expect(await f2, PlanOutcome.completed);

      expect(routes.map((r) => r.key), [_k('reuse-1'), _k('reuse-2')]);
      expect(machine.log, ['r1:true', 'r2:false']);

      await machine.dispose();
      await nav.dispose();
    });

    test('show and schedule onCancel withdraw exact route from origin '
        'navigator across OverlayNavigatorProxy switches without popping '
        'same-key routes on the new navigator', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final navA = OverlayNavigatorStateMachine();
      final navB = OverlayNavigatorStateMachine();
      await router.init();
      await navA.init();
      await navB.init();
      final switching = OverlayNavigatorProxy(initialNavigator: navA);
      final scheduler = PriorityOverlayScheduler();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: switching,
        scheduler: scheduler,
        dropActiveSchedulerOverlayOnNavigatorSwitch: false,
      )..initialize();
      final machine = _FlowMachine(navigator: switching);
      await machine.init();
      addTearDown(() async {
        mediator.dispose();
        scheduler.dispose();
        await machine.dispose();
        await switching.dispose();
        await navA.dispose();
        await navB.dispose();
        await router.dispose();
      });

      final captured = await TemporalTestZone.capture(() async {
        final observer = CoordinationTemporalObserver.attach(machine);
        addTearDown(observer.dispose);

        // 1. OverlayPlanSteps.show across switchNavigator: same-key modal on
        // navB must NOT be popped when plan on navA cancels.
        final cancelShow = CancelSource();
        late OverlayRoute<bool> routeOnA;
        final showFuture = machine.runPlan(
          OverlayPlanSteps.show<String, Object, bool>(
            buildRoute: (_) => routeOnA = _dialog('shared-key'),
            next: (_, _) => CommandPlan.dispatch(_FlowEvent('show-tail')),
          ),
          cancelToken: cancelShow.token,
        );
        await Future<void>.value();
        expect(navA.currentState.stack, [routeOnA]);

        switching.switchNavigator(navB);
        final routeOnB = _dialog('shared-key');
        await navB.push(routeOnB);
        expect(navB.currentState.stack, [routeOnB]);

        cancelShow.cancel(const ExternalCancelReason('abort-a'));
        expect(await showFuture, PlanOutcome.cancelled);
        await Future<void>.value();
        expect(routeOnA.isDismissed, isTrue);
        expect(navA.currentState.stack, isEmpty);
        expect(routeOnB.isDismissed, isFalse);
        expect(navB.currentState.stack, [routeOnB]);

        await navB.pop(routeOnB.key);
        switching.switchNavigator(navA);

        // 2. OverlayPlanSteps.schedule across switchNavigator (opt-out
        // retention): cancelling active entry withdraws from origin navA via
        // removeWhere and promotes next queued entry onto navB.
        final cancelSched = CancelSource();
        late OverlayRoute<bool> schedA;
        final schedB = _dialog('next-on-b');
        final schedFuture = machine.runPlan(
          OverlayPlanSteps.schedule<String, Object, bool>(
            scheduler: scheduler,
            buildEntry: (_) =>
                AppOverlaySchedulerRoute(schedA = _dialog('shared-sched')),
            extractRoute: (e) => e.route as OverlayRoute<bool>,
          ),
          cancelToken: cancelSched.token,
        );
        await Future<void>.value();
        scheduler.enqueue(AppOverlaySchedulerRoute(schedB));
        expect(navA.currentState.stack, [schedA]);

        switching.switchNavigator(navB);
        final unrelatedOnB = _dialog('shared-sched');
        await navB.push(unrelatedOnB);

        cancelSched.cancel(const ExternalCancelReason('abort-sched-a'));
        expect(await schedFuture, PlanOutcome.cancelled);
        await Future<void>.value();
        expect(schedA.isDismissed, isTrue);
        expect(navA.currentState.stack, isEmpty);
        expect(unrelatedOnB.isDismissed, isFalse);
        expect(navB.currentState.stack, containsAll([unrelatedOnB, schedB]));
      });
      expect(captured, isEmpty);
    });

    test('OverlayNavigatorProxy settles DelegatableEvent inner '
        'CompletableEvent when disposed', () async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      final switching = OverlayNavigatorProxy(initialNavigator: nav);
      await switching.dispose();
      await nav.dispose();

      final inner = _CompletableOverlayEvent();
      final wrapped = _DelegatedOverlayEvent(inner);
      switching.add(wrapped);
      expect(inner.completer.isCompleted, isTrue);

      final pushInner = PushOverlayEvent(_dialog('wrapped-push'));
      switching.add(_DelegatedOverlayEvent(pushInner));
      expect(pushInner.route.isDismissed, isTrue);
    });

    test('OverlayPlanSteps.scheduleApp / schedulePage eliminate extractRoute '
        'duplication and schedule rejects mismatched extractRoute', () async {
      final router = RouterStateMachine(initialRoutes: [TestAppRoute('home')]);
      final nav = OverlayNavigatorStateMachine();
      final page = PageOverlayStateMachine();
      final scheduler = PriorityOverlayScheduler();
      await router.init();
      await nav.init();
      await page.init();
      final mediator =
          RouterOverlayMediator(
              router: router,
              overlayNavigator: nav,
              scheduler: scheduler,
            )
            ..registerPageTarget(page)
            ..initialize();
      final machine = _FlowMachine(navigator: nav);
      await machine.init();
      addTearDown(() async {
        await machine.dispose();
        mediator.dispose();
        scheduler.dispose();
        await page.dispose();
        await nav.dispose();
        await router.dispose();
      });

      late OverlayRoute<bool> appRoute;
      final appFuture = machine.runPlan(
        OverlayPlanSteps.scheduleApp<String, Object, bool>(
          scheduler: scheduler,
          buildRoute: (_) => appRoute = _dialog('app-convenience'),
          next: (accepted, _) => CommandPlan.dispatch(
            _FlowEvent('app:${accepted == true ? "ok" : "no"}'),
          ),
        ),
      );
      await Future<void>.value();
      expect(nav.currentState.stack, [appRoute]);
      await nav.pop(appRoute.key, true);
      expect(await appFuture, PlanOutcome.completed);
      expect(machine.state.value, 'app:ok');

      late PageOverlayRoute<String> tipRoute;
      final pageFuture = machine.runPlan(
        OverlayPlanSteps.schedulePage<String, Object, String>(
          scheduler: scheduler,
          target: page,
          buildRoute: (_) => tipRoute = PageOverlayRoute<String>(
            key: _k('page-convenience'),
            builder: (_) => const SizedBox.shrink(),
          ),
          next: (res, _) => CommandPlan.dispatch(_FlowEvent('page:$res')),
        ),
      );
      await Future<void>.value();
      expect(page.state.value.stack, [tipRoute]);
      page.popPageOverlay(tipRoute.key, 'done');
      expect(await pageFuture, PlanOutcome.completed);
      expect(machine.state.value, 'page:done');

      final other = _dialog('other-route');
      final mismatchOutcome = await machine.runPlan(
        OverlayPlanSteps.schedule<String, Object, bool>(
          scheduler: scheduler,
          buildEntry: (_) => AppOverlaySchedulerRoute(_dialog('entry-route')),
          extractRoute: (_) => other,
        ),
      );
      expect(mismatchOutcome, PlanOutcome.failed);
      other.onDismiss(null);
    });

    test('OverlayPlanSteps.show cancelled while PushOverlayEvent is queued '
        'behind an async extra command leaves no zombie route', () async {
      final gate = Completer<void>();
      final nav = OverlayNavigatorStateMachine(
        extraCommands: [_BlockingOverlayCommand(gate)],
      );
      await nav.init();
      final machine = _FlowMachine(navigator: nav);
      await machine.init();
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        await machine.dispose();
        await nav.dispose();
      });

      // Block the navigator queue with an async extra command.
      nav.add(const _BlockingOverlayEvent());
      await Future<void>.value();

      final cancel = CancelSource();
      late OverlayRoute<bool> route;
      final showFuture = machine.runPlan(
        OverlayPlanSteps.show<String, Object, bool>(
          buildRoute: (_) => route = _dialog('queued-then-cancelled'),
        ),
        cancelToken: cancel.token,
      );
      await Future<void>.value();

      // Cancel while PushOverlayEvent(route) is still queued behind the gate.
      cancel.cancel(const ExternalCancelReason('cancel-before-push-runs'));
      expect(await showFuture, PlanOutcome.cancelled);
      expect(route.isDismissed, isTrue);

      // Release the blocking command so the queued PushOverlayEvent runs.
      gate.complete();
      await Future<void>.value();
      await Future<void>.value();

      // Guard prevents the already-dismissed route from entering the stack.
      expect(nav.currentState.stack, isEmpty);
    });
  });
}

final class _BlockingOverlayEvent extends OverlayNavigatorEvent {
  const _BlockingOverlayEvent();
}

final class _BlockingOverlayCommand
    extends Command<OverlayNavigatorState, _BlockingOverlayEvent> {
  _BlockingOverlayCommand(this.gate);

  final Completer<void> gate;

  @override
  Type get eventType => _BlockingOverlayEvent;

  @override
  Future<void> execute(
    CommandContext<OverlayNavigatorState, _BlockingOverlayEvent> context,
  ) => gate.future;
}

final class _CompletableOverlayEvent extends OverlayNavigatorEvent
    with CompletableEventMixin {
  _CompletableOverlayEvent();
}

final class _DelegatedOverlayEvent extends OverlayNavigatorEvent
    implements DelegatableEvent<Object> {
  const _DelegatedOverlayEvent(this.event);

  @override
  final Object event;
}
