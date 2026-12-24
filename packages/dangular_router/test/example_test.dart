// Widget and integration tests verifying all runnable examples in
// `packages/dangular_router/example/`.
import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../example/back_and_modals.dart' as back_example;
import '../example/main.dart' as catalog_example;
import '../example/observability_and_queues.dart' as obs_example;
import '../example/router_supervisor.dart' as supervisor_example;
import '../example/switching_scopes.dart' as switching_example;

void main() {
  testWidgets(
    'example/main.dart resolves routes, legacy aliases, redirects, and Web URLs',
    (WidgetTester tester) async {
      final matchedAliases = <String>[];
      final router = catalog_example.createCatalogRouter(
        onAliasMatched: (uri, _) => matchedAliases.add(uri.path),
      );
      await router.init();
      final delegate = NavigationRouterDelegate(
        router: router,
        entryType: catalog_example.CatalogEntryType.deepLink,
        enableWebUrlSync: true,
      );
      addTearDown(() async {
        delegate.dispose();
        await router.dispose();
      });

      await tester.pumpWidget(
        catalog_example.CatalogRouterApp(routerDelegate: delegate),
      );
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(delegate.currentConfiguration, '/');

      await tester.tap(find.text('Open Item 42'));
      await tester.pumpAndSettle();
      expect(find.text('Item 42 (specs)'), findsOneWidget);
      expect(delegate.currentConfiguration, '/item/42?tab=specs');

      await tester.tap(find.text('Pop'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Legacy Alias'));
      await tester.pump();
      expect(find.text('Item 7 (instant)'), findsOneWidget);
      expect(matchedAliases, ['/legacy/7']);

      await tester.tap(find.text('Pop'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open Unknown Deep Link'));
      await tester.pumpAndSettle();
      expect(find.text('Missing: /unknown'), findsOneWidget);

      await tester.tap(find.text('Back Home'));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'example/back_and_modals.dart enforces 3-tier back and modal detection',
    (WidgetTester tester) async {
      final bannerVisible = ValueNotifier<bool>(false);
      final blockedAttempts = ValueNotifier<int>(0);
      final strayDetections = <Route<dynamic>>[];
      final detector = StrayModalRouteDetector(
        assertInDebug: false,
        onStrayModalDetected: strayDetections.add,
      );
      final router = back_example.createBackAndModalsRouter(
        bannerVisible: bannerVisible,
        blockedAttempts: blockedAttempts,
      );
      await router.init();
      final delegate = NavigationRouterDelegate(
        router: router,
        observers: [detector],
      );
      addTearDown(() async {
        delegate.dispose();
        await router.dispose();
        bannerVisible.dispose();
        blockedAttempts.dispose();
      });

      await tester.pumpWidget(
        back_example.BackAndModalsApp(routerDelegate: delegate),
      );
      await tester.pumpAndSettle();

      // Tier 1: onSystemBack clears banner before touching the stack.
      await tester.tap(find.text('Show Tier-1 Banner'));
      await tester.pump();
      expect(find.text('Banner: ON'), findsOneWidget);
      expect(await delegate.popRoute(), isTrue);
      await tester.pump();
      expect(find.text('Banner: OFF'), findsOneWidget);

      // Material PopupMenuButton is automatically exempted from stray checks.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Menu Option'), findsOneWidget);
      expect(strayDetections, isEmpty);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      // ModalNavigationRoute dialog renders cleanly and avoids stray detection.
      await tester.tap(find.text('Open Router Modal'));
      await tester.pumpAndSettle();
      expect(find.text('Router-Owned Confirm Dialog'), findsOneWidget);
      expect(strayDetections, isEmpty);
      await tester.tap(find.text('Close Modal'));
      await tester.pumpAndSettle();

      // Tier 2: PopScope blocks back while dirty, then allows pop after save.
      await tester.tap(find.text('Open Guarded Editor'));
      await tester.pumpAndSettle();
      expect(find.text('Guarded Editor'), findsOneWidget);
      expect(await delegate.popRoute(), isTrue);
      await tester.pump();
      expect(find.text('Blocked: 1'), findsOneWidget);
      expect(find.text('Guarded Editor'), findsOneWidget);

      await tester.tap(find.text('Save Changes'));
      await tester.pump();
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Back & Modals'), findsOneWidget);

      // Triggering raw showDialog flags StrayModalRouteDetector.
      await tester.tap(find.text('Trigger Stray Dialog'));
      await tester.pumpAndSettle();
      expect(strayDetections, hasLength(1));

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'example/observability_and_queues.dart applies policies and records telemetry',
    (WidgetTester tester) async {
      final executedSteps = <String>[];
      final transitions = <RouteTransition>[];
      final navigatorRecords = <NavigatorTransitionRecord>[];
      final router = obs_example.createObservabilityRouter(
        executedSteps: executedSteps,
      );
      await router.init();

      final historyStore = RouterHistoryStore(router, maxEntries: 3);
      final navigatorObserver = RouterNavigatorObserver();
      final subscription = navigatorObserver.transitions.listen(
        navigatorRecords.add,
      );
      final delegate = NavigationRouterDelegate(
        router: router,
        observers: [navigatorObserver],
        onTransition: transitions.add,
        pageDecorator: obs_example.decorateObservedPage,
      );
      addTearDown(() async {
        await subscription.cancel();
        navigatorObserver.dispose();
        historyStore.dispose();
        delegate.dispose();
        await router.dispose();
      });

      await tester.pumpWidget(
        obs_example.ObservabilityApp(routerDelegate: delegate),
      );
      await tester.pumpAndSettle();

      final gate = Completer<void>();
      final first = router.addCompletable(
        obs_example.TrackedStepEvent(
          obs_example.AsyncLoadStepEvent('step1', gate: gate),
        ),
      );
      final dropped = router.addCompletable(
        obs_example.TrackedStepEvent(
          obs_example.AsyncLoadStepEvent('dropped'),
          policy: RouterQueuePolicy.droppable,
        ),
      );
      await dropped;
      expect(executedSteps, isEmpty);

      final stale = router.addCompletable(
        obs_example.TrackedStepEvent(obs_example.AsyncLoadStepEvent('stale')),
      );
      final latest = router.addCompletable(
        obs_example.TrackedStepEvent(
          obs_example.AsyncLoadStepEvent('step2'),
          policy: RouterQueuePolicy.restartable,
        ),
      );
      await stale;
      gate.complete();
      await Future.wait([first, latest]);
      await tester.pumpAndSettle();

      expect(executedSteps, ['step1', 'step2']);
      expect(historyStore.current.length, 3);
      expect(
        historyStore.current.latest?.currentRoute?.key,
        const ValueIdentityKey<String>('step2'),
      );
      expect(transitions, isNotEmpty);
      expect(navigatorRecords, isNotEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'example/switching_scopes.dart switches Guest/Member routers and replays URIs',
    (WidgetTester tester) async {
      final guestRouter = switching_example.GuestRouter();
      await guestRouter.init();
      final switchingRouter = SwitchingRouter(
        initialRouter: guestRouter,
        initialScopeId: 'guest',
      );
      final historyStore = RouterHistoryStore(switchingRouter, maxEntries: 12);
      final delegate = NavigationRouterDelegate(router: switchingRouter);
      final coordinator = switching_example.AuthScopeCoordinator(
        guestRouter: guestRouter,
        switchingRouter: switchingRouter,
      );
      addTearDown(() async {
        await coordinator.signOut();
        historyStore.dispose();
        delegate.dispose();
        await switchingRouter.dispose();
        await guestRouter.dispose();
      });

      await tester.pumpWidget(
        switching_example.SwitchingScopesApp(routerDelegate: delegate),
      );
      await tester.pumpAndSettle();
      expect(find.text('Guest: Signed Out'), findsOneWidget);

      await coordinator.handleDeepLink(Uri.parse('/inbox'));
      expect(coordinator.pendingMemberUri?.path, '/inbox');

      final member = await coordinator.signIn('Alice');
      await tester.pumpAndSettle();
      expect(find.text('Inbox for Alice'), findsOneWidget);
      expect(find.byType(Banner), findsOneWidget);

      await switchingRouter.addCompletable(
        switching_example.OpenMemberProfileEvent('42'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Profile: 42'), findsOneWidget);

      await coordinator.signOut();
      await tester.pumpAndSettle();
      expect(member.isDisposed, isTrue);
      expect(find.text('Guest: Signed Out'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('example/router_supervisor.dart orchestrates cold-start phases, '
      'buffered deep links, and onRootBack fallback', (
    WidgetTester tester,
  ) async {
    final keySource = StateMachinePlanKeySource<supervisor_example.AppPhase>(
      plan: supervisor_example.createAppPhasePlan(),
    );
    final exitTracker = RouteExitTracker();
    final disposedScopes = <String>[];
    final supervisor = supervisor_example.createPhaseRouterSupervisor(
      keySource: keySource,
      exitTracker: exitTracker,
      onScopeDisposed: (phase, exitTimedOut) {
        disposedScopes.add('${phase.name}:$exitTimedOut');
      },
    );
    var rootBackCount = 0;
    final delegate = NavigationRouterDelegate(
      router: supervisor,
      observers: [exitTracker],
      bufferPlatformRoutePaths: true,
      onRootBack: () async {
        rootBackCount++;
        return true;
      },
    );
    final coordinator = supervisor_example.PhaseDeepLinkCoordinator(
      keySource: keySource,
      supervisor: supervisor,
    );
    await supervisor.init();

    try {
      await tester.pumpWidget(
        supervisor_example.RouterSupervisorExampleApp(routerDelegate: delegate),
      );
      await tester.pumpAndSettle();
      expect(find.text('Splash Loading'), findsOneWidget);

      // Cold-start platform link arrived during splash and buffers safely.
      await delegate.setNewRoutePath('/inbox');
      expect(delegate.pendingRouteInformationPaths, ['/inbox']);

      // Bootstrap completes to guest and replays buffered path to member.
      final bootFuture = coordinator.completeBootstrap(
        supervisor_example.AppPhase.guest,
        delegate,
      );
      await tester.pumpAndSettle();
      await bootFuture;
      expect(delegate.pendingRouteInformationPaths, isEmpty);
      expect(coordinator.pendingMemberDeepLink, '/inbox');
      expect(find.text('Guest Welcome'), findsOneWidget);

      // Signing in swaps cleanly into member phase with Banner decorator.
      final signInFuture = coordinator.signIn();
      await tester.pumpAndSettle();
      await signInFuture;
      await tester.pumpAndSettle();
      expect(find.text('Member Inbox'), findsOneWidget);
      expect(find.byType(Banner), findsOneWidget);
      expect(coordinator.pendingMemberDeepLink, isNull);

      // Popping inbox returns to member-home (stack len 2 -> 1), then root
      // back delegates through Tier-4 onRootBack.
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Member Home'), findsOneWidget);
      expect(await delegate.popRoute(), isTrue);
      expect(rootBackCount, 1);

      // Sign out returns to guest scope cleanly.
      final signOutFuture = coordinator.signOut();
      await tester.pumpAndSettle();
      await signOutFuture;
      expect(find.text('Guest Welcome'), findsOneWidget);
      expect(disposedScopes, isNotEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      delegate.dispose();
      exitTracker.dispose();
      await supervisor.dispose();
      keySource.dispose();
    }
  });
}
