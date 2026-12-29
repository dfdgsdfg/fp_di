import 'dart:async';

import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart' hide OverlayRoute;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

final class _Route extends NavigationRoute {
  _Route(this.name) : path = (PatternPath.root / name).toCanonical();

  final String name;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    child: Text(name),
  );
}

DialogOverlayRoute<String> _dialog(
  String id, {
  Set<PatternPath<Object?>>? allowedRoutes,
  int priority = 0,
}) => DialogOverlayRoute<String>(
  key: ValueIdentityKey<String>(id),
  allowedRoutes: allowedRoutes,
  priority: priority,
  builder: (_) => Text('dialog:$id'),
);

PageOverlayRoute<String> _pageOverlay(String id) => PageOverlayRoute<String>(
  key: ValueIdentityKey<String>(id),
  builder: (_) => Text('page:$id'),
);

final class _SchedulePlanEvent {
  const _SchedulePlanEvent();
}

final class _SchedulePlanVm
    extends CommandStateMachine<int, _SchedulePlanEvent> {
  _SchedulePlanVm(
    PriorityOverlayScheduler scheduler,
    OverlayNavigator navigator,
    OverlayRoute<String> route,
  ) : super(initialState: 0) {
    onPlan<_SchedulePlanEvent>(
      (_) => OverlayPlanSteps.scheduleApp<int, _SchedulePlanEvent, String>(
        scheduler: scheduler,
        navigator: navigator,
        buildRoute: (_) => route,
      ),
    );
  }
}

void main() {
  group('Adversarial overlay, scheduler, and mediator regressions', () {
    test(
      'H3 & CRIT-04: hidden allowedRoutes overlays never stall scheduler '
      'across route changes or same-route enqueue, and cause zero page flicker',
      () async {
        final homePath = PatternPath.root / 'home';
        final cartPath = PatternPath.root / 'cart';
        final promoPath = PatternPath.root / 'promo';

        final router = RouterStateMachine(initialRoutes: [_Route('home')]);
        final nav = OverlayNavigatorStateMachine();
        final pageTarget = PageOverlayStateMachine();
        final scheduler = PriorityOverlayScheduler();
        await router.init();
        await nav.init();
        await pageTarget.init();

        var pagePushCount = 0;
        final unlistenPage = pageTarget.state.listen((s) {
          if (s.stack.isNotEmpty) pagePushCount++;
        });

        final mediator = RouterOverlayMediator(
          router: router,
          overlayNavigator: nav,
          scheduler: scheduler,
        )..initialize();

        mediator.registerPageTarget(pageTarget);

        // Scenario A + flicker check: h1 (active), h2 (pending, /home only),
        // pageEntry (pending, page target), and globalNotice (pending, all).
        final h1 = _dialog('h1', allowedRoutes: {homePath});
        final h2 = _dialog('h2', allowedRoutes: {homePath});
        final pageEntry = _pageOverlay('p1');
        final globalNotice = _dialog('session-expired');

        scheduler.enqueue(AppOverlaySchedulerRoute(h1, priority: 0));
        scheduler.enqueue(AppOverlaySchedulerRoute(h2, priority: 1));
        scheduler.enqueue(
          PageOverlaySchedulerRoute(
            target: pageTarget,
            route: pageEntry,
            priority: 2,
          ),
        );
        scheduler.enqueue(AppOverlaySchedulerRoute(globalNotice, priority: 3));
        expect(scheduler.currentState.active?.route, same(h1));

        // Navigate /home -> /cart: h1, h2, and pageEntry drop atomically;
        // globalNotice promotes immediately without page flicker.
        await router.pushRoute(_Route('cart'));
        expect(h1.isDismissed, isTrue);
        expect(h2.isDismissed, isTrue);
        expect(pageEntry.isDismissed, isTrue);
        expect(pagePushCount, 0);
        expect(scheduler.currentState.active?.route, same(globalNotice));
        expect(nav.currentState.paintStack, [globalNotice]);

        // Clear globalNotice before testing Scenario B (no route change).
        await nav.pop(globalNotice.key, 'ok');
        await Future<void>.delayed(Duration.zero);
        expect(scheduler.currentState.active, isNull);

        // Scenario B: on /cart, enqueue /promo-only dialog, then critical.
        // Promo stays pending and does NOT stall critical.
        final promo = _dialog('promo', allowedRoutes: {promoPath});
        final critical = _dialog('critical');
        scheduler.enqueue(AppOverlaySchedulerRoute(promo, priority: 0));
        expect(scheduler.currentState.active, isNull);
        expect(scheduler.currentState.pendingCount, 1);

        scheduler.enqueue(AppOverlaySchedulerRoute(critical, priority: -100));
        expect(scheduler.currentState.active?.route, same(critical));
        expect(nav.currentState.paintStack, [critical]);

        // Dismiss critical, navigate to /promo -> promo becomes eligible!
        await nav.pop(critical.key);
        await Future<void>.delayed(Duration.zero);
        expect(scheduler.currentState.active, isNull);
        await router.pushRoute(_Route('promo'));
        expect(scheduler.currentState.active?.route, same(promo));
        expect(nav.currentState.paintStack, [promo]);

        // Clean up.
        unlistenPage();
        mediator.dispose();
        scheduler.dispose();
        await pageTarget.dispose();
        await nav.dispose();
        await router.dispose();
        expect(cartPath, isNotNull);
      },
    );

    test(
      'M7: immediately re-enqueuing same key after sync pop promotes cleanly',
      () async {
        final router = RouterStateMachine(initialRoutes: [_Route('home')]);
        final nav = OverlayNavigatorStateMachine();
        final scheduler = PriorityOverlayScheduler();
        await router.init();
        await nav.init();
        final mediator = RouterOverlayMediator(
          router: router,
          overlayNavigator: nav,
          scheduler: scheduler,
        )..initialize();

        final retry1 = _dialog('retry');
        scheduler.enqueue(AppOverlaySchedulerRoute(retry1));
        expect(nav.currentState.paintStack, [retry1]);

        // Synchronously pop retry1 and immediately enqueue retry2 with same key
        // before the microtask notifyActiveDismissed runs.
        nav.add(PopOverlayEvent(key: retry1.key, result: 'again'));
        expect(retry1.isDismissed, isTrue);

        final retry2 = _dialog('retry');
        scheduler.enqueue(AppOverlaySchedulerRoute(retry2));
        expect(retry2.isDismissed, isFalse);

        await Future<void>.delayed(Duration.zero);
        expect(scheduler.currentState.active?.route, same(retry2));
        expect(nav.currentState.paintStack, [retry2]);

        mediator.dispose();
        scheduler.dispose();
        await nav.dispose();
        await router.dispose();
      },
    );

    testWidgets(
      'CRIT-03 & M8: externally disposing active inner navigator behind '
      'OverlayNavigatorProxy clears modal barrier and never hijacks back',
      (tester) async {
        final router = RouterStateMachine(initialRoutes: [_Route('home')]);
        final sessionNav = OverlayNavigatorStateMachine();
        await router.init();
        await sessionNav.init();

        final proxy = OverlayNavigatorProxy(initialNavigator: sessionNav);
        final mediator = RouterOverlayMediator(
          router: router,
          overlayNavigator: proxy,
        )..initialize();

        var buttonTaps = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: OverlayHostView(
              overlayNavigator: proxy,
              child: Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => buttonTaps++,
                    child: const Text('TapMe'),
                  ),
                ),
              ),
            ),
          ),
        );

        final modal = _dialog('blocking');
        await proxy.push(modal);
        await tester.pumpAndSettle();
        expect(find.text('dialog:blocking'), findsOneWidget);
        expect(mediator.snapshot.overlayStackLength, 1);

        // Dispose sessionNav externally BEFORE switching or disposing proxy.
        await sessionNav.dispose();
        await tester.pumpAndSettle();

        expect(find.text('dialog:blocking'), findsNothing);
        expect(mediator.snapshot.overlayStackLength, 0);
        expect(await mediator.handleSystemBack(), isFalse);

        await tester.tap(find.text('TapMe'));
        await tester.pump();
        expect(buttonTaps, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        mediator.dispose();
        await proxy.dispose();
        await router.dispose();
      },
    );

    test('M9: covered PageOverlayTarget with isVisible defers page overlay '
        'without blocking app critical overlay', () async {
      final router = RouterStateMachine(initialRoutes: [_Route('home')]);
      final nav = OverlayNavigatorStateMachine();
      final pageTarget = PageOverlayStateMachine();
      final scheduler = PriorityOverlayScheduler();
      await router.init();
      await nav.init();
      await pageTarget.init();

      var homeVisible = false;
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
        scheduler: scheduler,
        dropPendingPageOverlaysOnRouteChange: false,
      )..initialize();

      mediator.registerPageTarget(pageTarget, isVisible: () => homeVisible);

      final coach = _pageOverlay('coach');
      final critical = _dialog('critical');
      scheduler.enqueue(
        PageOverlaySchedulerRoute(target: pageTarget, route: coach),
      );
      expect(scheduler.currentState.active, isNull);
      expect(pageTarget.state.value.stack, isEmpty);

      scheduler.enqueue(AppOverlaySchedulerRoute(critical));
      expect(scheduler.currentState.active?.route, same(critical));
      expect(nav.currentState.paintStack, [critical]);

      await nav.pop(critical.key);
      await Future<void>.delayed(Duration.zero);
      expect(scheduler.currentState.active, isNull);

      // Once home becomes visible again and route returns, coach promotes.
      homeVisible = true;
      await router.pushRoute(_Route('detail'));
      expect(scheduler.currentState.active?.route, same(coach));
      expect(pageTarget.state.value.stack, [coach]);

      mediator.dispose();
      scheduler.dispose();
      await pageTarget.dispose();
      await nav.dispose();
      await router.dispose();
    });

    test('M11: failed RouterOverlayMediator.initialize rolls back and succeeds '
        'on retry once overlayNavigator is initialized', () async {
      final router = RouterStateMachine(initialRoutes: [_Route('home')]);
      final nav = OverlayNavigatorStateMachine();
      await router.init();

      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: nav,
      );

      // Fails because nav.init() was not called yet.
      expect(mediator.initialize, throwsStateError);
      expect(mediator.snapshot.isInitialized, isFalse);
      expect(router.onSystemBack, isNull);

      await nav.init();
      mediator.initialize();
      expect(mediator.snapshot.isInitialized, isTrue);
      expect(router.onSystemBack, isNotNull);
      expect(mediator.snapshot.currentPatternPath, PatternPath.root / 'home');

      mediator.dispose();
      await nav.dispose();
      await router.dispose();
    });

    test(
      'HIGH-01 & L2: RouterOverlayMediator.dispose clears onSystemBack from '
      'RouterProxy even when inner router also has an onSystemBack handler',
      () async {
        final inner = RouterStateMachine(initialRoutes: [_Route('home')]);
        await inner.init();
        inner.onSystemBack = () async => false;
        final proxy = RouterProxy(initialRouter: inner);
        final nav = OverlayNavigatorStateMachine();
        await nav.init();

        final mediator = RouterOverlayMediator(
          router: proxy,
          overlayNavigator: nav,
        )..initialize();
        expect(identical(proxy.onSystemBack, inner.onSystemBack), isFalse);

        mediator.dispose();
        expect(identical(proxy.onSystemBack, inner.onSystemBack), isTrue);

        await nav.dispose();
        await proxy.dispose();
        await inner.dispose();
      },
    );

    test('HIGH-06 & MED-05: nested OverlayNavigatorProxy disposes inner proxy '
        'and fromSignal emits once cleanly on switch', () async {
      final navA = OverlayNavigatorStateMachine();
      final navB = OverlayNavigatorStateMachine();
      await navA.init();
      await navB.init();
      await navA.setCurrentPatternPath(PatternPath.root / 'clubs');

      final inner = OverlayNavigatorProxy(
        initialNavigator: navA,
        disposeActiveOnDispose: true,
      );
      final outer = OverlayNavigatorProxy(
        initialNavigator: inner,
        disposeActiveOnDispose: true,
      );
      await outer.dispose();
      expect(outer.isDisposed, isTrue);
      expect(inner.isDisposed, isTrue);
      expect(navA.isDisposed, isTrue);

      // fromSignal single-emit check on path sync.
      final nav1 = OverlayNavigatorStateMachine();
      final nav2 = OverlayNavigatorStateMachine();
      await nav1.init();
      await nav2.init();
      await nav1.setCurrentPatternPath(PatternPath.root / 'clubs');
      await nav2.setCurrentPatternPath(PatternPath.root / 'login');

      final sig = MutableSignal<OverlayNavigator>(nav1);
      final sigProxy = OverlayNavigatorProxy.fromSignal(sig);
      var emitCount = 0;
      final unlisten = sigProxy.state.listen((_) => emitCount++);
      sig.value = nav2;
      await Future<void>.delayed(Duration.zero);
      expect(emitCount, 1);
      expect(
        sigProxy.currentState.currentPatternPath,
        PatternPath.root / 'clubs',
      );

      unlisten();
      await sigProxy.dispose();
      sig.dispose();
      await nav1.dispose();
      await nav2.dispose();
      await navB.dispose();
    });

    test('MED-04: removeWhere throwing predicate keeps scheduler state intact, '
        'dismissed pending is skipped, and OverlayPlanSteps.schedule cleans '
        'navigator stack even without mediator', () async {
      final scheduler = PriorityOverlayScheduler();
      final r1 = _dialog('r1');
      final r2 = _dialog('r2');
      final r3 = _dialog('r3');
      scheduler.enqueue(AppOverlaySchedulerRoute(r1));
      scheduler.enqueue(AppOverlaySchedulerRoute(r2));
      scheduler.enqueue(AppOverlaySchedulerRoute(r3));

      // Throwing predicate during removeWhere must not corrupt _active.
      expect(
        () => scheduler.removeWhere((entry) {
          if (identical(entry.route, r2)) {
            throw StateError('predicate-boom');
          }
          return identical(entry.route, r1);
        }, includeActive: true),
        throwsStateError,
      );
      expect(scheduler.currentState.active?.route, same(r1));
      expect(r1.isDismissed, isFalse);

      // Externally dismissed pending r2 is skipped on promotion.
      r2.onDismiss(null);
      scheduler.notifyActiveDismissed();
      expect(scheduler.currentState.active?.route, same(r3));
      scheduler.dispose();

      // OverlayPlanSteps.schedule cancel without mediator still pops route.
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      final standaloneScheduler = PriorityOverlayScheduler();
      final route = _dialog('plan-dialog');
      final vm = _SchedulePlanVm(standaloneScheduler, nav, route);
      await vm.init();

      vm.add(const _SchedulePlanEvent());
      await Future<void>.delayed(Duration.zero);
      // Simulate external push onto nav without a mediator.
      await nav.push(route);
      expect(nav.currentState.stack, [route]);

      await vm.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(route.isDismissed, isTrue);
      expect(nav.currentState.stack, isEmpty);

      standaloneScheduler.dispose();
      await nav.dispose();
    });

    testWidgets('M10: keyboard Enter cannot bypass blocking modal barrier in '
        'OverlayHostView', (tester) async {
      final nav = OverlayNavigatorStateMachine();
      await nav.init();
      var buttonPressed = 0;
      final focusNode = FocusNode();

      await tester.pumpWidget(
        MaterialApp(
          home: OverlayHostView(
            overlayNavigator: nav,
            child: Scaffold(
              body: Center(
                child: ElevatedButton(
                  focusNode: focusNode,
                  autofocus: true,
                  onPressed: () => buttonPressed++,
                  child: const Text('Submit'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sanity check: Enter triggers focused button when no modal is open.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(buttonPressed, 1);

      // Push blocking modal: Enter must NOT trigger underlying button.
      final blocking = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('blocking'),
        barrierDismissible: false,
        builder: (_) => const Material(child: Text('Locked')),
      );
      await nav.push(blocking);
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(buttonPressed, 1);

      await nav.pop(blocking.key);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      focusNode.dispose();
      await nav.dispose();
    });

    testWidgets(
      'MED-02: stale OverlayRouteNavigator closure does not mis-pop replaced '
      'route and unrelated parent rebuilds do not notify _RoutePopScope',
      (tester) async {
        final nav = OverlayNavigatorStateMachine();
        await nav.init();
        OverlayRouteNavigator<String>? capturedNav;
        _DependentPopLeaf.builds = 0;
        _DependentPopLeaf.onBuild = (routeNav) => capturedNav = routeNav;
        final rebuildTrigger = ValueNotifier<int>(0);

        final first = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('wizard'),
          builder: (_) => const _DependentPopLeaf(),
        );
        await nav.push(first);

        await tester.pumpWidget(
          MaterialApp(
            home: ValueListenableBuilder<int>(
              valueListenable: rebuildTrigger,
              builder: (_, value, _) => OverlayHostView(
                overlayNavigator: nav,
                child: Text('parent:$value'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(_DependentPopLeaf.builds, 1);
        expect(capturedNav, isNotNull);

        // Unrelated parent rebuild should not notify _RoutePopScope dependents.
        rebuildTrigger.value = 1;
        await tester.pump();
        expect(_DependentPopLeaf.builds, 1);

        // Replace 'wizard' with a differently typed route.
        final second = DialogOverlayRoute<int>(
          key: const ValueIdentityKey<String>('wizard'),
          builder: (_) => const Text('second'),
        );
        await nav.push(second);
        await tester.pumpAndSettle();
        expect(find.text('second'), findsOneWidget);

        // Invoking stale captured closure MUST NOT pop second or throw.
        capturedNav!.pop('stale');
        await tester.pump();
        expect(second.isDismissed, isFalse);
        expect(nav.currentState.stack, [second]);

        await tester.pumpWidget(const SizedBox.shrink());
        _DependentPopLeaf.onBuild = null;
        rebuildTrigger.dispose();
        await nav.dispose();
      },
    );

    testWidgets(
      'MED-01: non-positioned PageOverlayHost child keeps its natural size '
      'and does not swallow underlying page taps',
      (tester) async {
        final pageOverlay = PageOverlayStateMachine();
        await pageOverlay.init();
        var backgroundTaps = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: PageOverlayHost(
              pageOverlay: pageOverlay,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ElevatedButton(
                    onPressed: () => backgroundTaps++,
                    child: const Text('BottomAction'),
                  ),
                ),
              ),
            ),
          ),
        );

        pageOverlay.pushPageOverlay(
          PageOverlayRoute<void>(
            key: const ValueIdentityKey<String>('tip'),
            builder: (_) => const SizedBox(
              width: 120,
              height: 40,
              child: ColoredBox(color: Color(0xFF000000), child: Text('Tip')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tipSize = tester.getSize(find.text('Tip'));
        expect(tipSize.width, lessThanOrEqualTo(120));
        expect(tipSize.height, lessThanOrEqualTo(40));

        await tester.tap(find.text('BottomAction'));
        await tester.pump();
        expect(backgroundTaps, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await pageOverlay.dispose();
      },
    );
  });
}

final class _DependentPopLeaf extends StatelessWidget {
  const _DependentPopLeaf();

  static int builds = 0;
  static void Function(OverlayRouteNavigator<String> nav)? onBuild;

  @override
  Widget build(BuildContext context) {
    builds++;
    onBuild?.call(OverlayRouteNavigator.of<String>(context));
    return const Text('first');
  }
}
