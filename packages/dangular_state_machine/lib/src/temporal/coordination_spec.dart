import 'package:temporal_prop_core/contract.dart'
    show TemporalSnapshot, TemporalSpec;

import '../cancel/contract.dart';
import '../coordination/contract.dart';
import '../machine/contract.dart';

/// Pure coordination trace event emitted through `attachCoordinationTap` and
/// consumed by [CoordinationTraceState] and [buildCoordinationTemporalSpec].
sealed class CoordinationTraceEvent {
  /// Creates a [CoordinationTraceEvent].
  const CoordinationTraceEvent(this.runId);

  /// Monotonic identifier of the originating command or plan run.
  final int runId;
}

/// Emitted when a run enters `WaitingBarriers` before acquiring its lane.
final class CoordinationRunWaiting extends CoordinationTraceEvent {
  /// Creates a [CoordinationRunWaiting] event.
  const CoordinationRunWaiting({
    required int runId,
    required this.ancestorRunIds,
    required this.lane,
    required this.waitOnRunIds,
    required this.waitOnGroups,
  }) : super(runId);

  /// Active enclosing plan run IDs for ancestor transparency.
  final Set<int> ancestorRunIds;

  /// Destination execution lane, if any.
  final CommandLane? lane;

  /// Snapshotted run IDs that must finish `after()` before start.
  final Set<int> waitOnRunIds;

  /// Snapshotted cancel groups awaited at admission.
  final Set<CancelGroup> waitOnGroups;
}

/// Emitted when a run acquires ownership of [lane].
final class CoordinationLaneAcquired extends CoordinationTraceEvent {
  /// Creates a [CoordinationLaneAcquired] event.
  const CoordinationLaneAcquired({
    required int runId,
    required this.lane,
    required this.ancestorRunIds,
  }) : super(runId);

  /// Execution lane acquired by this run.
  final CommandLane lane;

  /// Active enclosing plan run IDs.
  final Set<int> ancestorRunIds;
}

/// Emitted immediately before a run enters command or plan execution.
final class CoordinationRunStarted extends CoordinationTraceEvent {
  /// Creates a [CoordinationRunStarted] event.
  const CoordinationRunStarted({
    required int runId,
    required this.event,
    required this.lane,
    required this.ancestorRunIds,
    required this.replacedRunIds,
    required this.inEnsureCleanup,
  }) : super(runId);

  /// Event payload associated with this run.
  final Object? event;

  /// Execution lane associated with this run, if any.
  final CommandLane? lane;

  /// Active enclosing plan run IDs.
  final Set<int> ancestorRunIds;

  /// Run IDs cancelled and awaited via `cancelAndAwaitGroups`.
  final Set<int> replacedRunIds;

  /// Whether this run executes inside an `ensure` cleanup window.
  final bool inEnsureCleanup;
}

/// Emitted once a run's `after()` or `ensure` cleanup finishes settling.
final class CoordinationRunAfterCompleted extends CoordinationTraceEvent {
  /// Creates a [CoordinationRunAfterCompleted] event.
  const CoordinationRunAfterCompleted({required int runId, required this.lane})
    : super(runId);

  /// Execution lane associated with this run, if any.
  final CommandLane? lane;
}

/// Emitted when a `CommandPlan.ensure` cleanup window begins.
final class CoordinationEnsureStarted extends CoordinationTraceEvent {
  /// Creates a [CoordinationEnsureStarted] event.
  const CoordinationEnsureStarted({required int runId, required this.lane})
    : super(runId);

  /// Execution lane associated with the plan run, if any.
  final CommandLane? lane;
}

/// Emitted when a `CommandPlan.ensure` cleanup window finishes.
final class CoordinationEnsureCompleted extends CoordinationTraceEvent {
  /// Creates a [CoordinationEnsureCompleted] event.
  const CoordinationEnsureCompleted({required int runId, required this.lane})
    : super(runId);

  /// Execution lane associated with the plan run, if any.
  final CommandLane? lane;
}

/// Emitted when a run releases ownership of [lane].
final class CoordinationLaneReleased extends CoordinationTraceEvent {
  /// Creates a [CoordinationLaneReleased] event.
  const CoordinationLaneReleased({required int runId, required this.lane})
    : super(runId);

  /// Execution lane released by this run.
  final CommandLane lane;
}

/// Emitted when `LaneQueueBehavior.replaceQueued` evicts a queued waiter on
/// [lane].
final class CoordinationLaneQueueReplaced extends CoordinationTraceEvent {
  /// Creates a [CoordinationLaneQueueReplaced] event.
  const CoordinationLaneQueueReplaced({
    required int runId,
    required this.replacedRunId,
    required this.lane,
    required this.replacedInEnsureCleanup,
  }) : super(runId);

  /// Run ID of the evicted waiter.
  final int replacedRunId;

  /// Command lane whose queue held the evicted waiter.
  final CommandLane lane;

  /// Whether the evicted waiter belonged to an `ensure` cleanup window.
  final bool replacedInEnsureCleanup;
}

/// Emitted when a `CommandPlan` executes a step node.
final class CoordinationPlanStepStarted extends CoordinationTraceEvent {
  /// Creates a [CoordinationPlanStepStarted] event.
  const CoordinationPlanStepStarted({
    required int runId,
    required this.stepKind,
    required this.stepIndex,
  }) : super(runId);

  /// Node kind (`dispatch`, `when`, `branch`, `guard`, or `awaitEffect`).
  final String stepKind;

  /// Monotonic per-run step sequence number.
  final int stepIndex;
}

/// Emitted when a `CommandPlan.recover` fallback begins after a domain failure.
final class CoordinationRecoverStarted extends CoordinationTraceEvent {
  /// Creates a [CoordinationRecoverStarted] event.
  const CoordinationRecoverStarted({required int runId}) : super(runId);
}

/// Emitted when a `CommandPlan` aborts with `dropped`, `cancelled`, or
/// `failed`.
final class CoordinationPlanAborted extends CoordinationTraceEvent {
  /// Creates a [CoordinationPlanAborted] event.
  const CoordinationPlanAborted({required int runId, required this.outcome})
    : super(runId);

  /// Terminal non-completed outcome name (`dropped`, `cancelled`, or `failed`).
  final String outcome;
}

/// Emitted when an event enters machine or plan dispatch tracking.
final class CoordinationEventDispatched extends CoordinationTraceEvent {
  /// Creates a [CoordinationEventDispatched] event.
  const CoordinationEventDispatched({required int runId, required this.event})
    : super(runId);

  /// Originally dispatched event payload.
  final Object? event;
}

/// Emitted when a dispatched event enters command or plan execution.
final class CoordinationEventStarted extends CoordinationTraceEvent {
  /// Creates a [CoordinationEventStarted] event.
  const CoordinationEventStarted({required int runId}) : super(runId);
}

/// Emitted when a dispatched event settles without starting execution.
final class CoordinationEventUnstartedSettled extends CoordinationTraceEvent {
  /// Creates a [CoordinationEventUnstartedSettled] event.
  const CoordinationEventUnstartedSettled({
    required int runId,
    required this.reason,
  }) : super(runId);

  /// Classification of why the event settled before starting execution.
  final UnstartedEventReason reason;
}

/// Emitted when the host state machine finishes disposal teardown so
/// `event_conservation` can assert no dispatched event leaked unsettled.
final class CoordinationMachineDisposed extends CoordinationTraceEvent {
  /// Creates a [CoordinationMachineDisposed] event.
  const CoordinationMachineDisposed() : super(0);
}

/// Immutable state folded from [CoordinationTraceEvent] values for temporal
/// invariant checking.
final class CoordinationTraceState {
  /// Creates a [CoordinationTraceState].
  const CoordinationTraceState({
    this.laneHolders = const <CommandLane, int>{},
    this.pendingBarrierDeps = const <int, Set<int>>{},
    this.afterCompletedRuns = const <int>{},
    this.startedRunIds = const <int>{},
    this.activeEnsureDepth = const <int, int>{},
    this.abortedOutcomes = const <int, String>{},
    this.cancelledRuns = const <int>{},
    this.laneMutualExclusionViolated = false,
    this.afterBarrierViolated = false,
    this.cleanupBeforeStartViolated = false,
    this.planTailSafetyViolated = false,
    this.absorbingCancellationViolated = false,
    this.ensureBeforeReplacementViolated = false,
    this.laneQueueReplacementViolated = false,
    this.pendingDispatchedEvents = const <int>{},
    this.startedDispatchedEvents = const <int>{},
    this.unstartedSettledEvents = const <int>{},
    this.eventConservationViolated = false,
  });

  /// Empty initial coordination trace state.
  static const empty = CoordinationTraceState();

  /// Active non-ancestor owner run ID for each held lane.
  final Map<CommandLane, int> laneHolders;

  /// Snapshotted barrier dependencies per waiting run ID.
  final Map<int, Set<int>> pendingBarrierDeps;

  /// Run IDs whose `after()` / `ensure` settlement has completed.
  final Set<int> afterCompletedRuns;

  /// Run IDs that have entered command or plan execution.
  final Set<int> startedRunIds;

  /// Nesting depth of active `ensure` cleanup windows per run ID.
  final Map<int, int> activeEnsureDepth;

  /// Non-completed terminal outcomes recorded per aborted plan run ID.
  final Map<int, String> abortedOutcomes;

  /// Plan run IDs that transitioned to `cancelled`.
  final Set<int> cancelledRuns;

  /// Whether two non-ancestor runs held the same lane concurrently.
  final bool laneMutualExclusionViolated;

  /// Whether a run started before an `after*` dependency completed `after()`.
  final bool afterBarrierViolated;

  /// Whether a replacement started before a target completed `after()`.
  final bool cleanupBeforeStartViolated;

  /// Whether a sequential plan step executed after `planAborted` outside
  /// `ensure`.
  final bool planTailSafetyViolated;

  /// Whether a `recover` fallback ran after `cancelled`.
  final bool absorbingCancellationViolated;

  /// Whether a replacement started while a target's `ensure` remained active.
  final bool ensureBeforeReplacementViolated;

  /// Whether `LaneQueueBehavior.replaceQueued` evicted an active holder, an
  /// already-started run, or an `ensure` cleanup waiter.
  final bool laneQueueReplacementViolated;

  /// Dispatched event IDs that have neither started nor settled unstarted yet.
  final Set<int> pendingDispatchedEvents;

  /// Dispatched event IDs that entered command or plan execution.
  final Set<int> startedDispatchedEvents;

  /// Dispatched event IDs that settled without starting execution.
  final Set<int> unstartedSettledEvents;

  /// Whether a dispatched event overlapped started/unstarted states or fired
  /// duplicate dispatch/start/unstarted transitions.
  final bool eventConservationViolated;

  /// Returns the next immutable [CoordinationTraceState] after applying
  /// [event].
  CoordinationTraceState apply(CoordinationTraceEvent event) {
    switch (event) {
      case CoordinationRunWaiting(:final runId, :final waitOnRunIds):
        if (waitOnRunIds.isEmpty) return this;
        final nextDeps = Map<int, Set<int>>.of(pendingBarrierDeps);
        nextDeps[runId] = Set<int>.unmodifiable(waitOnRunIds);
        return _copy(
          pendingBarrierDeps: Map<int, Set<int>>.unmodifiable(nextDeps),
        );

      case CoordinationLaneAcquired(
        :final runId,
        :final lane,
        :final ancestorRunIds,
      ):
        final holder = laneHolders[lane];
        final violated =
            holder != null &&
            holder != runId &&
            !ancestorRunIds.contains(holder);
        final nextHolders = Map<CommandLane, int>.of(laneHolders);
        nextHolders[lane] = runId;
        return _copy(
          laneHolders: Map<CommandLane, int>.unmodifiable(nextHolders),
          laneMutualExclusionViolated: laneMutualExclusionViolated || violated,
        );

      case CoordinationRunStarted(:final runId, :final replacedRunIds):
        final deps = pendingBarrierDeps[runId];
        var nextAfterViolated = afterBarrierViolated;
        if (deps != null) {
          for (final dep in deps) {
            if (!afterCompletedRuns.contains(dep)) {
              nextAfterViolated = true;
              break;
            }
          }
        }
        var nextCleanupViolated = cleanupBeforeStartViolated;
        var nextEnsureViolated = ensureBeforeReplacementViolated;
        for (final oldId in replacedRunIds) {
          if (!afterCompletedRuns.contains(oldId)) {
            nextCleanupViolated = true;
          }
          if ((activeEnsureDepth[oldId] ?? 0) > 0) {
            nextEnsureViolated = true;
          }
        }
        final nextDeps = deps == null
            ? pendingBarrierDeps
            : (Map<int, Set<int>>.of(pendingBarrierDeps)..remove(runId));
        final nextStartedRuns = startedRunIds.contains(runId)
            ? startedRunIds
            : Set<int>.unmodifiable(Set<int>.of(startedRunIds)..add(runId));
        return _copy(
          pendingBarrierDeps: deps == null
              ? pendingBarrierDeps
              : Map<int, Set<int>>.unmodifiable(nextDeps),
          startedRunIds: nextStartedRuns,
          afterBarrierViolated: nextAfterViolated,
          cleanupBeforeStartViolated: nextCleanupViolated,
          ensureBeforeReplacementViolated: nextEnsureViolated,
        );

      case CoordinationRunAfterCompleted(:final runId):
        if (afterCompletedRuns.contains(runId)) return this;
        final nextCompleted = Set<int>.of(afterCompletedRuns)..add(runId);
        return _copy(afterCompletedRuns: Set<int>.unmodifiable(nextCompleted));

      case CoordinationEnsureStarted(:final runId):
        final nextDepth = Map<int, int>.of(activeEnsureDepth);
        nextDepth[runId] = (nextDepth[runId] ?? 0) + 1;
        return _copy(activeEnsureDepth: Map<int, int>.unmodifiable(nextDepth));

      case CoordinationEnsureCompleted(:final runId):
        final current = activeEnsureDepth[runId] ?? 0;
        final nextDepth = Map<int, int>.of(activeEnsureDepth);
        if (current <= 1) {
          nextDepth.remove(runId);
        } else {
          nextDepth[runId] = current - 1;
        }
        return _copy(activeEnsureDepth: Map<int, int>.unmodifiable(nextDepth));

      case CoordinationLaneReleased(:final runId, :final lane):
        if (laneHolders[lane] != runId) return this;
        final nextHolders = Map<CommandLane, int>.of(laneHolders)..remove(lane);
        return _copy(
          laneHolders: Map<CommandLane, int>.unmodifiable(nextHolders),
        );

      case CoordinationLaneQueueReplaced(
        :final replacedRunId,
        :final lane,
        :final replacedInEnsureCleanup,
      ):
        final violated =
            laneHolders[lane] == replacedRunId ||
            startedRunIds.contains(replacedRunId) ||
            replacedInEnsureCleanup;
        if (!violated || laneQueueReplacementViolated) return this;
        return _copy(laneQueueReplacementViolated: true);

      case CoordinationPlanStepStarted(:final runId):
        final violated =
            abortedOutcomes.containsKey(runId) &&
            (activeEnsureDepth[runId] ?? 0) == 0;
        if (!violated) return this;
        return _copy(planTailSafetyViolated: true);

      case CoordinationRecoverStarted(:final runId):
        if (!cancelledRuns.contains(runId) ||
            (activeEnsureDepth[runId] ?? 0) > 0) {
          return this;
        }
        return _copy(absorbingCancellationViolated: true);

      case CoordinationPlanAborted(:final runId, :final outcome):
        final nextAborted = Map<int, String>.of(abortedOutcomes);
        nextAborted[runId] = outcome;
        final nextCancelled = outcome == 'cancelled'
            ? Set<int>.unmodifiable(Set<int>.of(cancelledRuns)..add(runId))
            : cancelledRuns;
        return _copy(
          abortedOutcomes: Map<int, String>.unmodifiable(nextAborted),
          cancelledRuns: nextCancelled,
        );

      case CoordinationEventDispatched(:final runId):
        final duplicate =
            pendingDispatchedEvents.contains(runId) ||
            startedDispatchedEvents.contains(runId) ||
            unstartedSettledEvents.contains(runId);
        final nextPending = Set<int>.of(pendingDispatchedEvents)..add(runId);
        return _copy(
          pendingDispatchedEvents: Set<int>.unmodifiable(nextPending),
          eventConservationViolated: eventConservationViolated || duplicate,
        );

      case CoordinationEventStarted(:final runId):
        final violated =
            unstartedSettledEvents.contains(runId) ||
            startedDispatchedEvents.contains(runId);
        final nextPending = pendingDispatchedEvents.contains(runId)
            ? Set<int>.unmodifiable(
                Set<int>.of(pendingDispatchedEvents)..remove(runId),
              )
            : pendingDispatchedEvents;
        final nextStarted = Set<int>.of(startedDispatchedEvents)..add(runId);
        return _copy(
          pendingDispatchedEvents: nextPending,
          startedDispatchedEvents: Set<int>.unmodifiable(nextStarted),
          eventConservationViolated: eventConservationViolated || violated,
        );

      case CoordinationEventUnstartedSettled(:final runId):
        final violated =
            startedDispatchedEvents.contains(runId) ||
            unstartedSettledEvents.contains(runId);
        final nextPending = pendingDispatchedEvents.contains(runId)
            ? Set<int>.unmodifiable(
                Set<int>.of(pendingDispatchedEvents)..remove(runId),
              )
            : pendingDispatchedEvents;
        final nextUnstarted = Set<int>.of(unstartedSettledEvents)..add(runId);
        return _copy(
          pendingDispatchedEvents: nextPending,
          unstartedSettledEvents: Set<int>.unmodifiable(nextUnstarted),
          eventConservationViolated: eventConservationViolated || violated,
        );

      case CoordinationMachineDisposed():
        return _copy(
          eventConservationViolated:
              eventConservationViolated || pendingDispatchedEvents.isNotEmpty,
        );
    }
  }

  CoordinationTraceState _copy({
    Map<CommandLane, int>? laneHolders,
    Map<int, Set<int>>? pendingBarrierDeps,
    Set<int>? afterCompletedRuns,
    Set<int>? startedRunIds,
    Map<int, int>? activeEnsureDepth,
    Map<int, String>? abortedOutcomes,
    Set<int>? cancelledRuns,
    bool? laneMutualExclusionViolated,
    bool? afterBarrierViolated,
    bool? cleanupBeforeStartViolated,
    bool? planTailSafetyViolated,
    bool? absorbingCancellationViolated,
    bool? ensureBeforeReplacementViolated,
    bool? laneQueueReplacementViolated,
    Set<int>? pendingDispatchedEvents,
    Set<int>? startedDispatchedEvents,
    Set<int>? unstartedSettledEvents,
    bool? eventConservationViolated,
  }) => CoordinationTraceState(
    laneHolders: laneHolders ?? this.laneHolders,
    pendingBarrierDeps: pendingBarrierDeps ?? this.pendingBarrierDeps,
    afterCompletedRuns: afterCompletedRuns ?? this.afterCompletedRuns,
    startedRunIds: startedRunIds ?? this.startedRunIds,
    activeEnsureDepth: activeEnsureDepth ?? this.activeEnsureDepth,
    abortedOutcomes: abortedOutcomes ?? this.abortedOutcomes,
    cancelledRuns: cancelledRuns ?? this.cancelledRuns,
    laneMutualExclusionViolated:
        laneMutualExclusionViolated ?? this.laneMutualExclusionViolated,
    afterBarrierViolated: afterBarrierViolated ?? this.afterBarrierViolated,
    cleanupBeforeStartViolated:
        cleanupBeforeStartViolated ?? this.cleanupBeforeStartViolated,
    planTailSafetyViolated:
        planTailSafetyViolated ?? this.planTailSafetyViolated,
    absorbingCancellationViolated:
        absorbingCancellationViolated ?? this.absorbingCancellationViolated,
    ensureBeforeReplacementViolated:
        ensureBeforeReplacementViolated ?? this.ensureBeforeReplacementViolated,
    laneQueueReplacementViolated:
        laneQueueReplacementViolated ?? this.laneQueueReplacementViolated,
    pendingDispatchedEvents:
        pendingDispatchedEvents ?? this.pendingDispatchedEvents,
    startedDispatchedEvents:
        startedDispatchedEvents ?? this.startedDispatchedEvents,
    unstartedSettledEvents:
        unstartedSettledEvents ?? this.unstartedSettledEvents,
    eventConservationViolated:
        eventConservationViolated ?? this.eventConservationViolated,
  );
}

/// Snapshot specialization for coordination trace temporal monitoring.
typedef CoordinationTemporalSnapshot =
    TemporalSnapshot<
      CoordinationTraceState,
      Never,
      CoordinationTraceEvent,
      Never,
      Never
    >;

/// Pure contract-only [TemporalSpec] verifying the eight coordination safety
/// invariants for [machine].
///
/// When [includeLiveness] is `true`, adds `lane_releases`
/// (`allowDispose: true`) and `ensure_completes` (`allowDispose: false`)
/// `leadsTo` obligations.
TemporalSpec<
  CoordinationTraceState,
  Never,
  CoordinationTraceEvent,
  Never,
  Never
>
buildCoordinationTemporalSpec(
  StateMachine<dynamic, dynamic> machine, {
  bool includeLiveness = false,
}) {
  final label = 'coordination:${machine.runtimeType}';
  return TemporalSpec.all([
    TemporalSpec.invariant(
      'lane_mutual_exclusion',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.laneMutualExclusionViolated,
    ),
    TemporalSpec.invariant(
      'after_barrier_ordering',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.afterBarrierViolated,
    ),
    TemporalSpec.invariant(
      'cleanup_before_start',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.cleanupBeforeStartViolated,
    ),
    TemporalSpec.invariant(
      'plan_tail_safety',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.planTailSafetyViolated,
    ),
    TemporalSpec.invariant(
      'absorbing_cancellation',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.absorbingCancellationViolated,
    ),
    TemporalSpec.invariant(
      'ensure_before_replacement',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.ensureBeforeReplacementViolated,
    ),
    TemporalSpec.invariant(
      'event_conservation',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.eventConservationViolated,
    ),
    TemporalSpec.invariant(
      'lane_queue_non_preemption',
      holds: (CoordinationTemporalSnapshot s) =>
          !s.hasState || !s.state!.laneQueueReplacementViolated,
    ),
    if (includeLiveness) ...[
      TemporalSpec.leadsTo(
        'lane_releases',
        trigger: (CoordinationTemporalSnapshot s) =>
            s.hasState && s.state!.laneHolders.isNotEmpty,
        target: (CoordinationTemporalSnapshot s) =>
            s.hasState && s.state!.laneHolders.isEmpty,
        allowDispose: true,
      ),
      TemporalSpec.leadsTo(
        'ensure_completes',
        trigger: (CoordinationTemporalSnapshot s) =>
            s.hasState && s.state!.activeEnsureDepth.isNotEmpty,
        target: (CoordinationTemporalSnapshot s) =>
            s.hasState && s.state!.activeEnsureDepth.isEmpty,
        allowDispose: false,
      ),
    ],
  ], debugLabel: label);
}
