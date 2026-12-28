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

  /// Pending scheduler entry keys (canonical comma-joined list, max 2).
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
      'OverlayModel(active=$activeKey, pending=[$pendingKeys], '
      'burst=$burstRemaining, pinned=$pinnedPresent, transient=$transientKey, '
      'dismiss=$lastDismissKind, unsettled=$unsettledRoutes, '
      'disposed=$disposed)';
}

TemporalModel<_OverlaySchedulerModelState> _buildOverlayModel() {
  const keys = <String>['a', 'b'];
  const start = _OverlaySchedulerModelState(
    activeKey: null,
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
      // Enqueue with deduplicateByKey: duplicate or post-dispose settles
      // immediately (+1 - 1 = 0 net unsettled).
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
            );
          }
          if (s.activeKey == null) {
            return s.copyWith(
              activeKey: () => k,
              burstRemaining: s.burstRemaining - 1,
              unsettledRoutes: s.unsettledRoutes + 1,
            );
          }
          final nextPending = [...s.pendingList, k]..sort();
          return s.copyWith(
            pendingKeys: nextPending.join(','),
            burstRemaining: s.burstRemaining - 1,
            unsettledRoutes: s.unsettledRoutes + 1,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'userDismissActive',
        guard: (s) => !s.disposed && s.activeKey != null,
        step: (s) {
          final pending = s.pendingList;
          final nextActive = pending.isEmpty ? null : pending.first;
          final nextPending = pending.length <= 1
              ? ''
              : pending.sublist(1).join(',');
          return s.copyWith(
            activeKey: () => nextActive,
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
          return s.copyWith(
            activeKey: () => null,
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
          pendingKeys: '',
          pinnedPresent: false,
          transientKey: () => null,
          lastDismissKind: 'programmatic',
          unsettledRoutes: 0,
          disposed: true,
        ),
      ),
    ],
    fairness: [FairnessConstraint.weakFair('userDismissActive')],
    invariants: [
      TemporalProperty.always(
        'no-duplicate-scheduled-keys',
        prop(
          (s) => !s.hasDuplicateScheduledKeys,
          label: 'scheduler keys unique',
        ),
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
    required this.scopeGeneration,
    required this.lastAction,
    required this.lastUserDismissMatched,
    required this.patternPathSynced,
    required this.snapshotConsistent,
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
  final int scopeGeneration;
  final String lastAction;
  final bool lastUserDismissMatched;
  final bool patternPathSynced;
  final bool snapshotConsistent;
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
  final Map<OverlayRoute<dynamic>, int> _settleCounts =
      Map<OverlayRoute<dynamic>, int>.identity();
  final Set<OverlayRoute<dynamic>> _liveScheduledRoutes =
      Set<OverlayRoute<dynamic>>.identity();
  bool _initialized = false;
  bool _disposed = false;
  bool _switchingDisposed = false;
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
    final visible = state.paintStack;
    final snapshotOk =
        snap.overlayStackLength == state.stack.length &&
        snap.visibleOverlayCount == visible.length &&
        snap.topVisibleKey == (visible.isEmpty ? null : visible.last.key) &&
        snap.schedulerActiveKey == scheduler.currentState.active?.route.key &&
        snap.schedulerPendingCount == scheduler.currentState.pendingCount &&
        snap.isDisposed == _disposed;

    final liveKeys = _liveScheduledRoutes.map((r) => r.key).toList();
    final hasDupScheduled = liveKeys.toSet().length != liveKeys.length;

    final pathSynced =
        _disposed ||
        _switchingDisposed ||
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
      scopeGeneration: switching.scopeGeneration,
      lastAction: action,
      lastUserDismissMatched: userDismissMatched,
      patternPathSynced: pathSynced,
      snapshotConsistent: snapshotOk,
      droppedUnsettledCount: droppedUnsettled,
      unsettledAfterDispose: unsettled,
      disposed: _disposed,
    );
  }

  void _record(String action, {bool userDismissMatched = true}) {
    recordTemporal(
      (m) => m.onStateChange(
        _buildTelemetry(action, userDismissMatched: userDismissMatched),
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
    'snapshot-consistent',
    holds: (s) => !s.hasState || s.state!.snapshotConsistent,
  ),
  TemporalSpec.invariant(
    'user-dismiss-result-matched',
    holds: (s) => !s.hasState || s.state!.lastUserDismissMatched,
  ),
  TemporalSpec.invariant(
    'pattern-path-synced-with-router',
    holds: (s) => !s.hasState || s.state!.patternPathSynced,
  ),
  TemporalSpec.invariant(
    'dropped-routes-settle-linearly',
    holds: (s) => !s.hasState || s.state!.droppedUnsettledCount == 0,
  ),
  TemporalSpec.invariant(
    'disposed-leaves-zero-unsettled',
    holds: (s) =>
        !s.hasState ||
        !s.state!.disposed ||
        s.state!.unsettledAfterDispose == 0,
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
        final allowed = ctx.rng.nextBool()
            ? {h.paths[ctx.rng.nextInt(h.paths.length)]}
            : null;
        final route = h.createDialog(
          name,
          isPinned: pinned,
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
        if (h._switchingDisposed) h._droppedRoutes.add(r1);
        if (ctx.rng.nextBool()) {
          h.switching.add(SetStackOverlayEvent([r1]));
        } else {
          await h.switching.setStack([r1]);
        }
        await h.flush();
        h._record('set_stack_preserve');
      },
    ),
    PbtAction.guided(
      name: 'system_back_user_dismiss',
      weight: 3,
      run: (h, _) async {
        await h.ensureInit();
        if (h._switchingDisposed) {
          h._record('system_back');
          return;
        }
        final top = h.switching.currentState.topVisible;
        final handled = await h.mediator.handleSystemBack();
        await h.flush();
        var matched = true;
        if (top is DialogOverlayRoute<String> && top.barrierDismissible) {
          final result = await top.future;
          matched = handled && result == top.userDismissResult;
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
        final beforeActive = h.scheduler.currentState.active;
        final beforePending = h.scheduler.currentState.pendingCount;
        h.scheduler.enqueue(AppOverlaySchedulerRoute(route));
        final afterActive = h.scheduler.currentState.active;
        final afterPending = h.scheduler.currentState.pendingCount;
        final accepted =
            !identical(beforeActive, afterActive) ||
            afterPending > beforePending;
        if (accepted) {
          h._liveScheduledRoutes.add(route);
        }
        await h.flush();
        h._record('enqueue_scheduled');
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
      run: (h, _) async {
        await h.ensureInit();
        if (h._switchingDisposed) {
          h._record('switch_navigator');
          return;
        }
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
      run: (h, ctx) async {
        await h.ensureInit();
        final target = ctx.rng.nextBool() ? 'p0' : 'p1';
        await h.router.setStack([TestAppRoute(target)]);
        await h.flush();
        h._record('route_change');
      },
    ),
    PbtAction.guided(
      name: 'dispose_switching_mid_run',
      weight: 1,
      guard: (h) => !h._switchingDisposed,
      run: (h, _) async {
        await h.ensureInit();
        h._switchingDisposed = true;
        await h.switching.dispose();
        await h.navA.dispose();
        await h.navB.dispose();
        await h.flush();
        h._record('dispose_switching_mid_run');
      },
    ),
  ],
);

void main() {
  test('V-T-NV-OVL-007 ModelChecker exhaustively verifies scheduler dedup, '
      'SetStack pinned preservation, userDismissResult, linear settlement, '
      'and queue drain liveness', () {
    final result = const ModelChecker().verify(_buildOverlayModel());
    expect(result.passed, isTrue, reason: result.formatReport());
    expect(result.statesExplored, greaterThan(0));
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
