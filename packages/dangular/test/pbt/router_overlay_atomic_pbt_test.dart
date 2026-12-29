import 'dart:async';
import 'dart:math';

import 'package:dangular/dangular.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart';

enum _SupPhase { a, b, c }

final class _AtomicRoute extends NavigationRoute {
  _AtomicRoute(this.name, {CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / name).toCanonical();

  final String name;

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
    child: const SizedBox.shrink(),
  );
}

final class _GateRouterEvent extends RouterEvent {
  const _GateRouterEvent(this.gate);
  final Completer<void> gate;
}

final class _GateRouterCommand extends Command<RouterState, _GateRouterEvent> {
  @override
  Future<void> execute(CommandContext<RouterState, _GateRouterEvent> context) =>
      context.event.gate.future;
}

// ============================================================================
// Suite 1: RouterPbtActions + FuzzPbtActions (Nested Proxy + Supervisor)
// ============================================================================

final class _RouterAtomicTelemetry {
  const _RouterAtomicTelemetry({
    required this.identityCollisionDetected,
    required this.stalePopMutatedStack,
    required this.departedTokenUncancelled,
    required this.cancelledGuardedRouteLeaked,
    required this.lastAction,
  });

  final bool identityCollisionDetected;
  final bool stalePopMutatedStack;
  final bool departedTokenUncancelled;
  final bool cancelledGuardedRouteLeaked;
  final String lastAction;
}

final class _RouterAtomicHarness
    with
        TemporalHostMixin<
          _RouterAtomicTelemetry,
          String,
          String,
          String,
          String
        > {
  final CancelSource parentCancel = CancelSource();
  final MutableSignal<_SupPhase> keySignal = MutableSignal<_SupPhase>(
    _SupPhase.a,
  );
  late final RouterSupervisor<_SupPhase> supervisor;
  late final RouterStateMachine standaloneLeaf;
  late final RouterProxy outerProxy;

  final List<({CancelToken token, RouterStateMachine router})> spawnedScopes =
      [];
  final Set<IdentityKey> priorGenerationRootIdentities = <IdentityKey>{};
  final Set<IdentityKey> staleIdentities = <IdentityKey>{};
  final List<Completer<void>> pendingGates = <Completer<void>>[];
  final Set<String> cancelledGuardedNames = <String>{};

  bool initialized = false;
  bool identityCollisionDetected = false;
  bool stalePopMutatedStack = false;
  int seq = 0;

  @override
  String get temporalMonitorName => 'RouterAtomicPbt';

  @override
  TemporalSpec<_RouterAtomicTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'nested-proxy-never-collides-page-identity',
      holds: (s) => !s.hasState || !s.state!.identityCollisionDetected,
    ),
    TemporalSpec.invariant(
      'stale-forPage-never-mutates-active-stack',
      holds: (s) => !s.hasState || !s.state!.stalePopMutatedStack,
    ),
    TemporalSpec.invariant(
      'departed-supervisor-tokens-always-cancelled',
      holds: (s) => !s.hasState || !s.state!.departedTokenUncancelled,
    ),
    TemporalSpec.invariant(
      'cancelled-guarded-events-never-enter-stack',
      holds: (s) => !s.hasState || !s.state!.cancelledGuardedRouteLeaked,
    ),
  ]);

  Future<void> ensureInit() async {
    if (initialized) return;
    initialized = true;
    standaloneLeaf = RouterStateMachine(
      initialRoutes: [_AtomicRoute('home')],
      extraCommands: [_GateRouterCommand()],
    );
    await standaloneLeaf.init();
    supervisor = RouterSupervisor<_SupPhase>.fromSignal(
      plan: SupervisorPlan<_SupPhase>(
        initial: _SupPhase.a,
        transitions: const {
          _SupPhase.a: {_SupPhase.b},
          _SupPhase.b: {_SupPhase.c},
          _SupPhase.c: {_SupPhase.a},
        },
      ),
      keySignal: keySignal,
      initialRoutes: [_AtomicRoute('home')],
      parentCancelToken: parentCancel.token,
      onError: (_, _) {},
      factory: (phase, token) {
        final router = RouterStateMachine(
          initialRoutes: [_AtomicRoute('home')],
          extraCommands: [_GateRouterCommand()],
        );
        spawnedScopes.add((token: token, router: router));
        return SupervisedRouteScope(router: router, scopeId: phase.name);
      },
    );
    await supervisor.init();
    outerProxy = RouterProxy(initialRouter: supervisor, initialScopeId: 'sup');
    initTemporalMonitor(
      initialState: _buildTelemetry('init'),
      hasInitialState: true,
    );
  }

  void recordCurrentRootAsPriorGeneration() {
    if (outerProxy.isDisposed) return;
    final id = outerProxy.currentState.pageIdentityAt(0);
    priorGenerationRootIdentities.add(id);
    staleIdentities.add(id);
  }

  void checkCurrentRootCollision() {
    if (outerProxy.isDisposed) return;
    final currentId = outerProxy.currentState.pageIdentityAt(0);
    if (priorGenerationRootIdentities.contains(currentId)) {
      identityCollisionDetected = true;
    }
  }

  void releaseAllGates() {
    for (final gate in pendingGates) {
      if (!gate.isCompleted) gate.complete();
    }
    pendingGates.clear();
  }

  _RouterAtomicTelemetry _buildTelemetry(String action) {
    final activeRouter = supervisor.currentRouter;
    final departedUncancelled = spawnedScopes.any(
      (entry) =>
          !identical(entry.router, activeRouter) && !entry.token.isCancelled,
    );
    final allStacks = <List<NavigationRoute>>[
      if (!standaloneLeaf.isDisposed) standaloneLeaf.currentState.stack,
      for (final entry in spawnedScopes)
        if (!entry.router.isDisposed) entry.router.currentState.stack,
    ];
    final leakedGuarded = allStacks.any(
      (stack) => stack.any(
        (r) => r is _AtomicRoute && cancelledGuardedNames.contains(r.name),
      ),
    );
    return _RouterAtomicTelemetry(
      identityCollisionDetected: identityCollisionDetected,
      stalePopMutatedStack: stalePopMutatedStack,
      departedTokenUncancelled: departedUncancelled,
      cancelledGuardedRouteLeaked: leakedGuarded,
      lastAction: action,
    );
  }

  void record(String action) {
    recordTemporal(
      (m) => m.onStateChange(_buildTelemetry(action), label: action),
    );
  }

  Future<void> teardown() async {
    if (!initialized) return;
    releaseAllGates();
    await outerProxy.dispose();
    await supervisor.dispose();
    await standaloneLeaf.dispose();
    parentCancel.dispose();
    keySignal.dispose();
    disposeTemporalMonitor();
  }
}

// ============================================================================
// Suite 2: OverlayPbtActions (External Inner Dispose + Hidden Scheduler + Back)
// ============================================================================

final class _OverlayAtomicTelemetry {
  const _OverlayAtomicTelemetry({
    required this.activeScheduledVisible,
    required this.deadInnerBackReturnedFalse,
    required this.disposedMediatorClearedBack,
    required this.settledInAnyStack,
    required this.renderedScheduledCount,
    required this.lastAction,
  });

  final bool activeScheduledVisible;
  final bool deadInnerBackReturnedFalse;
  final bool disposedMediatorClearedBack;
  final bool settledInAnyStack;
  final int renderedScheduledCount;
  final String lastAction;
}

final class _OverlayAtomicHarness
    with
        TemporalHostMixin<
          _OverlayAtomicTelemetry,
          String,
          String,
          String,
          String
        > {
  final homePath = PatternPath.root / 'home';
  final cartPath = PatternPath.root / 'cart';
  final promoPath = PatternPath.root / 'promo';

  late final RouterStateMachine innerRouter;
  late final RouterProxy routerProxy;
  late final Future<bool> Function() innerBackHandler;
  late final OverlayNavigatorStateMachine navA;
  late final OverlayNavigatorStateMachine navB;
  late final OverlayNavigatorProxy overlayProxy;
  late final PriorityOverlayScheduler scheduler;
  late final PageOverlayStateMachine pageTarget;
  late final RouterOverlayMediator mediator;

  final Set<OverlayRoute<dynamic>> scheduledRoutes =
      Set<OverlayRoute<dynamic>>.identity();
  final List<OverlayRoute<dynamic>> allRoutes = <OverlayRoute<dynamic>>[];

  bool initialized = false;
  bool pageVisible = true;
  bool deadInnerBackReturnedFalse = true;
  bool disposedMediatorClearedBack = true;
  int seq = 0;

  @override
  String get temporalMonitorName => 'OverlayAtomicPbt';

  @override
  TemporalSpec<_OverlayAtomicTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'active-scheduled-app-overlay-always-visible',
      holds: (s) => !s.hasState || s.state!.activeScheduledVisible,
    ),
    TemporalSpec.invariant(
      'external-inner-dispose-never-hijacks-back',
      holds: (s) => !s.hasState || s.state!.deadInnerBackReturnedFalse,
    ),
    TemporalSpec.invariant(
      'disposed-mediator-clears-proxy-back',
      holds: (s) => !s.hasState || s.state!.disposedMediatorClearedBack,
    ),
    TemporalSpec.invariant(
      'no-settled-route-in-live-stack',
      holds: (s) => !s.hasState || !s.state!.settledInAnyStack,
    ),
    TemporalSpec.invariant(
      'single-active-scheduled-overlay',
      holds: (s) => !s.hasState || s.state!.renderedScheduledCount <= 1,
    ),
  ]);

  Future<void> ensureInit() async {
    if (initialized) return;
    initialized = true;
    innerRouter = RouterStateMachine(initialRoutes: [_AtomicRoute('home')]);
    await innerRouter.init();
    innerBackHandler = () async => false;
    innerRouter.onSystemBack = innerBackHandler;
    routerProxy = RouterProxy(initialRouter: innerRouter);

    navA = OverlayNavigatorStateMachine();
    navB = OverlayNavigatorStateMachine();
    pageTarget = PageOverlayStateMachine();
    await navA.init();
    await navB.init();
    await pageTarget.init();

    overlayProxy = OverlayNavigatorProxy(initialNavigator: navA);
    scheduler = PriorityOverlayScheduler();
    mediator =
        RouterOverlayMediator(
            router: routerProxy,
            overlayNavigator: overlayProxy,
            scheduler: scheduler,
          )
          ..registerPageTarget(pageTarget, isVisible: () => pageVisible)
          ..initialize();

    initTemporalMonitor(
      initialState: _buildTelemetry('init'),
      hasInitialState: true,
    );
  }

  DialogOverlayRoute<String> makeDialog(
    String name, {
    Set<PatternPath<Object?>>? allowedRoutes,
    bool scheduled = false,
  }) {
    final route = DialogOverlayRoute<String>(
      key: ValueIdentityKey<String>(name),
      allowedRoutes: allowedRoutes,
      builder: (_) => const SizedBox.shrink(),
    );
    allRoutes.add(route);
    if (scheduled) scheduledRoutes.add(route);
    return route;
  }

  _OverlayAtomicTelemetry _buildTelemetry(String action) {
    final stacks = <List<OverlayRoute<dynamic>>>[
      if (!navA.isDisposed) navA.currentState.stack,
      if (!navB.isDisposed) navB.currentState.stack,
      if (pageTarget.isAlive) pageTarget.state.value.stack,
    ];
    final live = [for (final s in stacks) ...s];
    final active = scheduler.isDisposed ? null : scheduler.currentState.active;
    var activeVisible = true;
    final activeNavDead =
        overlayProxy.isDisposed ||
        (overlayProxy.activeNavigator?.isDisposed ?? true);
    if (!mediator.snapshot.isDisposed &&
        !activeNavDead &&
        active is AppOverlaySchedulerRoute &&
        !active.route.isDismissed) {
      final allowed = active.route.allowedRoutes;
      final currentPath = routerProxy.currentState.currentPatternPath;
      activeVisible = allowed == null || allowed.contains(currentPath);
    }
    return _OverlayAtomicTelemetry(
      activeScheduledVisible: activeVisible,
      deadInnerBackReturnedFalse: deadInnerBackReturnedFalse,
      disposedMediatorClearedBack: disposedMediatorClearedBack,
      settledInAnyStack: live.any((r) => r.isDismissed),
      renderedScheduledCount: live.where(scheduledRoutes.contains).length,
      lastAction: action,
    );
  }

  void record(String action) {
    recordTemporal(
      (m) => m.onStateChange(_buildTelemetry(action), label: action),
    );
  }

  Future<void> teardown() async {
    if (!initialized) return;
    mediator.dispose();
    scheduler.dispose();
    await overlayProxy.dispose();
    await navA.dispose();
    await navB.dispose();
    await pageTarget.dispose();
    await routerProxy.dispose();
    await innerRouter.dispose();
    disposeTemporalMonitor();
  }
}

// ============================================================================
// Suite 3: SessionRouterPbtActions + FuzzPbtActions (Re-entrant Close + Detach)
// ============================================================================

final class _SessionAtomicTelemetry {
  const _SessionAtomicTelemetry({
    required this.deadSessionPinnedOnRoot,
    required this.detachedRouteLeaked,
    required this.lastAction,
  });

  final bool deadSessionPinnedOnRoot;
  final bool detachedRouteLeaked;
  final String lastAction;
}

final class _SessionAtomicHarness
    with
        TemporalHostMixin<
          _SessionAtomicTelemetry,
          String,
          String,
          String,
          String
        > {
  final Scope app = Scope();
  late final ValueNotifier<Scope> scopes;
  late final RouterStateMachine guestRouter;
  late final RouterProxy rootProxy;
  late final FpDiSessionRouterController controller;

  final List<Completer<void>> initGates = <Completer<void>>[];
  final List<Completer<void>> queueGates = <Completer<void>>[];
  final List<Future<void>> pendingOps = <Future<void>>[];
  final Set<String> detachedPushedNames = <String>{};

  bool initialized = false;
  bool armReentrantClose = false;
  int seq = 0;

  @override
  String get temporalMonitorName => 'SessionRouterAtomicPbt';

  @override
  TemporalSpec<_SessionAtomicTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'root-never-pinned-to-dead-session',
      holds: (s) => !s.hasState || !s.state!.deadSessionPinnedOnRoot,
    ),
    TemporalSpec.invariant(
      'detached-session-pushes-never-execute',
      holds: (s) => !s.hasState || !s.state!.detachedRouteLeaked,
    ),
  ]);

  Future<void> ensureInit() async {
    if (initialized) return;
    initialized = true;
    await app.initialize();
    scopes = ValueNotifier<Scope>(app);
    guestRouter = RouterStateMachine(
      initialRoutes: [_AtomicRoute('guest')],
      extraCommands: [_GateRouterCommand()],
    );
    await guestRouter.init();
    rootProxy = RouterProxy(
      initialRouter: guestRouter,
      initialScopeId: 'guest',
    );
    controller = FpDiSessionRouterController(
      appScope: app,
      scopeListenable: scopes,
      rootRouter: rootProxy,
      sessionRouterResolver: (scope) => scope.get<RouterStateMachine>(),
    );
    scopes.addListener(_onScopePublished);
    initTemporalMonitor(
      initialState: _buildTelemetry('init'),
      hasInitialState: true,
    );
  }

  void _onScopePublished() {
    if (armReentrantClose && !identical(scopes.value, app)) {
      armReentrantClose = false;
      pendingOps.add(
        controller.closeSession().catchError((Object _, StackTrace _) {}),
      );
    }
  }

  Module buildSessionModule() {
    final gate = Completer<void>();
    initGates.add(gate);
    return Module(
      components: [
        stateMachineComponent<RouterStateMachine>(
          dependency: Dependency.cancellation().map((token) async {
            await Future.any<void>([gate.future, token.whenCancelled]);
            if (token.isCancelled) {
              throw CancelledException(
                token.reason ?? const DisposedCancelReason(),
              );
            }
            return RouterStateMachine(
              initialRoutes: [_AtomicRoute('session-${++seq}')],
              extraCommands: [_GateRouterCommand()],
            );
          }),
        ),
      ],
    );
  }

  void releaseAllGates() {
    for (final g in initGates) {
      if (!g.isCompleted) g.complete();
    }
    initGates.clear();
    for (final g in queueGates) {
      if (!g.isCompleted) g.complete();
    }
    queueGates.clear();
  }

  _SessionAtomicTelemetry _buildTelemetry(String action) {
    final active = rootProxy.activeRouter;
    final deadPinned =
        (!controller.hasActiveSession && !identical(active, guestRouter)) ||
        (active != null && active.isDisposed);
    final detachedLeak = guestRouter.currentState.stack.any(
      (r) => r is _AtomicRoute && detachedPushedNames.contains(r.name),
    );
    return _SessionAtomicTelemetry(
      deadSessionPinnedOnRoot: deadPinned,
      detachedRouteLeaked: detachedLeak,
      lastAction: action,
    );
  }

  void record(String action) {
    recordTemporal(
      (m) => m.onStateChange(_buildTelemetry(action), label: action),
    );
  }

  Future<void> teardown() async {
    if (!initialized) return;
    armReentrantClose = false;
    scopes.removeListener(_onScopePublished);
    releaseAllGates();
    await controller.closeSession();
    await Future.wait(List<Future<void>>.of(pendingOps));
    pendingOps.clear();
    await rootProxy.dispose();
    await guestRouter.dispose();
    await app.dispose();
    scopes.dispose();
    disposeTemporalMonitor();
  }
}

void main() {
  group('Atomic PBT action builders for router, overlay, and session', () {
    test(
      'RouterPbtActions + FuzzPbtActions verify nested proxy key isolation, '
      'departed CancelToken cancellation, and CancelGuardedRouterEvent',
      () async {
        final generator = TemporalGenerator<_RouterAtomicHarness>(
          name: 'RouterAtomicPbt',
          create: (_, _) => _RouterAtomicHarness(),
          dispose: (h) => h.teardown(),
          actions: [
            PbtAction.guided(
              name: 'ensure_init',
              weight: 3,
              guard: (h) => !h.initialized,
              run: (h, _) async {
                await h.ensureInit();
                h.record('ensure_init');
              },
            ),
            RouterPbtActions.push<_RouterAtomicHarness>(
              name: 'push_shared_or_unique',
              weight: 3,
              guard: (h) => h.initialized && !h.outerProxy.isDisposed,
              routerOf: (h) => h.outerProxy,
              routeOf: (h, ctx) =>
                  _AtomicRoute(ctx.rng.nextBool() ? 'home' : 'page-${++h.seq}'),
              allowDuplicate: true,
              onAfter: (h, _) => h.record('push_shared_or_unique'),
            ),
            RouterPbtActions.switchRouter<_RouterAtomicHarness>(
              name: 'switch_outer_proxy',
              weight: 3,
              guard: (h) => h.initialized && !h.outerProxy.isDisposed,
              proxyOf: (h) => h.outerProxy,
              nextRouterOf: (h, _) {
                h.recordCurrentRootAsPriorGeneration();
                return identical(h.outerProxy.activeRouter, h.supervisor)
                    ? h.standaloneLeaf
                    : h.supervisor;
              },
              scopeIdOf: (h, _) =>
                  identical(h.outerProxy.activeRouter, h.supervisor)
                  ? 'leaf'
                  : 'sup',
              onAfter: (h, _) {
                h.checkCurrentRootCollision();
                h.record('switch_outer_proxy');
              },
            ),
            RouterPbtActions.batchKeySignal<_RouterAtomicHarness, _SupPhase>(
              name: 'multihop_signal',
              weight: 3,
              guard: (h) => h.initialized && !h.supervisor.isCancelled,
              signalOf: (h) => h.keySignal,
              batchValuesOf: (h, ctx) {
                final cur = h.keySignal.value;
                return switch (cur) {
                  _SupPhase.a =>
                    ctx.rng.nextBool()
                        ? [_SupPhase.b, _SupPhase.c]
                        : [_SupPhase.b, _SupPhase.a],
                  _SupPhase.b => [_SupPhase.c, _SupPhase.a],
                  _SupPhase.c => [_SupPhase.a, _SupPhase.b],
                };
              },
              onAfter: (h, _) async {
                await Future<void>.delayed(Duration.zero);
                h.record('multihop_signal');
              },
            ),
            RouterPbtActions.popForPage<_RouterAtomicHarness>(
              name: 'stale_for_page',
              weight: 2,
              guard: (h) =>
                  h.initialized &&
                  !h.outerProxy.isDisposed &&
                  h.staleIdentities.isNotEmpty,
              routerOf: (h) => h.outerProxy,
              pageIdentityOf: (h, ctx) {
                final list = h.staleIdentities.toList();
                return list[ctx.rng.nextInt(list.length)];
              },
              onAfter: (h, _) => h.record('stale_for_page'),
            ),
            PbtAction.guided(
              name: 'queue_and_cancel_guarded',
              weight: 2,
              guard: (h) => h.initialized && !h.standaloneLeaf.isDisposed,
              run: (h, _) async {
                final gate = Completer<void>();
                h.pendingGates.add(gate);
                h.standaloneLeaf.add(_GateRouterEvent(gate));
                final cancel = CancelSource();
                final name = 'cancelled-${++h.seq}';
                h.cancelledGuardedNames.add(name);
                final future = h.standaloneLeaf.addCompletable(
                  CancelGuardedRouterEvent(
                    PushRouterEvent(_AtomicRoute(name)),
                    cancelToken: cancel.token,
                  ),
                );
                cancel.cancel(const DisposedCancelReason());
                cancel.dispose();
                await future;
                gate.complete();
                h.pendingGates.remove(gate);
                await Future<void>.delayed(Duration.zero);
                h.record('queue_and_cancel_guarded');
              },
            ),
            RouterPbtActions.supervisorReboot<_RouterAtomicHarness, _SupPhase>(
              name: 'reboot_supervisor',
              weight: 2,
              guard: (h) => h.initialized && h.supervisor.isInitialized,
              supervisorOf: (h) => h.supervisor,
              onError: (_, _, _) {},
              onAfter: (h) => h.record('reboot_supervisor'),
            ),
          ],
        );

        final result = await runTemporalGenerator(
          generator,
          runs: 35,
          maxSteps: 16,
          seed: 20261229,
        );
        expect(result.passed, isTrue, reason: result.toString());
      },
    );

    test(
      'OverlayPbtActions verify scheduler visibility, external inner dispose, '
      'and RouterProxy back handler cleanup across atomic interleavings',
      () async {
        final generator = TemporalGenerator<_OverlayAtomicHarness>(
          name: 'OverlayAtomicPbt',
          create: (_, _) => _OverlayAtomicHarness(),
          dispose: (h) => h.teardown(),
          actions: [
            PbtAction.guided(
              name: 'ensure_init',
              weight: 3,
              guard: (h) => !h.initialized,
              run: (h, _) async {
                await h.ensureInit();
                h.record('ensure_init');
              },
            ),
            RouterPbtActions.push<_OverlayAtomicHarness>(
              name: 'navigate_route',
              weight: 3,
              guard: (h) => h.initialized && !h.routerProxy.isDisposed,
              routerOf: (h) => h.routerProxy,
              routeOf: (h, ctx) {
                const names = ['home', 'cart', 'promo'];
                return _AtomicRoute(names[ctx.rng.nextInt(names.length)]);
              },
              allowDuplicate: true,
              onAfter: (h, _) => h.record('navigate_route'),
            ),
            OverlayPbtActions.enqueueApp<_OverlayAtomicHarness>(
              name: 'enqueue_app_overlay',
              weight: 4,
              guard: (h) => h.initialized && !h.scheduler.isDisposed,
              schedulerOf: (h) => h.scheduler,
              entryOf: (h, ctx) {
                final bucket = ctx.rng.nextInt(3);
                final Set<PatternPath<Object?>>? allowed = switch (bucket) {
                  0 => {h.homePath},
                  1 => {h.promoPath},
                  _ => null,
                };
                final route = h.makeDialog(
                  'dlg-${ctx.rng.nextInt(4)}',
                  allowedRoutes: allowed,
                  scheduled: true,
                );
                return AppOverlaySchedulerRoute(
                  route,
                  priority: ctx.rng.nextInt(3) - 1,
                );
              },
              onAfter: (h, _) => h.record('enqueue_app_overlay'),
            ),
            OverlayPbtActions.pop<_OverlayAtomicHarness>(
              name: 'pop_active_overlay',
              weight: 3,
              guard: (h) =>
                  h.initialized &&
                  !h.overlayProxy.isDisposed &&
                  h.overlayProxy.currentState.stack.isNotEmpty,
              navigatorOf: (h) => h.overlayProxy,
              keyOf: (h, _) => h.overlayProxy.currentState.stack.last.key,
              onAfter: (h, _) => h.record('pop_active_overlay'),
            ),
            OverlayPbtActions.switchNavigator<_OverlayAtomicHarness>(
              name: 'switch_overlay_nav',
              weight: 2,
              guard: (h) =>
                  h.initialized &&
                  !h.overlayProxy.isDisposed &&
                  !h.navA.isDisposed &&
                  !h.navB.isDisposed,
              proxyOf: (h) => h.overlayProxy,
              nextNavigatorOf: (h, _) =>
                  identical(h.overlayProxy.activeNavigator, h.navA)
                  ? h.navB
                  : h.navA,
              onAfter: (h, _) => h.record('switch_overlay_nav'),
            ),
            OverlayPbtActions.disposeNavigator<_OverlayAtomicHarness>(
              name: 'dispose_inner_nav_externally',
              weight: 1,
              guard: (h) =>
                  h.initialized &&
                  !h.navA.isDisposed &&
                  identical(h.overlayProxy.activeNavigator, h.navA),
              navigatorOf: (h) => h.navA,
              onAfter: (h) async {
                final handled = await h.mediator.handleSystemBack();
                if (handled) h.deadInnerBackReturnedFalse = false;
                h.record('dispose_inner_nav_externally');
              },
            ),
            OverlayPbtActions.handleSystemBack<_OverlayAtomicHarness>(
              name: 'mediator_system_back',
              weight: 2,
              guard: (h) => h.initialized && !h.mediator.snapshot.isDisposed,
              mediatorOf: (h) => h.mediator,
              onResult: (h, consumed) {
                final dead =
                    h.overlayProxy.isDisposed ||
                    (h.overlayProxy.activeNavigator?.isDisposed ?? true);
                if (dead && consumed) h.deadInnerBackReturnedFalse = false;
              },
              onAfter: (h) => h.record('mediator_system_back'),
            ),
            OverlayPbtActions.disposeMediator<_OverlayAtomicHarness>(
              name: 'dispose_mediator',
              weight: 1,
              guard: (h) => h.initialized && !h.mediator.snapshot.isDisposed,
              mediatorOf: (h) => h.mediator,
              onAfter: (h) {
                if (!identical(
                  h.routerProxy.onSystemBack,
                  h.innerBackHandler,
                )) {
                  h.disposedMediatorClearedBack = false;
                }
                h.record('dispose_mediator');
              },
            ),
          ],
        );

        final result = await runTemporalGenerator(
          generator,
          runs: 35,
          maxSteps: 16,
          seed: 20261230,
        );
        expect(result.passed, isTrue, reason: result.toString());
      },
    );

    test(
      'SessionRouterPbtActions + FuzzPbtActions verify re-entrant closeSession '
      'and detached queued event cancellation',
      () async {
        final generator = TemporalGenerator<_SessionAtomicHarness>(
          name: 'SessionRouterAtomicPbt',
          create: (_, _) => _SessionAtomicHarness(),
          dispose: (h) => h.teardown(),
          actions: [
            PbtAction.guided(
              name: 'ensure_init',
              weight: 3,
              guard: (h) => !h.initialized,
              run: (h, _) async {
                await h.ensureInit();
                h.record('ensure_init');
              },
            ),
            FuzzPbtActions.armToggle<_SessionAtomicHarness, bool>(
              name: 'arm_reentrant_close',
              weight: 2,
              guard: (h) => h.initialized,
              modeOf: (h, _) => !h.armReentrantClose,
              apply: (h, armed) => h.armReentrantClose = armed,
              onAfter: (h, _) => h.record('arm_reentrant_close'),
            ),
            SessionRouterPbtActions.openSession<_SessionAtomicHarness>(
              name: 'open_session',
              weight: 3,
              guard: (h) => h.initialized,
              controllerOf: (h) => h.controller,
              moduleOf: (h, _) => h.buildSessionModule(),
              onPending: (h, future) => h.pendingOps.add(future.then((_) {})),
              onError: (_, _, _) {},
              onAfter: (h) => h.record('open_session'),
            ),
            SessionRouterPbtActions.closeSession<_SessionAtomicHarness>(
              name: 'close_session',
              weight: 2,
              guard: (h) => h.initialized,
              controllerOf: (h) => h.controller,
              onPending: (h, future) => h.pendingOps.add(future),
              onError: (_, _, _) {},
              onAfter: (h) => h.record('close_session'),
            ),
            PbtAction.guided(
              name: 'queue_session_push_then_detach',
              weight: 2,
              guard: (h) => h.initialized && !h.guestRouter.isDisposed,
              run: (h, _) async {
                final gate = Completer<void>();
                h.queueGates.add(gate);
                h.guestRouter.add(_GateRouterEvent(gate));
                final handle = SessionRouterProxy(h.guestRouter);
                final name = 'detached-${++h.seq}';
                h.detachedPushedNames.add(name);
                final pushFuture = handle.pushRoute(_AtomicRoute(name));
                handle.detach();
                await pushFuture;
                gate.complete();
                h.queueGates.remove(gate);
                await Future<void>.delayed(Duration.zero);
                h.record('queue_session_push_then_detach');
              },
            ),
            PbtAction.guided(
              name: 'release_one_init_gate',
              weight: 3,
              guard: (h) => h.initialized && h.initGates.isNotEmpty,
              run: (h, _) async {
                final gate = h.initGates.removeAt(0);
                if (!gate.isCompleted) gate.complete();
                await Future<void>.delayed(Duration.zero);
                await Future<void>.delayed(Duration.zero);
                h.record('release_one_init_gate');
              },
            ),
          ],
        );

        final result = await runTemporalGenerator(
          generator,
          runs: 35,
          maxSteps: 14,
          seed: 20261231,
        );
        expect(result.passed, isTrue, reason: result.toString());
      },
    );

    test(
      'extended atomic actions cover full 1:1 router, overlay, delegate, '
      'exit tracker, history, observer, signal, and session proxy surface',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final rng = Random(42);
        TestWidgetsFlutterBinding.ensureInitialized();
        final ctx = PbtContext(
          rng: rng,
          fuzz: AsyncFuzzController(),
          onClassify: (_) {},
          onTag: (_, _) {},
        );
        final errors = <Object>[];

        // --- Router extended atomic actions ---
        final router = RouterStateMachine(
          initialRoutes: [_AtomicRoute('home')],
        );
        final proxy = RouterProxy(initialRouter: router);
        final history = RouterHistoryStore(proxy);
        final exitTracker = RouteExitTracker();
        final navObserver = RouterNavigatorObserver();
        final delegate = NavigationRouterDelegate(
          router: proxy,
          bufferPlatformRoutePaths: true,
        );
        final hostToken = Object();
        TemporalRegistry.enabled = true;
        TemporalRegistry.attachSpec<int, String, String, int, bool>(
          hostToken,
          spec: () => const TemporalSpec.empty(),
        );
        final widgetObserver =
            TemporalWidgetObserver<int, String, String, int, bool>(
              host: hostToken,
            )..attach();
        final visObserver = TemporalRouterVisibilityObserver.forPattern(
          router: proxy,
          widgetObserver: widgetObserver,
          patternPath: PatternPath.root / 'home',
        );

        await RouterPbtActions.initRouter<Object>(
          routerOf: (_) => router,
        ).execute(Object(), ctx);
        expect(router.isInitialized, isTrue);

        var listenerCalls = 0;
        void Function()? detachRouterListener;
        await RouterPbtActions.attachStateListener<Object>(
          routerOf: (_) => proxy,
          listener: (_, _) => listenerCalls++,
          onAttach: (_, detach) => detachRouterListener = detach,
        ).execute(Object(), ctx);

        void Function()? detachThrowRouterListener;
        await RouterPbtActions.attachThrowStateListener<Object>(
          routerOf: (_) => proxy,
          single: true,
          onAttach: (_, detach) => detachThrowRouterListener = detach,
        ).execute(Object(), ctx);

        final zoneErrors = <Object>[];
        await runZonedGuarded(
          () => RouterPbtActions.dispatch<Object>(
            routerOf: (_) => proxy,
            eventOf: (_, _) => PushRouterEvent(_AtomicRoute('detail')),
          ).execute(Object(), ctx),
          (e, _) => zoneErrors.add(e),
        );
        expect(listenerCalls, greaterThanOrEqualTo(1));
        expect(zoneErrors, isNotEmpty);
        detachRouterListener?.call();
        detachThrowRouterListener?.call();

        Future<bool> backHandler() async => true;
        await RouterPbtActions.setSystemBack<Object>(
          targetOf: (_) => proxy,
          handlerOf: (_, _) => backHandler,
        ).execute(Object(), ctx);
        var clearedBack = false;
        await RouterPbtActions.clearSystemBack<Object>(
          targetOf: (_) => proxy,
          handlerOf: (_, _) => backHandler,
          onAfter: (_, cleared) => clearedBack = cleared,
        ).execute(Object(), ctx);
        expect(clearedBack, isTrue);

        final replayed = <String>[];
        await RouterPbtActions.setInitialRoutePath<Object>(
          delegateOf: (_) => delegate,
          pathOf: (_, _) => '/init',
        ).execute(Object(), ctx);
        await RouterPbtActions.restoreRoutePath<Object>(
          delegateOf: (_) => delegate,
          pathOf: (_, _) => '/restored',
        ).execute(Object(), ctx);
        await RouterPbtActions.setNewRoutePath<Object>(
          delegateOf: (_) => delegate,
          pathOf: (_, _) => '/next',
        ).execute(Object(), ctx);
        await RouterPbtActions.setOnNewRoutePath<Object>(
          delegateOf: (_) => delegate,
          handlerOf: (_, _) => replayed.add,
        ).execute(Object(), ctx);
        expect(replayed, ['/init', '/restored', '/next']);

        var exited = false;
        await RouterPbtActions.waitForExit<Object>(
          trackerOf: (_) => exitTracker,
          predicateOf: (_, _) =>
              (_) => false,
          onResult: (_, r) => exited = r,
        ).execute(Object(), ctx);
        await Future<void>.delayed(Duration.zero);
        expect(exited, isTrue);

        await RouterPbtActions.clearHistory<Object>(
          storeOf: (_) => history,
        ).execute(Object(), ctx);
        expect(history.current.isEmpty, isTrue);

        // --- SessionRouterProxy extended atomic actions ---
        final sessionProxy = SessionRouterProxy(proxy);
        var stateMirrorSeen = 0;
        void Function()? detachMirror;
        await SessionRouterPbtActions.readStateSource<Object>(
          proxyOf: (_) => sessionProxy,
          listener: (_, _) => stateMirrorSeen++,
          onAttach: (_, d) => detachMirror = d,
        ).execute(Object(), ctx);
        await SessionRouterPbtActions.replaceTop<Object>(
          proxyOf: (_) => sessionProxy,
          routeOf: (_, _) => _AtomicRoute('replaced'),
        ).execute(Object(), ctx);
        await SessionRouterPbtActions.setStack<Object>(
          proxyOf: (_) => sessionProxy,
          routesOf: (_, _) => [_AtomicRoute('home'), _AtomicRoute('step')],
        ).execute(Object(), ctx);
        await SessionRouterPbtActions.popUntil<Object>(
          proxyOf: (_) => sessionProxy,
          predicateOf: (_, _) =>
              (r) => r.key == const ValueIdentityKey<String>('home'),
        ).execute(Object(), ctx);
        await SessionRouterPbtActions.dispatch<Object>(
          proxyOf: (_) => sessionProxy,
          eventOf: (_, _) => PushRouterEvent(_AtomicRoute('via-dispatch')),
          useCompletable: false,
        ).execute(Object(), ctx);
        expect(stateMirrorSeen, greaterThan(0));
        detachMirror?.call();
        sessionProxy.detach();

        // --- Overlay extended atomic actions ---
        final nav1 = OverlayNavigatorStateMachine();
        final nav2 = OverlayNavigatorStateMachine();
        final pageTarget = PageOverlayStateMachine();
        await OverlayPbtActions.initNavigator<Object>(
          navigatorOf: (_) => nav1,
        ).execute(Object(), ctx);
        await OverlayPbtActions.initNavigator<Object>(
          navigatorOf: (_) => nav2,
        ).execute(Object(), ctx);
        await OverlayPbtActions.initPageTarget<Object>(
          targetOf: (_, _) => pageTarget,
        ).execute(Object(), ctx);

        final navSignal = MutableSignal<OverlayNavigator>(nav1);
        final sigProxy = OverlayNavigatorProxy.fromSignal(navSignal);
        var overlayListenerCalls = 0;
        void Function()? detachOverlayListener;
        await OverlayPbtActions.attachStateListener<Object>(
          navigatorOf: (_) => sigProxy,
          listener: (_, _) => overlayListenerCalls++,
          onAttach: (_, d) => detachOverlayListener = d,
        ).execute(Object(), ctx);
        void Function()? detachThrowOverlayListener;
        await OverlayPbtActions.attachThrowStateListener<Object>(
          navigatorOf: (_) => sigProxy,
          single: true,
          onAttach: (_, d) => detachThrowOverlayListener = d,
        ).execute(Object(), ctx);

        final route = DialogOverlayRoute<String>(
          key: const ValueIdentityKey<String>('ext'),
          builder: (_) => const SizedBox.shrink(),
        );
        final overlayZoneErrors = <Object>[];
        await runZonedGuarded(
          () => OverlayPbtActions.dispatchNavigator<Object>(
            navigatorOf: (_) => sigProxy,
            eventOf: (_, _) => PushOverlayEvent(route),
          ).execute(Object(), ctx),
          (e, _) => overlayZoneErrors.add(e),
        );
        expect(overlayListenerCalls, greaterThanOrEqualTo(1));
        expect(overlayZoneErrors, isNotEmpty);
        await OverlayPbtActions.dismissRoute<Object>(
          routeOf: (_, _) => route,
          resultOf: (_, _) => 'manual',
          onError: (_, e, _) => errors.add(e),
        ).execute(Object(), ctx);
        expect(route.isDismissed, isTrue);

        await OverlayPbtActions.updateNavigatorSignal<Object>(
          signalOf: (_) => navSignal,
          nextNavigatorOf: (_, _) => nav2,
          useSignalBatch: true,
        ).execute(Object(), ctx);
        expect(sigProxy.activeNavigator, same(nav2));
        detachOverlayListener?.call();
        detachThrowOverlayListener?.call();

        final pageRoute = PageOverlayRoute<void>(
          key:
              const ValueIdentityKey<String>('scope') /
              const ValueIdentityKey<String>('p1'),
          builder: (_) => const SizedBox.shrink(),
        );
        await OverlayPbtActions.dispatchPageTarget<Object>(
          targetOf: (_, _) => pageTarget,
          eventOf: (_, _) => PushPageOverlayEvent(pageRoute),
        ).execute(Object(), ctx);
        await OverlayPbtActions.popPageOverlaysByPrefix<Object>(
          targetOf: (_, _) => pageTarget,
          prefixOf: (_, _) => const ValueIdentityKey<String>('scope'),
        ).execute(Object(), ctx);
        expect(pageTarget.state.value.stack, isEmpty);
        await OverlayPbtActions.popAllPageOverlays<Object>(
          targetOf: (_, _) => pageTarget,
        ).execute(Object(), ctx);

        final sched = PriorityOverlayScheduler();
        await OverlayPbtActions.setDispatchFilter<Object>(
          schedulerOf: (_) => sched,
          filterOf: (_, _) =>
              (_) => false,
        ).execute(Object(), ctx);
        sched.dispose();

        // Clean up auxiliary resources via atomic dispose actions.
        await RouterPbtActions.disposeDelegate<Object>(
          delegateOf: (_) => delegate,
        ).execute(Object(), ctx);
        await RouterPbtActions.disposeExitTracker<Object>(
          trackerOf: (_) => exitTracker,
        ).execute(Object(), ctx);
        await RouterPbtActions.disposeHistory<Object>(
          storeOf: (_) => history,
        ).execute(Object(), ctx);
        await RouterPbtActions.disposeNavigatorObserver<Object>(
          observerOf: (_) => navObserver,
        ).execute(Object(), ctx);
        await RouterPbtActions.disposeVisibilityObserver<Object>(
          observerOf: (_) => visObserver,
        ).execute(Object(), ctx);
        widgetObserver.detach();
        TemporalRegistry.detach(hostToken);
        TemporalRegistry.enabled = false;

        await sigProxy.dispose();
        navSignal.dispose();
        await nav1.dispose();
        await nav2.dispose();
        await pageTarget.dispose();
        await proxy.dispose();
        await router.dispose();
        expect(errors, isEmpty);
      },
    );
  });
}
