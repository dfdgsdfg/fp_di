import 'package:temporal_prop_core/contract.dart';

import '../../contract.dart';
import 'scope_temporal_event.dart';

/// 3-channel [TemporalSnapshot] specialization for `Scope` timelines.
///
/// {@category Observation}
typedef DiTemporalSnapshot =
    TemporalSnapshot<ScopeState, DiException, ScopeTemporalEvent, Never, Never>;

/// Immutable algebraic [TemporalSpec] specialization for `Scope` lifecycles.
///
/// {@category Observation}
typedef DiTemporalSpec =
    TemporalSpec<ScopeState, DiException, ScopeTemporalEvent, Never, Never>;

/// Capability interface for DI hosts exposing a governing [temporalSpec].
///
/// Core DI classes do not read [temporalSpec]; unreferenced getters are
/// eliminated by release AOT tree-shaking when read only in tests or asserts.
///
/// {@category Observation}
abstract interface class DiTemporalSpecifiable {
  /// Governing temporal specification for this DI host, or `null`.
  DiTemporalSpec? get temporalSpec;
}

/// Types-only constructor namespace for DI [DiTemporalSpec] contracts.
///
/// {@category Observation}
abstract final class DiTemporalSpecs {
  /// Creates an empty [DiTemporalSpec] with no properties.
  static DiTemporalSpec empty({String? debugLabel, int? maxTraceHistory}) =>
      DiTemporalSpec.empty(
        debugLabel: debugLabel,
        maxTraceHistory: maxTraceHistory,
      );

  /// Combines [specs] in order, rejecting duplicate property names.
  static DiTemporalSpec all(
    Iterable<DiTemporalSpec> specs, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.all(
    specs,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety-invariant [DiTemporalSpec] (`always(when => holds)`).
  static DiTemporalSpec invariant(
    String name, {
    bool Function(DiTemporalSnapshot s)? when,
    required bool Function(DiTemporalSnapshot s) holds,
    String? whenLabel,
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.invariant(
    name,
    when: when,
    holds: holds,
    whenLabel: whenLabel,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety [DiTemporalSpec] asserting [forbidden] never holds.
  static DiTemporalSpec never(
    String name,
    bool Function(DiTemporalSnapshot s) forbidden, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.never(
    name,
    forbidden,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a transition [DiTemporalSpec] over `(prev, next)` [ScopeState]s.
  static DiTemporalSpec transition(
    String name,
    bool Function(ScopeState prev, ScopeState next, DiTemporalSnapshot snapshot)
    holds, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.transition(
    name,
    holds,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a Quint-style `always(expr)` [DiTemporalSpec] with ptLTL helpers.
  static DiTemporalSpec always(
    String name,
    TemporalExpr<DiTemporalSnapshot> Function(
      TemporalFormulaScope<DiTemporalSnapshot> t,
    )
    build, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.always(
    name,
    build,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a liveness response [DiTemporalSpec] (`trigger ~> target`).
  static DiTemporalSpec leadsTo(
    String name, {
    required bool Function(DiTemporalSnapshot s) trigger,
    required bool Function(DiTemporalSnapshot s) target,
    String? triggerLabel,
    String? targetLabel,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.leadsTo(
    name,
    trigger: trigger,
    target: target,
    triggerLabel: triggerLabel,
    targetLabel: targetLabel,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an eventuality [DiTemporalSpec] (`eventually(target)`).
  static DiTemporalSpec eventually(
    String name,
    bool Function(DiTemporalSnapshot s) target, {
    String? label,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.eventually(
    name,
    target,
    label: label,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Canonical lifecycle safety and liveness specification for a `Scope`.
  static DiTemporalSpec lifecycle({
    int? disposalWithinSteps,
    Duration? disposalWithin,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => DiTemporalSpec.all(
    [
      always(
        'disposalMonotonic',
        (t) => t
            .once((s) => s.state?.phase == ScopePhase.disposed, label: 'dead')
            .implies(
              t.prop(
                (s) => s.state?.phase == ScopePhase.disposed,
                label: 'staysDisposed',
              ),
            ),
      ),
      invariant(
        'noActivationAfterDisposed',
        when: (s) => s.state?.phase == ScopePhase.disposed,
        holds: (s) =>
            s.state!.childStates.isEmpty &&
            !_hasActiveOrActivatingInTree(s.state!),
        whenLabel: 'isDisposed',
        label: 'noActiveNodesOrChildren',
      ),
      transition(
        'commitsMonotonic',
        (prev, next, _) => _commitsMonotonicInTree(prev, next),
      ),
      leadsTo(
        'disposalEventuallyCompletes',
        trigger: (s) =>
            s.event is ScopeDisposalRequested ||
            s.state?.phase == ScopePhase.disposeRequested,
        target: (s) => s.state?.phase == ScopePhase.disposed,
        triggerLabel: 'disposalRequested',
        targetLabel: 'disposed',
        withinSteps: disposalWithinSteps,
        within: disposalWithin,
        allowDispose: allowDispose,
      ),
      always('holdsCloseBeforeDisposed', (t) {
        final holdOpen = t.since(
          t.prop((x) {
            final event = x.event;
            return !(event is ScopeHoldClosed && event.openHoldCount == 0);
          }, label: 'notHoldClosedAtZero'),
          t.prop((x) => x.event is ScopeHoldOpened, label: 'holdOpened'),
        );
        final ignored = t.once(
          (x) =>
              x.event == const ScopeDisposalRequested(true) ||
              x.notification is IgnoredHoldsException,
          label: 'disposalIgnoredHolds',
        );
        final disposed = t.prop(
          (x) => x.event is ScopeDisposed,
          label: 'scopeDisposed',
        );
        return disposed.and(ignored.not()).implies(holdOpen.not());
      }),
    ],
    debugLabel: debugLabel ?? 'fpDiLifecycleSpec',
    maxTraceHistory: maxTraceHistory,
  );

  /// Asserts that whenever [dependentKey] is active, [publisherKey] is active
  /// or deactivating (a publisher retains its value until dependents finish
  /// releasing).
  static DiTemporalSpec nodeActiveRequiresKey(
    IdentityKey dependentKey,
    IdentityKey publisherKey, {
    bool includeChildren = false,
    String? name,
    String? debugLabel,
  }) => invariant(
    name ?? 'nodeActiveRequiresKey($dependentKey->$publisherKey)',
    holds: (s) {
      final scope = s.state;
      if (scope == null) return true;
      var dependentActive = false;
      var publisherAlive = false;
      void visit(ScopeState current) {
        for (final node in current.nodeStates) {
          if (node.phase == NodePhase.active && node.key == dependentKey) {
            dependentActive = true;
          }
          if ((node.phase == NodePhase.active ||
                  node.phase == NodePhase.deactivating) &&
              node.key == publisherKey) {
            publisherAlive = true;
          }
        }
        if (includeChildren) {
          current.childStates.forEach(visit);
        }
      }

      visit(scope);
      return !dependentActive || publisherAlive;
    },
    debugLabel: debugLabel,
  );

  /// Asserts that [leftKey] and [rightKey] are never active simultaneously.
  static DiTemporalSpec nodesMutuallyExclusive(
    IdentityKey leftKey,
    IdentityKey rightKey, {
    bool includeChildren = false,
    String? name,
    String? debugLabel,
  }) => never(name ?? 'nodesMutuallyExclusive($leftKey,$rightKey)', (s) {
    final scope = s.state;
    if (scope == null) return false;
    var leftActive = false;
    var rightActive = false;
    void visit(ScopeState current) {
      for (final node in current.nodeStates) {
        if (node.phase == NodePhase.active) {
          if (node.key == leftKey) leftActive = true;
          if (node.key == rightKey) rightActive = true;
        }
      }
      if (includeChildren) {
        current.childStates.forEach(visit);
      }
    }

    visit(scope);
    return leftActive && rightActive;
  }, debugLabel: debugLabel);

  /// Asserts that a node publishing [key] eventually reaches
  /// [NodePhase.active].
  static DiTemporalSpec nodeEventuallyActive(
    IdentityKey key, {
    bool includeChildren = false,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? name,
    String? debugLabel,
  }) => eventually(
    name ?? 'nodeEventuallyActive($key)',
    (s) {
      final scope = s.state;
      if (scope == null) return false;
      bool hasActive(ScopeState current) {
        for (final node in current.nodeStates) {
          if (node.key == key && node.phase == NodePhase.active) {
            return true;
          }
        }
        if (includeChildren) {
          for (final child in current.childStates) {
            if (hasActive(child)) return true;
          }
        }
        return false;
      }

      return hasActive(scope);
    },
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
  );

  /// Asserts that the scope eventually reaches [ScopePhase.disposed].
  static DiTemporalSpec scopeEventuallyDisposed({
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? name,
    String? debugLabel,
  }) => eventually(
    name ?? 'scopeEventuallyDisposed',
    (s) => s.state?.phase == ScopePhase.disposed,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
  );
}

/// Contravariant 5-channel lifting extensions on [DiTemporalSpec].
///
/// {@category Observation}
extension DiTemporalSpecLift on DiTemporalSpec {
  /// Lifts this 3-channel DI spec onto a 5-channel host spec
  /// (`ViewModel` or `StateMachine`).
  TemporalSpec<S2, N2, E2, ExtE2, ExtN2> liftTo<S2, N2, E2, ExtE2, ExtN2>({
    ScopeState? Function(S2 state)? state,
    DiException? Function(N2 notification)? notification,
    ScopeTemporalEvent? Function(E2 event)? event,
    String? debugLabel,
  }) => contramap<S2, N2, E2, ExtE2, ExtN2>(
    state: state,
    notification: notification,
    event: event,
    debugLabel: debugLabel,
  );
}

bool _hasActiveOrActivatingInTree(ScopeState scope) {
  for (final node in scope.nodeStates) {
    if (node.phase == NodePhase.active || node.phase == NodePhase.activating) {
      return true;
    }
  }
  for (final child in scope.childStates) {
    if (_hasActiveOrActivatingInTree(child)) return true;
  }
  return false;
}

bool _commitsMonotonicInTree(ScopeState prev, ScopeState next) {
  final prevCommits = <int, int>{};
  void collectPrev(ScopeState scope) {
    for (final node in scope.nodeStates) {
      prevCommits[node.id] = node.commits;
    }
    scope.childStates.forEach(collectPrev);
  }

  collectPrev(prev);
  bool checkNext(ScopeState scope) {
    for (final node in scope.nodeStates) {
      final earlier = prevCommits[node.id];
      if (earlier != null && node.commits < earlier) {
        return false;
      }
    }
    for (final child in scope.childStates) {
      if (!checkNext(child)) return false;
    }
    return true;
  }

  return checkNext(next);
}
