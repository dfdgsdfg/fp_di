import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

enum _Entry { deepLink }

final class _MaterialRoute extends NavigationRoute {
  _MaterialRoute(
    this.name, {
    CanonicalPath<Object?>? path,
    Widget? child,
    this.noTransition = false,
    this.patternName,
  }) : path = path ?? (PatternPath.root / name).toCanonical(),
       _child = child;

  final String name;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  final CanonicalPath<Object?> path;

  final Widget? _child;
  final bool noTransition;
  final String? patternName;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) {
    final body = _child ?? Scaffold(body: Text(name));
    if (noTransition) {
      return NoTransitionRouterPage<void>(
        key: pageKey,
        path: path,
        patternPath: patternPath,
        patternPathName: patternName,
        child: body,
      );
    }
    return RouterMaterialPage<void>(
      key: pageKey,
      path: path,
      patternPath: patternPath,
      patternPathName: patternName,
      child: body,
    );
  }
}

final class _DialogModalRoute extends ModalNavigationRoute<void> {
  _DialogModalRoute(this.name, this.content)
    : path = (PatternPath.root / name).toCanonical();

  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  final String content;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  WidgetBuilder get builder =>
      (_) => AlertDialog(content: Text(content));
}

final class _Resolver implements RouteResolver<_Entry> {
  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required _Entry entryType,
    required RouteStackMutationType mutationType,
  }) {
    if (parseResult case RouteParseSuccess(:final routes)) {
      return RouteResolveProceed(routes, mutationType);
    }
    return const RouteResolveRejected('missing');
  }
}

final class _PopGuardedScreen extends StatelessWidget {
  const _PopGuardedScreen({
    required this.label,
    required this.canPop,
    required this.onBlockedPop,
  });

  final String label;
  final bool canPop;
  final void Function() onBlockedPop;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: canPop,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) onBlockedPop();
    },
    child: Scaffold(body: Text(label)),
  );
}

final class _WrappedGatedPush extends RouterEvent
    with CompletableEventMixin
    implements DelegatableEvent<_InnerPush> {
  _WrappedGatedPush(this.inner, {super.policy});

  final _InnerPush inner;

  @override
  _InnerPush get event => inner;
}

final class _InnerPush {
  _InnerPush(this.route, {this.gate});
  final NavigationRoute route;
  final Completer<void>? gate;
}

final class _InnerPushCommand extends Command<RouterState, _InnerPush> {
  _InnerPushCommand(this.started);
  final List<IdentityKey> started;

  @override
  Type get eventType => _InnerPush;

  @override
  Future<void> execute(CommandContext<RouterState, _InnerPush> context) async {
    started.add(context.event.route.key);
    final gate = context.event.gate;
    if (gate != null) await gate.future;
    context.emit(
      RouterState(stack: [...context.currentState.stack, context.event.route]),
    );
  }
}

final class _CustomDelegate extends NavigationRouterDelegate {
  _CustomDelegate({required super.router, super.pageDecorator});

  int decorateCount = 0;

  @override
  Page<dynamic> decoratePage(NavigationRoute route, Page<dynamic> page) {
    decorateCount++;
    return super.decoratePage(route, page);
  }
}

void main() {
  testWidgets(
    'V-T-NV-RTR-006 PopScope intercepts popRoute after onSystemBack',
    (tester) async {
      var blockedRoot = 0;
      var blockedChild = 0;
      var overlayCalls = 0;
      var consumeWithOverlay = false;

      final router = RouterStateMachine(
        initialRoutes: [
          _MaterialRoute(
            'root',
            child: _PopGuardedScreen(
              label: 'root',
              canPop: false,
              onBlockedPop: () => blockedRoot++,
            ),
          ),
        ],
      );
      await router.init();
      router.onSystemBack = () async {
        overlayCalls++;
        return consumeWithOverlay;
      };
      final delegate = NavigationRouterDelegate(router: router);
      addTearDown(delegate.dispose);
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      expect(await delegate.popRoute(), isTrue);
      expect(blockedRoot, 1);
      expect(overlayCalls, 1);
      expect(router.currentState.length, 1);

      await router.pushRoute(
        _MaterialRoute(
          'guarded',
          child: _PopGuardedScreen(
            label: 'guarded',
            canPop: false,
            onBlockedPop: () => blockedChild++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      consumeWithOverlay = true;
      expect(await delegate.popRoute(), isTrue);
      expect(blockedChild, 0);
      expect(overlayCalls, 2);

      consumeWithOverlay = false;
      expect(await delegate.popRoute(), isTrue);
      expect(blockedChild, 1);
      expect(router.currentState.length, 2);

      await router.pushRoute(_MaterialRoute('plain'));
      await tester.pumpAndSettle();
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('guarded'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'V-T-NV-RTR-006 decoratePage, RouterMaterialPage, NoTransitionRouterPage, '
    'and ModalNavigationRoute work end-to-end',
    (tester) async {
      final transitions = <RouteTransition>[];
      final detector = StrayModalRouteDetector(
        onStrayModalDetected: (_) => fail('unexpected stray popup'),
      );
      final router = RouterStateMachine(
        initialRoutes: [_MaterialRoute('root', patternName: 'screen.root')],
      );
      await router.init();

      final delegate = _CustomDelegate(
        router: router,
        pageDecorator: (route, page) {
          Widget wrap(Widget child) => Banner(
            message: 'BND',
            location: BannerLocation.topStart,
            child: child,
          );
          return switch (page) {
            RouterMaterialPage<dynamic>(:final child) => page.withChild(
              wrap(child),
            ),
            NoTransitionRouterPage<dynamic>(:final child) => page.withChild(
              wrap(child),
            ),
            _ => page,
          };
        },
      );
      final observedDelegate = NavigationRouterDelegate(
        router: router,
        observers: [detector],
        onTransition: transitions.add,
      );
      addTearDown(delegate.dispose);
      addTearDown(observedDelegate.dispose);
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MaterialApp.router(
          debugShowCheckedModeBanner: false,
          routerDelegate: delegate,
        ),
      );
      expect(find.byType(Banner), findsOneWidget);
      expect(delegate.decorateCount, 1);
      await tester.pumpWidget(
        MaterialApp.router(
          debugShowCheckedModeBanner: false,
          routerDelegate: delegate,
        ),
      );
      expect(delegate.decorateCount, 1);

      await router.pushRoute(_MaterialRoute('instant', noTransition: true));
      await tester.pump();
      expect(find.text('instant'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp.router(routerDelegate: observedDelegate),
      );
      await router.pushRoute(_DialogModalRoute('confirm', 'Router Owned'));
      await tester.pumpAndSettle();
      expect(find.text('Router Owned'), findsOneWidget);
      expect(
        transitions.any((t) => t.type == RouteStackMutationType.push),
        true,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'V-T-NV-RTR-006 StrayModalRouteDetector exempts Material internal popups '
    'and flags stray dialogs',
    (tester) async {
      final stray = <Route<dynamic>>[];
      final detector = StrayModalRouteDetector(
        onStrayModalDetected: stray.add,
        assertInDebug: false,
      );
      final router = RouterStateMachine(
        initialRoutes: [
          _MaterialRoute(
            'home',
            child: Scaffold(
              body: Column(
                children: [
                  DropdownButton<String>(
                    value: 'a',
                    items: const [
                      DropdownMenuItem(value: 'a', child: Text('Option A')),
                      DropdownMenuItem(value: 'b', child: Text('Option B')),
                    ],
                    onChanged: (_) {},
                  ),
                  PopupMenuButton<String>(
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'x', child: Text('Menu X')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
      await router.init();
      final delegate = NavigationRouterDelegate(
        router: router,
        observers: [detector],
      );
      addTearDown(delegate.dispose);
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      await tester.tap(find.text('Option A'));
      await tester.pumpAndSettle();
      expect(stray, isEmpty);
      await tester.tap(find.text('Option B').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(stray, isEmpty);
      await tester.tap(find.text('Menu X'));
      await tester.pumpAndSettle();

      final ctx = tester.element(find.byType(Scaffold));
      unawaited(
        showDialog<void>(
          context: ctx,
          builder: (_) => const AlertDialog(content: Text('Raw')),
        ),
      );
      await tester.pumpAndSettle();
      expect(stray, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('V-T-NV-RTR-006 setInitialRoutePath preserves root query and '
      'setRestoredRoutePath forwards restored paths', () async {
    const tabParam = QueryParam<int>(name: 'tab', codec: PathCodecs.integer);
    final homePattern = PatternPath.root.query(tabParam);
    final parser = PatternRouteParser([
      RouteDefinition<int>(
        pattern: homePattern,
        name: 'homeTab',
        builder: (p) => [_MaterialRoute('tab:${p.params}', path: p)],
      ),
      RouteDefinition<()>(
        pattern: PatternPath.root / 'item' / '7',
        name: 'item7',
        builder: (p) => [_MaterialRoute('item7', path: p)],
      ),
    ]);
    final router = RouterStateMachine(
      initialRoutes: [_MaterialRoute('boot')],
      parser: parser,
      resolver: _Resolver(),
    );
    await router.init();
    addTearDown(router.dispose);
    final delegate = NavigationRouterDelegate(
      router: router,
      entryType: _Entry.deepLink,
      enableWebUrlSync: true,
    );
    addTearDown(delegate.dispose);

    await delegate.setInitialRoutePath('/');
    expect(
      router.currentState.currentRoute.key,
      const ValueIdentityKey<String>('boot'),
    );
    await delegate.setInitialRoutePath('/?tab=3');
    expect(
      router.currentState.currentRoute.key,
      const ValueIdentityKey<String>('tab:3'),
    );
    expect(delegate.currentConfiguration, '/?tab=3');

    await delegate.setInitialRoutePath('/item/7');
    expect(
      router.currentState.currentRoute.key,
      const ValueIdentityKey<String>('tab:3'),
    );

    await delegate.setRestoredRoutePath('/');
    expect(
      router.currentState.currentRoute.key,
      const ValueIdentityKey<String>('tab:3'),
    );
    await delegate.setRestoredRoutePath('/item/7');
    expect(
      router.currentState.currentRoute.key,
      const ValueIdentityKey<String>('item7'),
    );
  });

  test(
    'V-T-NV-RTR-006 PatternRouteParser invokes onAliasMatched only on aliases '
    'and RouterStateMachine unwraps DelegatableEvent queue policy',
    () async {
      const id = PathParam<int>(name: 'id', codec: PathCodecs.integer);
      final itemPattern = PatternPath.root
          .literal('item')
          .param(id)
          .withAliases([PatternPath.root.literal('legacy').param(id)]);
      final matchedAliases = <String>[];
      final parser = PatternRouteParser([
        RouteDefinition<int>(
          pattern: itemPattern,
          name: 'item',
          builder: (p) => [_MaterialRoute('item:${p.params}', path: p)],
        ),
      ], onAliasMatched: (uri, _) => matchedAliases.add(uri.path));

      expect(
        parser.parseResult(Uri.parse('/item/4')),
        isA<RouteParseSuccess>(),
      );
      expect(matchedAliases, isEmpty);
      expect(
        parser.parseResult(Uri.parse('/legacy/4')),
        isA<RouteParseSuccess>(),
      );
      expect(matchedAliases, ['/legacy/4']);

      final gate = Completer<void>();
      final started = <IdentityKey>[];
      final router = RouterStateMachine(
        initialRoutes: [_MaterialRoute('root')],
        extraCommands: [_InnerPushCommand(started)],
      );
      await router.init();
      addTearDown(router.dispose);

      final first = router.addCompletable(
        _WrappedGatedPush(_InnerPush(_MaterialRoute('active'), gate: gate)),
      );
      final dropped = router.addCompletable(
        _WrappedGatedPush(
          _InnerPush(_MaterialRoute('dropped')),
          policy: RouterQueuePolicy.droppable,
        ),
      );
      await dropped;
      expect(started, const [ValueIdentityKey<String>('active')]);

      final stale = router.addCompletable(
        _WrappedGatedPush(_InnerPush(_MaterialRoute('stale'))),
      );
      final latest = router.addCompletable(
        _WrappedGatedPush(
          _InnerPush(_MaterialRoute('latest')),
          policy: RouterQueuePolicy.restartable,
        ),
      );
      await stale;
      gate.complete();
      await Future.wait([first, latest]);
      expect(started, const [
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('latest'),
      ]);
      expect(router.currentState.stack.map((r) => r.key), const [
        ValueIdentityKey<String>('root'),
        ValueIdentityKey<String>('active'),
        ValueIdentityKey<String>('latest'),
      ]);
    },
  );

  testWidgets(
    'V-T-NV-RTR-006 RouterNavigatorObserver and RouterHistoryStore track '
    'typed transitions and ring history cleanly',
    (tester) async {
      final navObserver = RouterNavigatorObserver();
      final recorded = <NavigatorTransitionRecord>[];
      final sub = navObserver.transitions.listen(recorded.add);
      addTearDown(sub.cancel);
      addTearDown(navObserver.dispose);

      final aPattern = PatternPath.root / 'a';
      final bPattern = PatternPath.root / 'b';
      final root = _MaterialRoute('root', patternName: 'RootScreen');
      final routeA = _MaterialRoute('a', path: aPattern.toCanonical());
      final routeB = _MaterialRoute('b', path: bPattern.toCanonical());

      final router = RouterStateMachine(initialRoutes: [root]);
      await router.init();
      final store = RouterHistoryStore(router, maxEntries: 2);
      addTearDown(store.dispose);
      addTearDown(router.dispose);

      expect(store.current.length, 1);
      expect(store.current.latest?.source, RouterHistorySource.initial);

      final delegate = NavigationRouterDelegate(
        router: router,
        observers: [navObserver],
      );
      addTearDown(delegate.dispose);
      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      await router.pushRoute(routeA);
      await tester.pumpAndSettle();
      await router.pushRoute(routeB);
      await tester.pumpAndSettle();
      await router.pop();
      await tester.pumpAndSettle();

      expect(recorded.first.patternPathName, 'RootScreen');
      expect(
        recorded.map((r) => r.event),
        containsAll([NavigatorRouteEvent.didPush, NavigatorRouteEvent.didPop]),
      );

      expect(store.current.length, 2);
      expect(store.current.latest?.currentPath, aPattern.toCanonical());
      expect(store.current.previous?.currentPath, bPattern.toCanonical());
      expect(store.current.matchingPattern(aPattern), hasLength(1));

      store.clear();
      expect(store.current.isEmpty, isTrue);

      navObserver.dispose();
      navObserver.dispose();
      store.dispose();
      store.dispose();
      expect(navObserver.isDisposed, isTrue);
      expect(navObserver.latest, isNull);
      expect(store.isDisposed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
