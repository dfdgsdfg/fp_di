import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

enum _Entry { deepLink }

final class _TestRoute extends NavigationRoute {
  _TestRoute(this.name, {CanonicalPath<Object?>? path, this.buildWidget})
    : path = path ?? (PatternPath.root / name).toCanonical();

  final String name;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  final CanonicalPath<Object?> path;

  final Widget Function(BuildContext context)? buildWidget;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => NoTransitionRouterPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    child: buildWidget != null
        ? Builder(builder: buildWidget!)
        : Center(child: Text(name)),
  );
}

final class _SimpleResolver implements RouteResolver<_Entry> {
  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required _Entry entryType,
    required RouteStackMutationType mutationType,
  }) => switch (parseResult) {
    RouteParseSuccess(:final routes) => RouteResolveProceed(
      routes,
      mutationType,
    ),
    RouteParseFailure() => const RouteResolveRejected('unmatched'),
  };
}

final class _SessionOnlyEvent extends RouterEvent with CompletableEventMixin {
  _SessionOnlyEvent(this.keyName);
  final String keyName;
}

final class _SessionOnlyCommand
    extends Command<RouterState, _SessionOnlyEvent> {
  const _SessionOnlyCommand(this.tag);
  final String tag;

  @override
  void execute(CommandContext<RouterState, _SessionOnlyEvent> context) {
    final keyName = '$tag:${context.event.keyName}';
    context.emit(
      RouterState(stack: [...context.currentState.stack, _TestRoute(keyName)]),
    );
  }
}

final class _GuestRouter extends RouterStateMachine {
  _GuestRouter()
    : super(
        initialRoutes: [_TestRoute('guest-home')],
        parser: PatternRouteParser([
          RouteDefinition<()>(
            pattern: PatternPath.root / 'login',
            name: 'login',
            builder: (p) => [_TestRoute('guest-login', path: p)],
          ),
        ]),
        resolver: _SimpleResolver(),
      );
}

final class _SessionRouter extends RouterStateMachine {
  _SessionRouter(String tag)
    : super(
        initialRoutes: [_TestRoute('member-home')],
        parser: PatternRouteParser([
          RouteDefinition<()>(
            pattern: PatternPath.root / 'inbox',
            name: 'inbox',
            builder: (p) => [_TestRoute('$tag-inbox', path: p)],
          ),
        ]),
        resolver: _SimpleResolver(),
        extraCommands: [_SessionOnlyCommand(tag)],
      );
}

final class _StatefulLeaf extends StatefulWidget {
  const _StatefulLeaf({required this.label, required this.mounts});
  final String label;
  final List<String> mounts;

  @override
  State<_StatefulLeaf> createState() => _StatefulLeafState();
}

class _StatefulLeafState extends State<_StatefulLeaf> {
  int counter = 0;

  @override
  void initState() {
    super.initState();
    widget.mounts.add(widget.label);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => counter++),
    child: Text('${widget.label}:$counter'),
  );
}

void main() {
  group('V-T-NV-RTR-007 RouterProxy', () {
    test(
      'switches independent routers, isolates emissions, and exposes state',
      () async {
        final guestRouter = _GuestRouter();
        final sessionRouter = _SessionRouter('u1');
        await guestRouter.init();
        await sessionRouter.init();
        addTearDown(guestRouter.dispose);
        addTearDown(sessionRouter.dispose);

        final switching = RouterProxy(
          initialRouter: guestRouter,
          initialScopeId: 'guest',
        );
        final history = RouterHistoryStore(switching, maxEntries: 10);
        addTearDown(history.dispose);
        addTearDown(switching.dispose);

        expect(switching.activeRouter, same(guestRouter));
        expect(switching.activeScopeId, 'guest');
        expect(switching.scopeGeneration, 0);
        expect(switching.currentState.scopeId, 'guest');
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('guest-home'),
        );

        await switching.addCompletable(
          ResolveRawPathRouterEvent(
            Uri.parse('/login'),
            entryType: _Entry.deepLink,
            mutationType: RouteStackMutationType.push,
          ),
        );
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('guest-login'),
        );

        // Switch to independent sessionRouter.
        switching.switchRouter(sessionRouter, scopeId: 'session-u1');
        expect(switching.activeRouter, same(sessionRouter));
        expect(switching.activeScopeId, 'session-u1');
        expect(switching.scopeGeneration, 1);
        expect(switching.currentState.scopeId, 'session-u1');
        expect(switching.currentState.scopeGeneration, 1);
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('member-home'),
        );

        // Mutations on the detached guestRouter MUST NOT leak through.
        await guestRouter.pushRoute(_TestRoute('stale-guest'));
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('member-home'),
        );

        // Scoped parser & custom command on sessionRouter work directly.
        await switching.addCompletable(_SessionOnlyEvent('feed'));
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('u1:feed'),
        );

        await switching.addCompletable(
          ResolveRawPathRouterEvent(
            Uri.parse('/inbox'),
            entryType: _Entry.deepLink,
            mutationType: RouteStackMutationType.push,
          ),
        );
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('u1-inbox'),
        );

        // Single RouterHistoryStore tracked transitions across switch.
        expect(history.current.entries.map((e) => e.currentRoute?.key), const [
          ValueIdentityKey<String>('guest-home'),
          ValueIdentityKey<String>('guest-login'),
          ValueIdentityKey<String>('member-home'),
          ValueIdentityKey<String>('u1:feed'),
          ValueIdentityKey<String>('u1-inbox'),
        ]);

        // Switch back to guestRouter; expired sessionRouter stays isolated.
        switching.switchRouter(guestRouter, scopeId: 'guest');
        expect(switching.scopeGeneration, 2);
        await sessionRouter.pushRoute(_TestRoute('stale-session'));
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('stale-guest'),
        );

        // Switching to a disposed router throws StateError.
        final deadRouter = _GuestRouter();
        await deadRouter.init();
        await deadRouter.dispose();
        expect(
          () => switching.switchRouter(deadRouter),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'chains global onSystemBack ahead of active router onSystemBack',
      () async {
        final routerA = _GuestRouter();
        final routerB = _SessionRouter('b');
        await routerA.init();
        await routerB.init();
        addTearDown(routerA.dispose);
        addTearDown(routerB.dispose);

        final calls = <String>[];
        routerA.onSystemBack = () async {
          calls.add('a');
          return true;
        };
        routerB.onSystemBack = () async {
          calls.add('b');
          return false;
        };

        final switching = RouterProxy(initialRouter: routerA);
        addTearDown(switching.dispose);

        expect(await switching.onSystemBack!.call(), isTrue);
        expect(calls, ['a']);

        // Global overlay-style handler consumes first without calling active.
        var consumeGlobal = true;
        switching.onSystemBack = () async {
          calls.add('global');
          return consumeGlobal;
        };
        expect(await switching.onSystemBack!.call(), isTrue);
        expect(calls, ['a', 'global']);

        // When global falls through, active routerB handler runs.
        consumeGlobal = false;
        switching.switchRouter(routerB);
        expect(await switching.onSystemBack!.call(), isFalse);
        expect(calls, ['a', 'global', 'global', 'b']);

        // Swapping active router with no active handler leaves only global.
        routerA.onSystemBack = null;
        switching.switchRouter(routerA);
        expect(await switching.onSystemBack!.call(), isFalse);
        expect(calls, ['a', 'global', 'global', 'b', 'global']);
      },
    );

    testWidgets(
      'NavigationRouterDelegate applies activePageDecorator, isolates pages across '
      'generations, and filters expired PopRouterEvent.forPage',
      (tester) async {
        final mounts = <String>[];
        final sharedPath = (PatternPath.root / 'feed').toCanonical();

        RouterStateMachine makeFeedRouter(String label) => RouterStateMachine(
          initialRoutes: [
            _TestRoute(
              'feed',
              path: sharedPath,
              buildWidget: (_) => _StatefulLeaf(label: label, mounts: mounts),
            ),
          ],
        );

        RoutePageDecorator makeDecorator(String badge) => (route, page) {
          if (page is NoTransitionRouterPage<dynamic>) {
            return page.withChild(
              KeyedSubtree(
                key: ValueKey<String>('dec-$badge-${route.key}'),
                child: Column(children: [Text('scope:$badge'), page.child]),
              ),
            );
          }
          return page;
        };

        final router1 = makeFeedRouter('r1');
        final router2 = makeFeedRouter('r2');
        await router1.init();
        await router2.init();
        addTearDown(router1.dispose);
        addTearDown(router2.dispose);

        final switching = RouterProxy(
          initialRouter: router1,
          initialScopeId: 's1',
          initialPageDecorator: makeDecorator('s1'),
        );
        final delegate = NavigationRouterDelegate(router: switching);
        addTearDown(delegate.dispose);
        addTearDown(switching.dispose);

        await tester.pumpWidget(
          MaterialApp.router(
            debugShowCheckedModeBanner: false,
            routerDelegate: delegate,
          ),
        );
        expect(find.text('scope:s1'), findsOneWidget);
        expect(find.text('r1:0'), findsOneWidget);

        await tester.tap(find.text('r1:0'));
        await tester.pump();
        expect(find.text('r1:1'), findsOneWidget);

        final gen0Identity = switching.currentState.pageIdentityAt(0);
        expect(gen0Identity.hasPrefix(RouterState.scopePrefix(1)), isFalse);

        // Switch to router2 with identical route key + path -> fresh Page.
        switching.switchRouter(
          router2,
          scopeId: 's2',
          pageDecorator: makeDecorator('s2'),
        );
        await tester.pumpAndSettle();
        expect(find.text('scope:s2'), findsOneWidget);
        expect(find.text('r2:0'), findsOneWidget);
        expect(mounts, ['r1', 'r2']);

        // Push detail route on router2 and verify gen0 vs gen1 PopRouterEvent.
        await switching.pushRoute(_TestRoute('detail'));
        await tester.pumpAndSettle();
        expect(switching.currentState.length, 2);

        // Stale gen0 pageIdentity MUST be dropped.
        await switching.addCompletable(PopRouterEvent.forPage(gen0Identity));
        expect(switching.currentState.length, 2);

        // Current gen1 pageIdentity translates and pops detail cleanly.
        final gen1DetailIdentity = switching.currentState.pageIdentityAt(1);
        expect(
          gen1DetailIdentity.hasPrefix(RouterState.scopePrefix(1)),
          isTrue,
        );
        await switching.addCompletable(
          PopRouterEvent.forPage(gen1DetailIdentity),
        );
        expect(switching.currentState.length, 1);
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('feed'),
        );

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    test('dispose is idempotent, settles subsequent dispatches, and honors '
        'disposeActiveOnDispose', () async {
      final ownedRouter = _GuestRouter();
      final unownedRouter = _GuestRouter();
      await ownedRouter.init();
      await unownedRouter.init();

      final nonOwning = RouterProxy(initialRouter: unownedRouter);
      await nonOwning.dispose();
      await nonOwning.dispose();
      expect(nonOwning.isDisposed, isTrue);
      expect(unownedRouter.isDisposed, isFalse);

      // Dispatch after dispose settles without mutating.
      await nonOwning.pushRoute(_TestRoute('after'));
      expect(unownedRouter.currentState.length, 1);

      final owning = RouterProxy(
        initialRouter: ownedRouter,
        disposeActiveOnDispose: true,
      );
      await owning.dispose();
      expect(owning.isDisposed, isTrue);
      expect(ownedRouter.isDisposed, isTrue);
      await unownedRouter.dispose();
    });

    test('pageIdentityAt matches monoid concatenation across generation zero, '
        'positive generations, scoped route keys, and root/non-root paths', () {
      final rootRoute = _TestRoute('root', path: CanonicalPath.root);
      final scopedKey =
          const ValueIdentityKey<String>('flow') /
          const ValueIdentityKey<String>('step');
      final scopedRoute = _ScopedRoute(scopedKey);

      final gen0 = RouterState(
        stack: [rootRoute, scopedRoute],
        scopeGeneration: 0,
      );
      expect(
        gen0.pageIdentityAt(0),
        rootRoute.key /
            const ValueIdentityKey<int>(0) /
            rootRoute.path.identityKey,
      );
      expect(
        gen0.pageIdentityAt(1),
        scopedRoute.key /
            const ValueIdentityKey<int>(1) /
            scopedRoute.path.identityKey,
      );
      expect(
        gen0.pageIdentityAt(0).hashCode,
        (rootRoute.key /
                const ValueIdentityKey<int>(0) /
                rootRoute.path.identityKey)
            .hashCode,
      );

      final scopedGen0 = gen0.withScope(scopeId: 's0', scopeGeneration: 0);
      expect(
        scopedGen0.pageIdentityAt(0),
        RouterState.scopePrefix(0) /
            rootRoute.key /
            const ValueIdentityKey<int>(0) /
            rootRoute.path.identityKey,
      );
      expect(RouterState.scopePrefix(0), isNot(IdentityKey.root));

      final gen3 = gen0.withScope(scopeId: 's3', scopeGeneration: 3);
      for (var i = 0; i < gen3.length; i++) {
        final route = gen3.stack[i];
        final expected =
            RouterState.scopePrefix(3) /
            route.key /
            ValueIdentityKey<int>(i) /
            route.path.identityKey;
        expect(gen3.pageIdentityAt(i), expected);
        expect(gen3.pageIdentityAt(i).hashCode, expected.hashCode);
      }

      expect(
        RouterState.scopePrefix(1),
        isNot(
          equals(const TypedIdentityKey<RouterState>(ValueIdentityKey<int>(1))),
        ),
      );
    });
  });
}

final class _ScopedRoute extends NavigationRoute {
  _ScopedRoute(this.key)
    : path = (PatternPath.root / 'flow' / 'step').toCanonical();

  @override
  final IdentityKey key;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      RouterModalPage<void>(key: pageKey);
}
