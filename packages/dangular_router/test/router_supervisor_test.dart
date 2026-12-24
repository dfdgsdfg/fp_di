import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

enum _Phase { splash, guest, member }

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
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: name,
    child: buildWidget != null
        ? Builder(builder: buildWidget!)
        : Center(child: Text(name)),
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
  int _count = 0;

  @override
  void initState() {
    super.initState();
    widget.mounts.add(widget.label);
  }

  @override
  Widget build(BuildContext context) => ElevatedButton(
    onPressed: () => setState(() => _count++),
    child: Text('${widget.label}:$_count'),
  );
}

final class _FailingInitRouter extends RouterStateMachine {
  _FailingInitRouter() : super(initialRoutes: [_TestRoute('broken')]);

  @override
  Future<void> init() async {
    throw StateError('router init failed');
  }
}

SupervisorPlan<_Phase> _phasePlan() => SupervisorPlan<_Phase>(
  initial: _Phase.splash,
  transitions: const {
    _Phase.splash: {_Phase.guest, _Phase.member},
    _Phase.guest: {_Phase.member},
    _Phase.member: {_Phase.guest},
  },
);

void main() {
  group('RouterSupervisor', () {
    test('seeds initialRoutes pre-init, rejects transitions before init, and '
        'validates SupervisorPlan transitions + reboot', () async {
      final created = <_Phase, List<RouterStateMachine>>{};
      final disposedScopes = <String>[];

      final supervisor = RouterSupervisor<_Phase>(
        plan: _phasePlan(),
        initialRoutes: [_TestRoute('pre-boot')],
        factory: (phase, _) {
          final router = RouterStateMachine(
            initialRoutes: [_TestRoute('${phase.name}-root')],
          );
          created.putIfAbsent(phase, () => []).add(router);
          return SupervisedRouteScope(
            router: router,
            scopeId: 'phase:${phase.name}',
            onDispose: ({required exitTimedOut}) {
              disposedScopes.add('${phase.name}:$exitTimedOut');
            },
          );
        },
      );
      addTearDown(supervisor.dispose);

      expect(supervisor.isInitialized, isFalse);
      expect(supervisor.currentKey, _Phase.splash);
      expect(supervisor.scopeGeneration, 0);
      expect(supervisor.currentRouter, isNull);
      expect(
        supervisor.currentState.currentRoute.key,
        const ValueIdentityKey<String>('pre-boot'),
      );

      expect(() => supervisor.transitionTo(_Phase.guest), throwsStateError);
      expect(await supervisor.tryTransitionTo(_Phase.guest), isFalse);
      expect(() => supervisor.reboot(), throwsStateError);

      await supervisor.init();
      expect(supervisor.isInitialized, isTrue);
      expect(supervisor.scopeGeneration, 1);
      expect(supervisor.currentKey, _Phase.splash);
      expect(supervisor.currentState.scopeId, 'phase:splash');
      expect(supervisor.currentState.scopeGeneration, 1);
      expect(
        supervisor.currentState.currentRoute.key,
        const ValueIdentityKey<String>('splash-root'),
      );
      expect(supervisor.currentRouter, same(created[_Phase.splash]!.single));

      // Transition splash -> guest tears down splash router + invokes hook.
      await supervisor.transitionTo(_Phase.guest);
      expect(supervisor.currentKey, _Phase.guest);
      expect(supervisor.scopeGeneration, 2);
      expect(supervisor.currentState.scopeId, 'phase:guest');
      expect(
        supervisor.currentState.currentRoute.key,
        const ValueIdentityKey<String>('guest-root'),
      );
      expect(created[_Phase.splash]!.single.isDisposed, isTrue);
      expect(disposedScopes, ['splash:false']);

      // Disallowed transition guest -> splash is rejected safely.
      expect(() => supervisor.transitionTo(_Phase.splash), throwsStateError);
      expect(await supervisor.tryTransitionTo(_Phase.splash), isFalse);
      expect(supervisor.currentKey, _Phase.guest);
      expect(supervisor.scopeGeneration, 2);

      // Legal push inside guest router propagates stamped state.
      await supervisor.pushRoute(_TestRoute('guest-login'));
      expect(supervisor.currentState.length, 2);
      expect(
        supervisor.currentState.currentRoute.key,
        const ValueIdentityKey<String>('guest-login'),
      );
      expect(supervisor.currentState.scopeId, 'phase:guest');
      expect(supervisor.currentState.scopeGeneration, 2);

      // Reboot recreates currentKey with incremented generation.
      final firstGuestRouter = created[_Phase.guest]!.single;
      await supervisor.reboot();
      expect(supervisor.currentKey, _Phase.guest);
      expect(supervisor.scopeGeneration, 3);
      expect(firstGuestRouter.isDisposed, isTrue);
      expect(supervisor.currentState.length, 1);
      expect(
        supervisor.currentState.currentRoute.key,
        const ValueIdentityKey<String>('guest-root'),
      );
      expect(disposedScopes, ['splash:false', 'guest:false']);
    });

    test('rolls back failed incoming scope initialization and preserves active '
        'previous scope + disposeRouter: false behavior', () async {
      final guestRouter = RouterStateMachine(
        initialRoutes: [_TestRoute('guest-home')],
      );
      addTearDown(guestRouter.dispose);

      final cleaned = <String>[];
      var failMemberFactory = false;
      var failMemberInit = true;
      late _FailingInitRouter failingRouter;

      final supervisor = RouterSupervisor<_Phase>(
        plan: _phasePlan(),
        initialRoutes: [_TestRoute('pre-init')],
        factory: (phase, _) async {
          if (phase == _Phase.splash) {
            final r = RouterStateMachine(initialRoutes: [_TestRoute('boot')]);
            return SupervisedRouteScope(router: r);
          }
          if (phase == _Phase.guest) {
            return SupervisedRouteScope(
              router: guestRouter,
              disposeRouter: false,
              onDispose: ({required exitTimedOut}) {
                cleaned.add('guest-hook:$exitTimedOut');
              },
            );
          }
          if (failMemberFactory) {
            throw StateError('factory failed');
          }
          if (failMemberInit) {
            failingRouter = _FailingInitRouter();
            return SupervisedRouteScope(
              router: failingRouter,
              onDispose: ({required exitTimedOut}) {
                cleaned.add('member-rollback:$exitTimedOut');
              },
            );
          }
          return SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [_TestRoute('member-home')],
            ),
            onDispose: ({required exitTimedOut}) {
              cleaned.add('member-hook:$exitTimedOut');
            },
          );
        },
      );

      await supervisor.init();
      await supervisor.transitionTo(_Phase.guest);
      expect(supervisor.currentKey, _Phase.guest);
      expect(supervisor.scopeGeneration, 2);

      // Failure in incoming router.init() rolls back incoming and keeps guest.
      await expectLater(
        supervisor.transitionTo(_Phase.member),
        throwsStateError,
      );
      expect(failingRouter.isDisposed, isTrue);
      expect(cleaned, ['member-rollback:false']);
      expect(supervisor.currentKey, _Phase.guest);
      expect(supervisor.currentRouter, same(guestRouter));
      expect(guestRouter.isDisposed, isFalse);

      // Failure in factory keeps guest untouched.
      failMemberFactory = true;
      failMemberInit = false;
      await expectLater(
        supervisor.transitionTo(_Phase.member),
        throwsStateError,
      );
      expect(supervisor.currentKey, _Phase.guest);
      expect(guestRouter.isDisposed, isFalse);

      // Subsequent recovery succeeds cleanly; externally-owned guestRouter
      // is not disposed by supervisor.
      failMemberFactory = false;
      await supervisor.transitionTo(_Phase.member);
      expect(supervisor.currentKey, _Phase.member);
      expect(guestRouter.isDisposed, isFalse);
      expect(cleaned, ['member-rollback:false', 'guest-hook:false']);

      await supervisor.dispose();
      expect(cleaned, [
        'member-rollback:false',
        'guest-hook:false',
        'member-hook:false',
      ]);
    });

    testWidgets(
      'waits for RouteExitTracker generation routes and passes exitTimedOut '
      'appropriately',
      (tester) async {
        final trackerA = RouteExitTracker();
        final hooksA = <String>[];
        var nextIdA = 0;

        final supA = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre-init')],
          exitTracker: trackerA,
          exitTimeout: const Duration(milliseconds: 800),
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [_TestRoute('${phase.name}-${++nextIdA}')],
            ),
            onDispose: ({required exitTimedOut}) {
              hooksA.add('${phase.name}:$exitTimedOut');
            },
          ),
        );
        await supA.init();
        final delegateA = NavigationRouterDelegate(
          router: supA,
          observers: [trackerA],
        );

        try {
          await tester.pumpWidget(
            MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerDelegate: delegateA,
            ),
          );
          await tester.pumpAndSettle();

          // Transition blocks while outgoing MaterialPageRoute is exiting.
          final switchFuture = supA.transitionTo(_Phase.guest);
          await tester.pump();
          expect(supA.currentKey, _Phase.guest);
          expect(hooksA, isEmpty);

          await tester.pumpAndSettle();
          await switchFuture;
          expect(hooksA, ['splash:false']);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          delegateA.dispose();
          trackerA.dispose();
          await supA.dispose();
        }

        // Timeout case: exitTimeout elapses before MaterialPageRoute unwinds.
        final trackerB = RouteExitTracker();
        final hooksB = <String>[];
        var nextIdB = 0;
        final supB = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre-init')],
          exitTracker: trackerB,
          exitTimeout: const Duration(milliseconds: 50),
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [_TestRoute('${phase.name}-${++nextIdB}')],
            ),
            onDispose: ({required exitTimedOut}) {
              hooksB.add('${phase.name}:$exitTimedOut');
            },
          ),
        );
        await supB.init();
        final delegateB = NavigationRouterDelegate(
          router: supB,
          observers: [trackerB],
        );

        try {
          await tester.pumpWidget(
            MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerDelegate: delegateB,
            ),
          );
          await tester.pumpAndSettle();

          final switchTimeout = supB.transitionTo(_Phase.guest);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          await switchTimeout;
          expect(hooksB, ['splash:true']);
          await tester.pumpAndSettle();
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          delegateB.dispose();
          trackerB.dispose();
          await supB.dispose();
        }
      },
    );

    test(
      'RouterSupervisor.fromSignal tracks StateMachinePlanKeySource, cancels '
      'superseded async factories, and handles dispose during init',
      () async {
        final keySource = StateMachinePlanKeySource<_Phase>(plan: _phasePlan());
        addTearDown(keySource.dispose);

        final guestStarted = Completer<void>();
        final allowGuestFinish = Completer<void>();
        final cancelledReasons = <CancelReason?>[];
        final disposed = <String>[];

        final supervisor = RouterSupervisor<_Phase>.fromSignal(
          plan: keySource.plan,
          keySignal: keySource.keySignal,
          initialRoutes: [_TestRoute('pre-init')],
          factory: (phase, cancelToken) async {
            unawaited(
              cancelToken.whenCancelled.then((_) {
                cancelledReasons.add(cancelToken.reason);
              }),
            );
            if (phase == _Phase.guest) {
              if (!guestStarted.isCompleted) guestStarted.complete();
              await allowGuestFinish.future;
            }
            return SupervisedRouteScope(
              router: RouterStateMachine(
                initialRoutes: [_TestRoute('${phase.name}-home')],
              ),
              onDispose: ({required exitTimedOut}) {
                disposed.add(phase.name);
              },
            );
          },
        );

        await supervisor.init();
        expect(supervisor.currentKey, _Phase.splash);

        // Transition splash -> guest begins slow guest factory.
        keySource.transitionTo(_Phase.guest);
        await guestStarted.future;

        // Jumping immediately to member supersedes the in-flight guest build.
        keySource.transitionTo(_Phase.member);
        allowGuestFinish.complete();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        expect(
          cancelledReasons.any((r) => r is SupersededCancelReason),
          isTrue,
        );
        expect(supervisor.currentKey, _Phase.member);
        expect(
          supervisor.currentState.currentRoute.key,
          const ValueIdentityKey<String>('member-home'),
        );
        expect(disposed, containsAll(['splash', 'guest']));

        await supervisor.dispose();
        expect(supervisor.isCancelled, isTrue);

        // Dispose while init() is still awaiting incoming factory.
        final slowInitStarted = Completer<void>();
        final slowInitGate = Completer<void>();
        var abortedRollbackCalled = false;
        final supervisor2 = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre-init')],
          factory: (phase, cancelToken) async {
            if (!slowInitStarted.isCompleted) slowInitStarted.complete();
            await slowInitGate.future;
            return SupervisedRouteScope(
              router: RouterStateMachine(initialRoutes: [_TestRoute('slow')]),
              onDispose: ({required exitTimedOut}) {
                abortedRollbackCalled = true;
              },
            );
          },
        );
        final initFuture = supervisor2.init();
        await slowInitStarted.future;
        final disposeFuture = supervisor2.dispose();
        slowInitGate.complete();
        await Future.wait([initFuture, disposeFuture]);

        expect(supervisor2.isDisposed, isTrue);
        expect(supervisor2.isInitialized, isFalse);
        expect(abortedRollbackCalled, isTrue);
      },
    );

    test(
      'chains supervisor onSystemBack ahead of active router onSystemBack',
      () async {
        final calls = <String>[];
        late RouterStateMachine guestRouter;
        late RouterStateMachine memberRouter;

        final supervisor = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre-init')],
          factory: (phase, _) {
            final r = RouterStateMachine(
              initialRoutes: [_TestRoute('${phase.name}-home')],
            );
            if (phase == _Phase.guest) {
              guestRouter = r;
              r.onSystemBack = () async {
                calls.add('guest-child');
                return true;
              };
            } else if (phase == _Phase.member) {
              memberRouter = r;
              r.onSystemBack = () async {
                calls.add('member-child');
                return false;
              };
            }
            return SupervisedRouteScope(router: r);
          },
        );
        addTearDown(supervisor.dispose);

        await supervisor.init();
        expect(supervisor.onSystemBack, isNull);

        await supervisor.transitionTo(_Phase.guest);
        expect(await supervisor.onSystemBack!.call(), isTrue);
        expect(calls, ['guest-child']);

        var consumeSupervisor = true;
        supervisor.onSystemBack = () async {
          calls.add('global');
          return consumeSupervisor;
        };
        expect(await supervisor.onSystemBack!.call(), isTrue);
        expect(calls, ['guest-child', 'global']);

        consumeSupervisor = false;
        expect(await supervisor.onSystemBack!.call(), isTrue);
        expect(calls, ['guest-child', 'global', 'global', 'guest-child']);

        await supervisor.transitionTo(_Phase.member);
        expect(await supervisor.onSystemBack!.call(), isFalse);
        expect(calls, [
          'guest-child',
          'global',
          'global',
          'guest-child',
          'global',
          'member-child',
        ]);
        expect(guestRouter.isDisposed, isTrue);
        expect(memberRouter.isDisposed, isFalse);
      },
    );

    testWidgets(
      'NavigationRouterDelegate applies activePageDecorator, isolates pages across '
      'generations, and filters stale PopRouterEvent.forPage under '
      'RouterSupervisor',
      (tester) async {
        final mounts = <String>[];
        final sharedPath = (PatternPath.root / 'feed').toCanonical();

        RoutePageDecorator makeDecorator(String badge) => (route, page) {
          if (page is RouterMaterialPage<dynamic>) {
            return page.withChild(
              KeyedSubtree(
                key: ValueKey<String>('dec-$badge-${route.key}'),
                child: Column(children: [Text('scope:$badge'), page.child]),
              ),
            );
          }
          return page;
        };

        var buildCount = 0;
        final supervisor = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre-init')],
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [
                _TestRoute(
                  'feed',
                  path: sharedPath,
                  buildWidget: (_) => _StatefulLeaf(
                    label: '${phase.name}-${++buildCount}',
                    mounts: mounts,
                  ),
                ),
              ],
            ),
            scopeId: phase.name,
            pageDecorator: makeDecorator(phase.name),
          ),
        );
        await supervisor.init();

        final delegate = NavigationRouterDelegate(router: supervisor);

        try {
          await tester.pumpWidget(
            MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerDelegate: delegate,
            ),
          );
          expect(find.text('scope:splash'), findsOneWidget);
          expect(find.text('splash-1:0'), findsOneWidget);

          await tester.tap(find.text('splash-1:0'));
          await tester.pump();
          expect(find.text('splash-1:1'), findsOneWidget);

          final gen1FeedIdentity = supervisor.currentState.pageIdentityAt(0);
          expect(
            gen1FeedIdentity.hasPrefix(RouterState.scopePrefix(1)),
            isTrue,
          );

          await supervisor.transitionTo(_Phase.guest);
          await tester.pumpAndSettle();
          expect(find.text('scope:guest'), findsOneWidget);
          expect(find.text('guest-2:0'), findsOneWidget);
          expect(mounts, ['splash-1', 'guest-2']);

          await supervisor.pushRoute(_TestRoute('detail'));
          await tester.pumpAndSettle();
          expect(supervisor.currentState.length, 2);

          // Stale gen1 identity MUST be dropped without affecting gen2.
          await supervisor.addCompletable(
            PopRouterEvent.forPage(gen1FeedIdentity),
          );
          expect(supervisor.currentState.length, 2);

          // Current gen2 identity translates prefix and pops cleanly.
          final gen2DetailIdentity = supervisor.currentState.pageIdentityAt(1);
          expect(
            gen2DetailIdentity.hasPrefix(RouterState.scopePrefix(2)),
            isTrue,
          );
          await supervisor.addCompletable(
            PopRouterEvent.forPage(gen2DetailIdentity),
          );
          await tester.pumpAndSettle();
          expect(supervisor.currentState.length, 1);
          expect(
            supervisor.currentState.currentRoute.key,
            const ValueIdentityKey<String>('feed'),
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          delegate.dispose();
          await supervisor.dispose();
        }
      },
    );

    testWidgets(
      'NavigationRouterDelegate supports 4-tier onRootBack fallback precedence',
      (tester) async {
        final events = <String>[];
        final allowPopScope = ValueNotifier<bool>(false);
        var rootBackResult = true;

        final supervisor = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre-init')],
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [
                _TestRoute(
                  'root',
                  buildWidget: (_) => const Text('root-screen'),
                ),
              ],
            ),
          ),
        );
        await supervisor.init();

        final delegate = NavigationRouterDelegate(
          router: supervisor,
          onRootBack: () async {
            events.add('rootBack:$rootBackResult');
            return rootBackResult;
          },
        );

        try {
          await tester.pumpWidget(
            MaterialApp.router(
              debugShowCheckedModeBanner: false,
              routerDelegate: delegate,
            ),
          );

          // Tier 1: onSystemBack intercepts first.
          supervisor.onSystemBack = () async {
            events.add('systemBack');
            return true;
          };
          expect(await delegate.popRoute(), isTrue);
          expect(events, ['systemBack']);
          supervisor.onSystemBack = null;

          // Tier 2: blocked PopScope on child intercepts before stack pop.
          await supervisor.pushRoute(
            _TestRoute(
              'child',
              buildWidget: (_) => ValueListenableBuilder<bool>(
                valueListenable: allowPopScope,
                builder: (_, canPop, child) => PopScope(
                  canPop: canPop,
                  onPopInvokedWithResult: (didPop, _) {
                    events.add('popScope:$didPop');
                  },
                  child: child!,
                ),
                child: const Text('child-screen'),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(await delegate.popRoute(), isTrue);
          expect(events.last, 'popScope:false');
          expect(supervisor.currentState.length, 2);

          // Tier 3: stack pop pops 'child' when PopScope allows pop.
          allowPopScope.value = true;
          await tester.pump();
          expect(await delegate.popRoute(), isTrue);
          await tester.pumpAndSettle();
          expect(supervisor.currentState.length, 1);

          // Tier 4: at root (canPop == false), onRootBack runs.
          events.clear();
          expect(await delegate.popRoute(), isTrue);
          expect(events, ['rootBack:true']);

          rootBackResult = false;
          expect(await delegate.popRoute(), isFalse);
          expect(events, ['rootBack:true', 'rootBack:false']);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          delegate.dispose();
          allowPopScope.dispose();
          await supervisor.dispose();
        }
      },
    );

    test(
      'NavigationRouterDelegate buffers platform paths before onNewRoutePath is '
      'installed and flushes FIFO on install',
      () async {
        final router = RouterStateMachine(initialRoutes: [_TestRoute('boot')]);
        await router.init();

        final delegate = NavigationRouterDelegate(
          router: router,
          bufferPlatformRoutePaths: true,
        );
        addTearDown(() async {
          delegate.dispose();
          await router.dispose();
        });

        await delegate.setNewRoutePath('/invite/123');
        await delegate.setNewRoutePath('/promo?code=abc');
        expect(delegate.pendingRouteInformationPaths, [
          '/invite/123',
          '/promo?code=abc',
        ]);
        expect(
          router.currentState.currentRoute.key,
          const ValueIdentityKey<String>('boot'),
        );

        final replayed = <String>[];
        delegate.onNewRoutePath = (path) async {
          replayed.add(path);
        };
        expect(delegate.pendingRouteInformationPaths, isEmpty);
        expect(replayed, ['/invite/123', '/promo?code=abc']);

        // Subsequent paths dispatch immediately without buffering.
        await delegate.setNewRoutePath('/profile');
        expect(replayed, ['/invite/123', '/promo?code=abc', '/profile']);
        expect(delegate.pendingRouteInformationPaths, isEmpty);
      },
    );

    test('V-T-NV-RTR-009 TemporalGenerator verifies RouterSupervisor lifecycle '
        'invariants across plan transitions, reboots, and disposals', () async {
      final result = await runTemporalGenerator(
        _buildRouterSupervisorGenerator(),
        runs: 50,
        maxSteps: 16,
        seed: 20261217,
        throwOnFailure: true,
      );
      expect(result.passed, isTrue, reason: '${result.failure}');
      final report = result.report!;
      expect(report.vacuousProperties, isEmpty);
      for (final entry in report.actionStats.entries) {
        expect(entry.value.executed, greaterThan(0), reason: entry.key);
      }
    });
  });
}

final class _RouterSupervisorPbtHarness {
  _RouterSupervisorPbtHarness() {
    supervisor = RouterSupervisor<_Phase>(
      plan: plan,
      initialRoutes: [_TestRoute('pre-init')],
      factory: (phase, _) {
        final router = RouterStateMachine(
          initialRoutes: [_TestRoute('${phase.name}-${++seq}')],
        );
        createdRouters.add(router);
        return SupervisedRouteScope(router: router, scopeId: phase.name);
      },
    );
  }

  final SupervisorPlan<_Phase> plan = _phasePlan();
  final List<RouterStateMachine> createdRouters = <RouterStateMachine>[];
  late final RouterSupervisor<_Phase> supervisor;
  int seq = 0;
  int staleLeaks = 0;
  bool disposed = false;

  Future<void> ensureInit() async {
    if (!supervisor.isInitialized && !supervisor.isDisposed) {
      await supervisor.init();
    }
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await supervisor.dispose();
  }
}

TemporalGenerator<_RouterSupervisorPbtHarness>
_buildRouterSupervisorGenerator() =>
    TemporalGenerator<_RouterSupervisorPbtHarness>(
      name: 'RouterSupervisorLifecyclePbt',
      create: (_, _) => _RouterSupervisorPbtHarness(),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'legal_transition',
          weight: 3,
          guard: (h) =>
              !h.disposed &&
              h.plan.targetsOf(h.supervisor.currentKey).isNotEmpty,
          run: (h, ctx) async {
            await h.ensureInit();
            final targets = h.plan.targetsOf(h.supervisor.currentKey).toList();
            final target = targets[ctx.rng.nextInt(targets.length)];
            final beforeGen = h.supervisor.scopeGeneration;
            await h.supervisor.transitionTo(target);
            expect(h.supervisor.currentKey, target);
            expect(h.supervisor.scopeGeneration, greaterThan(beforeGen));
            expect(h.staleLeaks, 0);
          },
        ),
        PbtAction.guided(
          name: 'illegal_transition_rejected',
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            for (final candidate in _Phase.values) {
              if (!h.plan.canTransition(h.supervisor.currentKey, candidate)) {
                final ok = await h.supervisor.tryTransitionTo(candidate);
                expect(ok, isFalse);
                break;
              }
            }
          },
        ),
        PbtAction.guided(
          name: 'reboot_active_scope',
          weight: 2,
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            final beforeGen = h.supervisor.scopeGeneration;
            final beforeKey = h.supervisor.currentKey;
            await h.supervisor.reboot();
            expect(h.supervisor.currentKey, beforeKey);
            expect(h.supervisor.scopeGeneration, greaterThan(beforeGen));
          },
        ),
        PbtAction.guided(
          name: 'push_and_pop_active',
          weight: 2,
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            final beforeLen = h.supervisor.currentState.length;
            await h.supervisor.pushRoute(_TestRoute('item-${++h.seq}'));
            expect(h.supervisor.currentState.length, beforeLen + 1);
            await h.supervisor.pop();
            expect(h.supervisor.currentState.length, beforeLen);
          },
        ),
        PbtAction.guided(
          name: 'verify_previous_routers_isolated_and_disposed',
          guard: (h) => !h.disposed && h.createdRouters.length > 1,
          run: (h, _) async {
            await h.ensureInit();
            final active = h.supervisor.currentRouter;
            for (final r in h.createdRouters) {
              if (!identical(r, active) && !r.isDisposed) {
                h.staleLeaks++;
              }
            }
            expect(h.staleLeaks, 0);
          },
        ),
      ],
    );
