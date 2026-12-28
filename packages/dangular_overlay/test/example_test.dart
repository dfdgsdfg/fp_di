// Widget and integration tests verifying all runnable examples in
// `packages/dangular_overlay/example/`.
import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart' as main_example;
import '../example/session_and_page_portal.dart' as portal_example;

void main() {
  testWidgets(
    'example/main.dart demonstrates userDismissResult, animated exiting '
    'routeViewBuilder, observer, persistent fall-through, and scheduler dedup',
    (WidgetTester tester) async {
      final observer = main_example.RecordingOverlayObserver();
      final overlays = OverlayNavigatorStateMachine(observers: [observer]);
      await overlays.init();
      final router = RouterStateMachine(
        initialRoutes: const <NavigationRoute>[
          main_example.DemoHomeRoute(),
          main_example.DemoDetailsRoute(),
        ],
      );
      await router.init();
      final scheduler = PriorityOverlayScheduler();
      final mediator = RouterOverlayMediator(
        router: router,
        overlayNavigator: overlays,
        scheduler: scheduler,
      )..initialize();
      final delegate = NavigationRouterDelegate(router: router);
      addTearDown(() async {
        mediator.dispose();
        delegate.dispose();
        scheduler.dispose();
        await overlays.dispose();
        await router.dispose();
      });

      await overlays.push(main_example.createMiniPlayerRoute());
      final consent = main_example.createConsentDialogRoute(priority: 0);
      final duplicateConsent = main_example.createConsentDialogRoute(
        priority: 0,
      );
      final promo = main_example.createPromoSheetRoute(priority: 1);
      scheduler.enqueue(AppOverlaySchedulerRoute(consent));
      scheduler.enqueue(AppOverlaySchedulerRoute(duplicateConsent));
      scheduler.enqueue(AppOverlaySchedulerRoute(promo));

      // Duplicate key enqueue settles immediately with null.
      await expectLater(duplicateConsent.future, completion(isNull));

      await tester.pumpWidget(
        main_example.OverlayShowcaseApp(
          overlayNavigator: overlays,
          routerDelegate: delegate,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('MiniPlayer Bar'), findsOneWidget);
      expect(find.text('Consent Prompt'), findsOneWidget);

      // System back dismisses Consent Prompt with ConsentChoice.later and
      // plays reverse exit animation before unmounting.
      expect(await delegate.popRoute(), isTrue);
      expect(await consent.future, main_example.ConsentChoice.later);
      await tester.pumpAndSettle();
      expect(find.text('Consent Prompt'), findsNothing);

      // Scheduler automatically promoted Promo Sheet.
      expect(find.text('Promo Sheet'), findsOneWidget);
      await tester.tap(find.text('Claim Offer'));
      await tester.pumpAndSettle();
      expect(await promo.future, 'claimed');
      expect(find.text('Promo Sheet'), findsNothing);

      // With only persistent MiniPlayer visible, system back falls through to
      // the router and pops DemoDetailsRoute back to DemoHomeRoute.
      expect(find.text('Overlay Details'), findsOneWidget);
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Overlay Home'), findsOneWidget);
      expect(observer.events, isNotEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'example/session_and_page_portal.dart demonstrates '
    'SwitchingOverlayNavigator, atomic SetStack, OverlayPortal, and snapshot',
    (WidgetTester tester) async {
      final guestOverlays = OverlayNavigatorStateMachine();
      final sessionOverlays = OverlayNavigatorStateMachine();
      await guestOverlays.init();
      await sessionOverlays.init();
      final switching = SwitchingOverlayNavigator(
        initialNavigator: guestOverlays,
      );
      final pageOverlay = PageOverlayStateMachine();
      await pageOverlay.init();
      final router = RouterStateMachine(
        initialRoutes: <NavigationRoute>[
          portal_example.PortalHomeRoute(pageOverlay: pageOverlay),
        ],
      );
      await router.init();
      final mediator =
          RouterOverlayMediator(router: router, overlayNavigator: switching)
            ..registerPageTarget(pageOverlay)
            ..initialize();
      final delegate = NavigationRouterDelegate(router: router);
      addTearDown(() async {
        mediator.dispose();
        delegate.dispose();
        await switching.dispose();
        await guestOverlays.dispose();
        await sessionOverlays.dispose();
        await pageOverlay.dispose();
        await router.dispose();
      });

      await tester.pumpWidget(
        portal_example.SessionPortalApp(
          switchingOverlays: switching,
          routerDelegate: delegate,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Portal Body'), findsOneWidget);

      // Page coachmark teleports above AppBar via OverlayPortal.
      final coachmark = portal_example.createCoachmarkRoute();
      pageOverlay.pushPageOverlay(coachmark);
      await tester.pump();
      expect(find.text('Coachmark Over AppBar'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Coachmark Over AppBar')).dy,
        lessThan(40),
      );
      await tester.tap(find.text('Coachmark Over AppBar'));
      await tester.pump();
      expect(await coachmark.future, 'got-it');

      // Switch to session overlays and verify pinned preservation on setStack.
      final pinned = portal_example.createPinnedAlertRoute();
      final firstBanner = portal_example.createSessionBannerRoute('Session v1');
      await sessionOverlays.push(pinned);
      await sessionOverlays.push(firstBanner);
      switching.switchNavigator(sessionOverlays);
      await tester.pump();
      expect(find.text('Pinned Alert'), findsOneWidget);
      expect(find.text('Session v1'), findsOneWidget);

      final secondBanner = portal_example.createSessionBannerRoute(
        'Session v2',
      );
      await switching.setStack([secondBanner]);
      await tester.pump();
      await expectLater(firstBanner.future, completes);
      expect(find.text('Pinned Alert'), findsOneWidget);
      expect(find.text('Session v2'), findsOneWidget);

      final snap = mediator.snapshot;
      expect(snap.isInitialized, isTrue);
      expect(snap.overlayStackLength, 2);
      expect(snap.registeredPageTargetCount, 1);

      // Unmounting preserves caller-owned pageOverlay until caller disposes it.
      await tester.pumpWidget(const SizedBox.shrink());
      expect(pageOverlay.isAlive, isTrue);
    },
  );
}
