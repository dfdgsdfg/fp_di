import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

enum _Phase { a, b, c }

SupervisorPlan<_Phase> _multiHopPlan() => SupervisorPlan<_Phase>(
  initial: _Phase.a,
  transitions: const {
    _Phase.a: {_Phase.b},
    _Phase.b: {_Phase.c},
    _Phase.c: {_Phase.a},
  },
);

final class _TestRoute extends NavigationRoute {
  _TestRoute(this.name, {this.tag = 'default', CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / name).toCanonical();

  final String name;
  final String tag;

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
    child: Text('$tag:$name'),
  );
}

final class _AnimatedRoute extends NavigationRoute {
  _AnimatedRoute(this.name, {this.tag = 'default'})
    : path = (PatternPath.root / name).toCanonical();

  final String name;
  final String tag;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => MaterialPage<void>(
    key: pageKey,
    name: path.toString(),
    child: Text('$tag:$name'),
  );
}

final class _BlockingEvent extends RouterEvent {
  const _BlockingEvent(this.gate);
  final Completer<void> gate;
}

final class _BlockingCommand extends Command<RouterState, _BlockingEvent> {
  @override
  Future<void> execute(CommandContext<RouterState, _BlockingEvent> context) =>
      context.event.gate.future;
}

final class _PlanEvent {
  const _PlanEvent();
}

final class _PlanVm extends CommandStateMachine<int, _PlanEvent> {
  _PlanVm(NavigationRouter router) : super(initialState: 0) {
    onPlan<_PlanEvent>(
      (_) => RouterPlanSteps.push<int, _PlanEvent>(
        router: router,
        buildRoute: (_) => _TestRoute('late'),
      ),
    );
  }
}

final class _MapParser implements RouteParser {
  @override
  RouteParseResult parseResult(Uri uri) {
    final canonical = (PatternPath.root / uri.pathSegments.join('/'))
        .toCanonical();
    return RouteParseSuccess(canonical, [
      _TestRoute(uri.pathSegments.join('-'), path: canonical),
    ]);
  }
}

final class _MapResolver implements RouteResolver<Object?> {
  @override
  RouteResolveResult resolve(
    RouteParseResult parsed, {
    Object? entryType,
    required RouteStackMutationType mutationType,
  }) => switch (parsed) {
    RouteParseSuccess(:final routes) => RouteResolveProceed(
      routes,
      mutationType,
    ),
    RouteParseFailure() => const RouteResolveRejected('not-found'),
  };
}

void main() {
  group('Adversarial router, proxy, and supervisor regressions', () {
    testWidgets(
      'H1: nested RouterProxy(gen 0) wrapping RouterSupervisor(gen 1) never '
      'collides with outer switch to gen 1 for identical route/key/index',
      (tester) async {
        final guestSup = RouterSupervisor<_Phase>(
          plan: _multiHopPlan(),
          initialRoutes: [_TestRoute('home', tag: 'seed')],
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [_TestRoute('home', tag: 'guest')],
            ),
            scopeId: 'guest-${phase.name}',
          ),
        );
        await guestSup.init();
        final sessionRouter = RouterStateMachine(
          initialRoutes: [_TestRoute('home', tag: 'session')],
        );
        await sessionRouter.init();

        final outer = RouterProxy(
          initialRouter: guestSup,
          initialScopeId: 'guest-outer',
        );
        final decoratedScopes = <String>[];
        final delegate = NavigationRouterDelegate(router: outer);

        try {
          await tester.pumpWidget(
            MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerDelegate: delegate,
            ),
          );
          expect(find.text('guest:home'), findsOneWidget);
          final guestIdentity = outer.currentState.pageIdentityAt(0);

          outer.switchRouter(
            sessionRouter,
            scopeId: 'session',
            pageDecorator: (route, page) {
              decoratedScopes.add('session:${route.path}');
              return page;
            },
          );
          await tester.pumpAndSettle();

          final sessionIdentity = outer.currentState.pageIdentityAt(0);
          expect(sessionIdentity, isNot(equals(guestIdentity)));
          expect(find.text('session:home'), findsOneWidget);
          expect(find.text('guest:home'), findsNothing);
          expect(decoratedScopes, ['session:/home']);

          // Stale pop from outer(0)/inner(1) MUST NOT pop outer(1) stack.
          await sessionRouter.pushRoute(_TestRoute('detail', tag: 'session'));
          await outer.addCompletable(PopRouterEvent.forPage(guestIdentity));
          expect(sessionRouter.currentState.length, 2);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          delegate.dispose();
          await outer.dispose();
          await guestSup.dispose();
          await sessionRouter.dispose();
        }
      },
    );

    test('M2 & HIGH-06: nested RouterProxy composes activePageDecorator and '
        'disposes nested proxy when disposeActiveOnDispose is true', () async {
      final leaf = RouterStateMachine(initialRoutes: [_TestRoute('home')]);
      await leaf.init();
      final calls = <String>[];
      final inner = RouterProxy(
        initialRouter: leaf,
        initialPageDecorator: (route, page) {
          calls.add('inner');
          return page;
        },
        disposeActiveOnDispose: true,
      );
      final outer = RouterProxy(
        initialRouter: inner,
        initialPageDecorator: (route, page) {
          calls.add('outer');
          return page;
        },
        disposeActiveOnDispose: true,
      );

      final composed = outer.activePageDecorator;
      expect(composed, isNotNull);
      final route = _TestRoute('home');
      composed!(route, route.buildPage(const ValueKey('k')));
      expect(calls, ['inner', 'outer']);

      await outer.dispose();
      expect(outer.isDisposed, isTrue);
      expect(inner.isDisposed, isTrue);
      expect(leaf.isDisposed, isTrue);
    });

    test(
      'HIGH-01 & L2: RouterProxy.onSystemBack re-reads current active router '
      'after async switch and clearOnSystemBack clears matching handler',
      () async {
        final r1 = RouterStateMachine(initialRoutes: [_TestRoute('r1')]);
        final r2 = RouterStateMachine(initialRoutes: [_TestRoute('r2')]);
        await r1.init();
        await r2.init();
        var r1BackCalls = 0;
        var r2BackCalls = 0;
        r1.onSystemBack = () async {
          r1BackCalls++;
          return true;
        };
        r2.onSystemBack = () async {
          r2BackCalls++;
          return true;
        };

        final proxy = RouterProxy(initialRouter: r1);
        final gate = Completer<void>();
        Future<bool> globalBack() async {
          await gate.future;
          return false;
        }

        proxy.onSystemBack = globalBack;
        final backFuture = proxy.onSystemBack!();
        proxy.switchRouter(r2);
        gate.complete();
        expect(await backFuture, isTrue);
        expect(r1BackCalls, 0);
        expect(r2BackCalls, 1);

        expect(proxy.clearOnSystemBack(() async => false), isFalse);
        expect(proxy.clearOnSystemBack(globalBack), isTrue);
        expect(identical(proxy.onSystemBack, r2.onSystemBack), isTrue);

        await proxy.dispose();
        await r1.dispose();
        await r2.dispose();
      },
    );

    test(
      'H5 & L1: RouterSupervisor cancels outgoing and rollback CancelTokens '
      'and isolates teardown onDispose errors on committed transitions',
      () async {
        final tokens = <_Phase, CancelToken>{};
        CancelToken? failedToken;
        final reportedErrors = <Object>[];

        final sup = RouterSupervisor<_Phase>(
          plan: _multiHopPlan(),
          initialRoutes: [_TestRoute('seed')],
          onError: (error, _) => reportedErrors.add(error),
          factory: (phase, token) {
            if (phase == _Phase.c) {
              failedToken = token;
              throw StateError('c-boom');
            }
            tokens[phase] = token;
            return SupervisedRouteScope(
              router: RouterStateMachine(
                initialRoutes: [_TestRoute(phase.name)],
              ),
              onDispose: ({required exitTimedOut}) {
                if (phase == _Phase.a) {
                  throw StateError('a-teardown-boom');
                }
              },
            );
          },
        );
        await sup.init();
        expect(tokens[_Phase.a]!.isCancelled, isFalse);

        // Transition a -> b commits cleanly despite a's teardown throwing, and
        // cancels a's CancelToken.
        expect(await sup.tryTransitionTo(_Phase.b), isTrue);
        expect(sup.currentKey, _Phase.b);
        expect(tokens[_Phase.a]!.isCancelled, isTrue);
        expect(tokens[_Phase.b]!.isCancelled, isFalse);
        expect(reportedErrors, hasLength(1));

        // Failed transition b -> c rolls back and cancels c's CancelToken.
        await expectLater(sup.transitionTo(_Phase.c), throwsStateError);
        expect(failedToken, isNotNull);
        expect(failedToken!.isCancelled, isTrue);
        expect(sup.currentKey, _Phase.b);

        await sup.dispose();
        expect(tokens[_Phase.b]!.isCancelled, isTrue);
      },
    );

    testWidgets(
      'M1 & L4: nested RouterSupervisor matches only its own outgoing pages '
      'and skips exit wait on final dispose',
      (tester) async {
        final tracker = RouteExitTracker();
        final hookLog = <String>[];
        final sup = RouterSupervisor<_Phase>(
          plan: _multiHopPlan(),
          initialRoutes: [_AnimatedRoute('seed')],
          exitTracker: tracker,
          exitTimeout: const Duration(milliseconds: 1200),
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [_AnimatedRoute('home', tag: phase.name)],
            ),
            onDispose: ({required exitTimedOut}) {
              hookLog.add('${phase.name}:$exitTimedOut');
            },
          ),
        );
        await sup.init();

        final outer = RouterProxy(
          initialRouter: RouterStateMachine(initialRoutes: [_TestRoute('pre')]),
        );
        outer.switchRouter(sup, scopeId: 'sup-wrapper');
        final delegate = NavigationRouterDelegate(
          router: outer,
          observers: [tracker],
        );

        try {
          await tester.pumpWidget(
            MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerDelegate: delegate,
            ),
          );
          await tester.pumpAndSettle();

          // Transition a -> b inside outer proxy (gen 1) waits for a's exit
          // animation and completes without timing out.
          final ab = sup.transitionTo(_Phase.b);
          await tester.pump();
          expect(hookLog, isEmpty);
          await tester.pumpAndSettle();
          await ab;
          expect(hookLog, ['a:false']);

          // Transition b -> c also waits accurately instead of disposing early.
          final bc = sup.transitionTo(_Phase.c);
          await tester.pump();
          expect(hookLog, ['a:false']);
          await tester.pumpAndSettle();
          await bc;
          expect(hookLog, ['a:false', 'b:false']);

          // Final dispose while mounted does NOT wait 1200ms exitTimeout.
          final sw = Stopwatch()..start();
          await sup.dispose();
          sw.stop();
          expect(sw.elapsedMilliseconds, lessThan(400));
          expect(hookLog, ['a:false', 'b:false', 'c:false']);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          delegate.dispose();
          tracker.dispose();
          await outer.dispose();
        }
      },
    );

    test(
      'M3: unresponsive RouterSupervisor factory does not hang tryTransitionTo '
      'or dispose and cleans up late scope',
      () async {
        final stuckBuild = Completer<SupervisedRouteScope>();
        var lateDisposed = false;
        final sup = RouterSupervisor<_Phase>(
          plan: _multiHopPlan(),
          initialRoutes: [_TestRoute('seed')],
          factory: (phase, _) {
            if (phase == _Phase.b) return stuckBuild.future;
            return SupervisedRouteScope(
              router: RouterStateMachine(
                initialRoutes: [_TestRoute(phase.name)],
              ),
            );
          },
        );
        await sup.init();

        final stuckTransition = sup.tryTransitionTo(_Phase.b);
        await Future<void>.delayed(Duration.zero);

        await sup.dispose().timeout(const Duration(seconds: 2));
        expect(await stuckTransition, isFalse);
        expect(sup.isDisposed, isTrue);

        // Late-resolving factory scope is rolled back automatically.
        final lateRouter = RouterStateMachine(initialRoutes: [_TestRoute('b')]);
        stuckBuild.complete(
          SupervisedRouteScope(
            router: lateRouter,
            onDispose: ({required exitTimedOut}) {
              lateDisposed = true;
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(lateDisposed, isTrue);
        expect(lateRouter.isDisposed, isTrue);
      },
    );

    test('M6 & HIGH-04: RouterSupervisor.fromSignal steps through multi-hop '
        'A -> B -> C and routes factory errors to onError', () async {
      final invalidSignal = MutableSignal<_Phase>(_Phase.c);
      expect(
        () => RouterSupervisor<_Phase>.fromSignal(
          plan: SupervisorPlan<_Phase>(
            initial: _Phase.a,
            transitions: const {
              _Phase.a: {_Phase.b},
              _Phase.b: {_Phase.a},
            },
          ),
          keySignal: invalidSignal,
          initialRoutes: [_TestRoute('seed')],
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
          ),
        ),
        throwsArgumentError,
      );
      invalidSignal.dispose();

      final keySignal = MutableSignal<_Phase>(_Phase.a);
      final errors = <Object>[];
      var failC = false;
      final sup = RouterSupervisor<_Phase>.fromSignal(
        plan: _multiHopPlan(),
        keySignal: keySignal,
        initialRoutes: [_TestRoute('seed')],
        onError: (error, _) => errors.add(error),
        factory: (phase, _) {
          if (phase == _Phase.c && failC) {
            throw StateError('signal-c-failed');
          }
          return SupervisedRouteScope(
            router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
          );
        },
      );
      await sup.init();
      expect(sup.currentKey, _Phase.a);

      // Synchronous A -> B -> C multi-hop converges cleanly to C.
      keySignal.value = _Phase.b;
      keySignal.value = _Phase.c;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sup.currentKey, _Phase.c);
      expect(errors, isEmpty);

      // Error during signal transition is routed to onError without crashing.
      failC = true;
      keySignal.value = _Phase.a;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sup.currentKey, _Phase.a);

      keySignal.value = _Phase.b;
      keySignal.value = _Phase.c;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sup.currentKey, _Phase.b);
      expect(errors, hasLength(1));

      await sup.dispose();
      keySignal.dispose();
    });

    test('M5: cancelling CommandPlan cancels queued RouterPlanSteps before '
        'execution on a busy router', () async {
      final router = RouterStateMachine(
        initialRoutes: [_TestRoute('login')],
        extraCommands: [_BlockingCommand()],
      );
      await router.init();
      final vm = _PlanVm(router);
      await vm.init();

      final gate = Completer<void>();
      router.add(_BlockingEvent(gate));
      vm.add(const _PlanEvent());
      await Future<void>.delayed(Duration.zero);

      await vm.dispose();
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(router.currentState.currentPath.toString(), '/login');
      expect(router.currentState.length, 1);
      await router.dispose();
    });

    test(
      'M12 & MED-03: NavigationRouterDelegate buffers cold-start deep link '
      'until RouterSupervisor.init() and ignores malformed URIs safely',
      () async {
        final sup = RouterSupervisor<_Phase>(
          plan: _multiHopPlan(),
          initialRoutes: [_TestRoute('splash')],
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [_TestRoute('home')],
              parser: _MapParser(),
              resolver: _MapResolver(),
            ),
          ),
        );
        final delegate = NavigationRouterDelegate(router: sup);

        // Cold-start deep link arrives before sup.init().
        await delegate.setInitialRoutePath('/deal');
        // Malformed URI must not throw FormatException.
        await delegate.setNewRoutePath('http://[::1');

        await sup.init();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(sup.currentState.currentPath.toString(), '/deal');

        delegate.dispose();
        await sup.dispose();
      },
    );

    testWidgets(
      'L3 & MED-06: NavigationRouterDelegate reports departing route on pop '
      'and RouterModalPage implements RouterPageable and withBuilder',
      (tester) async {
        final transitions = <RouteTransition>[];
        final navObserver = RouterNavigatorObserver();
        final router = RouterStateMachine(initialRoutes: [_TestRoute('home')]);
        await router.init();
        final delegate = NavigationRouterDelegate(
          router: router,
          observers: [navObserver],
          onTransition: transitions.add,
        );

        try {
          await tester.pumpWidget(
            MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerDelegate: delegate,
            ),
          );
          await tester.pumpAndSettle();

          final modal = _SampleModalRoute();
          await router.pushRoute(modal);
          await tester.pumpAndSettle();
          expect(find.text('ModalBody'), findsOneWidget);
          expect(
            navObserver.latest?.path,
            (PatternPath.root / 'confirm').toCanonical(),
          );

          final builtModal =
              modal.buildPage(const ValueKey('m')) as RouterModalPage<void>;
          final wrapped = builtModal.withBuilder((_) => const Text('Wrapped'));
          expect(wrapped.path, modal.path);
          expect(wrapped.patternPath, modal.patternPath);
          expect(wrapped.key, builtModal.key);

          await router.pop();
          await tester.pumpAndSettle();
          expect(transitions.last.type, RouteStackMutationType.pop);
          expect(transitions.last.departing, same(modal));
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          delegate.dispose();
          navObserver.dispose();
          await router.dispose();
        }
      },
    );

    test(
      'Low #1 & Low #5: PatternRouteParser invokes onAliasMatched when typed '
      'primary param rejects alias literal, and RouterHistoryStore tracks '
      'scope switches and resets deduplication on clear',
      () async {
        const userId = PathParam<int>(name: 'id', codec: PathCodecs.integer);
        const queryId = QueryParam<int>(name: 'id', codec: PathCodecs.integer);
        final primary = (PatternPath.root / 'users').param(userId).withAliases([
          (PatternPath.root / 'users' / 'legacy').query(queryId),
        ]);
        final aliasCalls = <Uri>[];
        final parser = PatternRouteParser([
          RouteDefinition(
            pattern: primary,
            name: 'user',
            builder: (path) => [_TestRoute('user', path: path)],
          ),
        ], onAliasMatched: (uri, _) => aliasCalls.add(uri));

        final parsed = parser.parseResult(Uri.parse('/users/legacy?id=42'));
        expect(parsed, isA<RouteParseSuccess>());
        expect(aliasCalls, [Uri.parse('/users/legacy?id=42')]);

        // RouterHistoryStore tracks same-path scope switches and re-records
        // after clear().
        final r1 = RouterStateMachine(initialRoutes: [_TestRoute('home')]);
        final r2 = RouterStateMachine(initialRoutes: [_TestRoute('home')]);
        await r1.init();
        await r2.init();
        final proxy = RouterProxy(initialRouter: r1);
        final history = RouterHistoryStore(proxy);

        expect(history.current.length, 1);
        proxy.switchRouter(r2, scopeId: 's2');
        expect(history.current.length, 2);
        history.clear();
        expect(history.current.length, 0);
        proxy.switchRouter(r1, scopeId: 's1');
        expect(history.current.length, 1);

        history.dispose();
        await proxy.dispose();
        await r1.dispose();
        await r2.dispose();
      },
    );
  });
}

final class _SampleModalRoute extends ModalNavigationRoute<void> {
  @override
  IdentityKey get key => const ValueIdentityKey<String>('confirm');

  @override
  CanonicalPath<Object?> get path =>
      (PatternPath.root / 'confirm').toCanonical();

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / 'confirm';

  @override
  WidgetBuilder get builder =>
      (_) => const Text('ModalBody');
}
