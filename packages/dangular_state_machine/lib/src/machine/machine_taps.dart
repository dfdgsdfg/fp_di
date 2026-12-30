part of 'command_state_machine.dart';

final class _MachineChannelTap {
  _MachineChannelTap({this.onTransition, this.onNotification});

  final void Function(String statusTag)? onTransition;
  final void Function(Object? notification)? onNotification;
}

void _noopChannelTap() {}

/// Package-internal tap callback bundle emitted by coordination scheduling
/// and `CommandPlan` execution.
final class CoordinationTap {
  /// Creates a [CoordinationTap].
  const CoordinationTap({
    this.onRunWaiting,
    this.onLaneAcquired,
    this.onRunStarted,
    this.onRunAfterCompleted,
    this.onEnsureStarted,
    this.onEnsureCompleted,
    this.onLaneReleased,
    this.onLaneQueueReplaced,
    this.onPlanStepStarted,
    this.onRecoverStarted,
    this.onPlanAborted,
    this.onEventDispatched,
    this.onEventStarted,
    this.onEventUnstartedSettled,
    this.onMachineDisposed,
  });

  /// Invoked when a run enters `WaitingBarriers`.
  final void Function(
    int runId,
    Set<int> ancestorRunIds,
    CommandLane? lane,
    Set<int> waitOnRunIds,
    Set<CancelGroup> waitOnGroups,
  )?
  onRunWaiting;

  /// Invoked when a run acquires a lane lock.
  final void Function(int runId, CommandLane lane, Set<int> ancestorRunIds)?
  onLaneAcquired;

  /// Invoked immediately before a command or plan run begins.
  final void Function(
    int runId,
    Object? event,
    CommandLane? lane,
    Set<int> ancestorRunIds,
    Set<int> replacedRunIds,
    bool inEnsureCleanup,
  )?
  onRunStarted;

  /// Invoked once a run's `after()` or `ensure` cleanup completes.
  final void Function(int runId, CommandLane? lane)? onRunAfterCompleted;

  /// Invoked when an `ensure` cleanup window starts.
  final void Function(int runId, CommandLane? lane)? onEnsureStarted;

  /// Invoked when an `ensure` cleanup window finishes.
  final void Function(int runId, CommandLane? lane)? onEnsureCompleted;

  /// Invoked when a run releases its lane lock.
  final void Function(int runId, CommandLane lane)? onLaneReleased;

  /// Invoked when `LaneQueueBehavior.replaceQueued` evicts a queued waiter.
  final void Function(
    int runId,
    int replacedRunId,
    CommandLane lane,
    bool replacedInEnsureCleanup,
  )?
  onLaneQueueReplaced;

  /// Invoked when a `CommandPlan` executes a step node.
  final void Function(int runId, String stepKind, int stepIndex)?
  onPlanStepStarted;

  /// Invoked when a `CommandPlan.recover` fallback begins.
  final void Function(int runId)? onRecoverStarted;

  /// Invoked when a `CommandPlan` aborts with a non-completed outcome.
  final void Function(int runId, String outcome)? onPlanAborted;

  /// Invoked when an event is dispatched into the machine or a plan dispatch
  /// step.
  final void Function(int dispatchId, Object? event)? onEventDispatched;

  /// Invoked when a dispatched event enters command or plan execution.
  final void Function(int dispatchId)? onEventStarted;

  /// Invoked immediately before `onUnstartedEventSettled` runs for a
  /// dispatched event.
  final void Function(int dispatchId, UnstartedEventReason reason)?
  onEventUnstartedSettled;

  /// Invoked when the state machine completes disposal teardown.
  final void Function()? onMachineDisposed;
}

/// Package-internal hook attaching coordination trace taps to [machine] for
/// external temporal observers.
VoidCallback attachCoordinationTap(
  CommandStateMachine<dynamic, dynamic> machine,
  CoordinationTap tap,
) {
  if (machine._isClosing) return _noopChannelTap;
  (machine._coordinationTaps ??= <CoordinationTap>[]).add(tap);
  return () {
    final taps = machine._coordinationTaps;
    if (taps != null && taps.remove(tap) && taps.isEmpty) {
      machine._coordinationTaps = null;
    }
  };
}

void _tapRunWaiting(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  Set<int> ancestorRunIds,
  CommandLane? lane,
  Set<int> waitOnRunIds,
  Set<CancelGroup> waitOnGroups,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRunWaiting?.call(
      runId,
      ancestorRunIds,
      lane,
      waitOnRunIds,
      waitOnGroups,
    );
  }
}

void _tapLaneAcquired(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  CommandLane lane,
  Set<int> ancestorRunIds,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onLaneAcquired?.call(runId, lane, ancestorRunIds);
  }
}

void _tapRunStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  Object? event,
  CommandLane? lane,
  Set<int> ancestorRunIds,
  Set<int> replacedRunIds,
  bool inEnsureCleanup,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRunStarted?.call(
      runId,
      event,
      lane,
      ancestorRunIds,
      replacedRunIds,
      inEnsureCleanup,
    );
  }
}

void _tapRunAfterCompleted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  CommandLane? lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRunAfterCompleted?.call(runId, lane);
  }
}

void _tapEnsureStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  CommandLane? lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onEnsureStarted?.call(runId, lane);
  }
}

void _tapEnsureCompleted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  CommandLane? lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onEnsureCompleted?.call(runId, lane);
  }
}

void _tapLaneReleased(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  CommandLane lane,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onLaneReleased?.call(runId, lane);
  }
}

void _tapLaneQueueReplaced(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  int replacedRunId,
  CommandLane lane,
  bool replacedInEnsureCleanup,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onLaneQueueReplaced?.call(
      runId,
      replacedRunId,
      lane,
      replacedInEnsureCleanup,
    );
  }
}

void _tapPlanStepStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  String stepKind,
  int stepIndex,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onPlanStepStarted?.call(runId, stepKind, stepIndex);
  }
}

void _tapRecoverStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onRecoverStarted?.call(runId);
  }
}

void _tapPlanAborted(
  CommandStateMachine<dynamic, dynamic> machine,
  int runId,
  String outcome,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onPlanAborted?.call(runId, outcome);
  }
}

void _tapEventDispatched(
  CommandStateMachine<dynamic, dynamic> machine,
  int dispatchId,
  Object? event,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onEventDispatched?.call(dispatchId, event);
  }
}

void _tapEventStarted(
  CommandStateMachine<dynamic, dynamic> machine,
  int dispatchId,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onEventStarted?.call(dispatchId);
  }
}

void _tapEventUnstartedSettled(
  CommandStateMachine<dynamic, dynamic> machine,
  int dispatchId,
  UnstartedEventReason reason,
) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onEventUnstartedSettled?.call(dispatchId, reason);
  }
}

void _tapMachineDisposed(CommandStateMachine<dynamic, dynamic> machine) {
  final taps = machine._coordinationTaps;
  if (taps == null || taps.isEmpty) return;
  for (final tap in List<CoordinationTap>.of(taps)) {
    tap.onMachineDisposed?.call();
  }
}

/// Package-internal hook attaching synchronous transition and notification
/// channel taps to [machine] for external observers and Track A exploration.
VoidCallback attachMachineChannelTap(
  CommandStateMachine<dynamic, dynamic> machine, {
  void Function(String statusTag)? onTransition,
  void Function(Object? notification)? onNotification,
}) {
  if (machine._isClosing) {
    return _noopChannelTap;
  }
  final tap = _MachineChannelTap(
    onTransition: onTransition,
    onNotification: onNotification,
  );
  (machine._channelTaps ??= <_MachineChannelTap>[]).add(tap);
  return () {
    final taps = machine._channelTaps;
    if (taps != null && taps.remove(tap) && taps.isEmpty) {
      machine._channelTaps = null;
    }
  };
}
