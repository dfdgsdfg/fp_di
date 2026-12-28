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

    test('V-T-NV-RTR-009 ModelChecker verifies RouterSupervisor async build, '
        'signal oscillation cancel, rollback, resync, illegal rejection, '
        'concurrent dispose, and mutation controls', () {
      final result = const ModelChecker().verify(_buildRouterSupervisorModel());
      expect(result.passed, isTrue, reason: result.formatReport());
      expect(result.statesExplored, greaterThan(0));

      // Mutation controls: verify the spec catches real bugs.
      final illegalCancelsBug = const ModelChecker().verify(
        _buildRouterSupervisorModel(injectIllegalCancelsBuildBug: true),
      );
      expect(
        illegalCancelsBug.passed,
        isFalse,
        reason:
            'Mutation control: illegal tryTransition cancelling an in-flight '
            'build must fail model checking.',
      );

      final oscillationBug = const ModelChecker().verify(
        _buildRouterSupervisorModel(injectOscillationSplitBrainBug: true),
      );
      expect(
        oscillationBug.passed,
        isFalse,
        reason:
            'Mutation control: failing to cancel a superseded build on '
            'A -> B -> A oscillation must fail model checking.',
      );
    });

    test(
      'V-T-NV-RTR-009 TemporalGenerator verifies RouterSupervisor.fromSignal '
      'gated async races, oscillations, rollbacks, resync(), and mid-flight '
      'concurrent dispose',
      () async {
        final result = await runTemporalGenerator(
          _buildFromSignalRaceGenerator(),
          runs: 60,
          maxSteps: 18,
          seed: 20261228,
          throwOnFailure: true,
        );
        expect(result.passed, isTrue, reason: '${result.failure}');
        final report = result.report!;
        expect(report.vacuousProperties, isEmpty);
        for (final entry in report.actionStats.entries) {
          expect(entry.value.executed, greaterThan(0), reason: entry.key);
        }
      },
    );

    test('V-T-NV-RTR-009 TemporalGenerator verifies RouterSupervisor lifecycle '
        'invariants across async transitions, raw completable pops, cancel, '
        'reboots, and concurrent disposals', () async {
      final result = await runTemporalGenerator(
        _buildRouterSupervisorGenerator(),
        runs: 60,
        maxSteps: 18,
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

    test('V-T-NV-RTR-009 fromSignal handles init-time signal changes, A->B->A '
        'oscillation, and non-direct A->B->C plans without split-brain', () async {
      // (a) Signal changes during init() -> supervisor converges to latest key.
      final initGate = Completer<void>();
      final initSignal = MutableSignal<_Phase>(_Phase.splash);
      final initSup = RouterSupervisor<_Phase>.fromSignal(
        plan: _phasePlan(),
        keySignal: initSignal,
        initialRoutes: [_TestRoute('pre')],
        factory: (phase, _) async {
          if (phase == _Phase.splash && !initGate.isCompleted) {
            await initGate.future;
          }
          return SupervisedRouteScope(
            router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
          );
        },
      );
      final initFut = initSup.init();
      await Future<void>.value();
      initSignal.value = _Phase.member;
      initGate.complete();
      await initFut;
      for (var i = 0; i < 6; i++) {
        await Future<void>.value();
      }
      expect(initSup.currentKey, _Phase.member);
      await initSup.dispose();
      initSignal.dispose();

      // (b) A -> B -> A while B factory is pending cancels B and stays on A.
      final bStarted = Completer<void>();
      final bGate = Completer<void>();
      var bRolledBack = false;
      final oscSignal = MutableSignal<_Phase>(_Phase.splash);
      final oscSup = RouterSupervisor<_Phase>.fromSignal(
        plan: _phasePlan(),
        keySignal: oscSignal,
        initialRoutes: [_TestRoute('pre')],
        factory: (phase, _) async {
          if (phase == _Phase.guest) {
            if (!bStarted.isCompleted) bStarted.complete();
            await bGate.future;
          }
          return SupervisedRouteScope(
            router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
            onDispose: ({required exitTimedOut}) {
              if (phase == _Phase.guest) bRolledBack = true;
            },
          );
        },
      );
      await oscSup.init();
      oscSignal.value = _Phase.guest;
      await bStarted.future;
      oscSignal.value = _Phase.splash;
      bGate.complete();
      for (var i = 0; i < 6; i++) {
        await Future<void>.value();
      }
      expect(oscSup.currentKey, _Phase.splash);
      expect(bRolledBack, isTrue);
      await oscSup.dispose();
      oscSignal.dispose();

      // (c) Non-direct plan (splash -> guest -> member, NO splash -> member):
      // changing signal splash -> guest -> member while guest builds lets guest
      // finish and then steps cleanly to member.
      final chainPlan = SupervisorPlan<_Phase>(
        initial: _Phase.splash,
        transitions: const {
          _Phase.splash: {_Phase.guest},
          _Phase.guest: {_Phase.member},
          _Phase.member: {_Phase.guest},
        },
      );
      final stepStarted = Completer<void>();
      final stepGate = Completer<void>();
      final chainSignal = MutableSignal<_Phase>(_Phase.splash);
      final chainSup = RouterSupervisor<_Phase>.fromSignal(
        plan: chainPlan,
        keySignal: chainSignal,
        initialRoutes: [_TestRoute('pre')],
        factory: (phase, _) async {
          if (phase == _Phase.guest) {
            if (!stepStarted.isCompleted) stepStarted.complete();
            await stepGate.future;
          }
          return SupervisedRouteScope(
            router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
          );
        },
      );
      await chainSup.init();
      chainSignal.value = _Phase.guest;
      await stepStarted.future;
      chainSignal.value = _Phase.member;
      stepGate.complete();
      for (var i = 0; i < 8; i++) {
        await Future<void>.value();
      }
      expect(chainSup.currentKey, _Phase.member);
      await chainSup.dispose();
      chainSignal.dispose();
    });

    test('illegal transition attempt does not cancel legal in-flight build, '
        'concurrent dispose waits for teardown and clears onSystemBack, and '
        'parent cancel rejects transitionTo', () async {
      final guestStarted = Completer<void>();
      final guestGate = Completer<void>();
      final teardownGate = Completer<void>();
      var guestCancelled = false;
      final parentCancel = CancelSource();
      addTearDown(parentCancel.dispose);

      final sup = RouterSupervisor<_Phase>(
        plan: SupervisorPlan<_Phase>(
          initial: _Phase.splash,
          transitions: const {
            _Phase.splash: {_Phase.guest},
            _Phase.guest: {_Phase.member},
            _Phase.member: {_Phase.guest},
          },
        ),
        initialRoutes: [_TestRoute('pre')],
        parentCancelToken: parentCancel.token,
        factory: (phase, token) async {
          if (phase == _Phase.guest) {
            unawaited(token.whenCancelled.then((_) => guestCancelled = true));
            if (!guestStarted.isCompleted) guestStarted.complete();
            await guestGate.future;
          }
          return SupervisedRouteScope(
            router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
            onDispose: ({required exitTimedOut}) async {
              if (phase == _Phase.guest) {
                await teardownGate.future;
              }
            },
          );
        },
      );
      sup.onSystemBack = () async => false;
      await sup.init();

      final legal = sup.transitionTo(_Phase.guest);
      await guestStarted.future;

      // Splash -> splash is illegal; must NOT cancel the legal guest build.
      final illegalFuture = sup.tryTransitionTo(_Phase.splash);
      expect(guestCancelled, isFalse);
      guestGate.complete();
      await legal;
      expect(await illegalFuture, isFalse);
      expect(sup.currentKey, _Phase.guest);

      // Concurrent dispose waits until _teardownScope finishes.
      final d1 = sup.dispose();
      await Future<void>.value();
      var d2Done = false;
      final d2 = sup.dispose().then((_) {
        d2Done = true;
        expect(sup.isDisposed, isTrue);
      });
      await Future<void>.value();
      expect(d2Done, isFalse);
      teardownGate.complete();
      await Future.wait([d1, d2]);
      expect(d2Done, isTrue);
      expect(sup.isDisposed, isTrue);
      expect(sup.onSystemBack, isNull);

      // Parent cancel rejects transitionTo and returns false for tryTransitionTo.
      final parent2 = CancelSource();
      final sup2 = RouterSupervisor<_Phase>(
        plan: _phasePlan(),
        initialRoutes: [_TestRoute('pre')],
        parentCancelToken: parent2.token,
        factory: (phase, _) => SupervisedRouteScope(
          router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
        ),
      );
      await sup2.init();
      parent2.cancel();
      expect(() => sup2.transitionTo(_Phase.guest), throwsStateError);
      expect(await sup2.tryTransitionTo(_Phase.guest), isFalse);
      await sup2.dispose();
      parent2.dispose();
    });

    test(
      'SwitchingRouter and RouterSupervisor settle rewritten '
      'CompletableEvent PopRouterEvent.forPage on both add and addCompletable',
      () async {
        final inner1 = RouterStateMachine(
          initialRoutes: [_TestRoute('a'), _TestRoute('b')],
        );
        final inner2 = RouterStateMachine(
          initialRoutes: [_TestRoute('a'), _TestRoute('b')],
        );
        await inner1.init();
        await inner2.init();
        final switching = SwitchingRouter(initialRouter: inner1);
        switching.switchRouter(inner2, scopeId: 's2');
        addTearDown(() async {
          await switching.dispose();
          await inner1.dispose();
          await inner2.dispose();
        });

        final popViaAdd = _CompletablePopForPage(
          switching.currentState.pageIdentityAt(1),
        );
        switching.add(popViaAdd);
        await popViaAdd.completer.future.timeout(const Duration(seconds: 1));
        expect(switching.currentState.length, 1);

        await switching.pushRoute(_TestRoute('c'));
        final popViaCompletable = _CompletablePopForPage(
          switching.currentState.pageIdentityAt(1),
        );
        await switching.addCompletable(popViaCompletable);
        await popViaCompletable.completer.future.timeout(
          const Duration(seconds: 1),
        );
        expect(switching.currentState.length, 1);

        final sup = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre')],
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(
              initialRoutes: [_TestRoute('root'), _TestRoute('detail')],
            ),
          ),
        );
        await sup.init();
        addTearDown(sup.dispose);

        final supPop = _CompletablePopForPage(
          sup.currentState.pageIdentityAt(1),
        );
        sup.add(supPop);
        await supPop.completer.future.timeout(const Duration(seconds: 1));
        expect(sup.currentState.length, 1);
      },
    );

    testWidgets('nested SwitchingRouter and RouterSupervisor preserve inner '
        'prefixes so Navigator.pop synchronizes leaf router stack', (
      tester,
    ) async {
      final leafA = RouterStateMachine(
        initialRoutes: [_TestRoute('home'), _TestRoute('detail')],
      );
      final leafB = RouterStateMachine(
        initialRoutes: [_TestRoute('home'), _TestRoute('detail')],
      );
      await leafA.init();
      await leafB.init();
      final inner = SwitchingRouter(initialRouter: leafA, initialScopeId: 'i0');
      inner.switchRouter(leafB, scopeId: 'i1'); // inner generation = 1
      final outer = SwitchingRouter(initialRouter: inner, initialScopeId: 'o0');
      outer.switchRouter(inner, scopeId: 'o1'); // outer generation = 1

      final delegate = NavigationRouterDelegate(router: outer);
      addTearDown(() async {
        delegate.dispose();
        await outer.dispose();
        await inner.dispose();
        await leafA.dispose();
        await leafB.dispose();
      });

      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      await tester.pumpAndSettle();
      expect(outer.currentState.length, 2);

      // Pop directly through Navigator (triggers _didRemovePage -> forPage).
      delegate.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(leafB.currentState.length, 1);
      expect(outer.currentState.length, 1);
      expect(
        outer.currentState.currentRoute.key,
        const ValueIdentityKey<String>('home'),
      );
    });

    testWidgets('NavigationRouterDelegate.popRoute does not consume back when '
        'parentCancelToken cancels the router', (tester) async {
      final parentCancel = CancelSource();
      final router = RouterStateMachine(
        initialRoutes: [_TestRoute('home'), _TestRoute('detail')],
        parentCancelToken: parentCancel.token,
      );
      await router.init();
      var rootBackCalled = false;
      final delegate = NavigationRouterDelegate(
        router: router,
        onRootBack: () async {
          rootBackCalled = true;
          return false;
        },
      );
      addTearDown(() async {
        delegate.dispose();
        await router.dispose();
        parentCancel.dispose();
      });

      await tester.pumpWidget(MaterialApp.router(routerDelegate: delegate));
      await tester.pumpAndSettle();

      parentCancel.cancel();
      final handled = await delegate.popRoute();
      expect(handled, isFalse);
      expect(rootBackCalled, isFalse);
      expect(router.currentState.length, 2);
    });

    test('RouterSupervisor.resync recovers diverged fromSignal supervisors and '
        'validates non-signal, disposed, and cancelled states', () async {
      // Non-signal supervisor rejects resync().
      final imperative = RouterSupervisor<_Phase>(
        plan: _phasePlan(),
        initialRoutes: [_TestRoute('pre')],
        factory: (phase, _) => SupervisedRouteScope(
          router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
        ),
      );
      await imperative.init();
      await expectLater(imperative.resync(), throwsStateError);
      await imperative.dispose();

      // Restricted plan where splash -> member is NOT a direct edge:
      // signal jumps splash -> member directly, so automatic listener ignores
      // the illegal single edge; resync() recovers cleanly to member.
      final restrictedPlan = SupervisorPlan<_Phase>(
        initial: _Phase.splash,
        transitions: const {
          _Phase.splash: {_Phase.guest},
          _Phase.guest: {_Phase.member},
          _Phase.member: {_Phase.guest},
        },
      );
      final signal = MutableSignal<_Phase>(_Phase.splash);
      final sup = RouterSupervisor<_Phase>.fromSignal(
        plan: restrictedPlan,
        keySignal: signal,
        initialRoutes: [_TestRoute('pre')],
        factory: (phase, _) => SupervisedRouteScope(
          router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
        ),
      );
      addTearDown(() async {
        await sup.dispose();
        signal.dispose();
      });

      await sup.init();
      expect(sup.currentKey, _Phase.splash);

      signal.value = _Phase.member;
      await Future<void>.value();
      expect(sup.currentKey, _Phase.splash);

      await sup.resync();
      expect(sup.currentKey, _Phase.member);
      expect(
        sup.currentState.currentRoute.key,
        const ValueIdentityKey<String>('member'),
      );

      await sup.dispose();
      await expectLater(sup.resync(), throwsStateError);
    });

    test(
      'RouterSupervisor, SwitchingRouter, and SessionRouterProxy settle '
      'inner CompletableEvent wrapped inside DelegatableEvent when dropped',
      () async {
        final base = RouterStateMachine(initialRoutes: [_TestRoute('home')]);
        await base.init();

        final proxy = SessionRouterProxy(base);
        proxy.detach();
        final proxyInner = _CompletableInnerPush(_TestRoute('p1'));
        proxy.add(_DelegatedRouterEvent(proxyInner));
        expect(proxyInner.completer.isCompleted, isTrue);

        final switching = SwitchingRouter(initialRouter: base);
        await switching.dispose();
        final switchInner = _CompletableInnerPush(_TestRoute('s1'));
        switching.add(_DelegatedRouterEvent(switchInner));
        expect(switchInner.completer.isCompleted, isTrue);

        final sup = RouterSupervisor<_Phase>(
          plan: _phasePlan(),
          initialRoutes: [_TestRoute('pre')],
          factory: (phase, _) => SupervisedRouteScope(
            router: RouterStateMachine(initialRoutes: [_TestRoute(phase.name)]),
          ),
        );
        await sup.init();
        await sup.dispose();
        final supInner = _CompletableInnerPush(_TestRoute('sup1'));
        sup.add(_DelegatedRouterEvent(supInner));
        expect(supInner.completer.isCompleted, isTrue);

        await base.dispose();
      },
    );
  });
}

final class _CompletableInnerPush extends PushRouterEvent
    with CompletableEventMixin {
  _CompletableInnerPush(super.route);
}

final class _DelegatedRouterEvent extends RouterEvent
    implements DelegatableEvent<Object> {
  const _DelegatedRouterEvent(this.event);

  @override
  final Object event;
}

final class _CompletablePopForPage extends PopRouterEvent
    with CompletableEventMixin {
  _CompletablePopForPage(super.pageIdentity) : super.forPage();
}

final class _SupervisorModelState {
  const _SupervisorModelState({
    required this.currentPhase,
    required this.signalPhase,
    required this.buildingPhase,
    required this.generation,
    required this.disposed,
    required this.leakedRouters,
  });

  final String currentPhase;
  final String signalPhase;
  final String? buildingPhase;
  final int generation;
  final bool disposed;
  final int leakedRouters;

  _SupervisorModelState copyWith({
    String? currentPhase,
    String? signalPhase,
    String? Function()? buildingPhase,
    int? generation,
    bool? disposed,
    int? leakedRouters,
  }) => _SupervisorModelState(
    currentPhase: currentPhase ?? this.currentPhase,
    signalPhase: signalPhase ?? this.signalPhase,
    buildingPhase: buildingPhase != null ? buildingPhase() : this.buildingPhase,
    generation: generation ?? this.generation,
    disposed: disposed ?? this.disposed,
    leakedRouters: leakedRouters ?? this.leakedRouters,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SupervisorModelState &&
          other.currentPhase == currentPhase &&
          other.signalPhase == signalPhase &&
          other.buildingPhase == buildingPhase &&
          other.generation == generation &&
          other.disposed == disposed &&
          other.leakedRouters == leakedRouters;

  @override
  int get hashCode => Object.hash(
    currentPhase,
    signalPhase,
    buildingPhase,
    generation,
    disposed,
    leakedRouters,
  );
}

TemporalModel<_SupervisorModelState> _buildRouterSupervisorModel({
  bool injectIllegalCancelsBuildBug = false,
  bool injectOscillationSplitBrainBug = false,
}) {
  bool canMove(String from, String to) => switch ((from, to)) {
    ('splash', 'guest') || ('guest', 'member') || ('member', 'guest') => true,
    _ => false,
  };

  const start = _SupervisorModelState(
    currentPhase: 'splash',
    signalPhase: 'splash',
    buildingPhase: null,
    generation: 1,
    disposed: false,
    leakedRouters: 0,
  );

  return TemporalModel<_SupervisorModelState>(
    name: 'RouterSupervisorFromSignalModel',
    initialStates: const [start],
    actions: [
      ModelAction.nondet<_SupervisorModelState, String>(
        name: 'signalChange',
        guard: (s) => !s.disposed && s.generation < 5,
        choices: (s) => const [
          'splash',
          'guest',
          'member',
        ].where((k) => k != s.signalPhase).toList(),
        step: (s, nextSignal) {
          if (nextSignal == s.currentPhase) {
            if (injectOscillationSplitBrainBug) {
              // Bug: leaves stale in-flight build running on A -> B -> A.
              return s.copyWith(signalPhase: nextSignal);
            }
            // A -> B -> A cancels pending build immediately.
            return s.copyWith(
              signalPhase: nextSignal,
              buildingPhase: () => null,
            );
          }
          if (canMove(s.currentPhase, nextSignal)) {
            return s.copyWith(
              signalPhase: nextSignal,
              buildingPhase: () => nextSignal,
            );
          }
          // Non-direct move (e.g. splash -> guest -> member): preserve valid
          // stepping stone build rather than cancelling it.
          return s.copyWith(signalPhase: nextSignal);
        },
      ),
      ModelAction.deterministic(
        name: 'commitBuild',
        guard: (s) => !s.disposed && s.buildingPhase != null,
        step: (s) {
          final committed = s.buildingPhase!;
          final followUp =
              s.signalPhase != committed && canMove(committed, s.signalPhase)
              ? s.signalPhase
              : null;
          return s.copyWith(
            currentPhase: committed,
            buildingPhase: () => followUp,
            generation: s.generation + 1,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'failBuildRollback',
        guard: (s) => !s.disposed && s.buildingPhase != null,
        // Factory failure rolls back incoming scope, keeping currentPhase alive
        // with zero leaked routers.
        step: (s) => s.copyWith(buildingPhase: () => null),
      ),
      ModelAction.deterministic(
        name: 'resync',
        guard: (s) =>
            !s.disposed &&
            s.generation < 5 &&
            s.buildingPhase == null &&
            s.signalPhase != s.currentPhase,
        // resync() bypasses single-edge plan checks to converge to signalPhase.
        step: (s) => s.copyWith(buildingPhase: () => s.signalPhase),
      ),
      ModelAction.deterministic(
        name: 'illegalTryTransition',
        guard: (s) => !s.disposed && s.buildingPhase != null,
        // Must NOT cancel an in-flight legal build.
        step: (s) => injectIllegalCancelsBuildBug
            ? s.copyWith(buildingPhase: () => null)
            : s,
      ),
      ModelAction.deterministic(
        name: 'dispose',
        guard: (s) => !s.disposed,
        step: (s) => s.copyWith(buildingPhase: () => null, disposed: true),
      ),
    ],
    fairness: [FairnessConstraint.weakFair('commitBuild')],
    invariants: [
      TemporalProperty.always(
        'zero-leaked-routers',
        prop((s) => s.leakedRouters == 0, label: 'no leaked routers'),
      ),
      TemporalProperty.always(
        'disposed-clears-building',
        prop(
          (s) => !s.disposed || s.buildingPhase == null,
          label: 'no pending build after dispose',
        ),
      ),
      TemporalProperty.always(
        'oscillation-cancels-stale-build',
        prop(
          (s) => s.signalPhase != s.currentPhase || s.buildingPhase == null,
          label: 'no stale build when signal equals currentPhase',
        ),
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'generation-monotone',
        prop<ModelStepContext<_SupervisorModelState>>(
          (ctx) => ctx.state.generation >= ctx.prevState.generation,
          label: 'gen monotone',
        ),
      ),
      TemporalProperty.transition(
        'illegal-try-preserves-active-build',
        prop<ModelStepContext<_SupervisorModelState>>(
          (ctx) =>
              ctx.actionName != 'illegalTryTransition' ||
              ctx.state.buildingPhase == ctx.prevState.buildingPhase,
          label: 'illegal tryTransition preserves in-flight build',
        ),
      ),
      TemporalProperty.transition(
        'failed-build-keeps-current-phase',
        prop<ModelStepContext<_SupervisorModelState>>(
          (ctx) =>
              ctx.actionName != 'failBuildRollback' ||
              (ctx.state.currentPhase == ctx.prevState.currentPhase &&
                  ctx.state.generation == ctx.prevState.generation),
          label: 'rollback preserves current phase and generation',
        ),
      ),
    ],
    liveness: [
      TemporalProperty.leadsTo(
        'pending-build-eventually-commits-or-cancels',
        prop((s) => s.buildingPhase != null, label: 'build in progress'),
        prop((s) => s.buildingPhase == null || s.disposed, label: 'idle'),
      ),
    ],
  );
}

final class _SupervisorPbtTelemetry {
  const _SupervisorPbtTelemetry({
    required this.currentKey,
    required this.scopeGeneration,
    required this.leakedInactiveCount,
    required this.unsettledCompletableCount,
    required this.hasDispatchedCompletable,
    required this.lastAction,
    required this.postTerminateRejected,
    required this.concurrentDisposeLandedDisposed,
    required this.isDisposed,
    required this.isCancelled,
  });

  final _Phase currentKey;
  final int scopeGeneration;
  final int leakedInactiveCount;
  final int unsettledCompletableCount;
  final bool hasDispatchedCompletable;
  final String lastAction;
  final bool postTerminateRejected;
  final bool concurrentDisposeLandedDisposed;
  final bool isDisposed;
  final bool isCancelled;
}

final class _RouterSupervisorPbtHarness
    with
        TemporalHostMixin<
          _SupervisorPbtTelemetry,
          String,
          String,
          String,
          String
        > {
  _RouterSupervisorPbtHarness() {
    supervisor = RouterSupervisor<_Phase>(
      plan: plan,
      initialRoutes: [_TestRoute('pre-init')],
      parentCancelToken: parentCancel.token,
      factory: (phase, _) async {
        await Future<void>.value();
        final router = RouterStateMachine(
          initialRoutes: [_TestRoute('${phase.name}-${++seq}')],
        );
        createdRouters.add(router);
        return SupervisedRouteScope(router: router, scopeId: phase.name);
      },
    );
  }

  final SupervisorPlan<_Phase> plan = _phasePlan();
  final CancelSource parentCancel = CancelSource();
  final List<RouterStateMachine> createdRouters = <RouterStateMachine>[];
  final List<_CompletablePopForPage> dispatchedCompletables =
      <_CompletablePopForPage>[];
  late final RouterSupervisor<_Phase> supervisor;
  int seq = 0;
  bool initialized = false;
  bool disposed = false;

  @override
  String get temporalMonitorName => 'RouterSupervisorLifecyclePbt';

  @override
  TemporalSpec<_SupervisorPbtTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'no-leaked-inactive-routers',
      holds: (s) => !s.hasState || s.state!.leakedInactiveCount == 0,
    ),
    TemporalSpec.invariant(
      'all-completable-forPage-settled',
      when: (s) => s.hasState && s.state!.hasDispatchedCompletable,
      holds: (s) => s.state!.unsettledCompletableCount == 0,
    ),
    TemporalSpec.invariant(
      'terminated-rejects-transitions',
      when: (s) =>
          s.hasState && s.state!.lastAction == 'try_transition_after_terminate',
      holds: (s) => s.state!.postTerminateRejected,
    ),
    TemporalSpec.invariant(
      'concurrent-dispose-lands-disposed',
      when: (s) => s.hasState && s.state!.lastAction == 'dispose_concurrent',
      holds: (s) => s.state!.concurrentDisposeLandedDisposed,
    ),
    TemporalSpec.transition(
      'scope-generation-monotone',
      (prev, next, _) => next.scopeGeneration >= prev.scopeGeneration,
    ),
  ]);

  Future<void> ensureInit() async {
    if (!initialized) {
      initialized = true;
      await supervisor.init();
      initTemporalMonitor(
        initialState: _buildTelemetry('init'),
        hasInitialState: true,
      );
    }
  }

  _SupervisorPbtTelemetry _buildTelemetry(
    String action, {
    bool postTerminateRejected = true,
    bool concurrentDisposeLandedDisposed = true,
  }) {
    final active = supervisor.currentRouter;
    var leaked = 0;
    for (final r in createdRouters) {
      if (!identical(r, active) && !r.isDisposed) {
        leaked++;
      }
    }
    final unsettled = dispatchedCompletables
        .where((e) => !e.completer.isCompleted)
        .length;
    return _SupervisorPbtTelemetry(
      currentKey: supervisor.currentKey,
      scopeGeneration: supervisor.scopeGeneration,
      leakedInactiveCount: leaked,
      unsettledCompletableCount: unsettled,
      hasDispatchedCompletable: dispatchedCompletables.isNotEmpty,
      lastAction: action,
      postTerminateRejected: postTerminateRejected,
      concurrentDisposeLandedDisposed: concurrentDisposeLandedDisposed,
      isDisposed: supervisor.isDisposed,
      isCancelled: supervisor.isCancelled,
    );
  }

  void record(
    String action, {
    bool postTerminateRejected = true,
    bool concurrentDisposeLandedDisposed = true,
  }) {
    recordTemporal(
      (m) => m.onStateChange(
        _buildTelemetry(
          action,
          postTerminateRejected: postTerminateRejected,
          concurrentDisposeLandedDisposed: concurrentDisposeLandedDisposed,
        ),
        label: action,
      ),
    );
  }

  Future<void> flush() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.value();
    }
  }

  Future<void> dispose() async {
    if (!disposed) {
      disposed = true;
      await supervisor.dispose();
      parentCancel.dispose();
    }
    if (initialized) {
      disposeTemporalMonitor();
    }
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
              !h.supervisor.isCancelled &&
              h.plan.targetsOf(h.supervisor.currentKey).isNotEmpty,
          run: (h, ctx) async {
            await h.ensureInit();
            final targets = h.plan.targetsOf(h.supervisor.currentKey).toList();
            final target = targets[ctx.rng.nextInt(targets.length)];
            await h.supervisor.transitionTo(target);
            h.record('legal_transition');
          },
        ),
        PbtAction.guided(
          name: 'illegal_transition_rejected',
          guard: (h) => !h.disposed && !h.supervisor.isCancelled,
          run: (h, _) async {
            await h.ensureInit();
            for (final candidate in _Phase.values) {
              if (!h.plan.canTransition(h.supervisor.currentKey, candidate)) {
                final ok = await h.supervisor.tryTransitionTo(candidate);
                expect(ok, isFalse);
                break;
              }
            }
            h.record('illegal_transition_rejected');
          },
        ),
        PbtAction.guided(
          name: 'reboot_active_scope',
          weight: 2,
          guard: (h) => !h.disposed && !h.supervisor.isCancelled,
          run: (h, _) async {
            await h.ensureInit();
            await h.supervisor.reboot();
            h.record('reboot_active_scope');
          },
        ),
        PbtAction.guided(
          name: 'push_and_raw_completable_forPage_pop',
          weight: 3,
          run: (h, ctx) async {
            await h.ensureInit();
            if (!h.disposed && !h.supervisor.isCancelled) {
              await h.supervisor.pushRoute(_TestRoute('item-${++h.seq}'));
            }
            final state = h.supervisor.currentState;
            final idx = state.length - 1;
            final identity = ctx.rng.nextBool()
                ? state.pageIdentityAt(idx)
                : RouterState.scopePrefix(999) / const ValueIdentityKey('old');
            final popEvent = _CompletablePopForPage(identity);
            h.dispatchedCompletables.add(popEvent);
            if (ctx.rng.nextBool()) {
              h.supervisor.add(popEvent);
              await popEvent.completer.future;
            } else {
              await h.supervisor.addCompletable(popEvent);
            }
            await h.flush();
            h.record('push_and_raw_completable_forPage_pop');
          },
        ),
        PbtAction.guided(
          name: 'cancel_parent_mid_run',
          weight: 1,
          guard: (h) => !h.disposed && !h.parentCancel.isCancelled,
          run: (h, _) async {
            await h.ensureInit();
            h.parentCancel.cancel();
            await h.flush();
            h.record('cancel_parent_mid_run');
          },
        ),
        PbtAction.guided(
          name: 'dispose_concurrent',
          weight: 1,
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            h.disposed = true;
            var firstDisposed = false;
            var secondDisposed = false;
            await Future.wait([
              h.supervisor.dispose().then(
                (_) => firstDisposed = h.supervisor.isDisposed,
              ),
              h.supervisor.dispose().then(
                (_) => secondDisposed = h.supervisor.isDisposed,
              ),
            ]);
            h.record(
              'dispose_concurrent',
              concurrentDisposeLandedDisposed: firstDisposed && secondDisposed,
            );
          },
        ),
        PbtAction.guided(
          name: 'try_transition_after_terminate',
          weight: 2,
          guard: (h) => h.disposed || h.supervisor.isCancelled,
          run: (h, _) async {
            await h.ensureInit();
            final ok = await h.supervisor.tryTransitionTo(_Phase.guest);
            h.record(
              'try_transition_after_terminate',
              postTerminateRejected: !ok,
            );
          },
        ),
      ],
    );

final class _DelegatedCompletableRouterEvent extends RouterEvent
    implements DelegatableEvent<Object> {
  _DelegatedCompletableRouterEvent(this.event);

  @override
  final RouterEvent event;
}

final class _PendingGatedBuild {
  _PendingGatedBuild({
    required this.key,
    required this.cancelToken,
    required this.gate,
  });

  final _Phase key;
  final CancelToken cancelToken;
  final Completer<void> gate;
}

final class _FromSignalRaceTelemetry {
  const _FromSignalRaceTelemetry({
    required this.scopeGeneration,
    required this.currentKey,
    required this.signalKey,
    required this.atRest,
    required this.leakedInactiveCount,
    required this.unsettledCompletableCount,
    required this.lastAction,
    required this.isDisposed,
    required this.illegalPreservedInFlight,
    required this.resyncConverged,
    required this.rollbackKeptPreviousKey,
  });

  final int scopeGeneration;
  final _Phase currentKey;
  final _Phase signalKey;
  final bool atRest;
  final int leakedInactiveCount;
  final int unsettledCompletableCount;
  final String lastAction;
  final bool isDisposed;
  final bool illegalPreservedInFlight;
  final bool resyncConverged;
  final bool rollbackKeptPreviousKey;
}

final class _FromSignalRaceHarness
    with
        TemporalHostMixin<
          _FromSignalRaceTelemetry,
          String,
          String,
          String,
          String
        > {
  final MutableSignal<_Phase> keySignal = MutableSignal<_Phase>(_Phase.splash);
  final SupervisorPlan<_Phase> plan = SupervisorPlan<_Phase>(
    initial: _Phase.splash,
    transitions: const {
      _Phase.splash: {_Phase.guest},
      _Phase.guest: {_Phase.member},
      _Phase.member: {_Phase.guest},
    },
  );

  final List<RouterStateMachine> createdRouters = <RouterStateMachine>[];
  final List<_PendingGatedBuild> pendingBuilds = <_PendingGatedBuild>[];
  final List<_CompletablePopForPage> dispatchedCompletables =
      <_CompletablePopForPage>[];

  late final RouterSupervisor<_Phase> supervisor =
      RouterSupervisor<_Phase>.fromSignal(
        plan: plan,
        keySignal: keySignal,
        initialRoutes: [_TestRoute('boot')],
        factory: (key, cancelToken) async {
          if (_gateNextBuild) {
            final gate = Completer<void>();
            pendingBuilds.add(
              _PendingGatedBuild(
                key: key,
                cancelToken: cancelToken,
                gate: gate,
              ),
            );
            await gate.future;
          }
          final router = RouterStateMachine(
            initialRoutes: [_TestRoute('${key.name}-${++seq}')],
          );
          createdRouters.add(router);
          return SupervisedRouteScope(router: router, scopeId: key.name);
        },
      );

  bool _gateNextBuild = false;
  bool initialized = false;
  bool disposed = false;
  int seq = 0;

  @override
  String get temporalMonitorName => 'RouterSupervisorFromSignalRacePbt';

  @override
  TemporalSpec<_FromSignalRaceTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'zero-leaked-inactive-routers-at-rest',
      when: (s) => s.hasState && s.state!.atRest,
      holds: (s) => s.state!.leakedInactiveCount == 0,
    ),
    TemporalSpec.invariant(
      'all-dispatched-completables-settle-at-rest',
      when: (s) => s.hasState && s.state!.atRest,
      holds: (s) => s.state!.unsettledCompletableCount == 0,
    ),
    TemporalSpec.invariant(
      'illegal-try-preserves-in-flight-build',
      when: (s) =>
          s.hasState && s.state!.lastAction == 'illegal_try_during_gated_build',
      holds: (s) => s.state!.illegalPreservedInFlight,
    ),
    TemporalSpec.invariant(
      'resync-converges-to-signal',
      when: (s) => s.hasState && s.state!.lastAction == 'resync_to_signal',
      holds: (s) => s.state!.resyncConverged,
    ),
    TemporalSpec.invariant(
      'rollback-preserves-previous-key',
      when: (s) =>
          s.hasState && s.state!.lastAction == 'fail_resync_and_rollback',
      holds: (s) => s.state!.rollbackKeptPreviousKey,
    ),
    TemporalSpec.transition(
      'generation-monotone',
      (prev, next, _) => next.scopeGeneration >= prev.scopeGeneration,
    ),
  ]);

  Future<void> ensureInit() async {
    if (initialized) return;
    initialized = true;
    await supervisor.init();
    _gateNextBuild = true;
    initTemporalMonitor(
      initialState: _snapshot('init', atRest: true),
      hasInitialState: true,
    );
  }

  Future<void> flush() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.value();
    }
  }

  void releaseAllGates() {
    while (pendingBuilds.isNotEmpty) {
      final next = pendingBuilds.removeAt(0);
      if (!next.gate.isCompleted) {
        next.gate.complete();
      }
    }
  }

  _FromSignalRaceTelemetry _snapshot(
    String action, {
    bool atRest = false,
    bool illegalPreservedInFlight = true,
    bool resyncConverged = true,
    bool rollbackKeptPreviousKey = true,
  }) {
    final active = supervisor.currentRouter;
    final leaked = createdRouters
        .where((r) => !identical(r, active) && !r.isDisposed)
        .length;
    final unsettled = dispatchedCompletables
        .where((e) => !e.completer.isCompleted)
        .length;
    return _FromSignalRaceTelemetry(
      scopeGeneration: supervisor.scopeGeneration,
      currentKey: supervisor.currentKey,
      signalKey: keySignal.value,
      atRest: atRest,
      leakedInactiveCount: leaked,
      unsettledCompletableCount: unsettled,
      lastAction: action,
      isDisposed: supervisor.isDisposed,
      illegalPreservedInFlight: illegalPreservedInFlight,
      resyncConverged: resyncConverged,
      rollbackKeptPreviousKey: rollbackKeptPreviousKey,
    );
  }

  void record(
    String action, {
    bool atRest = false,
    bool illegalPreservedInFlight = true,
    bool resyncConverged = true,
    bool rollbackKeptPreviousKey = true,
  }) {
    recordTemporal(
      (m) => m.onStateChange(
        _snapshot(
          action,
          atRest: atRest,
          illegalPreservedInFlight: illegalPreservedInFlight,
          resyncConverged: resyncConverged,
          rollbackKeptPreviousKey: rollbackKeptPreviousKey,
        ),
        label: action,
      ),
    );
  }

  Future<void> teardown() async {
    disposed = true;
    _gateNextBuild = false;
    final disposeFuture = supervisor.dispose();
    releaseAllGates();
    await disposeFuture;
    await flush();
    expect(
      createdRouters.where((r) => !r.isDisposed),
      isEmpty,
      reason: 'Every created router (including cancelled builds) must dispose.',
    );
    expect(
      dispatchedCompletables.where((e) => !e.completer.isCompleted),
      isEmpty,
      reason: 'Every dispatched completable must settle.',
    );
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_FromSignalRaceHarness> _buildFromSignalRaceGenerator() =>
    TemporalGenerator<_FromSignalRaceHarness>(
      name: 'RouterSupervisorFromSignalRacePbt',
      create: (_, _) => _FromSignalRaceHarness(),
      dispose: (h) => h.teardown(),
      actions: [
        PbtAction.guided(
          name: 'signal_change_or_oscillate',
          weight: 4,
          guard: (h) => !h.disposed,
          run: (h, ctx) async {
            await h.ensureInit();
            final choices = _Phase.values
                .where((p) => p != h.keySignal.value)
                .toList();
            h.keySignal.value = choices[ctx.rng.nextInt(choices.length)];
            await h.flush();
            h.record('signal_change_or_oscillate');
          },
        ),
        PbtAction.guided(
          name: 'release_oldest_gated_build',
          weight: 4,
          guard: (h) => h.pendingBuilds.isNotEmpty,
          run: (h, _) async {
            await h.ensureInit();
            final next = h.pendingBuilds.removeAt(0);
            if (!next.gate.isCompleted) {
              next.gate.complete();
            }
            await h.flush();
            h.record(
              'release_oldest_gated_build',
              atRest: h.pendingBuilds.isEmpty,
            );
          },
        ),
        PbtAction.guided(
          name: 'illegal_try_during_gated_build',
          weight: 2,
          guard: (h) =>
              !h.disposed &&
              h.pendingBuilds.any((b) => !b.cancelToken.isCancelled),
          run: (h, _) async {
            await h.ensureInit();
            final activeBuild = h.pendingBuilds.firstWhere(
              (b) => !b.cancelToken.isCancelled,
            );
            var preserved = true;
            for (final candidate in _Phase.values) {
              if (!h.plan.canTransition(h.supervisor.currentKey, candidate)) {
                final future = h.supervisor.tryTransitionTo(candidate);
                preserved = !activeBuild.cancelToken.isCancelled;
                // Release all gates (including any earlier superseded gates) so
                // the queued illegal check drains cleanly without blocking.
                final prevGating = h._gateNextBuild;
                h._gateNextBuild = false;
                h.releaseAllGates();
                await future;
                h._gateNextBuild = prevGating;
                break;
              }
            }
            await h.flush();
            h.record(
              'illegal_try_during_gated_build',
              illegalPreservedInFlight: preserved,
            );
          },
        ),
        PbtAction.guided(
          name: 'fail_resync_and_rollback',
          weight: 2,
          guard: (h) => !h.disposed && h.pendingBuilds.isEmpty,
          run: (h, _) async {
            await h.ensureInit();
            final beforeKey = h.supervisor.currentKey;
            final beforeGen = h.supervisor.scopeGeneration;
            final resyncFuture = h.supervisor.resync();
            await h.flush();
            if (h.pendingBuilds.isNotEmpty) {
              final build = h.pendingBuilds.removeAt(0);
              if (!build.gate.isCompleted) {
                build.gate.completeError(StateError('injected build error'));
              }
            }
            try {
              await resyncFuture;
            } on StateError {
              // Expected factory rollback failure.
            }
            await h.flush();
            h.record(
              'fail_resync_and_rollback',
              atRest: h.pendingBuilds.isEmpty,
              rollbackKeptPreviousKey:
                  h.supervisor.currentKey == beforeKey &&
                  h.supervisor.scopeGeneration == beforeGen,
            );
          },
        ),
        PbtAction.guided(
          name: 'resync_to_signal',
          weight: 2,
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            final prevGating = h._gateNextBuild;
            h._gateNextBuild = false;
            h.releaseAllGates();
            await h.supervisor.resync();
            h._gateNextBuild = prevGating;
            await h.flush();
            h.record(
              'resync_to_signal',
              atRest: h.pendingBuilds.isEmpty,
              resyncConverged: h.supervisor.currentKey == h.keySignal.value,
            );
          },
        ),
        PbtAction.guided(
          name: 'dispatch_delegated_and_raw_completable',
          weight: 3,
          run: (h, ctx) async {
            await h.ensureInit();
            final state = h.supervisor.currentState;
            final identity = ctx.rng.nextBool()
                ? state.pageIdentityAt(state.length - 1)
                : RouterState.scopePrefix(999) / const ValueIdentityKey('old');
            final popEvent = _CompletablePopForPage(identity);
            h.dispatchedCompletables.add(popEvent);
            final RouterEvent dispatched = ctx.rng.nextBool()
                ? _DelegatedCompletableRouterEvent(popEvent)
                : popEvent;
            if (ctx.rng.nextBool()) {
              h.supervisor.add(dispatched);
              await popEvent.completer.future;
            } else {
              await h.supervisor.addCompletable(dispatched);
            }
            await h.flush();
            h.record('dispatch_delegated_and_raw_completable');
          },
        ),
        PbtAction.guided(
          name: 'dispose_concurrent_mid_flight',
          weight: 1,
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            h.disposed = true;
            h._gateNextBuild = false;
            final f1 = h.supervisor.dispose();
            final f2 = h.supervisor.dispose();
            h.releaseAllGates();
            await Future.wait([f1, f2]);
            await h.flush();
            h.record('dispose_concurrent_mid_flight', atRest: true);
          },
        ),
      ],
    );
