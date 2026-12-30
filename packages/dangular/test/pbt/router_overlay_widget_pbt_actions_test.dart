import 'package:dangular/dangular.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart';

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
    child: Center(
      child: Focus(
        focusNode: focusNode,
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.enter) {
            onButtonPressed();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Text('Btn:$name'),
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
  bool useOverlayPortal = false;
  int buttonPresses = 0;
  int seq = 0;
  final List<VoidCallback> pendingExitCompleters = <VoidCallback>[];
  final List<String> receivedPlatformPaths = <String>[];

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
    return WidgetsApp.router(
      color: const Color(0xFFFFFFFF),
      debugShowCheckedModeBanner: false,
      routerDelegate: delegate,
      builder: (context, child) => OverlayHostView(
        overlayNavigator: overlayProxy,
        retainExitingRoutes: true,
        routeViewBuilder: (_, viewContext) {
          if (viewContext.isExiting) {
            pendingExitCompleters.add(viewContext.onExitComplete);
          }
          if (!viewContext.route.hasBarrier) return viewContext.child;
          return Stack(
            children: [
              Positioned.fill(
                child: ModalBarrier(
                  dismissible:
                      !viewContext.isExiting &&
                      viewContext.route.isUserDismissible,
                  onDismiss: viewContext.onUserDismiss,
                ),
              ),
              Center(child: viewContext.child),
            ],
          );
        },
        child: Overlay.wrap(
          child: PageOverlayHost(
            pageOverlay: pageOverlay,
            useOverlayPortal: useOverlayPortal,
            child: child ?? const SizedBox.shrink(),
          ),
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
              builder: (_) => Text('Modal:${++h.seq}'),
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
        RouterOverlayWidgetPbtActions.fromPbtAction(
          OverlayPbtActions.pop<_RouterOverlayWidgetHarness>(
            name: 'pop_top_modal',
            weight: 2,
            guard: (h) =>
                h.initialized &&
                h.mounted &&
                !(h.overlayProxy.activeNavigator?.isDisposed ?? true) &&
                h.overlayProxy.currentState.paintStack.isNotEmpty,
            navigatorOf: (h) => h.overlayProxy,
            keyOf: (h, _) => h.overlayProxy.currentState.paintStack.last.key,
          ),
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.completeOverlayExit<
          _RouterOverlayWidgetHarness
        >(
          name: 'complete_overlay_exit',
          weight: 2,
          guard: (h) => h.mounted && h.pendingExitCompleters.isNotEmpty,
          callbackOf: (h, _) => h.pendingExitCompleters.removeAt(0),
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.setOverlayPortal<
          _RouterOverlayWidgetHarness
        >(
          name: 'set_overlay_portal',
          weight: 2,
          guard: (h) => h.mounted,
          usePortalOf: (h, _) => !h.useOverlayPortal,
          apply: (h, next) async {
            h.useOverlayPortal = next;
            await h.tester.pumpWidget(h.buildTree());
            await h.tester.pump();
          },
        ),
        RouterOverlayWidgetPbtActions.setOnNewRoutePath<
          _RouterOverlayWidgetHarness
        >(
          name: 'install_path_handler',
          weight: 1,
          guard: (h) => h.initialized && h.mounted,
          delegateOf: (h) => h.delegate,
          handlerOf: (h, _) =>
              (path) => h.receivedPlatformPaths.add(path),
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.setInitialRoutePath<
          _RouterOverlayWidgetHarness
        >(
          name: 'initial_platform_path',
          weight: 1,
          guard: (h) => h.initialized && h.mounted,
          delegateOf: (h) => h.delegate,
          pathOf: (_, _) => '/initial',
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.restoreRoutePath<
          _RouterOverlayWidgetHarness
        >(
          name: 'restore_platform_path',
          weight: 1,
          guard: (h) => h.initialized && h.mounted,
          delegateOf: (h) => h.delegate,
          pathOf: (_, _) => '/restored',
          afterExecute: (h) => h.tester.pump(),
        ),
        RouterOverlayWidgetPbtActions.setNewRoutePath<
          _RouterOverlayWidgetHarness
        >(
          name: 'new_platform_path',
          weight: 1,
          guard: (h) => h.initialized && h.mounted,
          delegateOf: (h) => h.delegate,
          pathOf: (_, _) => '/deeplink',
          afterExecute: (h) => h.tester.pump(),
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
            'install_path_handler',
            'initial_platform_path',
            'restore_platform_path',
            'new_platform_path',
            'push_route',
            'push_blocking_modal',
            'push_page_tip',
            'set_overlay_portal',
            'set_overlay_portal',
            'send_enter_key',
            'system_back',
            'pop_top_modal',
            'complete_overlay_exit',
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
        maxSteps: 18,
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

  testWidgets(
    'NavigationRouterDelegate adversarial widget PBT mixes path-free shell '
    'keys, custom ValueKeys, and const Pages with onTransition always enabled '
    'and enforces resource oracles',
    (tester) async {
      final uncaughtZoneErrors = <Object>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        uncaughtZoneErrors.add(details.exception);
        previousOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = previousOnError);

      final actions = <WidgetPbtAction<_AdversarialDelegateHarness>>[
        RouterOverlayWidgetPbtActions.mountHost<_AdversarialDelegateHarness>(
          name: 'mount_delegate_host',
          weight: 3,
          isMounted: (h) => h.mounted,
          mount: (h, _) async {
            await h.init();
            h.mounted = true;
            await h.tester.pumpWidget(h.buildTree());
            await h.tester.pumpAndSettle();
            h.assertResourceOracles();
          },
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          RouterPbtActions.replaceTop<_AdversarialDelegateHarness>(
            name: 'switch_shell_tab',
            weight: 4,
            guard: (h) =>
                h.initialized &&
                h.mounted &&
                h.router.currentState.currentRoute is _ShellTabWidgetRoute,
            routerOf: (h) => h.router,
            routeOf: (h, ctx) {
              const tabs = ['feed', 'my', 'club'];
              final tab = tabs[ctx.rng.nextInt(tabs.length)];
              return _ShellTabWidgetRoute(tab, onMount: () => h.shellMounts++);
            },
          ),
          afterExecute: (h) async {
            final mountsBefore = h.shellMounts;
            await h.tester.pumpAndSettle();
            expect(
              h.shellMounts,
              mountsBefore,
              reason: 'Path-free shell key must not remount on tab switch.',
            );
            h.assertResourceOracles();
          },
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          RouterPbtActions.push<_AdversarialDelegateHarness>(
            name: 'push_custom_value_key_leaf',
            weight: 3,
            guard: (h) =>
                h.initialized && h.mounted && h.router.currentState.length < 6,
            routerOf: (h) => h.router,
            routeOf: (h, _) => _CustomValueKeyRoute('leaf-${++h.seq}'),
            allowDuplicate: true,
          ),
          afterExecute: (h) async {
            await h.tester.pumpAndSettle();
            h.assertResourceOracles();
          },
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          RouterPbtActions.push<_AdversarialDelegateHarness>(
            name: 'push_const_page_leaf',
            weight: 3,
            guard: (h) =>
                h.initialized &&
                h.mounted &&
                h.router.currentState.length < 6 &&
                h.availableConstRoutes().isNotEmpty,
            routerOf: (h) => h.router,
            routeOf: (h, ctx) {
              final available = h.availableConstRoutes();
              return available[ctx.rng.nextInt(available.length)];
            },
          ),
          afterExecute: (h) async {
            await h.tester.pumpAndSettle();
            h.assertResourceOracles();
          },
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          RouterPbtActions.pop<_AdversarialDelegateHarness>(
            name: 'pop_route',
            weight: 4,
            guard: (h) =>
                h.initialized && h.mounted && h.router.currentState.canPop,
            routerOf: (h) => h.router,
          ),
          afterExecute: (h) async {
            final beforeTransitions = h.transitions.length;
            await h.tester.pumpAndSettle();
            expect(h.transitions.length, greaterThan(beforeTransitions));
            for (final t in h.transitions.sublist(beforeTransitions)) {
              if (t.type == RouteStackMutationType.pop) {
                expect(
                  t.departing,
                  isNotNull,
                  reason: 'departing must be attributed for custom/const pages',
                );
              }
            }
            h.assertResourceOracles();
          },
        ),
        RouterOverlayWidgetPbtActions.fromPbtAction(
          RouterPbtActions.setStack<_AdversarialDelegateHarness>(
            name: 'set_stack_shell_or_login',
            weight: 2,
            guard: (h) => h.initialized && h.mounted,
            routerOf: (h) => h.router,
            routesOf: (h, ctx) => ctx.rng.nextBool()
                ? [
                    _ShellTabWidgetRoute(
                      const ['feed', 'my', 'club'][ctx.rng.nextInt(3)],
                      onMount: () => h.shellMounts++,
                    ),
                  ]
                : [_CustomValueKeyRoute('login-${++h.seq}')],
          ),
          afterExecute: (h) async {
            await h.tester.pumpAndSettle();
            h.assertResourceOracles();
          },
        ),
        RouterOverlayWidgetPbtActions.unmountHost<_AdversarialDelegateHarness>(
          name: 'unmount_delegate_host',
          weight: 1,
          isMounted: (h) => h.mounted,
          unmount: (h, _) async {
            h.mounted = false;
            await h.tester.pumpWidget(const SizedBox.shrink());
            await h.tester.pumpAndSettle();
            expect(h.exitTracker.hasExitingRoute, isFalse);
            await h.exitTracker.settled;
            expect(h.uncaughtZoneErrors, isEmpty);
          },
        ),
      ];

      final result = await runWidgetPropertyTest<_AdversarialDelegateHarness>(
        name: 'AdversarialDelegatePageKeyResourceOracleSuite',
        setup: (_, _) async =>
            _AdversarialDelegateHarness(tester, uncaughtZoneErrors),
        pump: ([duration]) => tester.pump(duration),
        teardown: (h) => h.dispose(),
        actions: actions,
        initialPrefixes: const [
          [
            'mount_delegate_host',
            'switch_shell_tab',
            'switch_shell_tab',
            'push_custom_value_key_leaf',
            'push_const_page_leaf',
            'pop_route',
            'pop_route',
            'set_stack_shell_or_login',
            'unmount_delegate_host',
          ],
        ],
        runs: 10,
        maxSteps: 16,
        seed: 20261230,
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
      expect(uncaughtZoneErrors, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PageRetention adversarial widget PBT verifies onPath, acrossScope, '
    'always, and none across RouterProxy scope switches, path updates, and '
    'imperative Navigator.pop() with zero leaks',
    (tester) async {
      final uncaughtZoneErrors = <Object>[];

      final actions = <WidgetPbtAction<_PageRetentionPbtHarness>>[
        RouterOverlayWidgetPbtActions.mountHost<_PageRetentionPbtHarness>(
          name: 'mount_retention_host',
          weight: 4,
          isMounted: (h) => h.mounted,
          mount: (h, _) async {
            await h.init();
            h.mounted = true;
            await h.tester.pumpWidget(h.buildTree());
            await h.tester.pumpAndSettle();
            h.assertOracles();
          },
        ),
        WidgetPbtAction<_PageRetentionPbtHarness>(
          name: 'update_shell_path',
          weight: 4,
          guard: (h) => h.initialized && h.mounted,
          run: (h, rng, _) async {
            final tab = const ['feed', 'my', 'club'][rng.nextInt(3)];
            final beforeMounts = h.shellMounts;
            final current = h.activeRouter.currentState.stack;
            await h.activeRouter.setStack([
              _PbtRetentionRoute(
                'shell',
                tab,
                PageRetention.onPath,
                onMount: () => h.shellMounts++,
              ),
              ...current.skip(1),
            ]);
            await h.tester.pumpAndSettle();
            expect(
              h.shellMounts,
              beforeMounts,
              reason: 'PageRetention.onPath must keep shell state on path swap',
            );
            h.assertOracles();
          },
        ),
        WidgetPbtAction<_PageRetentionPbtHarness>(
          name: 'push_retained_leaf',
          weight: 4,
          guard: (h) =>
              h.initialized &&
              h.mounted &&
              h.activeRouter.currentState.length < 5,
          run: (h, rng, _) async {
            final modes = const [
              PageRetention.none,
              PageRetention.acrossScope,
              PageRetention.always,
            ];
            final mode = modes[rng.nextInt(modes.length)];
            final id = 'leaf-${++h.seq}';
            await h.activeRouter.pushRoute(_PbtRetentionRoute(id, 'v1', mode));
            await h.tester.pumpAndSettle();
            h.assertOracles();
          },
        ),
        WidgetPbtAction<_PageRetentionPbtHarness>(
          name: 'switch_proxy_scope',
          weight: 3,
          guard: (h) => h.initialized && h.mounted,
          run: (h, _, _) async {
            final nextIsB = identical(h.activeRouter, h.routerA);
            final target = nextIsB ? h.routerB : h.routerA;
            final sharedBefore = h.publicMounts;
            final shellBefore = h.shellMounts;
            h.proxy.switchRouter(target, scopeId: nextIsB ? 'member' : 'guest');
            await h.tester.pumpAndSettle();
            expect(
              h.shellMounts,
              greaterThan(shellBefore),
              reason: 'PageRetention.onPath must remount on scope switch',
            );
            // Public route at index 1 in both routers stays mounted when both
            // stacks contain it at the same index and path.
            if (h.routerA.currentState.length > 1 &&
                h.routerB.currentState.length > 1 &&
                h.routerA.currentState.stack[1].key ==
                    const ValueIdentityKey<String>('public') &&
                h.routerB.currentState.stack[1].key ==
                    const ValueIdentityKey<String>('public')) {
              expect(
                h.publicMounts,
                sharedBefore,
                reason:
                    'PageRetention.acrossScope must keep public route mounted '
                    'across scope switches',
              );
            }
            h.assertOracles();
          },
        ),
        WidgetPbtAction<_PageRetentionPbtHarness>(
          name: 'imperative_navigator_pop',
          weight: 4,
          guard: (h) =>
              h.initialized &&
              h.mounted &&
              h.activeRouter.currentState.length > 2,
          run: (h, _, _) async {
            final beforeLen = h.activeRouter.currentState.length;
            h.delegate.navigatorKey.currentState!.pop();
            await h.tester.pumpAndSettle();
            expect(h.activeRouter.currentState.length, beforeLen - 1);
            h.assertOracles();
          },
        ),
        RouterOverlayWidgetPbtActions.unmountHost<_PageRetentionPbtHarness>(
          name: 'unmount_retention_host',
          weight: 1,
          isMounted: (h) => h.mounted,
          unmount: (h, _) async {
            h.mounted = false;
            await h.tester.pumpWidget(const SizedBox.shrink());
            await h.tester.pumpAndSettle();
            expect(h.exitTracker.hasExitingRoute, isFalse);
            await h.exitTracker.settled;
          },
        ),
      ];

      final result = await runWidgetPropertyTest<_PageRetentionPbtHarness>(
        name: 'PageRetentionAdversarialWidgetPbtSuite',
        setup: (_, _) async =>
            _PageRetentionPbtHarness(tester, uncaughtZoneErrors),
        pump: ([duration]) => tester.pump(duration),
        teardown: (h) => h.dispose(),
        actions: actions,
        initialPrefixes: const [
          [
            'mount_retention_host',
            'update_shell_path',
            'push_retained_leaf',
            'switch_proxy_scope',
            'push_retained_leaf',
            'imperative_navigator_pop',
            'switch_proxy_scope',
            'imperative_navigator_pop',
            'unmount_retention_host',
          ],
        ],
        runs: 10,
        maxSteps: 16,
        seed: 20261231,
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
      expect(uncaughtZoneErrors, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}

final class _PbtRetentionRoute extends NavigationRoute {
  _PbtRetentionRoute(this.id, this.variant, this.pageRetention, {this.onMount})
    : path = (PatternPath.root / id / variant).toCanonical();

  final String id;
  final String variant;
  final VoidCallback? onMount;

  @override
  final PageRetention pageRetention;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / id;

  @override
  IdentityKey get key => ValueIdentityKey<String>(id);

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: pageKey,
    name: path.toString(),
    path: path,
    patternPath: patternPath,
    child: onMount == null
        ? Text('Ret:$id:$variant')
        : _ShellMountTracker(label: 'Ret:$id:$variant', onMount: onMount!),
  );
}

final class _PageRetentionPbtHarness {
  _PageRetentionPbtHarness(this.tester, this.uncaughtZoneErrors) {
    routerA = RouterStateMachine(
      initialRoutes: [
        _PbtRetentionRoute(
          'shell',
          'feed',
          PageRetention.onPath,
          onMount: () => shellMounts++,
        ),
        _PbtRetentionRoute(
          'public',
          'shared',
          PageRetention.acrossScope,
          onMount: () => publicMounts++,
        ),
      ],
    );
    routerB = RouterStateMachine(
      initialRoutes: [
        _PbtRetentionRoute(
          'shell',
          'feed',
          PageRetention.onPath,
          onMount: () => shellMounts++,
        ),
        _PbtRetentionRoute(
          'public',
          'shared',
          PageRetention.acrossScope,
          onMount: () => publicMounts++,
        ),
      ],
    );
  }

  final WidgetTester tester;
  final List<Object> uncaughtZoneErrors;
  final RouteExitTracker exitTracker = RouteExitTracker();
  final List<RouteTransition> transitions = <RouteTransition>[];
  late final RouterStateMachine routerA;
  late final RouterStateMachine routerB;
  late final RouterProxy proxy;
  late final NavigationRouterDelegate delegate;

  bool initialized = false;
  bool mounted = false;
  int shellMounts = 0;
  int publicMounts = 0;
  int seq = 0;

  RouterStateMachine get activeRouter =>
      proxy.activeRouter! as RouterStateMachine;

  Future<void> init() async {
    if (initialized) return;
    initialized = true;
    await routerA.init();
    await routerB.init();
    proxy = RouterProxy(initialRouter: routerA, initialScopeId: 'guest');
    delegate = NavigationRouterDelegate(
      router: proxy,
      observers: [exitTracker],
      onTransition: transitions.add,
    );
  }

  Widget buildTree() {
    if (!mounted) return const SizedBox.shrink();
    return WidgetsApp.router(
      color: const Color(0xFFFFFFFF),
      debugShowCheckedModeBanner: false,
      routerDelegate: delegate,
    );
  }

  void assertOracles() {
    expect(uncaughtZoneErrors, isEmpty);
    expect(tester.takeException(), isNull);
    expect(exitTracker.hasExitingRoute, isFalse);
    expect(
      delegate.debugTransitionRouteCount,
      lessThanOrEqualTo(activeRouter.currentState.length),
      reason:
          'Tracked transition routes must stay bounded by active stack '
          '(count=${delegate.debugTransitionRouteCount}, '
          'stack=${activeRouter.currentState.length}).',
    );
  }

  Future<void> dispose() async {
    if (mounted) {
      mounted = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
    expect(exitTracker.hasExitingRoute, isFalse);
    await exitTracker.settled;
    if (initialized) {
      delegate.dispose();
      expect(delegate.debugTransitionRouteCount, 0);
      await proxy.dispose();
      await routerA.dispose();
      await routerB.dispose();
    }
    exitTracker.dispose();
    expect(uncaughtZoneErrors, isEmpty);
  }
}

final class _ShellTabWidgetRoute extends NavigationRoute {
  _ShellTabWidgetRoute(this.tab, {required this.onMount})
    : path = (PatternPath.root / 'home' / tab).toCanonical();

  final String tab;
  final VoidCallback onMount;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / 'home';

  @override
  IdentityKey get key => const ValueIdentityKey<String>('home');

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: pageKey,
    name: path.toString(),
    path: path,
    patternPath: patternPath,
    child: _ShellMountTracker(label: 'Shell:$tab', onMount: onMount),
  );
}

final class _CustomValueKeyRoute extends NavigationRoute {
  _CustomValueKeyRoute(this.id)
    : path = (PatternPath.root / 'custom' / id).toCanonical();

  final String id;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / 'custom';

  @override
  IdentityKey get key => ValueIdentityKey<String>(id);

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: ValueKey<String>('custom:$id'),
    name: path.toString(),
    path: path,
    patternPath: patternPath,
    child: Text('Custom:$id'),
  );
}

final class _ConstPage extends Page<void> {
  const _ConstPage({
    required super.key,
    required super.name,
    required this.child,
  });

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => child,
  );
}

final class _ConstPageWidgetRoute extends NavigationRoute {
  const _ConstPageWidgetRoute.primary()
    : id = 'const-primary',
      _page = const _ConstPage(
        key: ValueKey<String>('const-primary'),
        name: '/const-primary',
        child: Text('Const:primary'),
      );

  const _ConstPageWidgetRoute.secondary()
    : id = 'const-secondary',
      _page = const _ConstPage(
        key: ValueKey<String>('const-secondary'),
        name: '/const-secondary',
        child: Text('Const:secondary'),
      );

  final String id;
  final _ConstPage _page;

  @override
  CanonicalPath<Object?> get path => (PatternPath.root / id).toCanonical();

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / id;

  @override
  IdentityKey get key => ValueIdentityKey<String>(id);

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => _page;
}

final class _ShellMountTracker extends StatefulWidget {
  const _ShellMountTracker({required this.label, required this.onMount});

  final String label;
  final VoidCallback onMount;

  @override
  State<_ShellMountTracker> createState() => _ShellMountTrackerState();
}

class _ShellMountTrackerState extends State<_ShellMountTracker> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => Text(widget.label);
}

final class _AdversarialDelegateHarness {
  _AdversarialDelegateHarness(this.tester, this.uncaughtZoneErrors) {
    router = RouterStateMachine(
      initialRoutes: [
        _ShellTabWidgetRoute('feed', onMount: () => shellMounts++),
      ],
    );
  }

  final WidgetTester tester;
  final List<Object> uncaughtZoneErrors;
  final RouteExitTracker exitTracker = RouteExitTracker();
  final List<RouteTransition> transitions = <RouteTransition>[];
  late final RouterStateMachine router;
  late final NavigationRouterDelegate delegate;

  bool initialized = false;
  bool mounted = false;
  int shellMounts = 0;
  int seq = 0;

  List<_ConstPageWidgetRoute> availableConstRoutes() {
    const candidates = <_ConstPageWidgetRoute>[
      _ConstPageWidgetRoute.primary(),
      _ConstPageWidgetRoute.secondary(),
    ];
    final activeKeys = router.currentState.stack.map((r) => r.key).toSet();
    return candidates
        .where((c) => !activeKeys.contains(c.key))
        .toList(growable: false);
  }

  Future<void> init() async {
    if (initialized) return;
    initialized = true;
    await router.init();
    delegate = NavigationRouterDelegate(
      router: router,
      observers: [exitTracker],
      onTransition: transitions.add,
      pageDecorator: (route, page) {
        if (route is _ShellTabWidgetRoute &&
            page is NoTransitionRouterPage<void>) {
          return NoTransitionRouterPage<void>(
            key: const ValueKey<String>('shell-home'),
            name: page.name,
            path: page.path,
            patternPath: page.patternPath,
            child: page.child,
          );
        }
        return page;
      },
    );
  }

  Widget buildTree() {
    if (!mounted) return const SizedBox.shrink();
    return WidgetsApp.router(
      color: const Color(0xFFFFFFFF),
      debugShowCheckedModeBanner: false,
      routerDelegate: delegate,
    );
  }

  void assertResourceOracles() {
    expect(uncaughtZoneErrors, isEmpty);
    expect(tester.takeException(), isNull);
    expect(exitTracker.hasExitingRoute, isFalse);
    expect(
      delegate.debugTransitionRouteCount,
      lessThanOrEqualTo(router.currentState.length),
      reason:
          'Tracked transition routes must stay bounded by active stack '
          'after settlement (count=${delegate.debugTransitionRouteCount}, '
          'stack=${router.currentState.length}).',
    );
  }

  Future<void> dispose() async {
    if (mounted) {
      mounted = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
    expect(exitTracker.hasExitingRoute, isFalse);
    await exitTracker.settled;
    if (initialized) {
      delegate.dispose();
      expect(delegate.debugTransitionRouteCount, 0);
      await router.dispose();
    }
    exitTracker.dispose();
    expect(uncaughtZoneErrors, isEmpty);
  }
}
