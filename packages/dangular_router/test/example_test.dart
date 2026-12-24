// Widget and integration tests verifying all runnable examples in
// `packages/dangular_router/example/`.
import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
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
      final runtime = await catalog_example.CatalogRouterRuntime.create();
      addTearDown(runtime.dispose);

      await tester.pumpWidget(
        catalog_example.CatalogRouterApp(runtime: runtime),
      );
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(runtime.delegate.currentConfiguration, '/');

      await tester.tap(find.text('Open Item 42'));
      await tester.pumpAndSettle();
      expect(find.text('Item 42 (specs)'), findsOneWidget);
      expect(runtime.delegate.currentConfiguration, '/item/42?tab=specs');

      await tester.tap(find.text('Pop'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Legacy Alias'));
      await tester.pump();
      expect(find.text('Item 7 (instant)'), findsOneWidget);
      expect(runtime.matchedAliases, ['/legacy/7']);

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
      final runtime = await back_example.BackAndModalsRuntime.create();
      addTearDown(runtime.dispose);

      await tester.pumpWidget(back_example.BackAndModalsApp(runtime: runtime));
      await tester.pumpAndSettle();

      // Tier 1: onSystemBack clears banner before touching the stack.
      await tester.tap(find.text('Show Tier-1 Banner'));
      await tester.pump();
      expect(find.text('Banner: ON'), findsOneWidget);
      expect(await runtime.delegate.popRoute(), isTrue);
      await tester.pump();
      expect(find.text('Banner: OFF'), findsOneWidget);

      // Material PopupMenuButton is automatically exempted from stray checks.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Menu Option'), findsOneWidget);
      expect(runtime.strayDetections, isEmpty);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      // ModalNavigationRoute dialog renders cleanly and avoids stray detection.
      await tester.tap(find.text('Open Router Modal'));
      await tester.pumpAndSettle();
      expect(find.text('Router-Owned Confirm Dialog'), findsOneWidget);
      expect(runtime.strayDetections, isEmpty);
      await tester.tap(find.text('Close Modal'));
      await tester.pumpAndSettle();

      // Tier 2: PopScope blocks back while dirty, then allows pop after save.
      await tester.tap(find.text('Open Guarded Editor'));
      await tester.pumpAndSettle();
      expect(find.text('Guarded Editor'), findsOneWidget);
      expect(await runtime.delegate.popRoute(), isTrue);
      await tester.pump();
      expect(find.text('Blocked: 1'), findsOneWidget);
      expect(find.text('Guarded Editor'), findsOneWidget);

      await tester.tap(find.text('Save Changes'));
      await tester.pump();
      expect(await runtime.delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Back & Modals'), findsOneWidget);

      // Triggering raw showDialog flags StrayModalRouteDetector.
      await tester.tap(find.text('Trigger Stray Dialog'));
      await tester.pumpAndSettle();
      expect(runtime.strayDetections, hasLength(1));

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'example/observability_and_queues.dart applies policies and records telemetry',
    (WidgetTester tester) async {
      final runtime = await obs_example.ObservabilityRuntime.create(
        maxHistory: 3,
      );
      addTearDown(runtime.dispose);

      await tester.pumpWidget(obs_example.ObservabilityApp(runtime: runtime));
      await tester.pumpAndSettle();

      final gate = Completer<void>();
      final first = runtime.router.addCompletable(
        obs_example.TrackedStepEvent(
          obs_example.AsyncLoadStepEvent('step1', gate: gate),
        ),
      );
      final dropped = runtime.router.addCompletable(
        obs_example.TrackedStepEvent(
          obs_example.AsyncLoadStepEvent('dropped'),
          policy: RouterQueuePolicy.droppable,
        ),
      );
      await dropped;
      expect(runtime.executedSteps, isEmpty);

      final stale = runtime.router.addCompletable(
        obs_example.TrackedStepEvent(obs_example.AsyncLoadStepEvent('stale')),
      );
      final latest = runtime.router.addCompletable(
        obs_example.TrackedStepEvent(
          obs_example.AsyncLoadStepEvent('step2'),
          policy: RouterQueuePolicy.restartable,
        ),
      );
      await stale;
      gate.complete();
      await Future.wait([first, latest]);
      await tester.pumpAndSettle();

      expect(runtime.executedSteps, ['step1', 'step2']);
      expect(runtime.historyStore.current.length, 3);
      expect(
        runtime.historyStore.current.latest?.currentRoute?.key,
        const ValueIdentityKey<String>('step2'),
      );
      expect(runtime.transitions, isNotEmpty);
      expect(runtime.navigatorRecords, isNotEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'example/switching_scopes.dart switches Guest/Member routers and replays URIs',
    (WidgetTester tester) async {
      final runtime = await switching_example.ScopeSupervisorRuntime.create();
      addTearDown(runtime.dispose);

      await tester.pumpWidget(
        switching_example.SwitchingScopesApp(runtime: runtime),
      );
      await tester.pumpAndSettle();
      expect(find.text('Guest: Signed Out'), findsOneWidget);

      await runtime.handleDeepLink(Uri.parse('/inbox'));
      expect(runtime.pendingMemberUri?.path, '/inbox');

      final member = await runtime.signIn('Alice');
      await tester.pumpAndSettle();
      expect(find.text('Inbox for Alice'), findsOneWidget);
      expect(find.byType(Banner), findsOneWidget);

      await runtime.switchingRouter.addCompletable(
        switching_example.OpenMemberProfileEvent('42'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Profile: 42'), findsOneWidget);

      await runtime.signOut();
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
    final runtime =
        await supervisor_example.RouterSupervisorExampleRuntime.create();

    try {
      await tester.pumpWidget(
        supervisor_example.RouterSupervisorExampleApp(runtime: runtime),
      );
      await tester.pumpAndSettle();
      expect(find.text('Splash Loading'), findsOneWidget);

      // Cold-start platform link arrived during splash and buffers safely.
      await runtime.delegate.setNewRoutePath('/inbox');
      expect(runtime.delegate.pendingRouteInformationPaths, ['/inbox']);

      // Bootstrap completes to guest and replays buffered path to member.
      final bootFuture = runtime.completeBootstrap(
        supervisor_example.AppPhase.guest,
      );
      await tester.pumpAndSettle();
      await bootFuture;
      expect(runtime.delegate.pendingRouteInformationPaths, isEmpty);
      expect(runtime.pendingMemberDeepLink, '/inbox');
      expect(find.text('Guest Welcome'), findsOneWidget);

      // Signing in swaps cleanly into member phase with Banner decorator.
      final signInFuture = runtime.signIn();
      await tester.pumpAndSettle();
      await signInFuture;
      await tester.pumpAndSettle();
      expect(find.text('Member Inbox'), findsOneWidget);
      expect(find.byType(Banner), findsOneWidget);
      expect(runtime.pendingMemberDeepLink, isNull);

      // Popping inbox returns to member-home (stack len 2 -> 1), then root
      // back delegates through Tier-4 onRootBack.
      expect(await runtime.delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Member Home'), findsOneWidget);
      expect(await runtime.delegate.popRoute(), isTrue);
      expect(runtime.rootBackCount, 1);

      // Sign out returns to guest scope cleanly.
      final signOutFuture = runtime.signOut();
      await tester.pumpAndSettle();
      await signOutFuture;
      expect(find.text('Guest Welcome'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await runtime.dispose();
    }
  });
}
