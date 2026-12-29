import 'package:dangular/dangular.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart';

enum _CombinedPhase { guest, member }

final class _CombinedRoute extends NavigationRoute {
  const _CombinedRoute(this.name, this._pattern);

  final String name;
  final PatternPath<()> _pattern;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  CanonicalPath<Object?> get path => _pattern.toCanonical();

  @override
  PatternPath<Object?> get patternPath => _pattern;

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      _NoOpPage(key: pageKey, name: name);
}

final class _NoOpPage extends Page<void> {
  const _NoOpPage({required super.key, required super.name});

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    pageBuilder: (_, _, _) => const SizedBox.shrink(),
  );
}

final class _CombinedTelemetry {
  const _CombinedTelemetry({
    required this.settledInAnyStack,
    required this.uniqueStackKeys,
    required this.renderedScheduledCount,
    required this.patternPathSynced,
    required this.canCheckPatternSync,
    required this.disposedBackReturnedFalse,
    required this.lastAction,
    required this.pageOverlaysClearedOnReboot,
    required this.replacedMediatorRetainedBack,
    required this.scopeGeneration,
    required this.activeScheduledVisible,
  });

  final bool settledInAnyStack;
  final bool uniqueStackKeys;
  final int renderedScheduledCount;
  final bool patternPathSynced;
  final bool canCheckPatternSync;
  final bool disposedBackReturnedFalse;
  final String lastAction;
  final bool pageOverlaysClearedOnReboot;
  final bool replacedMediatorRetainedBack;
  final int scopeGeneration;
  final bool activeScheduledVisible;
}

final class _CombinedHarness
    with TemporalHostMixin<_CombinedTelemetry, String, String, String, String> {
  _CombinedHarness({this.dropPolicies = true});

  final bool dropPolicies;

  final List<PatternPath<()>> patterns = [
    PatternPath.root / 'home',
    PatternPath.root / 'detail',
    PatternPath.root / 'settings',
  ];

  late final _CombinedRoute sharedHome = _CombinedRoute('home', patterns[0]);
  late final _CombinedRoute detailRoute = _CombinedRoute('detail', patterns[1]);
  late final _CombinedRoute settingsRoute = _CombinedRoute(
    'settings',
    patterns[2],
  );

  late final RouterSupervisor<_CombinedPhase> supervisor;
  late final OverlayNavigatorStateMachine guestNav;
  late final OverlayNavigatorStateMachine memberNav;
  late final MutableSignal<OverlayNavigator> overlaySignal;
  late final OverlayNavigatorProxy switchingOverlay;
  late final PriorityOverlayScheduler scheduler;
  late final PageOverlayStateMachine pageA;
  late final PageOverlayStateMachine pageB;
  late RouterOverlayMediator mediator;

  final List<OverlayRoute<dynamic>> allCreated = <OverlayRoute<dynamic>>[];
  final Set<OverlayRoute<dynamic>> scheduledOrigins =
      Set<OverlayRoute<dynamic>>.identity();
  final Map<OverlayRoute<dynamic>, int> settleCounts =
      Map<OverlayRoute<dynamic>, int>.identity();

  bool initialized = false;
  bool disposed = false;
  bool switchingDisposed = false;
  bool mediatorDisposed = false;
  bool schedulerDisposed = false;
  bool supervisorDisposed = false;
  bool pageADisposed = false;
  bool pageBDisposed = false;
  bool pageBRegistered = true;
  int seq = 0;

  @override
  String get temporalMonitorName => dropPolicies
      ? 'RouterOverlayCombinedPbt'
      : 'RouterOverlayCombinedOptOutPbt';

  @override
  TemporalSpec<_CombinedTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'no-settled-route-in-any-live-stack',
      holds: (s) => !s.hasState || !s.state!.settledInAnyStack,
    ),
    TemporalSpec.invariant(
      'unique-keys-across-live-stacks',
      holds: (s) => !s.hasState || s.state!.uniqueStackKeys,
    ),
    TemporalSpec.invariant(
      'scheduled-rendered-at-most-once',
      holds: (s) => !s.hasState || s.state!.renderedScheduledCount <= 1,
    ),
    TemporalSpec.invariant(
      'pattern-path-synced-when-live',
      when: (s) => s.hasState && s.state!.canCheckPatternSync,
      holds: (s) => s.state!.patternPathSynced,
    ),
    TemporalSpec.invariant(
      'disposed-overlay-never-consumes-back',
      when: (s) => s.hasState && s.state!.lastAction == 'back_after_dispose',
      holds: (s) => s.state!.disposedBackReturnedFalse,
    ),
    TemporalSpec.invariant(
      'reboot-same-route-clears-page-overlays',
      when: (s) =>
          s.hasState && s.state!.lastAction == 'reboot_same_route_clears_pages',
      holds: (s) => s.state!.pageOverlaysClearedOnReboot,
    ),
    TemporalSpec.invariant(
      'replaced-mediator-retains-back-handler',
      when: (s) =>
          s.hasState && s.state!.lastAction == 'replace_mediator_dispose_old',
      holds: (s) => s.state!.replacedMediatorRetainedBack,
    ),
    TemporalSpec.transition(
      'supervisor-generation-monotone',
      (prev, next, _) => next.scopeGeneration >= prev.scopeGeneration,
    ),
    if (dropPolicies)
      TemporalSpec.invariant(
        'active-scheduled-app-overlay-is-visible-when-live',
        when: (s) => s.hasState && s.state!.canCheckPatternSync,
        holds: (s) => s.state!.activeScheduledVisible,
      ),
  ]);

  Future<void> ensureInit() async {
    if (initialized) return;
    initialized = true;
    supervisor = RouterSupervisor<_CombinedPhase>(
      plan: SupervisorPlan<_CombinedPhase>(
        initial: _CombinedPhase.guest,
        transitions: const {
          _CombinedPhase.guest: {_CombinedPhase.member},
          _CombinedPhase.member: {_CombinedPhase.guest},
        },
      ),
      initialRoutes: [sharedHome],
      factory: (phase, _) => SupervisedRouteScope(
        router: RouterStateMachine(initialRoutes: [sharedHome]),
        scopeId: phase.name,
      ),
    );
    guestNav = OverlayNavigatorStateMachine();
    memberNav = OverlayNavigatorStateMachine();
    pageA = PageOverlayStateMachine();
    pageB = PageOverlayStateMachine();
    await supervisor.init();
    await guestNav.init();
    await memberNav.init();
    await pageA.init();
    await pageB.init();

    overlaySignal = MutableSignal<OverlayNavigator>(guestNav);
    switchingOverlay = OverlayNavigatorProxy.fromSignal(overlaySignal);
    scheduler = PriorityOverlayScheduler();
    mediator =
        RouterOverlayMediator(
            router: supervisor,
            overlayNavigator: switchingOverlay,
            scheduler: scheduler,
            dropActiveSchedulerOverlayOnNavigatorSwitch: dropPolicies,
            dropHiddenSchedulerOverlayOnRouteChange: dropPolicies,
            dropPendingPageOverlaysOnRouteChange: dropPolicies,
          )
          ..registerPageTarget(pageA)
          ..registerPageTarget(pageB)
          ..initialize();

    initTemporalMonitor(
      initialState: _buildTelemetry('init'),
      hasInitialState: true,
    );
  }

  OverlayRoute<String> trackRoute(OverlayRoute<String> route) {
    allCreated.add(route);
    settleCounts[route] = 0;
    route.future.then((_) {
      settleCounts[route] = (settleCounts[route] ?? 0) + 1;
    });
    return route;
  }

  DialogOverlayRoute<String> createDialog(
    String name, {
    bool dismissible = true,
    bool pinned = false,
    int priority = 0,
    Set<PatternPath<Object?>>? allowed,
  }) =>
      trackRoute(
            DialogOverlayRoute<String>(
              key: ValueIdentityKey<String>(name),
              builder: (_) => const SizedBox.shrink(),
              barrierDismissible: dismissible,
              isPinned: pinned,
              priority: priority,
              allowedRoutes: allowed,
              userDismissResult: 'user:$name:${seq++}',
            ),
          )
          as DialogOverlayRoute<String>;

  PageOverlayRoute<String> createPageOverlay(String name) =>
      trackRoute(
            PageOverlayRoute<String>(
              key: ValueIdentityKey<String>(name),
              builder: (_) => const SizedBox.shrink(),
              userDismissResult: 'page:$name:${seq++}',
            ),
          )
          as PageOverlayRoute<String>;

  _CombinedTelemetry _buildTelemetry(
    String action, {
    bool disposedBackReturnedFalse = true,
    bool pageOverlaysClearedOnReboot = true,
    bool replacedMediatorRetainedBack = true,
  }) {
    final stacks = <List<OverlayRoute<dynamic>>>[
      if (!guestNav.isDisposed) guestNav.currentState.stack,
      if (!memberNav.isDisposed) memberNav.currentState.stack,
      if (pageA.isAlive) pageA.state.value.stack,
      if (pageB.isAlive) pageB.state.value.stack,
    ];
    final uniqueOk = stacks.every(
      (s) => s.map((r) => r.key).toSet().length == s.length,
    );
    final allLive = [for (final s in stacks) ...s];
    final settledInAnyStack = allLive.any((r) => r.isDismissed);
    final renderedScheduledCount = allLive
        .where(scheduledOrigins.contains)
        .length;

    final canCheckSync =
        !disposed &&
        !switchingDisposed &&
        !mediatorDisposed &&
        !supervisorDisposed;
    final pathSynced =
        !canCheckSync ||
        switchingOverlay.currentState.currentPatternPath ==
            supervisor.currentState.currentPatternPath;
    final activeScheduled = scheduler.isDisposed
        ? null
        : scheduler.currentState.active;
    var activeScheduledVisible = true;
    if (canCheckSync &&
        dropPolicies &&
        activeScheduled is AppOverlaySchedulerRoute &&
        !activeScheduled.route.isDismissed) {
      final allowed = activeScheduled.route.allowedRoutes;
      final currentPath = supervisor.currentState.currentPatternPath;
      activeScheduledVisible = allowed == null || allowed.contains(currentPath);
    }

    return _CombinedTelemetry(
      settledInAnyStack: settledInAnyStack,
      uniqueStackKeys: uniqueOk,
      renderedScheduledCount: renderedScheduledCount,
      patternPathSynced: pathSynced,
      canCheckPatternSync: canCheckSync,
      disposedBackReturnedFalse: disposedBackReturnedFalse,
      lastAction: action,
      pageOverlaysClearedOnReboot: pageOverlaysClearedOnReboot,
      replacedMediatorRetainedBack: replacedMediatorRetainedBack,
      scopeGeneration: supervisor.scopeGeneration,
      activeScheduledVisible: activeScheduledVisible,
    );
  }

  void record(
    String action, {
    bool disposedBackReturnedFalse = true,
    bool pageOverlaysClearedOnReboot = true,
    bool replacedMediatorRetainedBack = true,
  }) {
    recordTemporal(
      (m) => m.onStateChange(
        _buildTelemetry(
          action,
          disposedBackReturnedFalse: disposedBackReturnedFalse,
          pageOverlaysClearedOnReboot: pageOverlaysClearedOnReboot,
          replacedMediatorRetainedBack: replacedMediatorRetainedBack,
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

  Future<void> teardown() async {
    if (!initialized) return;
    if (!disposed) {
      disposed = true;
      mediator.dispose();
      scheduler.dispose();
      await switchingOverlay.dispose();
      overlaySignal.dispose();
      await guestNav.dispose();
      await memberNav.dispose();
      await pageA.dispose();
      await pageB.dispose();
      await supervisor.dispose();
      await flush();
      for (final route in allCreated) {
        expect(settleCounts[route], 1, reason: 'Route ${route.key} settlement');
      }
    }
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_CombinedHarness> _buildCombinedGenerator({
  bool dropPolicies = true,
}) => TemporalGenerator<_CombinedHarness>(
  name: dropPolicies
      ? 'RouterOverlayCombinedPbt'
      : 'RouterOverlayCombinedOptOutPbt',
  create: (_, _) => _CombinedHarness(dropPolicies: dropPolicies),
  dispose: (h) => h.teardown(),
  actions: [
    PbtAction.guided(
      name: 'router_navigate',
      weight: 3,
      guard: (h) => !h.supervisorDisposed,
      run: (h, ctx) async {
        await h.ensureInit();
        final mode = ctx.rng.nextInt(3);
        if (mode == 0) {
          final next = ctx.rng.nextBool() ? h.detailRoute : h.settingsRoute;
          await h.supervisor.pushRoute(next);
        } else if (mode == 1) {
          await h.supervisor.pop();
        } else {
          await h.supervisor.setStack([
            h.sharedHome,
            if (ctx.rng.nextBool()) h.detailRoute,
          ]);
        }
        await h.flush();
        h.record('router_navigate');
      },
    ),
    PbtAction.guided(
      name: 'switch_phase_and_overlay_signal',
      weight: 3,
      guard: (h) => !h.supervisorDisposed && !h.switchingDisposed,
      run: (h, _) async {
        await h.ensureInit();
        final nextPhase = h.supervisor.currentKey == _CombinedPhase.guest
            ? _CombinedPhase.member
            : _CombinedPhase.guest;
        await h.supervisor.transitionTo(nextPhase);
        h.overlaySignal.value = nextPhase == _CombinedPhase.guest
            ? h.guestNav
            : h.memberNav;
        await h.flush();
        h.record('switch_phase_and_overlay_signal');
      },
    ),
    PbtAction.guided(
      name: 'reboot_same_route_clears_pages',
      weight: 2,
      guard: (h) =>
          !h.supervisorDisposed && !h.mediatorDisposed && !h.pageADisposed,
      run: (h, _) async {
        await h.ensureInit();
        // Ensure pageA has an overlay before rebooting with identical route.
        final tip = h.createPageOverlay('pre-reboot');
        h.pageA.pushPageOverlay(tip);
        await h.flush();
        await h.supervisor.reboot();
        await h.flush();
        final cleared = h.pageA.state.value.stack.isEmpty && tip.isDismissed;
        h.record(
          'reboot_same_route_clears_pages',
          pageOverlaysClearedOnReboot: cleared,
        );
      },
    ),
    PbtAction.guided(
      name: 'push_app_overlay',
      weight: 3,
      run: (h, ctx) async {
        await h.ensureInit();
        final route = h.createDialog(
          'app-${ctx.rng.nextInt(3)}',
          dismissible: ctx.rng.nextInt(4) != 0,
          pinned: ctx.rng.nextBool(),
          allowed: ctx.rng.nextBool()
              ? {h.patterns[ctx.rng.nextInt(h.patterns.length)]}
              : null,
        );
        h.switchingOverlay.add(PushOverlayEvent(route));
        await h.flush();
        h.record('push_app_overlay');
      },
    ),
    PbtAction.guided(
      name: 'enqueue_scheduled_app_or_page',
      weight: 3,
      run: (h, ctx) async {
        await h.ensureInit();
        final active = h.scheduler.currentState.active;
        if (active != null && ctx.rng.nextInt(4) == 0) {
          // Re-enqueue exact active route instance (must not settle it).
          h.scheduler.enqueue(active);
        } else if (ctx.rng.nextBool()) {
          final allowed = ctx.rng.nextBool()
              ? {h.patterns[ctx.rng.nextInt(h.patterns.length)]}
              : null;
          final route = h.createDialog(
            'sched-app-${ctx.rng.nextInt(2)}',
            priority: ctx.rng.nextInt(3),
            allowed: allowed,
          );
          h.scheduledOrigins.add(route);
          h.scheduler.enqueue(AppOverlaySchedulerRoute(route));
        } else {
          final target = ctx.rng.nextBool() ? h.pageA : h.pageB;
          final route = h.createPageOverlay('sched-page-${ctx.rng.nextInt(2)}');
          h.scheduledOrigins.add(route);
          h.scheduler.enqueue(
            PageOverlaySchedulerRoute(target: target, route: route),
          );
        }
        await h.flush();
        h.record('enqueue_scheduled_app_or_page');
      },
    ),
    PbtAction.guided(
      name: 'push_direct_page_overlay',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final target = ctx.rng.nextBool() ? h.pageA : h.pageB;
        final route = h.createPageOverlay('dir-pg-${ctx.rng.nextInt(2)}');
        target.pushPageOverlay(route);
        await h.flush();
        h.record('push_direct_page_overlay');
      },
    ),
    PbtAction.guided(
      name: 'system_back',
      weight: 3,
      run: (h, _) async {
        await h.ensureInit();
        if (h.supervisorDisposed) {
          expect(h.supervisor.onSystemBack, isNull);
        }
        final overlayOrMediatorDead = h.switchingDisposed || h.mediatorDisposed;
        final handler = h.supervisor.onSystemBack;
        final handled = handler != null
            ? await handler()
            : await h.mediator.handleSystemBack();
        await h.flush();
        if (overlayOrMediatorDead) {
          h.record('back_after_dispose', disposedBackReturnedFalse: !handled);
          return;
        }
        h.record('system_back');
      },
    ),
    PbtAction.guided(
      name: 'remove_where_scheduler',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        h.scheduler.removeWhere(
          (e) => ctx.rng.nextBool()
              ? e is PageOverlaySchedulerRoute
              : e.route.key == const ValueIdentityKey<String>('sched-app-0'),
          includeActive: ctx.rng.nextBool(),
        );
        await h.flush();
        h.record('remove_where_scheduler');
      },
    ),
    PbtAction.guided(
      name: 'clear_scheduler',
      weight: 2,
      run: (h, _) async {
        await h.ensureInit();
        h.scheduler.clear();
        await h.flush();
        h.record('clear_scheduler');
      },
    ),
    PbtAction.guided(
      name: 'toggle_pageB_registration',
      weight: 1,
      guard: (h) => !h.mediatorDisposed,
      run: (h, _) async {
        await h.ensureInit();
        if (h.pageBRegistered) {
          h.mediator.unregisterPageTarget(h.pageB);
          h.pageBRegistered = false;
        } else {
          h.mediator.registerPageTarget(h.pageB);
          h.pageBRegistered = true;
        }
        await h.flush();
        h.record('toggle_pageB_registration');
      },
    ),
    PbtAction.guided(
      name: 'replace_mediator_dispose_old',
      weight: 1,
      guard: (h) =>
          !h.mediatorDisposed &&
          !h.supervisorDisposed &&
          !h.switchingDisposed &&
          !h.schedulerDisposed,
      run: (h, _) async {
        await h.ensureInit();
        final previous = h.mediator;
        final replacement =
            RouterOverlayMediator(
                router: h.supervisor,
                overlayNavigator: h.switchingOverlay,
                scheduler: h.scheduler,
                dropActiveSchedulerOverlayOnNavigatorSwitch: h.dropPolicies,
                dropHiddenSchedulerOverlayOnRouteChange: h.dropPolicies,
                dropPendingPageOverlaysOnRouteChange: h.dropPolicies,
              )
              ..registerPageTarget(h.pageA)
              ..initialize();
        if (h.pageBRegistered) {
          replacement.registerPageTarget(h.pageB);
        }
        // Disposing old mediator AFTER installing replacement must keep
        // replacement's onSystemBack intact.
        previous.dispose();
        h.mediator = replacement;
        await h.flush();
        h.record(
          'replace_mediator_dispose_old',
          replacedMediatorRetainedBack: h.supervisor.onSystemBack != null,
        );
      },
    ),
    PbtAction.guided(
      name: 'dispose_subsystem_mid_run',
      weight: 1,
      guard: (h) =>
          !h.switchingDisposed ||
          !h.mediatorDisposed ||
          !h.schedulerDisposed ||
          !h.pageADisposed ||
          !h.pageBDisposed ||
          !h.supervisorDisposed,
      run: (h, ctx) async {
        await h.ensureInit();
        final live = <String>[
          if (!h.switchingDisposed) 'switching',
          if (!h.mediatorDisposed) 'mediator',
          if (!h.schedulerDisposed) 'scheduler',
          if (!h.pageADisposed) 'pageA',
          if (!h.pageBDisposed) 'pageB',
          if (!h.supervisorDisposed) 'supervisor',
        ];
        switch (live[ctx.rng.nextInt(live.length)]) {
          case 'switching':
            h.switchingDisposed = true;
            await h.switchingOverlay.dispose();
            await h.guestNav.dispose();
            await h.memberNav.dispose();
          case 'mediator':
            h.mediatorDisposed = true;
            h.mediator.dispose();
          case 'scheduler':
            h.schedulerDisposed = true;
            h.scheduler.dispose();
          case 'pageA':
            h.pageADisposed = true;
            await h.pageA.dispose();
          case 'pageB':
            h.pageBDisposed = true;
            await h.pageB.dispose();
          case 'supervisor':
            h.supervisorDisposed = true;
            await h.supervisor.dispose();
        }
        await h.flush();
        h.record('dispose_subsystem_mid_run');
      },
    ),
  ],
);

void main() {
  test(
    'combined router + overlay TemporalGenerator verifies RouterSupervisor, '
    'OverlayNavigatorProxy.fromSignal, RouterOverlayMediator, '
    'PriorityOverlayScheduler, multi-PageOverlayTarget, and random teardown',
    () async {
      final result = await runTemporalGenerator(
        _buildCombinedGenerator(),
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

  test('combined router + overlay TemporalGenerator verifies opt-out mediator '
      'policies (drop* = false) and OverlayScheduler.removeWhere', () async {
    final result = await runTemporalGenerator(
      _buildCombinedGenerator(dropPolicies: false),
      runs: 60,
      maxSteps: 18,
      seed: 20261230,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
  });
}
