import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

enum _Phase { guest, onboarding, session, suspended }

enum _NetworkAxis { online, maintenance }

final class _ScopeRoute extends NavigationRoute {
  _ScopeRoute(this.name);

  final String name;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  CanonicalPath<Object?> get path => (PatternPath.root / name).toCanonical();

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: name,
    child: Scaffold(body: Center(child: Text(name))),
  );
}

void main() {
  group('V-T-NV-RTR-008 Algebraic RouteScope Switching', () {
    test('RouteScopeGraph validates structure and computes closures and '
        'Mermaid diagrams', () {
      expect(
        () => RouteScopeGraph<_Phase>(
          initial: _Phase.guest,
          transitions: {
            _Phase.session: {_Phase.guest},
          },
        ),
        throwsArgumentError,
      );

      expect(
        () => RouteScopeGraph<_Phase>(
          initial: _Phase.guest,
          transitions: {
            _Phase.guest: {_Phase.onboarding},
          },
        ),
        throwsStateError,
      );

      expect(
        () => RouteScopeGraph<_Phase>(
          initial: _Phase.guest,
          transitions: {
            _Phase.guest: {_Phase.onboarding},
            _Phase.onboarding: {_Phase.guest},
            _Phase.suspended: {},
          },
        ),
        throwsStateError,
      );

      final graph = RouteScopeGraph<_Phase>(
        initial: _Phase.guest,
        transitions: {
          _Phase.guest: {_Phase.onboarding, _Phase.session},
          _Phase.onboarding: {_Phase.session},
          _Phase.session: {_Phase.suspended, _Phase.guest},
          _Phase.suspended: {},
        },
      );

      expect(graph.nodes, _Phase.values.toSet());
      expect(graph.reachableNodes, _Phase.values.toSet());
      expect(graph.terminalNodes, {_Phase.suspended});
      expect(graph.canTransition(_Phase.guest, _Phase.session), isTrue);
      expect(graph.canTransition(_Phase.suspended, _Phase.guest), isFalse);

      final mermaid = graph.toMermaid();
      expect(mermaid, startsWith('stateDiagram-v2\n  [*] --> _Phase.guest\n'));
      expect(mermaid, contains('_Phase.guest --> _Phase.session'));
    });

    test('RouteScopeGraph satisfies union semilattice laws, restrict, and '
        'Cartesian product projections', () {
      final g1 = RouteScopeGraph<_Phase>(
        initial: _Phase.guest,
        transitions: {
          _Phase.guest: {_Phase.onboarding},
          _Phase.onboarding: {_Phase.session},
          _Phase.session: {_Phase.guest},
        },
      );
      final g2 = RouteScopeGraph<_Phase>(
        initial: _Phase.guest,
        transitions: {
          _Phase.guest: {_Phase.session},
          _Phase.session: {_Phase.suspended},
          _Phase.suspended: {},
        },
      );
      final g3 = RouteScopeGraph<_Phase>(
        initial: _Phase.guest,
        transitions: {
          _Phase.guest: {_Phase.guest},
        },
      );

      // Join-semilattice laws: idempotence, commutativity, associativity.
      expect(g1.union(g1), g1);
      expect(g1.union(g2), g2.union(g1));
      expect(g1.union(g2).hashCode, g2.union(g1).hashCode);
      expect(g1.union(g2).union(g3), g1.union(g2.union(g3)));

      final mismatched = RouteScopeGraph<_Phase>(
        initial: _Phase.session,
        transitions: {_Phase.session: {}},
      );
      expect(() => g1.union(mismatched), throwsArgumentError);

      // restrict prunes edges and drops unreachable nodes cleanly.
      final withoutSuspended = g2.restrict((_, to) => to != _Phase.suspended);
      expect(withoutSuspended.nodes, {_Phase.guest, _Phase.session});
      expect(withoutSuspended.terminalNodes, {_Phase.session});

      // product preserves axis legality on every transition.
      final net = RouteScopeGraph<_NetworkAxis>(
        initial: _NetworkAxis.online,
        transitions: {
          _NetworkAxis.online: {_NetworkAxis.maintenance},
          _NetworkAxis.maintenance: {_NetworkAxis.online},
        },
      );
      final product = g1.product(net);
      expect(product.initial, (_Phase.guest, _NetworkAxis.online));
      expect(product.nodes, hasLength(6));
      for (final entry in product.transitions.entries) {
        final (a1, b1) = entry.key;
        for (final (a2, b2) in entry.value) {
          final leftStep = g1.canTransition(a1, a2) && b1 == b2;
          final rightStep = a1 == a2 && net.canTransition(b1, b2);
          expect(leftStep || rightStep, isTrue);
        }
      }
    });

    test('StateMachinePlanKeySource enforces graph transitions and exposes '
        'keySignal', () {
      final graph = RouteScopeGraph<_Phase>(
        initial: _Phase.guest,
        transitions: {
          _Phase.guest: {_Phase.onboarding},
          _Phase.onboarding: {_Phase.session},
          _Phase.session: {_Phase.guest},
        },
      );
      final controller = StateMachinePlanKeySource<_Phase>(plan: graph);
      addTearDown(controller.dispose);

      final seen = <_Phase>[];
      controller.keySignal.addListener(() => seen.add(controller.currentKey));

      expect(controller.currentKey, _Phase.guest);
      expect(controller.canTransitionTo(_Phase.session), isFalse);
      expect(controller.tryTransitionTo(_Phase.session), isFalse);
      expect(() => controller.transitionTo(_Phase.session), throwsStateError);

      controller.transitionTo(_Phase.onboarding);
      expect(controller.currentKey, _Phase.onboarding);
      expect(controller.tryTransitionTo(_Phase.session), isTrue);
      expect(controller.currentKey, _Phase.session);
      expect(seen, [_Phase.onboarding, _Phase.session]);

      controller.dispose();
      controller.dispose();
      expect(controller.isDisposed, isTrue);
      expect(controller.tryTransitionTo(_Phase.guest), isFalse);
      expect(() => controller.transitionTo(_Phase.guest), throwsStateError);
    });

    test(
      'SwitchingRouter.fromSignal upholds identity, scope deduplication, '
      'glitch-free batching, nested associativity, and stale isolation',
      () async {
        final rGuest = RouterStateMachine(
          initialRoutes: [_ScopeRoute('guest')],
        );
        final rOnboard = RouterStateMachine(
          initialRoutes: [_ScopeRoute('onboard')],
        );
        final rSession = RouterStateMachine(
          initialRoutes: [_ScopeRoute('session')],
        );
        await rGuest.init();
        await rOnboard.init();
        await rSession.init();
        addTearDown(rGuest.dispose);
        addTearDown(rOnboard.dispose);
        addTearDown(rSession.dispose);

        // 1. Identity under ConstantSignal.
        final identityHost = SwitchingRouter.fromSignal(
          ConstantSignal<RouteScope>(RouteScope(router: rGuest, id: 'guest')),
        );
        addTearDown(identityHost.dispose);
        expect(identityHost.scopeGeneration, 0);
        expect(
          identityHost.currentState.currentRoute.key,
          const ValueIdentityKey<String>('guest'),
        );
        expect(() => identityHost.switchRouter(rSession), throwsStateError);

        // 2. Idempotent deduplication & glitch-free SignalBatch.run.
        final authSignal = MutableSignal<_Phase>(_Phase.guest);
        final maintSignal = MutableSignal<_NetworkAxis>(_NetworkAxis.online);
        addTearDown(authSignal.dispose);
        addTearDown(maintSignal.dispose);

        final scopeSignal = (authSignal, maintSignal).zip.mapN((phase, net) {
          if (net == _NetworkAxis.maintenance) {
            return RouteScope(router: rOnboard, id: 'maint');
          }
          return switch (phase) {
            _Phase.guest => RouteScope(router: rGuest, id: 'guest'),
            _Phase.onboarding => RouteScope(router: rOnboard, id: 'onboard'),
            _Phase.session ||
            _Phase.suspended => RouteScope(router: rSession, id: 'session'),
          };
        });

        final switching = SwitchingRouter.fromSignal(scopeSignal);
        addTearDown(switching.dispose);
        final generationsSeen = <int>[];
        switching.state.listen((s) => generationsSeen.add(s.scopeGeneration));

        // Equivalent RouteScope updates must not increment scopeGeneration.
        authSignal.value = _Phase.suspended;
        expect(switching.scopeGeneration, 1);
        authSignal.value = _Phase.session;
        expect(switching.scopeGeneration, 1);

        // Batched update increments scopeGeneration once (glitch-free).
        SignalBatch.run(() {
          authSignal.value = _Phase.guest;
          maintSignal.value = _NetworkAxis.maintenance;
        });
        expect(switching.scopeGeneration, 2);
        expect(switching.currentState.scopeId, 'maint');
        expect(generationsSeen, [1, 2]);

        // Mutations on detached rSession MUST NOT emit into switching.
        await rSession.pushRoute(_ScopeRoute('stale'));
        expect(
          switching.currentState.currentRoute.key,
          const ValueIdentityKey<String>('onboard'),
        );

        // 3. Nested associativity: outer SwitchingRouter.fromSignal over inner.
        final outerSignal = MutableSignal<RouteScope>(
          RouteScope(router: switching, id: 'outer-a'),
        );
        addTearDown(outerSignal.dispose);
        final outer = SwitchingRouter.fromSignal(outerSignal);
        addTearDown(outer.dispose);
        expect(
          outer.currentState.currentRoute.key,
          const ValueIdentityKey<String>('onboard'),
        );
        maintSignal.value = _NetworkAxis.online;
        expect(
          outer.currentState.currentRoute.key,
          const ValueIdentityKey<String>('guest'),
        );
      },
    );

    testWidgets(
      'NavigationRouterDelegate follows controller -> SwitchingRouter.fromSignal',
      (tester) async {
        final rGuest = RouterStateMachine(
          initialRoutes: [_ScopeRoute('guest-view')],
        );
        final rSession = RouterStateMachine(
          initialRoutes: [_ScopeRoute('session-view')],
        );
        await rGuest.init();
        await rSession.init();
        addTearDown(rGuest.dispose);
        addTearDown(rSession.dispose);

        final controller = StateMachinePlanKeySource<_Phase>(
          plan: RouteScopeGraph<_Phase>(
            initial: _Phase.guest,
            transitions: {
              _Phase.guest: {_Phase.session},
              _Phase.session: {_Phase.guest},
            },
          ),
        );
        addTearDown(controller.dispose);

        final scopeSignal = controller.keySignal.map(
          (phase) => switch (phase) {
            _Phase.guest => RouteScope(router: rGuest, id: 'guest'),
            _Phase.session ||
            _Phase.onboarding ||
            _Phase.suspended => RouteScope(
              router: rSession,
              id: 'session',
              pageDecorator: (_, page) {
                if (page is RouterMaterialPage<dynamic>) {
                  return page.withChild(
                    Banner(
                      message: 'SESSION',
                      location: BannerLocation.topStart,
                      child: page.child,
                    ),
                  );
                }
                return page;
              },
            ),
          },
        );

        final router = SwitchingRouter.fromSignal(scopeSignal);
        final delegate = NavigationRouterDelegate(router: router);
        addTearDown(delegate.dispose);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          MaterialApp.router(
            debugShowCheckedModeBanner: false,
            routerDelegate: delegate,
          ),
        );
        expect(find.text('guest-view'), findsOneWidget);
        expect(find.byType(Banner), findsNothing);

        controller.transitionTo(_Phase.session);
        await tester.pumpAndSettle();
        expect(find.text('session-view'), findsOneWidget);
        expect(find.byType(Banner), findsOneWidget);

        controller.transitionTo(_Phase.guest);
        await tester.pumpAndSettle();
        expect(find.text('guest-view'), findsOneWidget);
        expect(find.byType(Banner), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
