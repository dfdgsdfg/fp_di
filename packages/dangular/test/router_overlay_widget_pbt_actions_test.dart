import 'package:dangular/dangular.dart';
import 'package:dangular/testing.dart';
import 'package:flutter/material.dart' hide OverlayRoute;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final class _WidgetRoute extends NavigationRoute {
  _WidgetRoute(this.name, {required this.onButtonPressed, this.focusNode})
    : path = (PatternPath.root / name).toCanonical();

  final String name;
  final VoidCallback onButtonPressed;
  final FocusNode? focusNode;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: pageKey,
    name: path.toString(),
    path: path,
    patternPath: patternPath,
    child: Scaffold(
      body: Center(
        child: ElevatedButton(
          focusNode: focusNode,
          autofocus: true,
          onPressed: onButtonPressed,
          child: Text('Btn:$name'),
        ),
      ),
    ),
  );
}

final class _RouterOverlayWidgetHarness {
  _RouterOverlayWidgetHarness(this.tester) {
    focusNode = FocusNode();
    router = RouterStateMachine(
      initialRoutes: [
        _WidgetRoute(
          'home',
          onButtonPressed: () => buttonPresses++,
          focusNode: focusNode,
        ),
      ],
    );
    navA = OverlayNavigatorStateMachine();
    navB = OverlayNavigatorStateMachine();
    pageOverlay = PageOverlayStateMachine();
  }

  final WidgetTester tester;
  late final FocusNode focusNode;
  late final RouterStateMachine router;
  late final OverlayNavigatorStateMachine navA;
  late final OverlayNavigatorStateMachine navB;
  late final PageOverlayStateMachine pageOverlay;
  late final OverlayNavigatorProxy overlayProxy;
  late final PriorityOverlayScheduler scheduler;
  late final RouterOverlayMediator mediator;
  late final NavigationRouterDelegate delegate;

  bool initialized = false;
  bool mounted = false;
  int buttonPresses = 0;
  int seq = 0;

  Future<void> init() async {
    if (initialized) return;
    initialized = true;
    await router.init();
    await navA.init();
    await navB.init();
    await pageOverlay.init();
    overlayProxy = OverlayNavigatorProxy(initialNavigator: navA);
    scheduler = PriorityOverlayScheduler();
    mediator =
        RouterOverlayMediator(
            router: router,
            overlayNavigator: overlayProxy,
            scheduler: scheduler,
          )
          ..registerPageTarget(pageOverlay)
          ..initialize();
    delegate = NavigationRouterDelegate(router: router);
  }

  bool get hasLiveBlockingModal =>
      !overlayProxy.isDisposed &&
      !(overlayProxy.activeNavigator?.isDisposed ?? true) &&
      overlayProxy.currentState.paintStack.any(
        (r) => !r.isDismissed && r.hasBarrier,
      );

  Widget buildTree() {
    if (!mounted) return const SizedBox.shrink();
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerDelegate: delegate,
      builder: (context, child) => OverlayHostView(
        overlayNavigator: overlayProxy,
        child: PageOverlayHost(
          pageOverlay: pageOverlay,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }

  Future<void> dispose() async {
    if (mounted) {
      mounted = false;
      await tester.pumpWidget(const SizedBox.shrink());
    }
    if (initialized) {
      mediator.dispose();
      scheduler.dispose();
      delegate.dispose();
      await overlayProxy.dispose();
      await navA.dispose();
      await navB.dispose();
      await pageOverlay.dispose();
      await router.dispose();
    }
    focusNode.dispose();
  }
}

void main() {
  testWidgets(
    'RouterOverlayWidgetPbtActions exercise fromPbtAction, mountHost, '
    'unmountHost, systemBack, sendKeyEvent, and external inner dispose '
    'inside runWidgetPropertyTest',
    (tester) async {
      final actions = <WidgetPbtAction<_RouterOverlayWidgetHarness>>[
        RouterOverlayWidgetPbtActions.mountHost<_RouterOverlayWidgetHarness>(
          name: 'mount_router_overlay_host',
          weight: 3,
          isMounted: (h) => h.mounted,
          mount: (h, _) async {
            await h.init();
            h.mounted = true;
            await h.tester.pumpWidget(h.buildTree());
            await h.tester.pump();
          },
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          RouterPbtActions.push<_RouterOverlayWidgetHarness>(
            name: 'push_route',
            weight: 3,
            guard: (h) => h.initialized && h.mounted,
            routerOf: (h) => h.router,
            routeOf: (h, ctx) => _WidgetRoute(
              ctx.rng.nextBool() ? 'detail' : 'home',
              onButtonPressed: () => h.buttonPresses++,
            ),
            allowDuplicate: true,
          ),
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          OverlayPbtActions.push<_RouterOverlayWidgetHarness>(
            name: 'push_blocking_modal',
            weight: 3,
            guard: (h) =>
                h.initialized &&
                h.mounted &&
                !(h.overlayProxy.activeNavigator?.isDisposed ?? true),
            navigatorOf: (h) => h.overlayProxy,
            routeOf: (h, ctx) => DialogOverlayRoute<void>(
              key: ValueIdentityKey<String>('modal-${ctx.rng.nextInt(3)}'),
              barrierDismissible: ctx.rng.nextBool(),
              builder: (_) => Material(child: Text('Modal:${++h.seq}')),
            ),
          ),
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          OverlayPbtActions.pushPageOverlay<_RouterOverlayWidgetHarness>(
            name: 'push_page_tip',
            weight: 2,
            guard: (h) => h.initialized && h.mounted && h.pageOverlay.isAlive,
            targetOf: (h, _) => h.pageOverlay,
            routeOf: (h, _) => PageOverlayRoute<void>(
              key: ValueIdentityKey<String>('tip-${++h.seq}'),
              builder: (_) =>
                  const SizedBox(width: 100, height: 36, child: Text('Tip')),
            ),
          ),
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.sendKeyEvent<_RouterOverlayWidgetHarness>(
          name: 'send_enter_key',
          weight: 3,
          guard: (h) => h.initialized && h.mounted,
          keyOf: (_, _) => LogicalKeyboardKey.enter,
          send: (h, key) async {
            final blocked = h.hasLiveBlockingModal;
            final before = h.buttonPresses;
            await h.tester.sendKeyEvent(key);
            await h.tester.pump();
            if (blocked) {
              expect(
                h.buttonPresses,
                before,
                reason: 'Keyboard Enter must not bypass a live blocking modal.',
              );
            }
          },
        ),
        RouterOverlayWidgetPbtActions.systemBack<_RouterOverlayWidgetHarness>(
          name: 'system_back',
          weight: 3,
          guard: (h) => h.initialized && h.mounted,
          delegateOf: (h) => h.delegate,
          onResult: (h, _) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          OverlayPbtActions.switchNavigator<_RouterOverlayWidgetHarness>(
            name: 'switch_overlay_proxy',
            weight: 2,
            guard: (h) =>
                h.initialized &&
                h.mounted &&
                !h.navA.isDisposed &&
                !h.navB.isDisposed,
            proxyOf: (h) => h.overlayProxy,
            nextNavigatorOf: (h, _) =>
                identical(h.overlayProxy.activeNavigator, h.navA)
                ? h.navB
                : h.navA,
          ),
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          OverlayPbtActions.disposeNavigator<_RouterOverlayWidgetHarness>(
            name: 'dispose_inner_nav',
            weight: 1,
            guard: (h) =>
                h.initialized &&
                h.mounted &&
                !h.navA.isDisposed &&
                identical(h.overlayProxy.activeNavigator, h.navA),
            navigatorOf: (h) => h.navA,
          ),
          afterExecute: (h) async {
            await h.tester.pump();
            expect(find.textContaining('Modal:'), findsNothing);
            expect(await h.mediator.handleSystemBack(), isFalse);
          },
        ),
        RouterOverlayWidgetPbtActions.pump<_RouterOverlayWidgetHarness>(
          name: 'pump_frame',
          weight: 1,
          guard: (h) => h.mounted,
          pump: (h, duration) => h.tester.pump(duration),
        ),
        RouterOverlayWidgetPbtActions.unmountHost<_RouterOverlayWidgetHarness>(
          name: 'unmount_router_overlay_host',
          weight: 1,
          isMounted: (h) => h.mounted,
          unmount: (h, _) async {
            h.mounted = false;
            await h.tester.pumpWidget(const SizedBox.shrink());
            await h.tester.pump();
          },
        ),
      ];

      final result = await runWidgetPropertyTest<_RouterOverlayWidgetHarness>(
        name: 'RouterOverlayWidgetPbtActionsSuite',
        setup: (_, _) async => _RouterOverlayWidgetHarness(tester),
        pump: ([duration]) => tester.pump(duration),
        teardown: (h) => h.dispose(),
        actions: actions,
        initialPrefixes: const [
          [
            'mount_router_overlay_host',
            'push_route',
            'push_blocking_modal',
            'push_page_tip',
            'send_enter_key',
            'system_back',
            'switch_overlay_proxy',
            'pump_frame',
            'unmount_router_overlay_host',
          ],
          [
            'mount_router_overlay_host',
            'push_blocking_modal',
            'dispose_inner_nav',
            'send_enter_key',
            'system_back',
          ],
        ],
        runs: 8,
        maxSteps: 14,
        seed: 20261229,
        throwOnFailure: true,
      );

      expect(result.passed, isTrue);
      final stats = result.report!.actionStats;
      for (final action in actions) {
        expect(
          stats[action.name]?.executed,
          greaterThan(0),
          reason: action.name,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );
}
