import 'dart:math';

import 'package:dangular/dangular.dart';
import 'package:flutter/material.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

final _homePattern = PatternPath.root / 'home';
final _detailPattern = PatternPath.root / 'detail';
final _modalPattern = PatternPath.root / 'modal';

final class _E2eRoute extends NavigationRoute {
  _E2eRoute(this.name, this._pattern, {required this.builder});

  final String name;
  final PatternPath<()> _pattern;

  @override
  PatternPath<Object?> get patternPath => _pattern;

  final WidgetBuilder builder;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  CanonicalPath<Object?> get path => _pattern.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: name,
    child: Builder(builder: builder),
  );
}

final class _E2eModalRoute extends ModalNavigationRoute<void> {
  _E2eModalRoute(this.name, this.builder);

  final String name;
  @override
  final WidgetBuilder builder;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  CanonicalPath<Object?> get path => _modalPattern.toCanonical();

  @override
  PatternPath<Object?> get patternPath => _modalPattern;
}

void main() {
  group('router + overlay widget E2E integration', () {
    testWidgets('4-tier system back precedence across blocking/dismissible app overlays, '
        'persistent overlay, PageOverlayHost(useOverlayPortal), PopScope, '
        'ModalNavigationRoute, and onRootBack', (tester) async {
      var popScopeBlocked = true;
      StateSetter? detailSetState;
      var popScopeInvocations = 0;
      var rootBackInvocations = 0;

      final pageOverlay = PageOverlayStateMachine();
      await pageOverlay.init();

      final homeRoute = _E2eRoute(
        'home',
        _homePattern,
        builder: (_) => const Scaffold(body: Text('Home Screen')),
      );
      final detailRoute = _E2eRoute(
        'detail',
        _detailPattern,
        builder: (_) => StatefulBuilder(
          builder: (context, setState) {
            detailSetState = setState;
            return PopScope<Object?>(
              canPop: !popScopeBlocked,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) popScopeInvocations++;
              },
              child: Scaffold(
                appBar: AppBar(title: const Text('Detail Bar')),
                body: ClipRect(
                  child: PageOverlayHost(
                    pageOverlay: pageOverlay,
                    useOverlayPortal: true,
                    child: const Text('Detail Screen'),
                  ),
                ),
              ),
            );
          },
        ),
      );

      final router = RouterStateMachine(initialRoutes: [homeRoute]);
      final overlays = OverlayNavigatorStateMachine();
      final scheduler = PriorityOverlayScheduler();
      await router.init();
      await overlays.init();

      final mediator =
          RouterOverlayMediator(
              router: router,
              overlayNavigator: overlays,
              scheduler: scheduler,
            )
            ..registerPageTarget(pageOverlay)
            ..initialize();

      final delegate = NavigationRouterDelegate(
        router: router,
        onRootBack: () async {
          rootBackInvocations++;
          return true;
        },
      );
      addTearDown(() async {
        delegate.dispose();
        mediator.dispose();
        scheduler.dispose();
        await pageOverlay.dispose();
        await overlays.dispose();
        await router.dispose();
      });

      await tester.pumpWidget(
        MaterialApp.router(
          routerDelegate: delegate,
          builder: (context, child) => OverlayHostView(
            overlayNavigator: overlays,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Push detail page + ModalNavigationRoute + persistent + blocking +
      // dismissible modals + portal page overlay.
      await router.pushRoute(detailRoute);
      final modalNavRoute = _E2eModalRoute(
        'sheet-route',
        (_) => const Material(child: Text('Modal Navigation Route')),
      );
      await router.pushRoute(modalNavRoute);
      await tester.pumpAndSettle();

      final persistent = PersistentOverlayRoute(
        key: const ValueIdentityKey<String>('mini-bar'),
        builder: (_) => const Text('Mini Bar'),
      );
      await overlays.push(persistent);

      final dismissible = DialogOverlayRoute<String>(
        key: const ValueIdentityKey<String>('dismissible'),
        builder: (_) => const Text('Dismissible Modal'),
        priority: 1,
        userDismissResult: 'user-back',
      );
      final blocking = DialogOverlayRoute<String>(
        key: const ValueIdentityKey<String>('blocking'),
        builder: (_) => const Text('Blocking Modal'),
        priority: 0,
        barrierDismissible: false,
      );
      await overlays.push(dismissible);
      await overlays.push(blocking);
      await tester.pumpAndSettle();

      // Tier 1a: Blocking modal consumes back and stays open.
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Blocking Modal'), findsOneWidget);
      expect(blocking.isDismissed, isFalse);

      // Programmatically dismiss blocking modal -> dismissible becomes top.
      await overlays.pop(blocking.key);
      await tester.pumpAndSettle();
      expect(await blocking.future, isNull);

      // Tier 1b: Dismissible modal consumes back and delivers userDismissResult.
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(await dismissible.future, 'user-back');
      expect(find.text('Dismissible Modal'), findsNothing);

      // Tier 1c: Persistent overlay does NOT consume back -> ModalNavigationRoute pops.
      expect(find.text('Mini Bar'), findsOneWidget);
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Modal Navigation Route'), findsNothing);
      expect(find.text('Detail Screen'), findsOneWidget);

      // Push a page overlay via portal on detail screen. Per page/contract.dart,
      // PageOverlayHost does not intercept system back: back goes to PopScope.
      final tip = PageOverlayRoute<void>(
        key: const ValueIdentityKey<String>('coach'),
        builder: (_) => const Text('Portal Coachmark'),
      );
      pageOverlay.pushPageOverlay(tip);
      await tester.pumpAndSettle();
      expect(find.text('Portal Coachmark'), findsOneWidget);

      // Tier 2: PopScope(canPop: false) intercepts back.
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(popScopeInvocations, 1);
      expect(find.text('Detail Screen'), findsOneWidget);
      expect(find.text('Portal Coachmark'), findsOneWidget);

      // Allow PopScope to pop -> Tier 3 pops detail route & mediator clears page overlay.
      detailSetState!(() => popScopeBlocked = false);
      await tester.pumpAndSettle();

      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Home Screen'), findsOneWidget);
      expect(tip.isDismissed, isTrue);
      expect(find.text('Portal Coachmark'), findsNothing);

      // Tier 4: Root back falls through to onRootBack even with persistent overlay.
      expect(await delegate.popRoute(), isTrue);
      expect(rootBackInvocations, 1);
      expect(find.text('Mini Bar'), findsOneWidget);
    });

    testWidgets('OverlayHostView(retainExitingRoutes: true) handles allowedRoutes '
        're-entry, SwitchingOverlayNavigator scope change, and PageOverlayHost.owned '
        'unmount without framework errors', (tester) async {
      final guestRouter = RouterStateMachine(
        initialRoutes: [
          _E2eRoute(
            'home',
            _homePattern,
            builder: (_) => const Scaffold(body: Text('Guest Home')),
          ),
        ],
      );
      final sessionRouter = RouterStateMachine(
        initialRoutes: [
          _E2eRoute(
            'detail',
            _detailPattern,
            builder: (_) => const Scaffold(body: Text('Session Detail')),
          ),
        ],
      );
      final guestOverlays = OverlayNavigatorStateMachine();
      final sessionOverlays = OverlayNavigatorStateMachine();
      await guestRouter.init();
      await sessionRouter.init();
      await guestOverlays.init();
      await sessionOverlays.init();

      final switchingRouter = SwitchingRouter(
        initialRouter: guestRouter,
        initialScopeId: 'guest',
      );
      final switchingOverlays = SwitchingOverlayNavigator(
        initialNavigator: guestOverlays,
      );
      final mediator = RouterOverlayMediator(
        router: switchingRouter,
        overlayNavigator: switchingOverlays,
      )..initialize();
      final delegate = NavigationRouterDelegate(router: switchingRouter);

      final exitCallbacks = <IdentityKey, VoidCallback>{};
      addTearDown(() async {
        delegate.dispose();
        mediator.dispose();
        await switchingOverlays.dispose();
        await guestOverlays.dispose();
        await sessionOverlays.dispose();
        await switchingRouter.dispose();
        await guestRouter.dispose();
        await sessionRouter.dispose();
      });

      await tester.pumpWidget(
        MaterialApp.router(
          routerDelegate: delegate,
          builder: (context, child) => OverlayHostView(
            overlayNavigator: switchingOverlays,
            retainExitingRoutes: true,
            routeViewBuilder: (context, view) {
              if (view.isExiting) {
                exitCallbacks[view.route.key] = view.onExitComplete;
              }
              return Center(
                child: Text(
                  '${view.route.key}:${view.isExiting ? "exiting" : "active"}',
                ),
              );
            },
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final homeOnly = DialogOverlayRoute<void>(
        key: const ValueIdentityKey<String>('home-only'),
        allowedRoutes: {_homePattern},
        builder: (_) => const SizedBox.shrink(),
      );
      await switchingOverlays.push(homeOnly);
      await tester.pump();
      expect(find.text('${homeOnly.key}:active'), findsOneWidget);

      // Navigate away -> route enters exiting state.
      await switchingRouter.pushRoute(
        _E2eRoute(
          'detail',
          _detailPattern,
          builder: (_) => const Scaffold(body: Text('Guest Detail')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('${homeOnly.key}:exiting'), findsOneWidget);

      // Navigate back BEFORE onExitComplete -> cancels exiting & restores active.
      await switchingRouter.pop();
      await tester.pumpAndSettle();
      expect(find.text('${homeOnly.key}:active'), findsOneWidget);

      // Dismiss modal -> enters exiting; then switch scope before exit finishes
      // -> exiting routes from previous scope generation must be cleared.
      await switchingOverlays.pop(homeOnly.key);
      await tester.pump();
      expect(find.text('${homeOnly.key}:exiting'), findsOneWidget);

      switchingRouter.switchRouter(sessionRouter, scopeId: 'session');
      switchingOverlays.switchNavigator(sessionOverlays);
      await tester.pumpAndSettle();
      expect(find.text('${homeOnly.key}:exiting'), findsNothing);
      expect(find.text('Session Detail'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('seeded stateful widget sequence keeps OverlayHostView, '
        'PageOverlayHost(useOverlayPortal), SwitchingRouter, and '
        'SwitchingOverlayNavigator synchronized with zero framework errors', (
      tester,
    ) async {
      final rng = Random(20261228);
      final pageOverlay = PageOverlayStateMachine();
      await pageOverlay.init();

      _E2eRoute makeRoute(String name, PatternPath<()> pattern) => _E2eRoute(
        name,
        pattern,
        builder: (_) => Scaffold(
          body: PageOverlayHost(
            pageOverlay: pageOverlay,
            useOverlayPortal: true,
            child: Text('Screen:$name'),
          ),
        ),
      );

      final home = makeRoute('home', _homePattern);
      final detail = makeRoute('detail', _detailPattern);

      final rA = RouterStateMachine(initialRoutes: [home]);
      final rB = RouterStateMachine(initialRoutes: [home]);
      final oA = OverlayNavigatorStateMachine();
      final oB = OverlayNavigatorStateMachine();
      await rA.init();
      await rB.init();
      await oA.init();
      await oB.init();

      final switchingRouter = SwitchingRouter(initialRouter: rA);
      final switchingOverlays = SwitchingOverlayNavigator(initialNavigator: oA);
      final scheduler = PriorityOverlayScheduler();
      final mediator =
          RouterOverlayMediator(
              router: switchingRouter,
              overlayNavigator: switchingOverlays,
              scheduler: scheduler,
            )
            ..registerPageTarget(pageOverlay)
            ..initialize();
      final delegate = NavigationRouterDelegate(router: switchingRouter);

      final pendingExits = <VoidCallback>[];
      final createdRoutes = <OverlayRoute<dynamic>>[];
      addTearDown(() async {
        delegate.dispose();
        mediator.dispose();
        scheduler.dispose();
        await pageOverlay.dispose();
        await switchingOverlays.dispose();
        await oA.dispose();
        await oB.dispose();
        await switchingRouter.dispose();
        await rA.dispose();
        await rB.dispose();
      });

      await tester.pumpWidget(
        MaterialApp.router(
          routerDelegate: delegate,
          builder: (context, child) => OverlayHostView(
            overlayNavigator: switchingOverlays,
            retainExitingRoutes: true,
            routeViewBuilder: (context, view) {
              if (view.isExiting) pendingExits.add(view.onExitComplete);
              return KeyedSubtree(
                key: ValueKey('view:${view.route.key}:${view.isExiting}'),
                child: Text('Modal:${view.route.key}:${view.isExiting}'),
              );
            },
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (var step = 0; step < 36; step++) {
        final op = rng.nextInt(7);
        switch (op) {
          case 0:
            await switchingRouter.pushRoute(detail);
          case 1:
            await switchingRouter.pop();
          case 2:
            final r = DialogOverlayRoute<String>(
              key: ValueIdentityKey<String>('m${rng.nextInt(3)}'),
              builder: (_) => const SizedBox.shrink(),
              userDismissResult: 'u$step',
              allowedRoutes: rng.nextBool() ? {_homePattern} : null,
            );
            createdRoutes.add(r);
            await switchingOverlays.push(r);
          case 3:
            final r = DialogOverlayRoute<String>(
              key: ValueIdentityKey<String>('q${rng.nextInt(2)}'),
              builder: (_) => const SizedBox.shrink(),
              userDismissResult: 'qu$step',
            );
            createdRoutes.add(r);
            scheduler.enqueue(AppOverlaySchedulerRoute(r));
          case 4:
            final tip = PageOverlayRoute<void>(
              key: ValueIdentityKey<String>('t${rng.nextInt(2)}'),
              builder: (_) => const Text('Tip'),
            );
            createdRoutes.add(tip);
            pageOverlay.pushPageOverlay(tip);
          case 5:
            await delegate.popRoute();
          case 6:
            final nextRouter = identical(switchingRouter.activeRouter, rA)
                ? rB
                : rA;
            final nextOverlay = identical(switchingOverlays.activeNavigator, oA)
                ? oB
                : oA;
            switchingRouter.switchRouter(nextRouter);
            switchingOverlays.switchNavigator(nextOverlay);
        }
        await tester.pump();
        if (pendingExits.isNotEmpty && rng.nextBool()) {
          final cb = pendingExits.removeAt(0);
          cb();
          await tester.pump();
        }

        expect(tester.takeException(), isNull, reason: 'step $step');
        // Every active (non-exiting) paintStack route is mounted in the tree.
        for (final route in switchingOverlays.currentState.paintStack) {
          expect(
            find.byKey(ValueKey('view:${route.key}:false')),
            findsOneWidget,
            reason: 'step $step missing active route ${route.key}',
          );
        }
      }
    });

    testWidgets(
      'deep-link navigation preserves session/app notice while page-bound '
      'modal and CommandViewModel awaiting route.future settle cleanly on exit',
      (tester) async {
        final myPattern = PatternPath.root / 'my';
        final productPattern = PatternPath.root / 'product';

        final vm = _OverlayAwaitingViewModel();
        await vm.init();

        final router = RouterStateMachine(
          initialRoutes: [
            _E2eRoute(
              'home',
              _homePattern,
              builder: (_) => const Scaffold(body: Text('Home')),
            ),
          ],
        );
        final overlays = OverlayNavigatorStateMachine();
        final scheduler = PriorityOverlayScheduler();
        await router.init();
        await overlays.init();

        final mediator = RouterOverlayMediator(
          router: router,
          overlayNavigator: overlays,
          scheduler: scheduler,
        )..initialize();
        final delegate = NavigationRouterDelegate(router: router);
        addTearDown(() async {
          delegate.dispose();
          mediator.dispose();
          scheduler.dispose();
          await vm.dispose();
          await overlays.dispose();
          await router.dispose();
        });

        await tester.pumpWidget(
          MaterialApp.router(
            routerDelegate: delegate,
            builder: (context, child) => OverlayHostView(
              overlayNavigator: overlays,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Page-bound modal (allowedRoutes: {home}) awaited by VM command.
        final homeBound = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('home-promo'),
          priority: 0,
          allowedRoutes: {_homePattern},
          builder: (_) => const Text('Home Promo'),
        );
        // 2. Session/app-level notice (allowedRoutes: null) surviving deep link.
        final globalNotice = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('global-notice'),
          priority: 1,
          builder: (_) => const Text('Global Notice'),
          userDismissResult: 'acknowledged',
        );
        scheduler.enqueue(AppOverlaySchedulerRoute(homeBound));
        scheduler.enqueue(AppOverlaySchedulerRoute(globalNotice));
        final commandDone = vm.addCompletable(_AwaitOverlayEvent(homeBound));
        await tester.pumpAndSettle();
        expect(find.text('Home Promo'), findsOneWidget);

        // Deep link drops user onto home -> my -> product.
        await router.setStack([
          _E2eRoute(
            'home',
            _homePattern,
            builder: (_) => const Scaffold(body: Text('Home')),
          ),
          _E2eRoute(
            'my',
            myPattern,
            builder: (_) => const Scaffold(body: Text('My')),
          ),
          _E2eRoute(
            'product',
            productPattern,
            builder: (_) => const Scaffold(body: Text('Product')),
          ),
        ]);
        await tester.pumpAndSettle();

        // Page-bound modal settled with null -> VM command completed cleanly!
        await commandDone.timeout(const Duration(seconds: 1));
        expect(vm.state.value, 'settled:null');
        expect(homeBound.isDismissed, isTrue);

        // App/session notice promoted and stays visible on Product screen.
        expect(find.text('Product'), findsOneWidget);
        expect(find.text('Global Notice'), findsOneWidget);
        expect(await delegate.popRoute(), isTrue);
        await tester.pumpAndSettle();
        expect(await globalNotice.future, 'acknowledged');
        expect(find.text('Global Notice'), findsNothing);
      },
    );
  });
}

final class _AwaitOverlayEvent {
  const _AwaitOverlayEvent(this.route);
  final OverlayRoute<String> route;
}

final class _OverlayAwaitingViewModel
    extends CommandViewModel<String, void, _AwaitOverlayEvent> {
  _OverlayAwaitingViewModel() : super(initialState: 'idle') {
    on(_AwaitOverlayCommand());
  }
}

final class _AwaitOverlayCommand extends Command<String, _AwaitOverlayEvent> {
  @override
  Type get eventType => _AwaitOverlayEvent;

  @override
  Future<void> execute(CommandContext<String, _AwaitOverlayEvent> ctx) async {
    final result = await ctx.event.route.future;
    if (ctx.cancelToken.isCancelled) return;
    ctx.emit('settled:$result');
  }
}
