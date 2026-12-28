import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

import 'router_overlay_mediator_test.dart' show TestAppRoute;

// ---------------------------------------------------------------------------
// 1. Exhaustive Finite-State ModelChecker (BFS + Tarjan SCC)
// ---------------------------------------------------------------------------

final class _OverlaySchedulerModelState {
  const _OverlaySchedulerModelState({
    required this.activeKey,
    required this.activeOwnerNav,
    required this.currentNav,
    required this.zombieOnOtherNav,
    required this.pendingKeys,
    required this.burstRemaining,
    required this.pinnedPresent,
    required this.transientKey,
    required this.lastDismissKind,
    required this.unsettledRoutes,
    required this.doubleSettled,
    required this.disposed,
  });

  /// Active scheduler entry key (`'a'`, `'b'`, or `null`).
  final String? activeKey;

  /// Concrete navigator (`0` or `1`) that received [activeKey], or `-1`.
  final int activeOwnerNav;

  /// Currently active navigator (`0` or `1`) in `SwitchingOverlayNavigator`.
  final int currentNav;

  /// Whether a settled scheduled modal was left behind on an inactive nav.
  final bool zombieOnOtherNav;

  /// Pending scheduler entry keys (priority-ordered comma-joined list, max 2).
  final String pendingKeys;

  /// Bounded burst budget per active cycle so fairness checks drain cleanly.
  final int burstRemaining;

  /// Whether a pinned route is present in the navigator stack.
  final bool pinnedPresent;

  /// Optional transient route key in the navigator stack.
  final String? transientKey;

  /// `'none'`, `'user'`, or `'programmatic'`.
  final String lastDismissKind;

  /// Number of live (unsettled) route futures across navigator + scheduler.
  final int unsettledRoutes;

  /// Whether any route settled more than once (must always stay `false`).
  final bool doubleSettled;

  /// Whether the system is disposed.
  final bool disposed;

  List<String> get pendingList =>
      pendingKeys.isEmpty ? const [] : pendingKeys.split(',');

  bool containsScheduled(String key) =>
      activeKey == key || pendingList.contains(key);

  bool get hasDuplicateScheduledKeys {
    final seen = <String>{};
    if (activeKey != null) seen.add(activeKey!);
    for (final k in pendingList) {
      if (!seen.add(k)) return true;
    }
    return false;
  }

  _OverlaySchedulerModelState copyWith({
    String? Function()? activeKey,
    int? activeOwnerNav,
    int? currentNav,
    bool? zombieOnOtherNav,
    String? pendingKeys,
    int? burstRemaining,
    bool? pinnedPresent,
    String? Function()? transientKey,
    String? lastDismissKind,
    int? unsettledRoutes,
    bool? doubleSettled,
    bool? disposed,
  }) => _OverlaySchedulerModelState(
    activeKey: activeKey != null ? activeKey() : this.activeKey,
    activeOwnerNav: activeOwnerNav ?? this.activeOwnerNav,
    currentNav: currentNav ?? this.currentNav,
    zombieOnOtherNav: zombieOnOtherNav ?? this.zombieOnOtherNav,
    pendingKeys: pendingKeys ?? this.pendingKeys,
    burstRemaining: burstRemaining ?? this.burstRemaining,
    pinnedPresent: pinnedPresent ?? this.pinnedPresent,
    transientKey: transientKey != null ? transientKey() : this.transientKey,
    lastDismissKind: lastDismissKind ?? this.lastDismissKind,
    unsettledRoutes: unsettledRoutes ?? this.unsettledRoutes,
    doubleSettled: doubleSettled ?? this.doubleSettled,
    disposed: disposed ?? this.disposed,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _OverlaySchedulerModelState &&
          other.activeKey == activeKey &&
          other.activeOwnerNav == activeOwnerNav &&
          other.currentNav == currentNav &&
          other.zombieOnOtherNav == zombieOnOtherNav &&
          other.pendingKeys == pendingKeys &&
          other.burstRemaining == burstRemaining &&
          other.pinnedPresent == pinnedPresent &&
          other.transientKey == transientKey &&
          other.lastDismissKind == lastDismissKind &&
          other.unsettledRoutes == unsettledRoutes &&
          other.doubleSettled == doubleSettled &&
          other.disposed == disposed;

  @override
  int get hashCode => Object.hash(
    activeKey,
    activeOwnerNav,
    currentNav,
    zombieOnOtherNav,
    pendingKeys,
    burstRemaining,
    pinnedPresent,
    transientKey,
    lastDismissKind,
    unsettledRoutes,
    doubleSettled,
    disposed,
  );

  @override
  String toString() =>
      'OverlayModel(active=$activeKey@$activeOwnerNav, nav=$currentNav, '
      'zombie=$zombieOnOtherNav, pending=[$pendingKeys], '
      'burst=$burstRemaining, pinned=$pinnedPresent, transient=$transientKey, '
      'dismiss=$lastDismissKind, unsettled=$unsettledRoutes, '
      'disposed=$disposed)';
}

TemporalModel<_OverlaySchedulerModelState> _buildOverlayModel({
  bool injectZombieWithdrawBug = false,
  bool injectDoubleSettleBug = false,
}) {
  // 'a' has priority 0 (higher), 'b' has priority 1 (lower).
  const keys = <String>['a', 'b'];
  const start = _OverlaySchedulerModelState(
    activeKey: null,
    activeOwnerNav: -1,
    currentNav: 0,
    zombieOnOtherNav: false,
    pendingKeys: '',
    burstRemaining: 2,
    pinnedPresent: true,
    transientKey: null,
    lastDismissKind: 'none',
    unsettledRoutes: 1, // pinnedPresent
    doubleSettled: false,
    disposed: false,
  );

  return TemporalModel<_OverlaySchedulerModelState>(
    name: 'OverlaySchedulerAndSetStackModel',
    initialStates: const [start],
    actions: [
      ModelAction.nondet<_OverlaySchedulerModelState, String>(
        name: 'enqueue',
        guard: (s) =>
            s.disposed || (s.pendingList.length < 2 && s.burstRemaining > 0),
        choices: (_) => keys,
        step: (s, k) {
          if (s.disposed) {
            return s.copyWith(lastDismissKind: 'programmatic');
          }
          if (s.containsScheduled(k)) {
            return s.copyWith(
              lastDismissKind: 'programmatic',
              burstRemaining: s.burstRemaining - 1,
              doubleSettled: injectDoubleSettleBug ? true : s.doubleSettled,
            );
          }
          if (s.activeKey == null) {
            return s.copyWith(
              activeKey: () => k,
              activeOwnerNav: s.currentNav,
              burstRemaining: s.burstRemaining - 1,
              unsettledRoutes: s.unsettledRoutes + 1,
            );
          }
          // Preserve FIFO within priority; 'a' (prio 0) ahead of 'b' (prio 1).
          final nextPending = [...s.pendingList, k]
            ..sort((x, y) => (x == 'a' ? 0 : 1).compareTo(y == 'a' ? 0 : 1));
          return s.copyWith(
            pendingKeys: nextPending.join(','),
            burstRemaining: s.burstRemaining - 1,
            unsettledRoutes: s.unsettledRoutes + 1,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'switchNavigator',
        guard: (s) => !s.disposed && s.burstRemaining > 0,
        step: (s) => s.copyWith(
          currentNav: s.currentNav == 0 ? 1 : 0,
          burstRemaining: s.burstRemaining - 1,
        ),
      ),
      ModelAction.deterministic(
        name: 'userDismissActive',
        guard: (s) =>
            !s.disposed &&
            s.activeKey != null &&
            s.activeOwnerNav == s.currentNav,
        step: (s) {
          final pending = s.pendingList;
          final nextActive = pending.isEmpty ? null : pending.first;
          final nextPending = pending.length <= 1
              ? ''
              : pending.sublist(1).join(',');
          return s.copyWith(
            activeKey: () => nextActive,
            activeOwnerNav: nextActive == null ? -1 : s.currentNav,
            pendingKeys: nextPending,
            burstRemaining: nextActive == null ? 2 : s.burstRemaining,
            lastDismissKind: 'user',
            unsettledRoutes: s.unsettledRoutes - 1,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'clearScheduler',
        guard: (s) =>
            !s.disposed && (s.activeKey != null || s.pendingList.isNotEmpty),
        step: (s) {
          final dropped = (s.activeKey != null ? 1 : 0) + s.pendingList.length;
          final leftZombie =
              injectZombieWithdrawBug &&
              s.activeKey != null &&
              s.activeOwnerNav != s.currentNav;
          return s.copyWith(
            activeKey: () => null,
            activeOwnerNav: -1,
            zombieOnOtherNav: s.zombieOnOtherNav || leftZombie,
            pendingKeys: '',
            burstRemaining: 2,
            lastDismissKind: 'programmatic',
            unsettledRoutes: s.unsettledRoutes - dropped,
          );
        },
      ),
      ModelAction.nondet<_OverlaySchedulerModelState, String>(
        name: 'setStackPreservePinned',
        guard: (s) => !s.disposed,
        choices: (_) => const ['t1', 't2'],
        step: (s, nextTransient) {
          final hadTransient = s.transientKey != null ? 1 : 0;
          return s.copyWith(
            transientKey: () => nextTransient,
            lastDismissKind: hadTransient > 0 ? 'programmatic' : 'none',
            unsettledRoutes: s.unsettledRoutes - hadTransient + 1,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'dispose',
        guard: (s) => !s.disposed,
        step: (s) => s.copyWith(
          activeKey: () => null,
          activeOwnerNav: -1,
          pendingKeys: '',
          pinnedPresent: false,
          transientKey: () => null,
          lastDismissKind: 'programmatic',
          unsettledRoutes: 0,
          disposed: true,
        ),
      ),
    ],
    fairness: [
      FairnessConstraint.weakFair('userDismissActive'),
      FairnessConstraint.weakFair('clearScheduler'),
    ],
    invariants: [
      TemporalProperty.always(
        'no-duplicate-scheduled-keys',
        prop(
          (s) => !s.hasDuplicateScheduledKeys,
          label: 'scheduler keys unique',
        ),
      ),
      TemporalProperty.always(
        'no-zombie-on-origin-nav',
        prop((s) => !s.zombieOnOtherNav, label: 'no zombie on inactive nav'),
      ),
      TemporalProperty.always(
        'linear-unsettled-count',
        prop((s) {
          final live =
              (s.activeKey != null ? 1 : 0) +
              s.pendingList.length +
              (s.pinnedPresent ? 1 : 0) +
              (s.transientKey != null ? 1 : 0);
          return s.unsettledRoutes == live && !s.doubleSettled;
        }, label: 'unsettled count matches live routes'),
      ),
      TemporalProperty.always(
        'disposed-settles-all',
        prop((s) => !s.disposed || s.unsettledRoutes == 0, label: '0 live'),
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'setStack-preserves-pinned',
        prop<ModelStepContext<_OverlaySchedulerModelState>>(
          (ctx) =>
              ctx.actionName != 'setStackPreservePinned' ||
              !ctx.prevState.pinnedPresent ||
              ctx.state.pinnedPresent,
          label: 'pinned survives setStack',
        ),
      ),
      TemporalProperty.transition(
        'user-dismiss-delivers-user-result',
        prop<ModelStepContext<_OverlaySchedulerModelState>>(
          (ctx) =>
              ctx.actionName != 'userDismissActive' ||
              ctx.state.lastDismissKind == 'user',
          label: 'user dismiss kind',
        ),
      ),
    ],
    liveness: [
      TemporalProperty.leadsTo(
        'scheduled-active-drains',
        prop((s) => s.activeKey != null, label: 'scheduler active'),
        prop(
          (s) => (s.activeKey == null && s.pendingList.isEmpty) || s.disposed,
          label: 'scheduler idle or disposed',
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// 2. Stateful TemporalGenerator PBT against real dangular_overlay objects
// ---------------------------------------------------------------------------

final class _OverlayPbtTelemetry {
  const _OverlayPbtTelemetry({
    required this.stackKeys,
    required this.uniqueStackKeys,
    required this.pinnedKeys,
    required this.persistentKeys,
    required this.schedulerActiveKey,
    required this.schedulerPendingCount,
    required this.schedulerHasDuplicateKey,
    required this.settledInAnyStack,
    required this.renderedScheduledCount,
    required this.scopeGeneration,
    required this.lastAction,
    required this.lastUserDismissMatched,
    required this.disposedBackReturnedFalse,
    required this.patternPathSynced,
    required this.canCheckPatternPathSync,
    required this.snapshotConsistent,
    required this.hasDroppedRoutes,
    required this.droppedUnsettledCount,
    required this.unsettledAfterDispose,
    required this.disposed,
  });

  final List<IdentityKey> stackKeys;
  final bool uniqueStackKeys;
  final Set<IdentityKey> pinnedKeys;
  final Set<IdentityKey> persistentKeys;
  final IdentityKey? schedulerActiveKey;
  final int schedulerPendingCount;
  final bool schedulerHasDuplicateKey;
  final bool settledInAnyStack;
  final int renderedScheduledCount;
  final int scopeGeneration;
  final String lastAction;
  final bool lastUserDismissMatched;
  final bool disposedBackReturnedFalse;
  final bool patternPathSynced;
  final bool canCheckPatternPathSync;
  final bool snapshotConsistent;
  final bool hasDroppedRoutes;
  final int droppedUnsettledCount;
  final int unsettledAfterDispose;
  final bool disposed;
}

final class _OverlayPbtHarness
    with
        TemporalHostMixin<
          _OverlayPbtTelemetry,
          String,
          String,
          String,
          String
        > {
  _OverlayPbtHarness({required this.deduplicateByKey});

  final bool deduplicateByKey;
  final List<PatternPath<Object?>> paths = [
    PatternPath.root / 'p0',
    PatternPath.root / 'p1',
  ];

  late final RouterStateMachine router;
  late final OverlayNavigatorStateMachine navA;
  late final OverlayNavigatorStateMachine navB;
  late final SwitchingOverlayNavigator switching;
  late final PriorityOverlayScheduler scheduler;
  late final PageOverlayStateMachine page;
  late final RouterOverlayMediator mediator;

  final List<OverlayRoute<dynamic>> _allCreated = <OverlayRoute<dynamic>>[];
  final List<OverlayRoute<dynamic>> _droppedRoutes = <OverlayRoute<dynamic>>[];
  final List<OverlaySchedulerRoute> _scheduledEntries =
      <OverlaySchedulerRoute>[];
  final Set<OverlayRoute<dynamic>> _scheduledOrigins =
      Set<OverlayRoute<dynamic>>.identity();
  final Map<OverlayRoute<dynamic>, int> _settleCounts =
      Map<OverlayRoute<dynamic>, int>.identity();
  final Set<OverlayRoute<dynamic>> _liveScheduledRoutes =
      Set<OverlayRoute<dynamic>>.identity();
  bool _initialized = false;
  bool _disposed = false;
  bool _switchingDisposed = false;
  bool _mediatorDisposed = false;
  bool _schedulerDisposed = false;
  bool _pageDisposed = false;
  bool _routerDisposed = false;
  int _seq = 0;

  @override
  String get temporalMonitorName =>
      deduplicateByKey ? 'OverlayTemporalPbt' : 'OverlayTemporalNoDedupPbt';

  @override
  TemporalSpec<_OverlayPbtTelemetry, String, String, String, String>
  get temporalSpec => _buildOverlayTemporalSpec();

  Future<void> ensureInit() async {
    if (_initialized) return;
    _initialized = true;
    router = RouterStateMachine(initialRoutes: [TestAppRoute('p0')]);
    navA = OverlayNavigatorStateMachine(debugModeOverride: true);
    navB = OverlayNavigatorStateMachine(debugModeOverride: true);
    page = PageOverlayStateMachine();
    await router.init();
    await navA.init();
    await navB.init();
    await page.init();

    switching = SwitchingOverlayNavigator(initialNavigator: navA);
    scheduler = PriorityOverlayScheduler(deduplicateByKey: deduplicateByKey);
    mediator =
        RouterOverlayMediator(
            router: router,
            overlayNavigator: switching,
            scheduler: scheduler,
          )
          ..registerPageTarget(page)
          ..initialize();

    initTemporalMonitor(
      initialState: _buildTelemetry('init'),
      hasInitialState: true,
    );
  }

  OverlayRoute<String> createDialog(
    String keyName, {
    bool isPinned = false,
    bool dismissible = true,
    int priority = 0,
    Set<PatternPath<Object?>>? allowed,
  }) {
    final route = DialogOverlayRoute<String>(
      key: ValueIdentityKey<String>(keyName),
      builder: (_) => const SizedBox.shrink(),
      isPinned: isPinned,
      barrierDismissible: dismissible,
      priority: priority,
      allowedRoutes: allowed,
      userDismissResult: 'user:$keyName:${_seq++}',
    );
    _track(route);
    return route;
  }

  PersistentOverlayRoute createPersistent(String keyName) {
    final route = PersistentOverlayRoute(
      key: ValueIdentityKey<String>(keyName),
      builder: (_) => const SizedBox.shrink(),
    );
    _track(route);
    return route;
  }

  BottomSheetOverlayRoute<String> createSheet(
    String keyName, {
    bool dismissible = true,
    int priority = 0,
  }) {
    final route = BottomSheetOverlayRoute<String>(
      key: ValueIdentityKey<String>(keyName),
      builder: (_) => const SizedBox.shrink(),
      isDismissible: dismissible,
      priority: priority,
      userDismissResult: 'sheet:$keyName:${_seq++}',
    );
    _track(route);
    return route;
  }

  DebugOverlayRoute createDebug(String keyName) {
    final route = DebugOverlayRoute(
      key: ValueIdentityKey<String>(keyName),
      builder: (_) => const SizedBox.shrink(),
    );
    _track(route);
    return route;
  }

  PageOverlayRoute<String> createPageOverlay(String keyName) {
    final route = PageOverlayRoute<String>(
      key: ValueIdentityKey<String>(keyName),
      builder: (_) => const SizedBox.shrink(),
      userDismissResult: 'page:$keyName:${_seq++}',
    );
    _track(route);
    return route;
  }

  void _track(OverlayRoute<dynamic> route) {
    _allCreated.add(route);
    _settleCounts[route] = 0;
    route.future.then((_) {
      _settleCounts[route] = (_settleCounts[route] ?? 0) + 1;
      _liveScheduledRoutes.remove(route);
    });
  }

  _OverlayPbtTelemetry _buildTelemetry(
    String action, {
    bool userDismissMatched = true,
    bool disposedBackReturnedFalse = true,
  }) {
    final state = switching.currentState;
    final stackKeys = state.stack.map((r) => r.key).toList();
    final uniqueStack = stackKeys.toSet().length == stackKeys.length;
    final pinned = state.stack
        .where((r) => r.isPinned && r.layer != OverlayLayer.persistent)
        .map((r) => r.key)
        .toSet();
    final persistent = state.stack
        .where((r) => r.layer == OverlayLayer.persistent)
        .map((r) => r.key)
        .toSet();
    final snap = mediator.snapshot;
    final visible = _switchingDisposed
        ? const <OverlayRoute<dynamic>>[]
        : state.paintStack;
    final expectedStackLen = _switchingDisposed ? 0 : state.stack.length;
    final snapshotOk =
        snap.overlayStackLength == expectedStackLen &&
        snap.visibleOverlayCount == visible.length &&
        snap.topVisibleKey == (visible.isEmpty ? null : visible.last.key) &&
        snap.schedulerActiveKey == scheduler.currentState.active?.route.key &&
        snap.schedulerPendingCount == scheduler.currentState.pendingCount &&
        snap.isDisposed == (_disposed || _mediatorDisposed);

    final liveKeys = _liveScheduledRoutes.map((r) => r.key).toList();
    final hasDupScheduled = liveKeys.toSet().length != liveKeys.length;

    // Check every live navigator and page stack for settled zombie routes.
    final allLiveRoutes = <OverlayRoute<dynamic>>[
      if (!navA.isDisposed) ...navA.currentState.stack,
      if (!navB.isDisposed) ...navB.currentState.stack,
      if (page.isAlive) ...page.state.value.stack,
    ];
    final settledInAnyStack = allLiveRoutes.any((r) => r.isDismissed);
    final renderedScheduledCount = allLiveRoutes
        .where(_scheduledOrigins.contains)
        .length;

    final canCheckPatternPathSync =
        !_disposed &&
        !_switchingDisposed &&
        !_mediatorDisposed &&
        !_routerDisposed;
    final pathSynced =
        !canCheckPatternPathSync ||
        state.currentPatternPath == router.currentState.currentPatternPath;

    final droppedUnsettled = _droppedRoutes
        .where((r) => (_settleCounts[r] ?? 0) == 0)
        .length;

    final unsettled = _disposed
        ? _allCreated.where((r) => (_settleCounts[r] ?? 0) == 0).length
        : 0;

    return _OverlayPbtTelemetry(
      stackKeys: stackKeys,
      uniqueStackKeys: uniqueStack,
      pinnedKeys: pinned,
      persistentKeys: persistent,
      schedulerActiveKey: scheduler.currentState.active?.route.key,
      schedulerPendingCount: scheduler.currentState.pendingCount,
      schedulerHasDuplicateKey: hasDupScheduled,
      settledInAnyStack: settledInAnyStack,
      renderedScheduledCount: renderedScheduledCount,
      scopeGeneration: switching.scopeGeneration,
      lastAction: action,
      lastUserDismissMatched: userDismissMatched,
      disposedBackReturnedFalse: disposedBackReturnedFalse,
      patternPathSynced: pathSynced,
      canCheckPatternPathSync: canCheckPatternPathSync,
      snapshotConsistent: snapshotOk,
      hasDroppedRoutes: _droppedRoutes.isNotEmpty,
      droppedUnsettledCount: droppedUnsettled,
      unsettledAfterDispose: unsettled,
      disposed: _disposed,
    );
  }

  void _record(
    String action, {
    bool userDismissMatched = true,
    bool disposedBackReturnedFalse = true,
  }) {
    recordTemporal(
      (m) => m.onStateChange(
        _buildTelemetry(
          action,
          userDismissMatched: userDismissMatched,
          disposedBackReturnedFalse: disposedBackReturnedFalse,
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
    if (!_initialized) return;
    if (!_disposed) {
      _disposed = true;
      _mediatorDisposed = true;
      _schedulerDisposed = true;
      _switchingDisposed = true;
      _pageDisposed = true;
      _routerDisposed = true;
      mediator.dispose();
      scheduler.dispose();
      await switching.dispose();
      await navA.dispose();
      await navB.dispose();
      await page.dispose();
      await router.dispose();
      _liveScheduledRoutes.clear();
      await flush();
      _record('dispose');
      // Verify linear one-shot settlement: every created route settled once.
      for (final route in _allCreated) {
        expect(_settleCounts[route], 1);
      }
    }
    disposeTemporalMonitor();
  }
}

TemporalSpec<_OverlayPbtTelemetry, String, String, String, String>
_buildOverlayTemporalSpec() => TemporalSpec.all([
  TemporalSpec.invariant(
    'unique-stack-keys',
    holds: (s) => !s.hasState || s.state!.uniqueStackKeys,
  ),
  TemporalSpec.invariant(
    'unique-scheduler-keys',
    holds: (s) => !s.hasState || !s.state!.schedulerHasDuplicateKey,
  ),
  TemporalSpec.invariant(
    'no-settled-route-in-any-stack',
    holds: (s) => !s.hasState || !s.state!.settledInAnyStack,
  ),
  TemporalSpec.invariant(
    'scheduled-rendered-at-most-once',
    holds: (s) => !s.hasState || s.state!.renderedScheduledCount <= 1,
  ),
  TemporalSpec.invariant(
    'snapshot-consistent',
    holds: (s) => !s.hasState || s.state!.snapshotConsistent,
  ),
  TemporalSpec.invariant(
    'user-dismiss-result-matched',
    when: (s) => s.hasState && s.state!.lastAction == 'system_back',
    holds: (s) => s.state!.lastUserDismissMatched,
  ),
  TemporalSpec.invariant(
    'disposed-overlay-never-consumes-back',
    when: (s) => s.hasState && s.state!.lastAction == 'system_back_disposed',
    holds: (s) => s.state!.disposedBackReturnedFalse,
  ),
  TemporalSpec.invariant(
    'pattern-path-synced-with-router',
    when: (s) => s.hasState && s.state!.canCheckPatternPathSync,
    holds: (s) => s.state!.patternPathSynced,
  ),
  TemporalSpec.invariant(
    'dropped-routes-settle-linearly',
    when: (s) => s.hasState && s.state!.hasDroppedRoutes,
    holds: (s) => s.state!.droppedUnsettledCount == 0,
  ),
  TemporalSpec.invariant(
    'scheduler-clear-drains-queue',
    when: (s) => s.hasState && s.state!.lastAction == 'clear_scheduler',
    holds: (s) =>
        s.state!.schedulerActiveKey == null &&
        s.state!.schedulerPendingCount == 0,
  ),
  TemporalSpec.invariant(
    'disposed-leaves-zero-unsettled',
    when: (s) => s.hasState && s.state!.disposed,
    holds: (s) => s.state!.unsettledAfterDispose == 0,
  ),
  TemporalSpec.transition(
    'scope-generation-monotone',
    (prev, next, _) => next.scopeGeneration >= prev.scopeGeneration,
  ),
  TemporalSpec.transition('setStack-preserves-pinned-and-persistent', (
    prev,
    next,
    _,
  ) {
    if (next.lastAction != 'set_stack_preserve') return true;
    final hasAllPinned = prev.pinnedKeys.every(next.pinnedKeys.contains);
    final hasAllPersistent = prev.persistentKeys.every(
      next.persistentKeys.contains,
    );
    return hasAllPinned && hasAllPersistent;
  }),
]);

TemporalGenerator<_OverlayPbtHarness> _buildOverlayGenerator({
  bool deduplicateByKey = true,
}) => TemporalGenerator<_OverlayPbtHarness>(
  name: deduplicateByKey ? 'OverlayTemporalPbt' : 'OverlayTemporalNoDedupPbt',
  create: (_, _) => _OverlayPbtHarness(deduplicateByKey: deduplicateByKey),
  dispose: (h) => h.teardown(),
  actions: [
    PbtAction.guided(
      name: 'push_dialog',
      weight: 3,
      run: (h, ctx) async {
        await h.ensureInit();
        final name = 'd${ctx.rng.nextInt(3)}';
        final pinned = ctx.rng.nextBool();
        final dismissible = ctx.rng.nextInt(4) != 0;
        final allowed = ctx.rng.nextBool()
            ? {h.paths[ctx.rng.nextInt(h.paths.length)]}
            : null;
        final route = h.createDialog(
          name,
          isPinned: pinned,
          dismissible: dismissible,
          priority: ctx.rng.nextInt(3),
          allowed: allowed,
        );
        if (h._switchingDisposed) h._droppedRoutes.add(route);
        await h.switching.push(route);
        await h.flush();
        h._record('push_dialog');
      },
    ),
    PbtAction.guided(
      name: 'push_sheet_or_debug',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final OverlayRoute<dynamic> route = ctx.rng.nextBool()
            ? h.createSheet(
                'sh${ctx.rng.nextInt(2)}',
                dismissible: ctx.rng.nextBool(),
                priority: ctx.rng.nextInt(2),
              )
            : h.createDebug('dbg${ctx.rng.nextInt(2)}');
        if (h._switchingDisposed) h._droppedRoutes.add(route);
        await h.switching.push(route);
        await h.flush();
        h._record('push_sheet_or_debug');
      },
    ),
    PbtAction.guided(
      name: 'add_push_event',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final route = h.createDialog('ev${ctx.rng.nextInt(2)}');
        if (h._switchingDisposed) h._droppedRoutes.add(route);
        h.switching.add(PushOverlayEvent(route));
        await h.flush();
        h._record('add_push_event');
      },
    ),
    PbtAction.guided(
      name: 'push_persistent',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final route = h.createPersistent('mini');
        if (h._switchingDisposed) h._droppedRoutes.add(route);
        await h.switching.push(route);
        await h.flush();
        h._record('push_persistent');
      },
    ),
    PbtAction.guided(
      name: 'set_stack_preserve',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final r1 = h.createDialog('s${ctx.rng.nextInt(2)}');
        final routes = <OverlayRoute<dynamic>>[r1];
        if (ctx.rng.nextBool()) {
          // Exercise duplicate-key collapse inside SetStackOverlayEvent.
          final dup = h.createDialog('s0');
          routes.add(dup);
          if (h._switchingDisposed) h._droppedRoutes.add(dup);
        }
        if (h._switchingDisposed) h._droppedRoutes.add(r1);
        if (ctx.rng.nextBool()) {
          h.switching.add(SetStackOverlayEvent(routes));
        } else {
          await h.switching.setStack(routes);
        }
        await h.flush();
        h._record('set_stack_preserve');
      },
    ),
    PbtAction.guided(
      name: 'pop_or_clear_overlays',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final mode = ctx.rng.nextInt(3);
        if (mode == 0) {
          await h.switching.pop(
            ValueIdentityKey<String>('d${ctx.rng.nextInt(3)}'),
          );
        } else if (mode == 1) {
          await h.switching.popByPrefix(const ValueIdentityKey<String>('s0'));
        } else {
          await h.switching.popAll(includePinned: ctx.rng.nextBool());
        }
        await h.flush();
        h._record('pop_or_clear_overlays');
      },
    ),
    PbtAction.guided(
      name: 'system_back_user_dismiss',
      weight: 3,
      run: (h, _) async {
        await h.ensureInit();
        final navWasDisposed = h._switchingDisposed || h._mediatorDisposed;
        final top = navWasDisposed ? null : h.switching.currentState.topVisible;
        final handled = await h.mediator.handleSystemBack();
        await h.flush();
        if (navWasDisposed) {
          h._record(
            'system_back_disposed',
            disposedBackReturnedFalse: !handled,
          );
          return;
        }
        var matched = true;
        if (top is DialogOverlayRoute<String>) {
          if (top.barrierDismissible) {
            final result = await top.future;
            matched = handled && result == top.userDismissResult;
          } else {
            matched = handled && !top.isDismissed;
          }
        } else if (top is BottomSheetOverlayRoute<String>) {
          if (top.isDismissible) {
            final result = await top.future;
            matched = handled && result == top.userDismissResult;
          } else {
            matched = handled && !top.isDismissed;
          }
        }
        h._record('system_back', userDismissMatched: matched);
      },
    ),
    PbtAction.guided(
      name: 'enqueue_scheduled',
      weight: 3,
      run: (h, ctx) async {
        await h.ensureInit();
        final keyName = 'q${ctx.rng.nextInt(2)}';
        final route = h.createDialog(keyName, priority: ctx.rng.nextInt(3));
        h._scheduledOrigins.add(route);
        final beforeActive = h.scheduler.currentState.active;
        final beforePending = h.scheduler.currentState.pendingCount;
        if (h._schedulerDisposed ||
            (h._switchingDisposed &&
                !h._mediatorDisposed &&
                beforeActive == null)) {
          h._droppedRoutes.add(route);
        }
        final entry = AppOverlaySchedulerRoute(route);
        h._scheduledEntries.add(entry);
        h.scheduler.enqueue(entry);
        final afterActive = h.scheduler.currentState.active;
        final afterPending = h.scheduler.currentState.pendingCount;
        final accepted =
            !identical(beforeActive, afterActive) ||
            afterPending > beforePending;
        if (accepted && !route.isDismissed) {
          h._liveScheduledRoutes.add(route);
        }
        await h.flush();
        h._record('enqueue_scheduled');
      },
    ),
    PbtAction.guided(
      name: 're_enqueue_active_or_settled',
      weight: 2,
      run: (h, _) async {
        await h.ensureInit();
        final active = h.scheduler.currentState.active;
        if (active is AppOverlaySchedulerRoute) {
          h.scheduler.enqueue(AppOverlaySchedulerRoute(active.route));
        } else {
          final settled = h._allCreated.where((r) => r.isDismissed).firstOrNull;
          if (settled != null) {
            h.scheduler.enqueue(AppOverlaySchedulerRoute(settled));
          }
        }
        await h.flush();
        h._record('re_enqueue_active_or_settled');
      },
    ),
    PbtAction.guided(
      name: 'push_or_enqueue_page_overlay',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final existing = h.page.isAlive && h.page.state.value.stack.isNotEmpty
            ? h.page.state.value.stack.first
            : null;
        if (existing != null && ctx.rng.nextInt(3) == 0) {
          // Re-push same instance to verify it is not settled prematurely.
          h.page.pushPageOverlay(existing);
        } else {
          final route = h.createPageOverlay('pg${ctx.rng.nextInt(2)}');
          if (!h.page.isAlive) h._droppedRoutes.add(route);
          if (ctx.rng.nextBool()) {
            h.page.pushPageOverlay(route);
          } else {
            h._scheduledOrigins.add(route);
            if (!h.page.isAlive || h._schedulerDisposed) {
              h._droppedRoutes.add(route);
            }
            h.scheduler.enqueue(
              PageOverlaySchedulerRoute(target: h.page, route: route),
            );
          }
        }
        await h.flush();
        h._record('push_or_enqueue_page_overlay');
      },
    ),
    PbtAction.guided(
      name: 'cancel_pending_scheduled',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final active = h.scheduler.currentState.active;
        final candidates = h._scheduledEntries
            .where((e) => !e.route.isDismissed && !identical(e, active))
            .toList();
        if (candidates.isNotEmpty) {
          final pick = candidates[ctx.rng.nextInt(candidates.length)];
          final cancelled = h.scheduler.cancel(pick);
          if (cancelled) {
            expect(pick.route.isDismissed, isTrue);
            expect(h.scheduler.currentState.active, same(active));
          }
        }
        await h.flush();
        h._record('cancel_pending_scheduled');
      },
    ),
    PbtAction.guided(
      name: 'clear_scheduler',
      weight: 1,
      run: (h, _) async {
        await h.ensureInit();
        h.scheduler.clear();
        await h.flush();
        h._record('clear_scheduler');
      },
    ),
    PbtAction.guided(
      name: 'switch_navigator',
      weight: 2,
      guard: (h) => !h._switchingDisposed,
      run: (h, _) async {
        await h.ensureInit();
        final next = identical(h.switching.activeNavigator, h.navA)
            ? h.navB
            : h.navA;
        h.switching.switchNavigator(next);
        await h.flush();
        h._record('switch_navigator');
      },
    ),
    PbtAction.guided(
      name: 'route_change',
      weight: 2,
      guard: (h) => !h._routerDisposed,
      run: (h, ctx) async {
        await h.ensureInit();
        final target = ctx.rng.nextBool() ? 'p0' : 'p1';
        await h.router.setStack([TestAppRoute(target)]);
        await h.flush();
        h._record('route_change');
      },
    ),
    PbtAction.guided(
      name: 'dispose_component_mid_run',
      weight: 1,
      guard: (h) =>
          !h._switchingDisposed ||
          !h._mediatorDisposed ||
          !h._schedulerDisposed ||
          !h._pageDisposed,
      run: (h, ctx) async {
        await h.ensureInit();
        final choices = <String>[
          if (!h._switchingDisposed) 'switching',
          if (!h._mediatorDisposed) 'mediator',
          if (!h._schedulerDisposed) 'scheduler',
          if (!h._pageDisposed) 'page',
        ];
        final pick = choices[ctx.rng.nextInt(choices.length)];
        switch (pick) {
          case 'switching':
            h._switchingDisposed = true;
            await h.switching.dispose();
            await h.navA.dispose();
            await h.navB.dispose();
          case 'mediator':
            h._mediatorDisposed = true;
            h.mediator.dispose();
          case 'scheduler':
            h._schedulerDisposed = true;
            h.scheduler.dispose();
          case 'page':
            h._pageDisposed = true;
            await h.page.dispose();
        }
        await h.flush();
        h._record('dispose_component_mid_run');
      },
    ),
  ],
);

void main() {
  test('V-T-NV-OVL-007 ModelChecker exhaustively verifies scheduler dedup, '
      'SetStack pinned preservation, userDismissResult, linear settlement, '
      'origin-navigator withdrawal, and queue drain liveness', () {
    final result = const ModelChecker().verify(_buildOverlayModel());
    expect(result.passed, isTrue, reason: result.formatReport());
    expect(result.statesExplored, greaterThan(0));

    // Mutation controls prove non-tautological invariants.
    final zombieMutant = const ModelChecker().verify(
      _buildOverlayModel(injectZombieWithdrawBug: true),
    );
    expect(zombieMutant.passed, isFalse);

    final doubleSettleMutant = const ModelChecker().verify(
      _buildOverlayModel(injectDoubleSettleBug: true),
    );
    expect(doubleSettleMutant.passed, isFalse);
  });

  test(
    'V-T-NV-OVL-007 TemporalGenerator verifies SwitchingOverlayNavigator, '
    'SetStack, userDismissResult, scheduler dedup, and mediator snapshot',
    () async {
      final result = await runTemporalGenerator(
        _buildOverlayGenerator(),
        runs: 80,
        maxSteps: 18,
        seed: 20261224,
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

  test('V-T-NV-OVL-007 TemporalGenerator catches disabled scheduler dedup '
      'regression and shrinks counterexample', () async {
    final result = await runTemporalGenerator(
      _buildOverlayGenerator(deduplicateByKey: false),
      runs: 40,
      maxSteps: 12,
      seed: 77,
      shrink: true,
    );
    expect(result.passed, isFalse);
    expect(result.failure, isNotNull);
    expect(result.failure!.violation.propertyName, 'unique-scheduler-keys');
    expect(
      result.failure!.minimalSteps.length,
      lessThanOrEqualTo(result.failure!.originalStepCount),
    );
  });
}
