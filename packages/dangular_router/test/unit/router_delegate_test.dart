import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';
import 'package:fp_path/fp_path.dart';

import '../support/test_routes.dart' show TestRoute;

final class _HoldEvent extends RouterEvent {}

final class _HoldCommand extends Command<RouterState, _HoldEvent> {
  _HoldCommand(this.gate);
  final Completer<void> gate;
  @override
  Type get eventType => _HoldEvent;
  @override
  Future<void> execute(CommandContext<RouterState, _HoldEvent> context) =>
      gate.future;
}

class _Counter extends StatefulWidget {
  const _Counter(this.label, this.onMount);
  final String label;
  final void Function() onMount;
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int value = 0;
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TextButton(
      onPressed: () => setState(() => value++),
      child: Text('${widget.label}:$value'),
    ),
  );
}

class _BuildMutation extends StatelessWidget {
  const _BuildMutation(this.mutate);
  final void Function() mutate;
  @override
  Widget build(BuildContext context) {
    mutate();
    return const SizedBox();
  }
}

void main() {
  testWidgets('V-T-NV-RTR-003 queued page removals preserve newer pushes', (
    tester,
  ) async {
    final gate = Completer<void>();
    final router = RouterStateMachine(
      initialRoutes: [TestRoute('root'), TestRoute('a')],
      extraCommands: [_HoldCommand(gate)],
    );
    await router.init();
    final delegate = NavigationRouterDelegate(router: router);
    addTearDown(delegate.dispose);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
    final active = router.addCompletable(_HoldEvent());
    final pushed = router.pushRoute(TestRoute('newer'));
    delegate.navigatorKey.currentState!.pop();
    gate.complete();
    await Future.wait([active, pushed]);
    await tester.pumpAndSettle();
    expect(router.currentState.stack.map((route) => route.key), const [
      ValueIdentityKey<String>('root'),
      ValueIdentityKey<String>('newer'),
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'V-T-NV-RTR-003 caches surviving pages, remounts new identities, evicts '
    'popped pages',
    (tester) async {
      var roots = 0;
      var details = 0;
      final root = TestRoute('root', child: _Counter('root', () => roots++));
      final detail = TestRoute(
        'detail',
        child: _Counter('detail', () => details++),
      );
      final router = RouterStateMachine(initialRoutes: [root]);
      await router.init();
      final delegate = NavigationRouterDelegate(router: router);
      addTearDown(router.dispose);
      addTearDown(delegate.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      await tester.tap(find.text('root:0'));
      await tester.pump();
      final rootPage = tester
          .widget<Navigator>(find.byType(Navigator))
          .pages
          .single;
      await router.pushRoute(detail);
      await tester.pumpAndSettle();
      final pages = tester.widget<Navigator>(find.byType(Navigator)).pages;
      expect(identical(pages.first, rootPage), isTrue);
      expect(
        pages.last.key,
        router.currentState.pageIdentityAt(1).toLocalKey(),
      );
      final detailPage = pages.last;
      await tester.tap(find.text('detail:0'));
      await tester.pump();
      await router.pop();
      await tester.pumpAndSettle();
      expect(find.text('root:1'), findsOneWidget);
      expect(roots, 1);
      await router.pushRoute(detail);
      await tester.pumpAndSettle();
      expect(details, 2);
      expect(find.text('detail:0'), findsOneWidget);
      expect(
        identical(
          tester.widget<Navigator>(find.byType(Navigator)).pages.last,
          detailPage,
        ),
        isFalse,
      );
      await router.replaceTop(
        TestRoute(
          'different',
          path: detail.path,
          child: _Counter('replacement', () => details++),
        ),
      );
      await tester.pumpAndSettle();
      expect(details, 3);
      expect(find.text('replacement:0'), findsOneWidget);
      expect(roots, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'V-T-NV-RTR-003 Navigator removal synchronizes the router without double '
    'pops',
    (tester) async {
      final router = RouterStateMachine(
        initialRoutes: [TestRoute('root'), TestRoute('a'), TestRoute('b')],
      );
      await router.init();
      final delegate = NavigationRouterDelegate(router: router);
      addTearDown(delegate.dispose);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      delegate.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('a'),
      );
      await router.pop();
      await tester.pumpAndSettle();
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('root'),
      );
      expect(router.currentState.length, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'V-T-NV-RTR-003 system back awaits pre-handler before stack pop and root '
    'fallback',
    (tester) async {
      final router = RouterStateMachine(
        initialRoutes: [TestRoute('root'), TestRoute('a')],
      );
      await router.init();
      final delegate = NavigationRouterDelegate(router: router);
      addTearDown(delegate.dispose);
      addTearDown(router.dispose);
      final gate = Completer<bool>();
      var calls = 0;
      router.onSystemBack = () {
        calls++;
        return gate.future;
      };
      final back = delegate.popRoute();
      expect(calls, 1);
      expect(router.currentState.length, 2);
      gate.complete(true);
      expect(await back, isTrue);
      expect(router.currentState.length, 2);
      router.onSystemBack = () async {
        calls++;
        return false;
      };
      expect(await delegate.popRoute(), isTrue);
      expect(router.currentState.length, 1);
      expect(await delegate.popRoute(), isFalse);
      expect(calls, 3);
      router.onSystemBack = null;
      expect(await delegate.popRoute(), isFalse);
    },
  );

  testWidgets('V-T-NV-RTR-003 mid-build changes notify after the build', (
    tester,
  ) async {
    late RouterStateMachine router;
    var mutated = false;
    router = RouterStateMachine(
      initialRoutes: [
        TestRoute(
          'root',
          child: _BuildMutation(() {
            if (mutated) return;
            mutated = true;
            unawaited(router.pushRoute(TestRoute('after-build')));
          }),
        ),
      ],
    );
    await router.init();
    final delegate = NavigationRouterDelegate(router: router);
    addTearDown(delegate.dispose);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('after-build'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'NavigationRouterDelegate operates directly against NavigationRouter proxy',
    (tester) async {
      final rootRouter = RouterStateMachine(initialRoutes: [TestRoute('root')]);
      await rootRouter.init();
      addTearDown(rootRouter.dispose);
      final proxy = RouterProxy(initialRouter: rootRouter);
      final delegate = NavigationRouterDelegate(router: proxy);
      addTearDown(delegate.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      expect(find.text('root'), findsOneWidget);
      await proxy.pushRoute(TestRoute('child'));
      await tester.pumpAndSettle();
      expect(find.text('child'), findsOneWidget);
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('root'), findsOneWidget);
      await proxy.dispose();
      expect(await delegate.popRoute(), isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'NavigationRouterDelegate guards disposed navigation and reuses cached pages '
    'list on no-op parent rebuilds',
    (tester) async {
      final router = RouterStateMachine(initialRoutes: [TestRoute('root')]);
      await router.init();
      addTearDown(router.dispose);
      final delegate = NavigationRouterDelegate(router: router);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      final firstPages = tester.widget<Navigator>(find.byType(Navigator)).pages;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(child: MaterialApp.router(routerDelegate: delegate)),
        ),
      );
      final rebuiltPages = tester
          .widget<Navigator>(find.byType(Navigator))
          .pages;
      expect(identical(firstPages, rebuiltPages), isTrue);

      final before = router.currentState;
      delegate.dispose();
      await delegate.setInitialRoutePath('/child');
      await delegate.setNewRoutePath('/child');
      expect(identical(router.currentState, before), isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'NavigationRouterDelegate tracks departing routes by Page identity '
    'without leaking across custom shell Page.key updates and pops',
    (tester) async {
      var mountCount = 0;
      final transitions = <RouteTransition>[];
      final router = RouterStateMachine(
        initialRoutes: [_ShellTabRoute('feed', onMount: () => mountCount++)],
      );
      await router.init();
      addTearDown(router.dispose);

      final delegate = NavigationRouterDelegate(
        router: router,
        onTransition: transitions.add,
        pageDecorator: (route, page) {
          if (route is _ShellTabRoute && page is NoTransitionRouterPage<void>) {
            // Path-free shell key so tab switches update in place without
            // remounting the shell widget.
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
      addTearDown(delegate.dispose);

      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      await tester.pumpAndSettle();
      expect(mountCount, 1);
      expect(delegate.debugTransitionRouteCount, 1);

      // Repeated tab switches change path while keeping the same shell key.
      for (final tab in const ['my', 'club', 'feed', 'my']) {
        await router.replaceTop(
          _ShellTabRoute(tab, onMount: () => mountCount++),
        );
        await tester.pumpAndSettle();
      }
      expect(mountCount, 1);
      expect(delegate.debugTransitionRouteCount, 1);

      // Push and pop leaf routes with custom ValueKey pages.
      for (var i = 0; i < 4; i++) {
        await router.pushRoute(_CustomKeyRoute('leaf-$i'));
        await tester.pumpAndSettle();
        expect(delegate.debugTransitionRouteCount, 2);

        transitions.clear();
        await router.pop();
        await tester.pumpAndSettle();
        expect(
          transitions.any(
            (t) =>
                t.type == RouteStackMutationType.pop &&
                t.departing?.key == ValueIdentityKey<String>('leaf-$i'),
          ),
          isTrue,
        );
        expect(delegate.debugTransitionRouteCount, 1);
      }

      // Replacing the shell route itself still attributes the latest departing
      // tab route and evicts the old shell page cleanly.
      transitions.clear();
      await router.setStack([TestRoute('login')]);
      await tester.pumpAndSettle();
      expect(
        transitions.any(
          (t) =>
              t.departing is _ShellTabRoute &&
              (t.departing! as _ShellTabRoute).tab == 'my',
        ),
        isTrue,
      );
      expect(delegate.debugTransitionRouteCount, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  group('PageRetention', () {
    test('value semantics, presets, copyWith, merge, and RouterState key '
        'derivation keep pageIdentityAt invariant', () {
      expect(PageRetention.none.onPathChange, isFalse);
      expect(PageRetention.none.acrossScopes, isFalse);
      expect(PageRetention.onPath, const PageRetention(onPathChange: true));
      expect(
        PageRetention.acrossScope,
        const PageRetention(acrossScopes: true),
      );
      expect(
        PageRetention.always,
        const PageRetention(onPathChange: true, acrossScopes: true),
      );
      expect(
        PageRetention.onPath | PageRetention.acrossScope,
        PageRetention.always,
      );
      expect(
        PageRetention.acrossScope.copyWith(onPathChange: true),
        PageRetention.always,
      );
      expect(
        PageRetention.none.merge(PageRetention.onPath),
        PageRetention.onPath,
      );
      expect(
        PageRetention.onPath.hashCode,
        const PageRetention(onPathChange: true).hashCode,
      );
      expect(
        PageRetention.onPath.toString(),
        'PageRetention(onPathChange: true, acrossScopes: false)',
      );

      final rNone = _RetentionRoute('a', 'v1', PageRetention.none);
      final rPath = _RetentionRoute('b', 'v1', PageRetention.onPath);
      final rScope = _RetentionRoute('c', 'v1', PageRetention.acrossScope);
      final rAlways = _RetentionRoute('d', 'v1', PageRetention.always);

      final gen0 = RouterState(
        stack: [rNone, rPath, rScope, rAlways],
      ).withScope(scopeId: 'guest', scopeGeneration: 0);
      final gen1 = RouterState(
        stack: [rNone, rPath, rScope, rAlways],
      ).withScope(scopeId: 'member', scopeGeneration: 1);

      // Engine identity always retains prefix and path across all modes.
      for (var i = 0; i < 4; i++) {
        expect(gen0.pageIdentityAt(i), isNot(gen1.pageIdentityAt(i)));
      }

      // Widget key identity reflects PageRetention axes.
      expect(gen0.pageKeyIdentityAt(0), gen0.pageIdentityAt(0));
      expect(gen0.pageKeyIdentityAt(0), isNot(gen1.pageKeyIdentityAt(0)));
      expect(gen0.pageKeyIdentityAt(1), isNot(gen1.pageKeyIdentityAt(1)));
      expect(gen0.pageKeyIdentityAt(2), gen1.pageKeyIdentityAt(2));
      expect(gen0.pageKeyIdentityAt(3), gen1.pageKeyIdentityAt(3));

      final gen0Path2 = RouterState(
        stack: [
          _RetentionRoute('a', 'v2', PageRetention.none),
          _RetentionRoute('b', 'v2', PageRetention.onPath),
          _RetentionRoute('c', 'v2', PageRetention.acrossScope),
          _RetentionRoute('d', 'v2', PageRetention.always),
        ],
      ).withScope(scopeId: 'guest', scopeGeneration: 0);

      expect(gen0.pageKeyIdentityAt(0), isNot(gen0Path2.pageKeyIdentityAt(0)));
      expect(gen0.pageKeyIdentityAt(1), gen0Path2.pageKeyIdentityAt(1));
      expect(gen0.pageKeyIdentityAt(2), isNot(gen0Path2.pageKeyIdentityAt(2)));
      expect(gen0.pageKeyIdentityAt(3), gen0Path2.pageKeyIdentityAt(3));
    });

    testWidgets(
      'preserves or remounts widget state per PageRetention across path '
      'updates, RouterProxy scope switches, and imperative Navigator.pop()',
      (tester) async {
        final mounts = <String, int>{};
        void onMount(String id) => mounts[id] = (mounts[id] ?? 0) + 1;

        final guestRouter = RouterStateMachine(
          initialRoutes: [
            _RetentionRoute(
              'shell',
              'feed',
              PageRetention.onPath,
              onMount: () => onMount('shell'),
            ),
            _RetentionRoute(
              'public',
              'terms',
              PageRetention.acrossScope,
              onMount: () => onMount('public'),
            ),
            _RetentionRoute(
              'always',
              'v1',
              PageRetention.always,
              onMount: () => onMount('always'),
            ),
            _RetentionRoute(
              'strict',
              'v1',
              PageRetention.none,
              onMount: () => onMount('strict'),
            ),
          ],
        );
        final memberRouter = RouterStateMachine(
          initialRoutes: [
            _RetentionRoute(
              'shell',
              'my',
              PageRetention.onPath,
              onMount: () => onMount('shell'),
            ),
            _RetentionRoute(
              'public',
              'terms',
              PageRetention.acrossScope,
              onMount: () => onMount('public'),
            ),
            _RetentionRoute(
              'always',
              'v2',
              PageRetention.always,
              onMount: () => onMount('always'),
            ),
            _RetentionRoute(
              'strict',
              'v1',
              PageRetention.none,
              onMount: () => onMount('strict'),
            ),
          ],
        );
        await guestRouter.init();
        await memberRouter.init();
        addTearDown(guestRouter.dispose);
        addTearDown(memberRouter.dispose);

        final proxy = RouterProxy(
          initialRouter: guestRouter,
          initialScopeId: 'guest',
        );
        addTearDown(proxy.dispose);

        final transitions = <RouteTransition>[];
        final delegate = NavigationRouterDelegate(
          router: proxy,
          onTransition: transitions.add,
        );
        addTearDown(delegate.dispose);

        await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
        await tester.pumpAndSettle();

        expect(mounts, {'shell': 1, 'public': 1, 'always': 1, 'strict': 1});
        expect(delegate.debugTransitionRouteCount, 4);

        // 1) Same-scope path change on all four routes:
        //    onPath & always keep state; acrossScope & none remount.
        await guestRouter.setStack([
          _RetentionRoute(
            'shell',
            'club',
            PageRetention.onPath,
            onMount: () => onMount('shell'),
          ),
          _RetentionRoute(
            'public',
            'privacy',
            PageRetention.acrossScope,
            onMount: () => onMount('public'),
          ),
          _RetentionRoute(
            'always',
            'v2',
            PageRetention.always,
            onMount: () => onMount('always'),
          ),
          _RetentionRoute(
            'strict',
            'v2',
            PageRetention.none,
            onMount: () => onMount('strict'),
          ),
        ]);
        await tester.pumpAndSettle();

        expect(mounts['shell'], 1);
        expect(mounts['always'], 1);
        expect(mounts['public'], 2);
        expect(mounts['strict'], 2);
        expect(delegate.debugTransitionRouteCount, 4);

        // Restore public/strict back to terms/v1 before scope switch so the
        // member stack matches their paths.
        await guestRouter.setStack([
          _RetentionRoute(
            'shell',
            'my',
            PageRetention.onPath,
            onMount: () => onMount('shell'),
          ),
          _RetentionRoute(
            'public',
            'terms',
            PageRetention.acrossScope,
            onMount: () => onMount('public'),
          ),
          _RetentionRoute(
            'always',
            'v1',
            PageRetention.always,
            onMount: () => onMount('always'),
          ),
          _RetentionRoute(
            'strict',
            'v1',
            PageRetention.none,
            onMount: () => onMount('strict'),
          ),
        ]);
        await tester.pumpAndSettle();
        final beforeSwitch = Map<String, int>.of(mounts);

        // 2) Scope switch guest -> member:
        //    acrossScope & always stay mounted; onPath & none remount.
        proxy.switchRouter(memberRouter, scopeId: 'member');
        await tester.pumpAndSettle();

        expect(mounts['public'], beforeSwitch['public']);
        expect(mounts['always'], beforeSwitch['always']);
        expect(mounts['shell'], beforeSwitch['shell']! + 1);
        expect(mounts['strict'], beforeSwitch['strict']! + 1);
        expect(delegate.debugTransitionRouteCount, 4);

        // 3) Imperative Navigator.pop() on pages updated in place across scope
        //    switches must still translate through RouterProxy.stripPrefix.
        delegate.navigatorKey.currentState!.pop(); // pops strict
        await tester.pumpAndSettle();
        expect(memberRouter.currentState.length, 3);
        expect(delegate.debugTransitionRouteCount, 3);

        delegate.navigatorKey.currentState!.pop(); // pops always (retained!)
        await tester.pumpAndSettle();
        expect(memberRouter.currentState.length, 2);
        expect(delegate.debugTransitionRouteCount, 2);

        delegate.navigatorKey.currentState!.pop(); // pops public (retained!)
        await tester.pumpAndSettle();
        expect(memberRouter.currentState.length, 1);
        expect(
          memberRouter.currentState.currentRoute.key,
          const ValueIdentityKey<String>('shell'),
        );
        expect(delegate.debugTransitionRouteCount, 1);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'RouterSupervisor tears down outgoing onPath shell cleanly while '
      'keeping acrossScope routes mounted across phase transitions',
      (tester) async {
        final mounts = <String, int>{};
        void onMount(String id) => mounts[id] = (mounts[id] ?? 0) + 1;

        final exitTracker = RouteExitTracker();
        final disposed = <(String, bool)>[];
        final supervisor = RouterSupervisor<String>(
          plan: SupervisorPlan<String>(
            initial: 'guest',
            transitions: const {
              'guest': {'member'},
              'member': {'guest'},
            },
          ),
          initialRoutes: [
            _RetentionRoute(
              'public',
              'root',
              PageRetention.acrossScope,
              onMount: () => onMount('public'),
            ),
          ],
          exitTracker: exitTracker,
          factory: (phase, _) {
            final router = RouterStateMachine(
              initialRoutes: [
                _RetentionRoute(
                  'public',
                  'root',
                  PageRetention.acrossScope,
                  onMount: () => onMount('public'),
                ),
                _RetentionRoute(
                  'shell',
                  phase,
                  PageRetention.onPath,
                  onMount: () => onMount('shell'),
                ),
              ],
            );
            return SupervisedRouteScope(
              router: router,
              scopeId: phase,
              onDispose: ({required exitTimedOut}) {
                disposed.add((phase, exitTimedOut));
              },
            );
          },
        );
        await supervisor.init();
        addTearDown(supervisor.dispose);

        final delegate = NavigationRouterDelegate(
          router: supervisor,
          observers: [exitTracker],
        );
        addTearDown(delegate.dispose);

        await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
        await tester.pumpAndSettle();

        expect(mounts['public'], 1);
        expect(mounts['shell'], 1);

        final switchFuture = supervisor.transitionTo('member');
        await tester.pumpAndSettle();
        await switchFuture;

        // Public route stayed mounted across scope switch; shell remounted;
        // outgoing guest scope finished exit cleanly without timeout.
        expect(mounts['public'], 1);
        expect(mounts['shell'], 2);
        expect(disposed, [('guest', false)]);
        expect(exitTracker.hasExitingRoute, isFalse);

        await tester.pumpWidget(const SizedBox());
      },
    );
  });
}

final class _RetentionRoute extends NavigationRoute {
  _RetentionRoute(this.id, this.variant, this.pageRetention, {this.onMount})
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
        ? Text('$id:$variant')
        : _MountCounter(label: '$id:$variant', onMount: onMount!),
  );
}

final class _ShellTabRoute extends NavigationRoute {
  _ShellTabRoute(this.tab, {required this.onMount})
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
    child: _MountCounter(label: 'tab:$tab', onMount: onMount),
  );
}

final class _CustomKeyRoute extends NavigationRoute {
  _CustomKeyRoute(this.id)
    : path = (PatternPath.root / 'leaf' / id).toCanonical();

  final String id;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / 'leaf';

  @override
  IdentityKey get key => ValueIdentityKey<String>(id);

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: ValueKey<String>('custom:$id'),
    name: path.toString(),
    path: path,
    patternPath: patternPath,
    child: Text(id),
  );
}

final class _MountCounter extends StatefulWidget {
  const _MountCounter({required this.label, required this.onMount});

  final String label;
  final VoidCallback onMount;

  @override
  State<_MountCounter> createState() => _MountCounterState();
}

class _MountCounterState extends State<_MountCounter> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => Text(widget.label);
}
