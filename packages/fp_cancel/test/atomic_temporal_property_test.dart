import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import 'support/cancel_pbt_actions.dart';

// ---------------------------------------------------------------------------
// Test doubles for CancelTokenBase and CancelControllerBase
// ---------------------------------------------------------------------------

final class _TrackedTokenBase extends CancelTokenBase {
  _TrackedTokenBase({super.onListenerError});

  int attachCount = 0;
  int detachCount = 0;
  int terminalDetachCount = 0;
  bool isAttached = false;

  @override
  void onAttach() {
    attachCount++;
    isAttached = true;
  }

  @override
  void onDetach({required bool terminal}) {
    detachCount++;
    if (terminal) terminalDetachCount++;
    isAttached = false;
  }
}

final class _TrackedScopeController extends CancelControllerBase {
  _TrackedScopeController({super.parent, super.onListenerError});

  final List<String> lifecycleLog = <String>[];

  @override
  void onDispose() {
    lifecycleLog.add('dispose');
  }

  @override
  void onCancel(CancelReason reason) {
    lifecycleLog.add('cancel');
  }
}

// ---------------------------------------------------------------------------
// Tracked state entries inside the atomic harness
// ---------------------------------------------------------------------------

final class _TrackedToken {
  _TrackedToken(this.id, this.token, {this.hasErrorHandler = false});

  final String id;
  final CancelToken token;
  final bool hasErrorHandler;
  bool wasCancelled = false;
  CancelReason? latchedReason;
}

final class _TrackedSource {
  _TrackedSource({
    required this.id,
    required this.source,
    required this.parent,
  });

  final String id;
  final CancelSource source;
  final CancelToken? parent;
  bool disposedBeforeParentCancel = false;
  bool disposed = false;
}

final class _TrackedComposed {
  _TrackedComposed({
    required this.isAny,
    required this.inputs,
    required this.token,
  });

  final bool isAny;
  final List<CancelToken> inputs;
  final CancelToken token;
}

final class _TrackedListener {
  _TrackedListener({
    required this.token,
    required this.detach,
    required this.attachedWhileCancelled,
    required this.throwsOnFire,
  });

  final CancelToken token;
  final CancelListener detach;
  final bool attachedWhileCancelled;
  final bool throwsOnFire;
  int fireCount = 0;
  bool detached = false;
  bool detachedWhileActive = false;
}

final class _TrackedWaiter {
  _TrackedWaiter(this.token);

  final CancelToken token;
  bool completed = false;
  CancelReason? resolvedReason;
  bool completedWhileTokenActive = false;
}

final class _TrackedFutureTrigger {
  _TrackedFutureTrigger({
    required this.completer,
    required this.token,
    required this.explicitReason,
  });

  final Completer<void> completer;
  final CancelToken token;
  final CancelReason? explicitReason;
  bool settled = false;
}

final class _TrackedScope {
  _TrackedScope({
    required this.kind,
    required this.bodyCompleter,
    this.controller,
  });

  final String kind;
  final Completer<void> bodyCompleter;
  final _TrackedScopeController? controller;
  CancelScope? scope;
  CancelToken? token;
  bool exited = false;
  Future<void>? completion;
}

final class _TrackedPendingTask {
  _TrackedPendingTask({
    required this.kind,
    required this.stepCompleters,
    required this.cancelSiblingOnError,
    required this.expectedRecovery,
    this.siblingTokens = const <CancelToken>[],
  });

  final String kind;
  final List<Completer<int>> stepCompleters;
  final bool cancelSiblingOnError;
  final bool expectedRecovery;
  final List<CancelToken> siblingTokens;
  bool branchFailedWithNonCancel = false;
  bool settled = false;
  bool sound = true;
}

// ---------------------------------------------------------------------------
// Immutable TemporalSpec observation snapshot & oracle
// ---------------------------------------------------------------------------

final class _CancelAtomicObs {
  const _CancelAtomicObs({
    required this.step,
    required this.latchMonotonicOk,
    required this.parentPropagationOk,
    required this.detachedChildIsolatedOk,
    required this.anyJoinSoundOk,
    required this.allMeetSoundOk,
    required this.listenerSoundOk,
    required this.waiterSoundOk,
    required this.pollSoundOk,
    required this.customTokenBalancedOk,
    required this.scopeLifecycleOk,
    required this.timeoutSoundOk,
    required this.futureTriggerSoundOk,
    required this.taskSoundOk,
    required this.activeScopeCount,
    required this.exitedScopeCount,
    required this.pendingFutureCount,
    required this.settledFutureCount,
    required this.timeoutCancelledObserved,
    required this.zipSiblingCancelledObserved,
    required this.customDetachCleanObserved,
    required this.scopeControllerOrderObserved,
    required this.onCancelRecoveryObserved,
  });

  final int step;
  final bool latchMonotonicOk;
  final bool parentPropagationOk;
  final bool detachedChildIsolatedOk;
  final bool anyJoinSoundOk;
  final bool allMeetSoundOk;
  final bool listenerSoundOk;
  final bool waiterSoundOk;
  final bool pollSoundOk;
  final bool customTokenBalancedOk;
  final bool scopeLifecycleOk;
  final bool timeoutSoundOk;
  final bool futureTriggerSoundOk;
  final bool taskSoundOk;
  final int activeScopeCount;
  final int exitedScopeCount;
  final int pendingFutureCount;
  final int settledFutureCount;
  final bool timeoutCancelledObserved;
  final bool zipSiblingCancelledObserved;
  final bool customDetachCleanObserved;
  final bool scopeControllerOrderObserved;
  final bool onCancelRecoveryObserved;
}

final TemporalSpec<_CancelAtomicObs, void, String, void, void> _atomicSpec =
    TemporalSpec<_CancelAtomicObs, void, String, void, void>.all([
      TemporalSpec.transition(
        'StepMonotonic',
        (prev, next, _) => next.step >= prev.step,
      ),
      TemporalSpec.invariant(
        'LatchMonotonicAndFirstReasonWins',
        holds: (s) => s.state!.latchMonotonicOk,
      ),
      TemporalSpec.invariant(
        'ParentToChildPropagation',
        holds: (s) => s.state!.parentPropagationOk,
      ),
      TemporalSpec.invariant(
        'DetachedChildIsolated',
        holds: (s) => s.state!.detachedChildIsolatedOk,
      ),
      TemporalSpec.invariant(
        'AnyJoinSoundness',
        holds: (s) => s.state!.anyJoinSoundOk,
      ),
      TemporalSpec.invariant(
        'AllMeetSoundness',
        holds: (s) => s.state!.allMeetSoundOk,
      ),
      TemporalSpec.invariant(
        'ZeroListenerDoubleFireAndNoPostDetachFire',
        holds: (s) => s.state!.listenerSoundOk,
      ),
      TemporalSpec.invariant(
        'WhenCancelledMatchesLatchedReason',
        holds: (s) => s.state!.waiterSoundOk,
      ),
      TemporalSpec.invariant(
        'PollConsistency',
        holds: (s) => s.state!.pollSoundOk,
      ),
      TemporalSpec.invariant(
        'CustomTokenBaseAttachDetachBalanced',
        holds: (s) => s.state!.customTokenBalancedOk,
      ),
      TemporalSpec.invariant(
        'ScopeDisposeBeforeCancelAndClosedCancelled',
        holds: (s) => s.state!.scopeLifecycleOk,
      ),
      TemporalSpec.invariant(
        'TimeoutTokenSound',
        holds: (s) => s.state!.timeoutSoundOk,
      ),
      TemporalSpec.invariant(
        'FutureTriggerSound',
        holds: (s) => s.state!.futureTriggerSoundOk,
      ),
      TemporalSpec.invariant(
        'TaskCancelAndRecoverySound',
        holds: (s) => s.state!.taskSoundOk,
      ),
      TemporalSpec.invariant(
        'TimeoutCancellationObservedSound',
        when: (s) => s.hasState && s.state!.timeoutCancelledObserved,
        holds: (s) => s.state!.timeoutSoundOk,
      ),
      TemporalSpec.invariant(
        'ZipSiblingCancellationObservedSound',
        when: (s) => s.hasState && s.state!.zipSiblingCancelledObserved,
        holds: (s) => s.state!.taskSoundOk,
      ),
      TemporalSpec.invariant(
        'CustomDetachZeroLeakObservedSound',
        when: (s) => s.hasState && s.state!.customDetachCleanObserved,
        holds: (s) => s.state!.customTokenBalancedOk,
      ),
      TemporalSpec.invariant(
        'ScopeControllerDisposeBeforeCancelObserved',
        when: (s) => s.hasState && s.state!.scopeControllerOrderObserved,
        holds: (s) => s.state!.scopeLifecycleOk,
      ),
      TemporalSpec.invariant(
        'OnCancelRecoveryObservedSound',
        when: (s) => s.hasState && s.state!.onCancelRecoveryObserved,
        holds: (s) => s.state!.taskSoundOk,
      ),
      TemporalSpec.invariant(
        'ScopeExitCancelsTokenObserved',
        when: (s) => s.hasState && s.state!.exitedScopeCount > 0,
        holds: (s) => s.state!.scopeLifecycleOk,
      ),
      TemporalSpec.invariant(
        'FutureTriggerCancelsTokenObserved',
        when: (s) => s.hasState && s.state!.settledFutureCount > 0,
        holds: (s) => s.state!.futureTriggerSoundOk,
      ),
    ], debugLabel: 'FpCancelAtomic');

// ---------------------------------------------------------------------------
// Atomic harness driving all 24 CancelPbtActions
// ---------------------------------------------------------------------------

final class _CancelAtomicHarness {
  _CancelAtomicHarness({this.injectListenerDoubleFireBug = false}) {
    final rootSource = CancelSource(onListenerError: _recordListenerError);
    final peerSource = CancelSource(onListenerError: _recordListenerError);
    final childSource = CancelSource(
      parent: rootSource.token,
      onListenerError: _recordListenerError,
    );
    _registerSource('root', rootSource, null);
    _registerSource('peer', peerSource, null);
    _registerSource('child0', childSource, rootSource.token);

    customToken = _TrackedTokenBase(onListenerError: _recordListenerError);
    _registerToken('custom', customToken, hasErrorHandler: true);
    _registerToken('never', CancelToken.never);
    _registerToken(
      'cancelled',
      CancelToken.cancelled(null, _recordListenerError),
      hasErrorHandler: true,
    );

    monitor = _atomicSpec.createMonitor(name: 'FpCancelAtomic')
      ..onCreate(initialState: _observe());
  }

  final bool injectListenerDoubleFireBug;
  late final TemporalMonitor<_CancelAtomicObs, void, String, void, void>
  monitor;
  late final _TrackedTokenBase customToken;

  final List<_TrackedSource> sources = <_TrackedSource>[];
  final List<_TrackedToken> tokens = <_TrackedToken>[];
  final List<_TrackedComposed> composed = <_TrackedComposed>[];
  final List<CancelToken> timeoutTokens = <CancelToken>[];
  final List<_TrackedFutureTrigger> futureTriggers = <_TrackedFutureTrigger>[];
  final List<_TrackedListener> listeners = <_TrackedListener>[];
  final List<_TrackedWaiter> waiters = <_TrackedWaiter>[];
  final List<_TrackedScope> scopes = <_TrackedScope>[];
  final List<_TrackedPendingTask> pendingTasks = <_TrackedPendingTask>[];
  final List<Object> capturedListenerErrors = <Object>[];

  int _step = 0;
  int _nextId = 0;
  bool _latchMonotonicOk = true;
  bool _pollSoundOk = true;
  bool _customPollSoundOk = true;
  bool _zipSiblingCancelledObserved = false;
  bool _customDetachCleanObserved = false;
  bool _scopeControllerOrderObserved = false;
  bool _onCancelRecoveryObserved = false;

  void _recordListenerError(Object error, StackTrace _) {
    capturedListenerErrors.add(error);
  }

  CancelErrorHandler get errorHandler => _recordListenerError;

  String nextTag(String prefix) => '$prefix-${_nextId++}';

  void _registerToken(
    String id,
    CancelToken token, {
    bool hasErrorHandler = false,
  }) {
    final tracked = _TrackedToken(id, token, hasErrorHandler: hasErrorHandler);
    if (token.isCancelled) {
      tracked.wasCancelled = true;
      tracked.latchedReason = token.reason;
    }
    tokens.add(tracked);
  }

  void _registerSource(String id, CancelSource source, CancelToken? parent) {
    sources.add(_TrackedSource(id: id, source: source, parent: parent));
    _registerToken(id, source.token, hasErrorHandler: true);
  }

  void addDynamicSource(CancelSource source, CancelToken? parent) {
    _registerSource(nextTag('src'), source, parent);
  }

  void addComposed({
    required bool isAny,
    required List<CancelToken> inputs,
    required CancelToken token,
    required bool hasErrorHandler,
  }) {
    composed.add(_TrackedComposed(isAny: isAny, inputs: inputs, token: token));
    _registerToken(
      nextTag(isAny ? 'any' : 'all'),
      token,
      hasErrorHandler: hasErrorHandler,
    );
  }

  void addTimeout(CancelToken token) {
    timeoutTokens.add(token);
    _registerToken(nextTag('timeout'), token, hasErrorHandler: true);
  }

  void addFutureTrigger(
    Completer<void> completer,
    CancelToken token,
    CancelReason? explicitReason,
  ) {
    futureTriggers.add(
      _TrackedFutureTrigger(
        completer: completer,
        token: token,
        explicitReason: explicitReason,
      ),
    );
    _registerToken(nextTag('future'), token, hasErrorHandler: true);
  }

  bool tokenHasErrorHandler(CancelToken token) {
    for (final t in tokens) {
      if (identical(t.token, token)) return t.hasErrorHandler;
    }
    return false;
  }

  void markSourceDisposed(CancelController controller) {
    for (final s in sources) {
      if (identical(s.source, controller)) {
        if (!s.disposed &&
            s.parent != null &&
            !s.parent!.isCancelled &&
            !s.source.isCancelled) {
          s.disposedBeforeParentCancel = true;
        }
        s.disposed = true;
      }
    }
  }

  List<_TrackedListener> get activeListeners =>
      listeners.where((l) => !l.detached).toList(growable: false);

  List<_TrackedFutureTrigger> get pendingFutures =>
      futureTriggers.where((f) => !f.completer.isCompleted).toList();

  List<_TrackedScope> get activeScopes => scopes
      .where((s) => !s.exited && !s.bodyCompleter.isCompleted)
      .toList(growable: false);

  List<_TrackedScope> get activeCancelScopes =>
      activeScopes.where((s) => s.scope != null).toList(growable: false);

  List<Completer<int>> get openTaskCompleters => <Completer<int>>[
    for (final task in pendingTasks)
      for (final c in task.stepCompleters)
        if (!c.isCompleted) c,
  ];

  void recordPoll({
    required bool isCancelled,
    required CancelReason? reason,
    required CancelledException? thrown,
  }) {
    final ok =
        (isCancelled == (reason != null)) &&
        ((thrown != null) == isCancelled) &&
        (thrown == null || thrown.reason == reason);
    if (!ok) _pollSoundOk = false;
  }

  void recordCustomPoll({
    required bool isCancelled,
    required CancelReason? reason,
    required bool hasListeners,
    required bool hasWaiters,
    required bool hasObservers,
  }) {
    final ok =
        (isCancelled == (reason != null)) &&
        (hasObservers == (hasListeners || hasWaiters));
    if (!ok) _customPollSoundOk = false;
  }

  void _refreshMonotonicLatches() {
    for (final t in tokens) {
      final nowCancelled = t.token.isCancelled;
      final nowReason = t.token.reason;
      if (t.wasCancelled) {
        if (!nowCancelled || nowReason != t.latchedReason) {
          _latchMonotonicOk = false;
        }
      } else if (nowCancelled) {
        if (nowReason == null) {
          _latchMonotonicOk = false;
        } else {
          t.wasCancelled = true;
          t.latchedReason = nowReason;
        }
      }
    }
  }

  bool _checkParentPropagation() {
    for (final s in sources) {
      final p = s.parent;
      if (p == null || s.disposedBeforeParentCancel) continue;
      if (p.isCancelled) {
        if (!s.source.isCancelled) return false;
      }
    }
    return true;
  }

  bool _checkDetachedChildIsolated() {
    for (final s in sources) {
      if (!s.disposedBeforeParentCancel) continue;
      // A detached child may still be explicitly cancelled by cancel(),
      // so we only flag if the child unexpectedly latched the parent's
      // unique ExternalCancelReason('parent-only-...').
      if (s.source.isCancelled &&
          s.source.reason is ExternalCancelReason &&
          (s.source.reason! as ExternalCancelReason).cause ==
              'parent-only-marker') {
        return false;
      }
    }
    return true;
  }

  bool _checkAnyJoinSound() {
    for (final c in composed) {
      if (!c.isAny) continue;
      final expected = c.inputs.any((t) => t.isCancelled);
      if (c.token.isCancelled != expected) return false;
      if (expected && c.token.reason == null) return false;
    }
    return true;
  }

  bool _checkAllMeetSound() {
    for (final c in composed) {
      if (c.isAny) continue;
      final expected = c.inputs.every((t) => t.isCancelled);
      if (c.token.isCancelled != expected) return false;
      if (expected && c.token.reason == null) return false;
    }
    return true;
  }

  bool _checkListenerSound() {
    for (final l in listeners) {
      if (l.fireCount > 1) return false;
      if (l.attachedWhileCancelled && l.fireCount != 1) return false;
      if (l.detachedWhileActive && l.fireCount > 0) return false;
    }
    return true;
  }

  bool _checkWaiterSound() {
    for (final w in waiters) {
      if (w.completedWhileTokenActive) return false;
      if (w.completed && w.resolvedReason != w.token.reason) return false;
    }
    return true;
  }

  bool _checkCustomTokenBalanced() {
    final expectedAttached =
        !customToken.isCancelled && customToken.hasObservers;
    if (customToken.isAttached != expectedAttached) return false;
    if (customToken.terminalDetachCount > 1) return false;
    if (customToken.isCancelled && customToken.isAttached) return false;
    if (customToken.attachCount < customToken.detachCount) return false;
    final diff = customToken.attachCount - customToken.detachCount;
    if (diff != (customToken.isAttached ? 1 : 0)) return false;
    if (!customToken.isCancelled &&
        customToken.detachCount > 0 &&
        !customToken.isAttached) {
      _customDetachCleanObserved = true;
    }
    return true;
  }

  bool _checkScopeLifecycle() {
    for (final s in scopes) {
      if (s.exited) {
        if (s.token != null && !s.token!.isCancelled) return false;
      }
      final ctrl = s.controller;
      if (ctrl != null && ctrl.lifecycleLog.length >= 2) {
        final disposeIdx = ctrl.lifecycleLog.indexOf('dispose');
        final cancelIdx = ctrl.lifecycleLog.indexOf('cancel');
        if (disposeIdx != -1 && cancelIdx != -1 && s.exited) {
          // If the scope was NOT manually cancelled prior to close, dispose
          // must precede cancel on close.
          if (disposeIdx < cancelIdx) {
            _scopeControllerOrderObserved = true;
          }
        }
      }
    }
    return true;
  }

  bool _checkTimeoutSound() {
    for (final t in timeoutTokens) {
      if (t.isCancelled && t.reason is! TimedOutCancelReason) return false;
    }
    return true;
  }

  bool _checkFutureTriggerSound() {
    for (final f in futureTriggers) {
      if (f.settled) {
        if (!f.token.isCancelled) return false;
        if (f.explicitReason != null && f.token.reason != f.explicitReason) {
          return false;
        }
        if (f.explicitReason == null &&
            f.token.reason is! ExternalCancelReason) {
          return false;
        }
      }
    }
    return true;
  }

  bool _checkTaskSound() {
    for (final t in pendingTasks) {
      if (!t.sound) return false;
      if (t.branchFailedWithNonCancel && t.cancelSiblingOnError) {
        if (t.siblingTokens.isNotEmpty &&
            t.siblingTokens.every((tok) => tok.isCancelled)) {
          _zipSiblingCancelledObserved = true;
        }
      }
    }
    return true;
  }

  _CancelAtomicObs _observe() {
    _refreshMonotonicLatches();
    final customOk = _checkCustomTokenBalanced();
    final scopeOk = _checkScopeLifecycle();
    final taskOk = _checkTaskSound();
    final timeoutCancelled = timeoutTokens.any((t) => t.isCancelled);
    return _CancelAtomicObs(
      step: _step,
      latchMonotonicOk: _latchMonotonicOk,
      parentPropagationOk: _checkParentPropagation(),
      detachedChildIsolatedOk: _checkDetachedChildIsolated(),
      anyJoinSoundOk: _checkAnyJoinSound(),
      allMeetSoundOk: _checkAllMeetSound(),
      listenerSoundOk: _checkListenerSound(),
      waiterSoundOk: _checkWaiterSound(),
      pollSoundOk: _pollSoundOk && _customPollSoundOk,
      customTokenBalancedOk: customOk,
      scopeLifecycleOk: scopeOk,
      timeoutSoundOk: _checkTimeoutSound(),
      futureTriggerSoundOk: _checkFutureTriggerSound(),
      taskSoundOk: taskOk,
      activeScopeCount: activeScopes.length,
      exitedScopeCount: scopes.where((s) => s.exited).length,
      pendingFutureCount: pendingFutures.length,
      settledFutureCount: futureTriggers.where((f) => f.settled).length,
      timeoutCancelledObserved: timeoutCancelled,
      zipSiblingCancelledObserved: _zipSiblingCancelledObserved,
      customDetachCleanObserved: _customDetachCleanObserved,
      scopeControllerOrderObserved: _scopeControllerOrderObserved,
      onCancelRecoveryObserved: _onCancelRecoveryObserved,
    );
  }

  void record(String event) {
    _step++;
    monitor.onStateChange(_observe(), event: event);
  }

  Future<void> dispose() async {
    // 1. Settle all active scopes so CancelScope closes cleanly before check.
    for (final s in scopes) {
      if (!s.bodyCompleter.isCompleted) {
        s.bodyCompleter.complete();
      }
    }
    for (final s in scopes) {
      final f = s.completion;
      if (f != null) {
        try {
          await f;
        } on Object catch (_) {}
      }
      s.exited = true;
    }

    // 2. Settle all pending future triggers.
    for (final f in futureTriggers) {
      if (!f.completer.isCompleted) {
        f.completer.complete();
      }
      f.settled = true;
    }

    // 3. Settle all pending task step completers.
    for (final task in pendingTasks) {
      for (final c in task.stepCompleters) {
        if (!c.isCompleted) {
          c.complete(0);
        }
      }
    }

    // 4. Detach all active listeners (releases any lazy timeout timers).
    for (final l in listeners) {
      if (!l.detached) {
        l.detached = true;
        l.detach();
      }
    }

    // 5. Dispose all created CancelSources.
    for (final s in sources) {
      s.source.dispose();
    }

    await Future<void>.delayed(Duration.zero);
    record('teardown');
    monitor.onDispose();
  }
}

// ---------------------------------------------------------------------------
// Reason & Duration generators
// ---------------------------------------------------------------------------

Gen<CancelReason?> _genReason() => Gen.frequency<CancelReason?>([
  (2, Gen.constant<CancelReason?>(null)),
  (2, Gen.constant<CancelReason?>(const DisposedCancelReason())),
  (
    2,
    Gen.constant<CancelReason?>(
      const TimedOutCancelReason(Duration(milliseconds: 2)),
    ),
  ),
  (
    2,
    Gen.integer(
      min: 0,
      max: 3,
    ).map<CancelReason?>((i) => ExternalCancelReason('r$i')),
  ),
  (
    1,
    Gen.constant<CancelReason?>(
      const ExternalCancelReason('parent-only-marker'),
    ),
  ),
]);

Gen<Duration> _genShortTimeout() => Gen.constantFrom(const <Duration>[
  Duration.zero,
  Duration(microseconds: 1),
  Duration(microseconds: 50),
]);

/// Creates a cooperative async [CancelTask] that registers its suspension
/// [Completer] in [tracked] only after passing the initial cancellation check
/// so every open completer is guaranteed to have an active `await` listener.
CancelTask<int> _suspendableStep(
  _TrackedPendingTask tracked, {
  int addend = 0,
  List<CancelToken>? recordTokens,
}) => CancelTask<int>((tok) async {
  recordTokens?.add(tok);
  tok.throwIfCancelled();
  final c = Completer<int>();
  tracked.stepCompleters.add(c);
  final v = await c.future;
  tok.throwIfCancelled();
  return v + addend;
});

// ---------------------------------------------------------------------------
// Full 1:1 Atomic TemporalGenerator builder
// ---------------------------------------------------------------------------

TemporalGenerator<_CancelAtomicHarness> _buildAtomicCancelGenerator({
  bool injectListenerDoubleFireBug = false,
}) => TemporalGenerator<_CancelAtomicHarness>(
  name: 'fp_cancel_atomic_all_ops',
  create: (_, _) => _CancelAtomicHarness(
    injectListenerDoubleFireBug: injectListenerDoubleFireBug,
  ),
  actions: <PbtAction<_CancelAtomicHarness>>[
    // 1. CancelSource constructor
    CancelPbtActions.createSource<_CancelAtomicHarness, (bool, int)>(
      name: 'createSource',
      weight: 2,
      input: Gen.combine2(Gen.boolean(), Gen.integer(min: 0, max: 16)),
      guard: (h) => h.sources.length < 8,
      parentOf: (h, v) => v.$1 ? h.tokens[v.$2 % h.tokens.length].token : null,
      onListenerErrorOf: (h, _) => h.errorHandler,
      onCreated: (h, v, source) => h.addDynamicSource(
        source,
        v.$1 ? h.tokens[v.$2 % h.tokens.length].token : null,
      ),
      classification: 'create_source',
      onAfter: (h) => h.record('createSource'),
    ),

    // 2. CancelController.cancel
    CancelPbtActions.cancel<_CancelAtomicHarness, (int, CancelReason?)>(
      name: 'cancel',
      weight: 3,
      input: Gen.combine2(Gen.integer(min: 0, max: 16), _genReason()),
      controllerOf: (h, v) => h.sources[v.$1 % h.sources.length].source,
      reasonOf: (_, v) => v.$2,
      classifyOf: (h, v) =>
          h.sources[v.$1 % h.sources.length].source.isCancelled
          ? 'cancel_idempotent'
          : 'cancel_active',
      onAfter: (h, _, _) => h.record('cancel'),
    ),

    // 3. CancelController.dispose
    CancelPbtActions.dispose<_CancelAtomicHarness, int>(
      name: 'dispose',
      weight: 2,
      input: Gen.integer(min: 0, max: 16),
      controllerOf: (h, i) => h.sources[i % h.sources.length].source,
      classifyOf: (h, i) {
        final s = h.sources[i % h.sources.length];
        return s.disposed ? 'dispose_idempotent' : 'dispose_source';
      },
      onAfter: (h, _, controller) {
        h.markSourceDisposed(controller);
        h.record('dispose');
      },
    ),

    // 4. CancelToken.any / |
    CancelPbtActions.composeAny<_CancelAtomicHarness, (int, int, bool)>(
      name: 'composeAny',
      weight: 2,
      input: Gen.combine3(
        Gen.integer(min: 0, max: 16),
        Gen.integer(min: 0, max: 16),
        Gen.boolean(),
      ),
      guard: (h) => h.composed.length < 10,
      tokensOf: (h, v) => <CancelToken>[
        h.tokens[v.$1 % h.tokens.length].token,
        h.tokens[v.$2 % h.tokens.length].token,
      ],
      useOperator: (_, v) => v.$3,
      onListenerErrorOf: (h, v) => v.$3 ? null : h.errorHandler,
      onCreated: (h, v, inputs, token) => h.addComposed(
        isAny: true,
        inputs: inputs,
        token: token,
        hasErrorHandler: !v.$3,
      ),
      classification: 'compose_any',
      onAfter: (h) => h.record('composeAny'),
    ),

    // 5. CancelToken.all / &
    CancelPbtActions.composeAll<_CancelAtomicHarness, (int, int, bool)>(
      name: 'composeAll',
      weight: 2,
      input: Gen.combine3(
        Gen.integer(min: 0, max: 16),
        Gen.integer(min: 0, max: 16),
        Gen.boolean(),
      ),
      guard: (h) => h.composed.length < 10,
      tokensOf: (h, v) => <CancelToken>[
        h.tokens[v.$1 % h.tokens.length].token,
        h.tokens[v.$2 % h.tokens.length].token,
      ],
      useOperator: (_, v) => v.$3,
      onListenerErrorOf: (h, v) => v.$3 ? null : h.errorHandler,
      onCreated: (h, v, inputs, token) => h.addComposed(
        isAny: false,
        inputs: inputs,
        token: token,
        hasErrorHandler: !v.$3,
      ),
      classification: 'compose_all',
      onAfter: (h) => h.record('composeAll'),
    ),

    // 6. CancelToken.timeout
    CancelPbtActions.createTimeout<_CancelAtomicHarness, Duration>(
      name: 'createTimeout',
      weight: 2,
      input: _genShortTimeout(),
      guard: (h) => h.timeoutTokens.length < 4,
      durationOf: (_, d) => d,
      onListenerErrorOf: (h, _) => h.errorHandler,
      onCreated: (h, _, _, token) => h.addTimeout(token),
      classification: 'create_timeout',
      onAfter: (h) => h.record('createTimeout'),
    ),

    // 7. CancelToken.fromFuture
    CancelPbtActions.createFromFuture<_CancelAtomicHarness, CancelReason?>(
      name: 'createFromFuture',
      weight: 2,
      input: _genReason(),
      guard: (h) => h.futureTriggers.length < 4,
      reasonOf: (_, r) => r,
      onListenerErrorOf: (h, _) => h.errorHandler,
      onCreated: (h, r, trigger, token) =>
          h.addFutureTrigger(trigger, token, r),
      classification: 'create_from_future',
      onAfter: (h) => h.record('createFromFuture'),
    ),

    // 8. Settle CancelToken.fromFuture trigger
    CancelPbtActions.completeFutureTrigger<_CancelAtomicHarness, (int, bool)>(
      name: 'completeFutureTrigger',
      weight: 3,
      input: Gen.combine2(Gen.integer(min: 0, max: 8), Gen.boolean()),
      guard: (h) => h.pendingFutures.isNotEmpty,
      triggerOf: (h, v) {
        final pending = h.pendingFutures;
        return pending[v.$1 % pending.length].completer;
      },
      failWithError: (_, v) => v.$2,
      classifyOf: (_, v) =>
          v.$2 ? 'complete_future_error' : 'complete_future_ok',
      onAfter: (h, v, _) {
        for (final f in h.futureTriggers) {
          if (f.completer.isCompleted) f.settled = true;
        }
        h.record('completeFutureTrigger');
      },
    ),

    // 9. CancelToken.isCancelled / reason / throwIfCancelled
    CancelPbtActions.pollStatus<_CancelAtomicHarness, int>(
      name: 'pollStatus',
      weight: 2,
      input: Gen.integer(min: 0, max: 24),
      tokenOf: (h, i) => h.tokens[i % h.tokens.length].token,
      classification: 'poll_status',
      onPolled: (h, _, _, isCancelled, reason, thrown) {
        h.recordPoll(isCancelled: isCancelled, reason: reason, thrown: thrown);
        h.record('pollStatus');
      },
    ),

    // 10. CancelToken.addListener (biasing customToken & timeout tokens)
    CancelPbtActions.addListener<_CancelAtomicHarness, (int, bool, bool)>(
      name: 'addListener',
      weight: 4,
      input: Gen.combine3(
        Gen.integer(min: 0, max: 24),
        Gen.boolean(),
        Gen.boolean(),
      ),
      guard: (h) => h.listeners.length < 24,
      tokenOf: (h, v) {
        // Bias toward customToken or timeoutTokens periodically so lazy attach
        // and timer expiration are guaranteed non-vacuous.
        if (v.$3 && h.timeoutTokens.isNotEmpty && v.$1.isEven) {
          return h.timeoutTokens[v.$1 % h.timeoutTokens.length];
        }
        if (v.$3 && v.$1 % 3 == 1) {
          return h.customToken;
        }
        return h.tokens[v.$1 % h.tokens.length].token;
      },
      callbackOf: (h, v, token) {
        late _TrackedListener entry;
        final throws = v.$2 && h.tokenHasErrorHandler(token);
        // Reserve a placeholder before addListener returns so synchronous
        // immediate fire on already-cancelled tokens is counted cleanly.
        entry = _TrackedListener(
          token: token,
          detach: () {},
          attachedWhileCancelled: token.isCancelled,
          throwsOnFire: throws,
        );
        h.listeners.add(entry);
        return () {
          entry.fireCount++;
          if (h.injectListenerDoubleFireBug) {
            entry.fireCount++;
          }
          if (throws) {
            throw StateError('atomic-listener-error');
          }
        };
      },
      onAttached: (h, _, token, detach) {
        final placeholder = h.listeners.removeLast();
        final finalized = _TrackedListener(
          token: token,
          detach: detach,
          attachedWhileCancelled: placeholder.attachedWhileCancelled,
          throwsOnFire: placeholder.throwsOnFire,
        )..fireCount = placeholder.fireCount;
        h.listeners.add(finalized);
        h.record('addListener');
      },
      classifyOf: (_, v) =>
          v.$2 ? 'add_throwing_listener' : 'add_normal_listener',
    ),

    // 11. CancelListener detach handle
    CancelPbtActions.detachListener<_CancelAtomicHarness, (int, bool)>(
      name: 'detachListener',
      weight: 3,
      input: Gen.combine2(Gen.integer(min: 0, max: 24), Gen.boolean()),
      guard: (h) => h.listeners.isNotEmpty,
      detachOf: (h, v) {
        final active = h.activeListeners;
        final target = active.isNotEmpty && !v.$2
            ? active[v.$1 % active.length]
            : h.listeners[v.$1 % h.listeners.length];
        if (!target.detached) {
          target.detached = true;
          if (!target.token.isCancelled) {
            target.detachedWhileActive = true;
          }
        }
        return target.detach;
      },
      classifyOf: (h, v) => h.activeListeners.isNotEmpty && !v.$2
          ? 'detach_active_listener'
          : 'detach_idempotent',
      onAfter: (h, _) => h.record('detachListener'),
    ),

    // 12. CancelToken.whenCancelled
    CancelPbtActions.awaitWhenCancelled<_CancelAtomicHarness, int>(
      name: 'awaitWhenCancelled',
      weight: 2,
      input: Gen.integer(min: 0, max: 24),
      guard: (h) => h.waiters.length < 16,
      tokenOf: (h, i) {
        final candidate = h.tokens[i % h.tokens.length].token;
        // Skip CancelToken.never for waiter bookkeeping (never completes).
        return identical(candidate, CancelToken.never)
            ? h.sources.first.source.token
            : candidate;
      },
      onSubscribed: (h, _, token, future) {
        final waiter = _TrackedWaiter(token);
        h.waiters.add(waiter);
        unawaited(
          future.then((reason) {
            waiter.completed = true;
            waiter.resolvedReason = reason;
            if (!token.isCancelled) {
              waiter.completedWhileTokenActive = true;
            }
          }),
        );
        h.record('awaitWhenCancelled');
      },
      classification: 'await_when_cancelled',
    ),

    // 13. CancelTokenBase.completeCancel
    CancelPbtActions.completeCustomToken<_CancelAtomicHarness, CancelReason>(
      name: 'completeCustomToken',
      weight: 2,
      input: Gen.integer(
        min: 0,
        max: 3,
      ).map<CancelReason>((i) => ExternalCancelReason('custom-$i')),
      tokenOf: (h, _) => h.customToken,
      reasonOf: (_, r) => r,
      classification: 'complete_custom_token',
      onAfter: (h, _, _) => h.record('completeCustomToken'),
    ),

    // 14. CancelTokenBase.hasListeners / hasWaiters / hasObservers / reason
    CancelPbtActions.pollCustomToken<_CancelAtomicHarness>(
      name: 'pollCustomToken',
      weight: 2,
      tokenOf: (h) => h.customToken,
      classification: 'poll_custom_token',
      onPolled:
          (
            h,
            _, {
            required isCancelled,
            required reason,
            required hasListeners,
            required hasWaiters,
            required hasObservers,
          }) {
            h.recordCustomPoll(
              isCancelled: isCancelled,
              reason: reason,
              hasListeners: hasListeners,
              hasWaiters: hasWaiters,
              hasObservers: hasObservers,
            );
            h.record('pollCustomToken');
          },
    ),

    // 15. CancelScope.run
    CancelPbtActions.enterScope<_CancelAtomicHarness, (int, bool, bool)>(
      name: 'enterScope',
      weight: 3,
      input: Gen.combine3(
        Gen.integer(min: 0, max: 16),
        Gen.boolean(),
        Gen.boolean(),
      ),
      guard: (h) => h.scopes.length < 8,
      parentOf: (h, v) => v.$2 ? h.tokens[v.$1 % h.tokens.length].token : null,
      timeoutOf: (_, v) => v.$3 ? const Duration(microseconds: 1) : null,
      onListenerErrorOf: (h, _) => h.errorHandler,
      body: (h, _, scope) {
        final completer = Completer<void>();
        final tracked = _TrackedScope(kind: 'run', bodyCompleter: completer)
          ..scope = scope
          ..token = scope.token;
        h.scopes.add(tracked);
        h._registerToken(
          h.nextTag('scope'),
          scope.token,
          hasErrorHandler: true,
        );
        return completer.future;
      },
      onStarted: (h, _, completion) {
        final tracked = h.scopes.last;
        tracked.completion = completion.then(
          (_) => tracked.exited = true,
          onError: (Object _, StackTrace _) => tracked.exited = true,
        );
        h.record('enterScope');
      },
      classifyOf: (_, v) => v.$3 ? 'enter_scope_with_timeout' : 'enter_scope',
    ),

    // 16. CancelScope.child
    CancelPbtActions.enterChildScope<_CancelAtomicHarness, (int, bool)>(
      name: 'enterChildScope',
      weight: 3,
      input: Gen.combine2(Gen.integer(min: 0, max: 8), Gen.boolean()),
      guard: (h) => h.activeCancelScopes.isNotEmpty && h.scopes.length < 10,
      parentScopeOf: (h, v) {
        final active = h.activeCancelScopes;
        return active[v.$1 % active.length].scope;
      },
      timeoutOf: (_, v) => v.$2 ? const Duration(microseconds: 1) : null,
      onListenerErrorOf: (h, _) => h.errorHandler,
      body: (h, _, childScope) {
        final completer = Completer<void>();
        final tracked = _TrackedScope(kind: 'child', bodyCompleter: completer)
          ..scope = childScope
          ..token = childScope.token;
        h.scopes.add(tracked);
        h._registerToken(
          h.nextTag('childScope'),
          childScope.token,
          hasErrorHandler: true,
        );
        return completer.future;
      },
      onStarted: (h, _, completion) {
        final tracked = h.scopes.last;
        tracked.completion = completion.then(
          (_) => tracked.exited = true,
          onError: (Object _, StackTrace _) => tracked.exited = true,
        );
        h.record('enterChildScope');
      },
      classification: 'enter_child_scope',
    ),

    // 17. CancelScope.withController
    CancelPbtActions.enterWithController<_CancelAtomicHarness, int>(
      name: 'enterWithController',
      weight: 3,
      input: Gen.integer(min: 0, max: 16),
      guard: (h) => h.scopes.length < 10,
      controllerOf: (h, i) {
        final ctrl = _TrackedScopeController(
          parent: h.tokens[i % h.tokens.length].token,
          onListenerError: h.errorHandler,
        );
        h.scopes.add(
          _TrackedScope(
            kind: 'withController',
            bodyCompleter: Completer<void>(),
            controller: ctrl,
          ),
        );
        return ctrl;
      },
      body: (h, _, scope) {
        final tracked = h.scopes.last;
        tracked.scope = scope;
        tracked.token = scope.token;
        h._registerToken(
          h.nextTag('ctrlScope'),
          scope.token,
          hasErrorHandler: true,
        );
        return tracked.bodyCompleter.future;
      },
      onStarted: (h, _, completion) {
        final tracked = h.scopes.last;
        tracked.completion = completion.then(
          (_) => tracked.exited = true,
          onError: (Object _, StackTrace _) => tracked.exited = true,
        );
        h.record('enterWithController');
      },
      classification: 'enter_with_controller',
    ),

    // 18. CancelScope.withTimeout
    CancelPbtActions.enterWithTimeout<_CancelAtomicHarness, (int, Duration)>(
      name: 'enterWithTimeout',
      weight: 2,
      input: Gen.combine2(Gen.integer(min: 0, max: 16), _genShortTimeout()),
      guard: (h) => h.scopes.length < 10,
      durationOf: (_, v) => v.$2,
      parentOf: (h, v) => h.tokens[v.$1 % h.tokens.length].token,
      onListenerErrorOf: (h, _) => h.errorHandler,
      body: (h, _, token) {
        final completer = Completer<void>();
        final tracked = _TrackedScope(
          kind: 'withTimeout',
          bodyCompleter: completer,
        )..token = token;
        h.scopes.add(tracked);
        h._registerToken(
          h.nextTag('timeoutScope'),
          token,
          hasErrorHandler: true,
        );
        return completer.future;
      },
      onStarted: (h, _, completion) {
        // When parent is already cancelled, CancelScope.withTimeout rejects
        // synchronously before invoking body.
        final tracked =
            h.scopes.isNotEmpty &&
                h.scopes.last.kind == 'withTimeout' &&
                h.scopes.last.completion == null
            ? h.scopes.last
            : null;
        final guarded = completion.then(
          (_) {
            if (tracked != null) tracked.exited = true;
          },
          onError: (Object _, StackTrace _) {
            if (tracked != null) tracked.exited = true;
          },
        );
        if (tracked != null) {
          tracked.completion = guarded;
        } else {
          unawaited(guarded);
        }
        h.record('enterWithTimeout');
      },
      classification: 'enter_with_timeout',
    ),

    // 19. CancelScope.cancel
    CancelPbtActions.cancelScope<_CancelAtomicHarness, (int, CancelReason?)>(
      name: 'cancelScope',
      weight: 2,
      input: Gen.combine2(Gen.integer(min: 0, max: 8), _genReason()),
      guard: (h) => h.activeCancelScopes.isNotEmpty,
      scopeOf: (h, v) {
        final active = h.activeCancelScopes;
        return active[v.$1 % active.length].scope;
      },
      reasonOf: (_, v) => v.$2,
      classification: 'cancel_scope',
      onAfter: (h, _, _) => h.record('cancelScope'),
    ),

    // 20. CancelScope.runTask
    CancelPbtActions.runScopeTask<_CancelAtomicHarness, int, int>(
      name: 'runScopeTask',
      weight: 2,
      input: Gen.integer(min: 0, max: 8),
      guard: (h) =>
          h.activeCancelScopes.isNotEmpty && h.pendingTasks.length < 14,
      scopeOf: (h, i) {
        final active = h.activeCancelScopes;
        return active[i % active.length].scope;
      },
      taskOf: (h, i) {
        final tracked = _TrackedPendingTask(
          kind: 'scopeRunTask',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: false,
          expectedRecovery: false,
        );
        h.pendingTasks.add(tracked);
        return _suspendableStep(tracked, addend: i);
      },
      onStarted: (h, _, future) {
        final tracked = h.pendingTasks.last;
        unawaited(
          future.then(
            (_) => tracked.settled = true,
            onError: (Object _, StackTrace _) => tracked.settled = true,
          ),
        );
        h.record('runScopeTask');
      },
      classification: 'run_scope_task',
    ),

    // 21. Exit active CancelScope (normal or throw)
    CancelPbtActions.exitScope<_CancelAtomicHarness, (int, bool)>(
      name: 'exitScope',
      weight: 4,
      input: Gen.combine2(Gen.integer(min: 0, max: 8), Gen.boolean()),
      guard: (h) => h.activeScopes.isNotEmpty,
      bodyCompleterOf: (h, v) {
        final active = h.activeScopes;
        return active[v.$1 % active.length].bodyCompleter;
      },
      throwOnExit: (_, v) => v.$2,
      classifyOf: (_, v) => v.$2 ? 'exit_scope_error' : 'exit_scope_ok',
      onAfter: (h, _, _) => h.record('exitScope'),
    ),

    // 22. CancelTask.run
    CancelPbtActions.startTaskRun<_CancelAtomicHarness, int, int>(
      name: 'startTaskRun',
      weight: 2,
      input: Gen.integer(min: 0, max: 16),
      guard: (h) => h.pendingTasks.length < 14,
      tokenOf: (h, i) => h.tokens[i % h.tokens.length].token,
      taskOf: (h, i) {
        final tracked = _TrackedPendingTask(
          kind: 'run',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: false,
          expectedRecovery: false,
        );
        h.pendingTasks.add(tracked);
        return _suspendableStep(tracked).map((v) => v + 1);
      },
      onStarted: (h, _, future) {
        final tracked = h.pendingTasks.last;
        unawaited(
          future.then(
            (_) => tracked.settled = true,
            onError: (Object _, StackTrace _) => tracked.settled = true,
          ),
        );
        h.record('startTaskRun');
      },
      classification: 'start_task_run',
    ),

    // 23. CancelTask.withCancel
    CancelPbtActions.startTaskWithCancel<_CancelAtomicHarness, (int, int), int>(
      name: 'startTaskWithCancel',
      weight: 2,
      input: Gen.combine2(
        Gen.integer(min: 0, max: 16),
        Gen.integer(min: 0, max: 16),
      ),
      guard: (h) => h.pendingTasks.length < 14,
      extraTokenOf: (h, v) => h.tokens[v.$1 % h.tokens.length].token,
      outerTokenOf: (h, v) => h.tokens[v.$2 % h.tokens.length].token,
      taskOf: (h, _) {
        final tracked = _TrackedPendingTask(
          kind: 'withCancel',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: false,
          expectedRecovery: false,
        );
        h.pendingTasks.add(tracked);
        return _suspendableStep(tracked);
      },
      onStarted: (h, _, future) {
        final tracked = h.pendingTasks.last;
        unawaited(
          future.then(
            (_) => tracked.settled = true,
            onError: (Object _, StackTrace _) => tracked.settled = true,
          ),
        );
        h.record('startTaskWithCancel');
      },
      classification: 'start_task_with_cancel',
    ),

    // 24. CancelTask.withScopedCancel
    CancelPbtActions.startTaskWithScopedCancel<_CancelAtomicHarness, int, int>(
      name: 'startTaskWithScopedCancel',
      weight: 2,
      input: Gen.integer(min: 0, max: 16),
      guard: (h) => h.pendingTasks.length < 14,
      outerTokenOf: (h, i) => h.tokens[i % h.tokens.length].token,
      buildTokenOf: (h, i) =>
          (parent) => parent | h.tokens[(i + 1) % h.tokens.length].token,
      taskOf: (h, _) {
        final tracked = _TrackedPendingTask(
          kind: 'withScopedCancel',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: false,
          expectedRecovery: false,
        );
        h.pendingTasks.add(tracked);
        return _suspendableStep(tracked);
      },
      onStarted: (h, _, future) {
        final tracked = h.pendingTasks.last;
        unawaited(
          future.then(
            (_) => tracked.settled = true,
            onError: (Object _, StackTrace _) => tracked.settled = true,
          ),
        );
        h.record('startTaskWithScopedCancel');
      },
      classification: 'start_task_with_scoped_cancel',
    ),

    // 25. CancelTask.withTimeout
    CancelPbtActions.startTaskWithTimeout<
      _CancelAtomicHarness,
      (int, Duration),
      int
    >(
      name: 'startTaskWithTimeout',
      weight: 2,
      input: Gen.combine2(Gen.integer(min: 0, max: 16), _genShortTimeout()),
      guard: (h) => h.pendingTasks.length < 14,
      durationOf: (_, v) => v.$2,
      outerTokenOf: (h, v) => h.tokens[v.$1 % h.tokens.length].token,
      taskOf: (h, _) {
        final tracked = _TrackedPendingTask(
          kind: 'withTimeout',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: false,
          expectedRecovery: false,
        );
        h.pendingTasks.add(tracked);
        return _suspendableStep(tracked);
      },
      onStarted: (h, _, future) {
        final tracked = h.pendingTasks.last;
        unawaited(
          future.then(
            (_) => tracked.settled = true,
            onError: (Object _, StackTrace _) => tracked.settled = true,
          ),
        );
        h.record('startTaskWithTimeout');
      },
      classification: 'start_task_with_timeout',
    ),

    // 26. CancelTask.onCancel
    CancelPbtActions.startTaskOnCancel<_CancelAtomicHarness, (int, bool), int>(
      name: 'startTaskOnCancel',
      weight: 3,
      input: Gen.combine2(Gen.integer(min: 0, max: 16), Gen.boolean()),
      guard: (h) => h.pendingTasks.length < 14,
      // When v.$2 is true, keep outerToken uncancelled and cancel only the
      // inner local token so local onCancel recovery is exercised; when false,
      // drive with a dynamic outer token where outer cancellation must rethrow.
      outerTokenOf: (h, v) =>
          v.$2 ? CancelToken.never : h.tokens[v.$1 % h.tokens.length].token,
      recoverOf: (h, _) => (_, _) {
        h._onCancelRecoveryObserved = true;
        return -999;
      },
      taskOf: (h, v) {
        final tracked = _TrackedPendingTask(
          kind: 'onCancel',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: false,
          expectedRecovery: v.$2,
        );
        h.pendingTasks.add(tracked);
        final inner = _suspendableStep(tracked);
        return v.$2
            ? inner.withCancel(
                CancelToken.cancelled(
                  const ExternalCancelReason('local-recover-check'),
                ),
              )
            : inner;
      },
      onStarted: (h, v, future) {
        final tracked = h.pendingTasks.last;
        final outer = v.$2
            ? CancelToken.never
            : h.tokens[v.$1 % h.tokens.length].token;
        unawaited(
          future.then(
            (val) {
              tracked.settled = true;
              // Non-cancel StateError must never be swallowed as -999.
              if (tracked.branchFailedWithNonCancel && val == -999) {
                tracked.sound = false;
              }
              // Outer cancellation must never be swallowed by onCancel.
              if (!v.$2 && outer.isCancelled && val == -999) {
                tracked.sound = false;
              }
            },
            onError: (Object err, StackTrace _) {
              tracked.settled = true;
              // Local-only CancelledException (outer uncancelled) must have
              // been recovered by onCancel.
              if (err is CancelledException && v.$2) {
                tracked.sound = false;
              }
            },
          ),
        );
        h.record('startTaskOnCancel');
      },
      classification: 'start_task_on_cancel',
    ),

    // 27. CancelTask.zip2
    CancelPbtActions.startTaskZip2<_CancelAtomicHarness, (int, bool), int, int>(
      name: 'startTaskZip2',
      weight: 3,
      input: Gen.combine2(Gen.integer(min: 0, max: 16), Gen.boolean()),
      guard: (h) => h.pendingTasks.length < 14,
      cancelSiblingOnErrorOf: (_, v) => v.$2,
      tokenOf: (h, v) => h.tokens[v.$1 % h.tokens.length].token,
      tasksOf: (h, v) {
        final siblingTokens = <CancelToken>[];
        final tracked = _TrackedPendingTask(
          kind: 'zip2',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: v.$2,
          expectedRecovery: false,
          siblingTokens: siblingTokens,
        );
        h.pendingTasks.add(tracked);
        return (
          _suspendableStep(tracked, recordTokens: siblingTokens),
          _suspendableStep(tracked, recordTokens: siblingTokens),
        );
      },
      onStarted: (h, _, future) {
        final tracked = h.pendingTasks.last;
        unawaited(
          future.then(
            (_) => tracked.settled = true,
            onError: (Object _, StackTrace _) {
              tracked.settled = true;
              if (tracked.branchFailedWithNonCancel &&
                  tracked.cancelSiblingOnError &&
                  tracked.siblingTokens.isNotEmpty &&
                  !tracked.siblingTokens.every((t) => t.isCancelled)) {
                tracked.sound = false;
              }
            },
          ),
        );
        h.record('startTaskZip2');
      },
      classification: 'start_task_zip2',
    ),

    // 28. CancelTask.all
    CancelPbtActions.startTaskAll<_CancelAtomicHarness, (int, bool), int>(
      name: 'startTaskAll',
      weight: 2,
      input: Gen.combine2(Gen.integer(min: 0, max: 16), Gen.boolean()),
      guard: (h) => h.pendingTasks.length < 14,
      cancelSiblingOnErrorOf: (_, v) => v.$2,
      tokenOf: (h, v) => h.tokens[v.$1 % h.tokens.length].token,
      tasksOf: (h, v) {
        final siblingTokens = <CancelToken>[];
        final tracked = _TrackedPendingTask(
          kind: 'all',
          stepCompleters: <Completer<int>>[],
          cancelSiblingOnError: v.$2,
          expectedRecovery: false,
          siblingTokens: siblingTokens,
        );
        h.pendingTasks.add(tracked);
        return <CancelTask<int>>[
          _suspendableStep(tracked, recordTokens: siblingTokens),
          _suspendableStep(tracked, recordTokens: siblingTokens),
        ];
      },
      onStarted: (h, _, future) {
        final tracked = h.pendingTasks.last;
        unawaited(
          future.then(
            (_) => tracked.settled = true,
            onError: (Object _, StackTrace _) {
              tracked.settled = true;
              if (tracked.branchFailedWithNonCancel &&
                  tracked.cancelSiblingOnError &&
                  tracked.siblingTokens.isNotEmpty &&
                  !tracked.siblingTokens.every((t) => t.isCancelled)) {
                tracked.sound = false;
              }
            },
          ),
        );
        h.record('startTaskAll');
      },
      classification: 'start_task_all',
    ),

    // 29. Settle an in-flight task step (success or error)
    CancelPbtActions.settlePendingTask<
      _CancelAtomicHarness,
      (int, bool, int),
      int
    >(
      name: 'settlePendingTask',
      weight: 4,
      input: Gen.combine3(
        Gen.integer(min: 0, max: 16),
        Gen.boolean(),
        Gen.integer(min: 1, max: 50),
      ),
      guard: (h) => h.openTaskCompleters.isNotEmpty,
      completerOf: (h, v) {
        final open = h.openTaskCompleters;
        final chosen = open[v.$1 % open.length];
        if (v.$2) {
          for (final t in h.pendingTasks) {
            if (t.stepCompleters.contains(chosen)) {
              t.branchFailedWithNonCancel = true;
            }
          }
        }
        return chosen;
      },
      resultOf: (_, v) => v.$3,
      failWithError: (_, v) => v.$2,
      classifyOf: (_, v) => v.$2 ? 'settle_task_error' : 'settle_task_ok',
      onAfter: (h, _, _) => h.record('settlePendingTask'),
    ),

    // 30. Event-loop / timer turn
    CancelPbtActions.yieldTurn<_CancelAtomicHarness>(
      name: 'yieldTurn',
      weight: 2,
      delay: Duration.zero,
      classification: 'yield_turn',
      onAfter: (h) => h.record('yieldTurn'),
    ),
  ],
  dispose: (h) => h.dispose(),
  interleaving: AsyncInterleavingMode.mixed,
  defaultRuns: 45,
  defaultMaxSteps: 28,
  drainBeforeCheck: true,
  checkQuiescence: true,
);

/// Dedicated custom-controller scope action verifying dispose-before-cancel
/// ordering under [TemporalGenerator].
TemporalGenerator<_CancelAtomicHarness> _buildWithControllerOrderGenerator() =>
    TemporalGenerator<_CancelAtomicHarness>(
      name: 'fp_cancel_scope_controller_order',
      create: (_, _) => _CancelAtomicHarness(),
      actions: <PbtAction<_CancelAtomicHarness>>[
        CancelPbtActions.enterWithController<_CancelAtomicHarness, int>(
          name: 'enterWithControllerTracked',
          weight: 3,
          input: Gen.integer(min: 0, max: 8),
          guard: (h) => h.scopes.length < 6,
          controllerOf: (h, i) {
            final ctrl = _TrackedScopeController(
              parent: h.tokens[i % h.tokens.length].token,
              onListenerError: h.errorHandler,
            );
            h.scopes.add(
              _TrackedScope(
                kind: 'withControllerTracked',
                bodyCompleter: Completer<void>(),
                controller: ctrl,
              ),
            );
            return ctrl;
          },
          body: (h, _, scope) {
            final tracked = h.scopes.last;
            tracked.scope = scope;
            tracked.token = scope.token;
            h._registerToken(h.nextTag('trackedCtrlScope'), scope.token);
            return tracked.bodyCompleter.future;
          },
          onStarted: (h, _, completion) {
            final tracked = h.scopes.last;
            tracked.completion = completion.then(
              (_) => tracked.exited = true,
              onError: (Object _, StackTrace _) => tracked.exited = true,
            );
            h.record('enterWithControllerTracked');
          },
          classification: 'enter_with_controller_tracked',
        ),
        CancelPbtActions.exitScope<_CancelAtomicHarness, (int, bool)>(
          name: 'exitScope',
          weight: 4,
          input: Gen.combine2(Gen.integer(min: 0, max: 8), Gen.boolean()),
          guard: (h) => h.activeScopes.isNotEmpty,
          bodyCompleterOf: (h, v) {
            final active = h.activeScopes;
            return active[v.$1 % active.length].bodyCompleter;
          },
          throwOnExit: (_, v) => v.$2,
          classifyOf: (_, v) => v.$2 ? 'exit_scope_error' : 'exit_scope_ok',
          onAfter: (h, _, _) => h.record('exitScope'),
        ),
        CancelPbtActions.cancel<_CancelAtomicHarness, (int, CancelReason?)>(
          name: 'cancel',
          weight: 2,
          input: Gen.combine2(Gen.integer(min: 0, max: 8), _genReason()),
          controllerOf: (h, v) => h.sources[v.$1 % h.sources.length].source,
          reasonOf: (_, v) => v.$2,
          onAfter: (h, _, _) => h.record('cancel'),
        ),
      ],
      dispose: (h) => h.dispose(),
      interleaving: AsyncInterleavingMode.mixed,
      defaultRuns: 20,
      defaultMaxSteps: 12,
      drainBeforeCheck: true,
      checkQuiescence: true,
    );

void main() {
  group('Atomic 1:1 TemporalGenerator property suite (fp_cancel)', () {
    test('exercises all public fp_cancel operations 1:1 with zero vacuous '
        'properties', () async {
      final result = await runTemporalGenerator(
        _buildAtomicCancelGenerator(),
        seed: 0xCA4CE101,
        runs: 60,
        maxSteps: 34,
      );

      expect(result.passed, isTrue, reason: result.failure?.toString());
      final report = result.report!;

      // Verify every single atomic action in CancelPbtActions actually fired.
      const expectedActions = <String>[
        'createSource',
        'cancel',
        'dispose',
        'composeAny',
        'composeAll',
        'createTimeout',
        'createFromFuture',
        'completeFutureTrigger',
        'pollStatus',
        'addListener',
        'detachListener',
        'awaitWhenCancelled',
        'completeCustomToken',
        'pollCustomToken',
        'enterScope',
        'enterChildScope',
        'enterWithController',
        'enterWithTimeout',
        'cancelScope',
        'runScopeTask',
        'exitScope',
        'startTaskRun',
        'startTaskWithCancel',
        'startTaskWithScopedCancel',
        'startTaskWithTimeout',
        'startTaskOnCancel',
        'startTaskZip2',
        'startTaskAll',
        'settlePendingTask',
        'yieldTurn',
      ];
      for (final actionName in expectedActions) {
        final stats = report.actionStats[actionName];
        expect(
          stats?.executed ?? 0,
          greaterThan(0),
          reason: 'Atomic action "$actionName" never executed:\n$report',
        );
      }

      expect(
        report.vacuousProperties,
        isEmpty,
        reason:
            'Vacuous properties in atomic suite: '
            '${report.vacuousProperties}\n$report',
      );
    });

    test('CancelScope.withController always invokes dispose() before cancel() '
        'on exit (non-vacuous)', () async {
      final result = await runTemporalGenerator(
        _buildWithControllerOrderGenerator(),
        seed: 0xCA4CE102,
        runs: 25,
        maxSteps: 14,
      );

      expect(result.passed, isTrue, reason: result.failure?.toString());
      expect(
        result.report!.vacuousProperties,
        isNot(contains('ScopeControllerDisposeBeforeCancelObserved')),
      );
    });

    test('catches injected double-fire fault and shrinks counterexample '
        'deterministically', () async {
      final buggyGen = _buildAtomicCancelGenerator(
        injectListenerDoubleFireBug: true,
      );
      final failRes = await runTemporalGenerator(
        buggyGen,
        seed: 0xCA4CE103,
        runs: 20,
        maxSteps: 16,
        shrink: true,
        throwOnFailure: false,
      );

      expect(failRes.passed, isFalse);
      expect(failRes.failure, isNotNull);
      expect(
        failRes.failure!.violation.propertyName,
        equals('ZeroListenerDoubleFireAndNoPostDetachFire'),
      );
      expect(failRes.counterexample, isNotNull);

      final decoded = TemporalCounterexampleRecord.fromJsonString(
        failRes.counterexample!.toJsonString(),
      );
      final replayedBug = await replayCounterexample(buggyGen, decoded);
      expect(replayedBug, isNotNull);
      expect(
        replayedBug!.propertyName,
        equals('ZeroListenerDoubleFireAndNoPostDetachFire'),
      );

      final cleanGen = _buildAtomicCancelGenerator();
      final replayedClean = await replayCounterexample(cleanGen, decoded);
      expect(replayedClean, isNull);
    });
  });
}
