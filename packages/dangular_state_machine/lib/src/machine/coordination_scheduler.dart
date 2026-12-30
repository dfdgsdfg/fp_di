part of 'command_state_machine.dart';

final class _CommandSlot<S, E> {
  _CommandSlot(
    this.machine,
    this.command, {
    required this.dispatch,
    required this.declaredLane,
    required this.effectiveLane,
    this.childLanes = const <CommandLane>{},
    this.isTemporaryPlanSlot = false,
  }) : cancelGroups = dispatch.cancelGroups,
       cancelsGroups = dispatch.cancelsGroups,
       isPlan = command is _PlanCommand<S, E, dynamic>,
       cancelsSelfGroups =
           dispatch.cancelGroups.isNotEmpty &&
           dispatch.cancelsGroups.any(dispatch.cancelGroups.contains),
       policyKind = command.policy.kind,
       debounce = command.policy.debounce,
       needsJobCancel =
           command.policy.kind == CommandPolicyKind.restartable ||
           command is _PlanCommand<S, E, dynamic>,
       usesDirectMachineToken =
           command.policy.kind != CommandPolicyKind.restartable &&
           command is! _PlanCommand<S, E, dynamic> &&
           dispatch.cancelGroups.isEmpty,
       hasDropWhile =
           dispatch.dropWhileLanes.isNotEmpty ||
           dispatch.dropWhileGroups.isNotEmpty,
       hasBarriers =
           dispatch.cancelAndAwaitGroups.isNotEmpty ||
           dispatch.afterLanes.isNotEmpty ||
           dispatch.afterGroups.isNotEmpty;

  final CommandStateMachine<S, E> machine;
  final Command<dynamic, dynamic> command;
  final Set<CancelGroup> cancelGroups;
  final Set<CancelGroup> cancelsGroups;
  final Set<CommandLane> childLanes;
  final bool isTemporaryPlanSlot;
  final bool isPlan;
  final bool cancelsSelfGroups;
  final CommandPolicyKind policyKind;
  final Duration? debounce;
  final bool needsJobCancel;
  final bool usesDirectMachineToken;
  final bool hasDropWhile;
  final bool hasBarriers;
  final DispatchPolicy dispatch;
  final CommandLane? declaredLane;
  final CommandLane? effectiveLane;
  final admittedJobs = <_CoordinatedJob<S, E>>{};
  _CoordinatedJob<S, E>? _debounced;
  VoidCallback? _detachDebouncedCancel;
  Timer? _timer;

  bool get hasPending =>
      admittedJobs.isNotEmpty || _timer != null || _debounced != null;

  bool add(
    Object? event,
    VoidCallback onSettled, {
    required E originalEvent,
    required int dispatchId,
    CancelToken? externalCancelToken,
    LaneQueueBehavior laneQueueBehavior = LaneQueueBehavior.enqueue,
  }) {
    final job = _CoordinatedJob<S, E>(
      this,
      event,
      onSettled,
      originalEvent: originalEvent,
      hasOriginalEvent: true,
      dispatchId: dispatchId,
      externalCancelToken: externalCancelToken,
      laneQueueBehavior: laneQueueBehavior,
    );
    final duration = debounce;
    if (duration != null) {
      if (!machine._canAcceptWork ||
          (externalCancelToken?.isCancelled ?? false)) {
        final reason = !machine._canAcceptWork
            ? UnstartedEventReason.inactive
            : UnstartedEventReason.cancelled;
        job.wasCancelled = true;
        job.planOutcome = PlanOutcome.cancelled;
        job.notifyUnstartedOnce(machine, reason);
        job.settleCaller();
        job.markRunSettled();
        return true;
      }
      cancelDebounced(reason: UnstartedEventReason.debounced);
      _debounced = job;
      if (externalCancelToken != null) {
        _detachDebouncedCancel = externalCancelToken.addListener(() {
          if (identical(_debounced, job)) {
            cancelDebounced(reason: UnstartedEventReason.cancelled);
          }
        });
        if (!identical(_debounced, job)) return job.isCallerSettled;
      }
      _timer = Timer(duration, () {
        if (!identical(_debounced, job)) return;
        _debounced = null;
        _timer = null;
        final detach = _detachDebouncedCancel;
        _detachDebouncedCancel = null;
        detach?.call();
        machine._scheduler.admit(this, job);
      });
      return job.isCallerSettled;
    }
    return machine._scheduler.admit(this, job);
  }

  _CoordinatedJob<S, E> addChild(
    Object? event, {
    required E originalEvent,
    required int dispatchId,
    required Set<int> ancestorRunIds,
    required bool inEnsureCleanup,
    required CancelToken parentPlanToken,
    CancelToken? externalCancelToken,
    LaneQueueBehavior laneQueueBehavior = LaneQueueBehavior.enqueue,
    VoidCallback? onSettled,
    _CoordinatedJob<S, E>? parentJob,
  }) {
    final job = _CoordinatedJob<S, E>(
      this,
      event,
      onSettled,
      originalEvent: originalEvent,
      hasOriginalEvent: true,
      dispatchId: dispatchId,
      ancestorRunIds: ancestorRunIds,
      inEnsureCleanup: inEnsureCleanup,
      externalCancelToken: inEnsureCleanup ? null : externalCancelToken,
      parentPlanToken: parentPlanToken,
      laneQueueBehavior: inEnsureCleanup
          ? LaneQueueBehavior.enqueue
          : laneQueueBehavior,
      parentJob: parentJob,
    );
    final duration = debounce;
    if (duration != null && !inEnsureCleanup) {
      final debounceCancel = externalCancelToken == null
          ? parentPlanToken
          : (parentPlanToken | externalCancelToken);
      if (debounceCancel.isCancelled) {
        job.wasCancelled = true;
        job.planOutcome = PlanOutcome.cancelled;
        job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
        job.settleCaller();
        job.markRunSettled();
        return job;
      }
      cancelDebounced(reason: UnstartedEventReason.debounced);
      _debounced = job;
      _detachDebouncedCancel = debounceCancel.addListener(() {
        if (identical(_debounced, job)) {
          cancelDebounced(reason: UnstartedEventReason.cancelled);
        }
      });
      if (!identical(_debounced, job)) return job;
      _timer = Timer(duration, () {
        if (!identical(_debounced, job)) return;
        _debounced = null;
        _timer = null;
        final detach = _detachDebouncedCancel;
        _detachDebouncedCancel = null;
        detach?.call();
        machine._scheduler.admit(this, job);
      });
      return job;
    }
    machine._scheduler.admit(this, job);
    return job;
  }

  void cancelDebounced({
    UnstartedEventReason reason = UnstartedEventReason.debounced,
  }) {
    _timer?.cancel();
    _timer = null;
    final detach = _detachDebouncedCancel;
    _detachDebouncedCancel = null;
    detach?.call();
    final debounced = _debounced;
    if (debounced != null) {
      _debounced = null;
      debounced.wasCancelled = true;
      debounced.planOutcome ??= PlanOutcome.cancelled;
      debounced.notifyUnstartedOnce(machine, reason);
      debounced.settleCaller();
      debounced.markRunSettled();
    }
  }
}

final class _LaneState<S, E> {
  _CoordinatedJob<S, E>? holder;
  final Queue<_CoordinatedJob<S, E>> queue = Queue<_CoordinatedJob<S, E>>();
}

final class _CoordinatedJob<S, E> {
  _CoordinatedJob(
    this.slot,
    this.event,
    this._onCallerSettled, {
    this.originalEvent,
    this.hasOriginalEvent = false,
    this.dispatchId = 0,
    this.ancestorRunIds = const <int>{},
    this.inEnsureCleanup = false,
    this.externalCancelToken,
    this.parentPlanToken,
    this.laneQueueBehavior = LaneQueueBehavior.enqueue,
    this.parentJob,
  });

  final _CommandSlot<S, E> slot;
  final Object? event;
  final E? originalEvent;
  final bool hasOriginalEvent;
  final int dispatchId;
  final Set<int> ancestorRunIds;
  final bool inEnsureCleanup;
  final CancelToken? externalCancelToken;
  final CancelToken? parentPlanToken;
  final LaneQueueBehavior laneQueueBehavior;
  final _CoordinatedJob<S, E>? parentJob;
  int runId = 0;
  int activeEnsureCount = 0;
  Set<int> replacedRunIds = const <int>{};
  bool ownsLaneHolder = false;
  bool wasDropped = false;
  bool wasCancelled = false;
  bool _executionStarted = false;
  bool _unstartedNotified = false;
  Object? failedError;
  StackTrace? failedStack;
  bool failedErrorReported = false;
  Object? temporalViolation;
  StackTrace? temporalViolationStack;
  PlanOutcome? planOutcome;
  VoidCallback? _onCallerSettled;
  bool _callerSettled = false;
  bool _runSettled = false;
  List<VoidCallback>? _runSettledListeners;
  CancelSource? jobCancel;
  CancelToken? waitToken;
  CancelToken? nonSelfWaitToken;
  CancelToken? effectiveToken;
  VoidCallback? detachWaitCancel;

  bool get isCallerSettled => _callerSettled;

  void markExecutionStarted(CommandStateMachine<S, E> machine) {
    if (_executionStarted) return;
    _executionStarted = true;
    if (hasOriginalEvent) {
      _tapEventStarted(machine, dispatchId);
    }
  }

  void notifyUnstartedOnce(
    CommandStateMachine<S, E> machine,
    UnstartedEventReason reason,
  ) {
    if (_executionStarted || _unstartedNotified || !hasOriginalEvent) return;
    _unstartedNotified = true;
    machine._notifyUnstartedEvent(
      originalEvent as E,
      reason,
      dispatchId: dispatchId,
    );
  }

  void incrementActiveEnsure() {
    for (
      _CoordinatedJob<S, E>? cursor = this;
      cursor != null;
      cursor = cursor.parentJob
    ) {
      cursor.activeEnsureCount++;
    }
  }

  void decrementActiveEnsure() {
    for (
      _CoordinatedJob<S, E>? cursor = this;
      cursor != null;
      cursor = cursor.parentJob
    ) {
      if (cursor.activeEnsureCount > 0) cursor.activeEnsureCount--;
    }
  }

  void settleCaller() {
    if (_callerSettled) return;
    _callerSettled = true;
    final callback = _onCallerSettled;
    _onCallerSettled = null;
    callback?.call();
  }

  VoidCallback addRunSettledListener(VoidCallback listener) {
    if (_runSettled) {
      listener();
      return () {};
    }
    final list = _runSettledListeners ??= <VoidCallback>[];
    list.add(listener);
    return () {
      _runSettledListeners?.remove(listener);
    };
  }

  void markRunSettled() {
    if (_runSettled) return;
    _runSettled = true;
    final listeners = _runSettledListeners;
    _runSettledListeners = null;
    if (listeners != null) {
      for (final listener in List<VoidCallback>.of(listeners)) {
        listener();
      }
    }
  }
}

final class _CoordinationScheduler<S, E> {
  _CoordinationScheduler(this.machine);

  final CommandStateMachine<S, E> machine;
  final _groupControllers = <CancelGroup, CancelSource>{};
  final _groupRuns = <CancelGroup, Set<_CoordinatedJob<S, E>>>{};
  final _laneRuns = <CommandLane, Set<_CoordinatedJob<S, E>>>{};
  final _laneQueues = <CommandLane, _LaneState<S, E>>{};
  final _promotingLanes = <CommandLane>{};
  final _activeRunPlanJobs = <_CoordinatedJob<S, E>>{};
  int _nextRunId = 1;
  int _deferBarrierLaunchDepth = 0;
  List<_CoordinatedJob<S, E>>? _deferredBarrierLaunches;

  bool _acceptsJob(_CoordinatedJob<S, E> job) =>
      job.inEnsureCleanup ? !machine._disposed : machine._canAcceptWork;

  bool _isLaneBusy(CommandLane lane, {Set<int> excludeRunIds = const <int>{}}) {
    final laneState = _laneQueues[lane];
    if (laneState == null) return false;
    final holder = laneState.holder;
    if (holder != null &&
        (excludeRunIds.isEmpty || !excludeRunIds.contains(holder.runId))) {
      return true;
    }
    if (excludeRunIds.isEmpty) return laneState.queue.isNotEmpty;
    for (final queued in laneState.queue) {
      if (!excludeRunIds.contains(queued.runId)) return true;
    }
    return false;
  }

  bool _hasSameSlotOnLane(
    CommandLane lane,
    _CommandSlot<S, E> slot,
    Set<int> excludeRunIds,
  ) {
    final active = _laneRuns[lane];
    if (active == null || active.isEmpty) return false;
    for (final run in active) {
      if (identical(run.slot, slot) &&
          (excludeRunIds.isEmpty || !excludeRunIds.contains(run.runId))) {
        return true;
      }
    }
    return false;
  }

  bool _hasSameSlotInLaneState(
    _LaneState<S, E> laneState,
    _CommandSlot<S, E> slot,
    Set<int> excludeRunIds,
  ) {
    final holder = laneState.holder;
    if (holder != null &&
        identical(holder.slot, slot) &&
        (excludeRunIds.isEmpty || !excludeRunIds.contains(holder.runId))) {
      return true;
    }
    for (final queued in laneState.queue) {
      if (identical(queued.slot, slot) &&
          (excludeRunIds.isEmpty || !excludeRunIds.contains(queued.runId))) {
        return true;
      }
    }
    return false;
  }

  bool _isGroupBusy(CancelGroup group, Set<int> excludeRunIds) {
    final active = _groupRuns[group];
    if (active == null || active.isEmpty) return false;
    if (excludeRunIds.isEmpty) return true;
    for (final run in active) {
      if (!excludeRunIds.contains(run.runId)) return true;
    }
    return false;
  }

  CancelToken groupToken(CancelGroup group) =>
      (_groupControllers[group] ??= CancelSource(
        onListenerError: machine._reportError,
      )).token;

  void cancelGroup(
    CancelGroup group,
    CancelReason reason, {
    _CoordinatedJob<S, E>? excludeJob,
  }) {
    if (machine._isClosing) return;
    for (final slot in machine._orderedSlots) {
      if (slot.cancelGroups.contains(group)) {
        slot.cancelDebounced(reason: UnstartedEventReason.cancelled);
      }
    }
    final previous = _groupControllers.remove(group);
    final groupJobs = _groupRuns[group];
    final activeToSettleCaller = groupJobs == null || groupJobs.isEmpty
        ? null
        : <_CoordinatedJob<S, E>>[
            for (final job in groupJobs)
              if (!identical(job, excludeJob) && !job.inEnsureCleanup) job,
          ];
    previous?.cancel(reason);
    previous?.dispose();
    if (activeToSettleCaller != null) {
      for (final job in activeToSettleCaller) {
        if (job.waitToken?.isCancelled ?? false) {
          job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
        }
        job.settleCaller();
      }
    }
  }

  bool admit(_CommandSlot<S, E> slot, _CoordinatedJob<S, E> job) {
    if (job.runId == 0) {
      job.runId = _nextRunId++;
    }
    if (!_acceptsJob(job) ||
        (!job.inEnsureCleanup &&
            ((job.parentPlanToken?.isCancelled ?? false) ||
                (job.externalCancelToken?.isCancelled ?? false)))) {
      final reason = !_acceptsJob(job)
          ? UnstartedEventReason.inactive
          : UnstartedEventReason.cancelled;
      job.wasCancelled = true;
      job.planOutcome ??= PlanOutcome.cancelled;
      if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
      job.notifyUnstartedOnce(machine, reason);
      job.settleCaller();
      job.markRunSettled();
      return true;
    }

    final policyKind = slot.policyKind;
    if (policyKind == CommandPolicyKind.droppable &&
        slot.admittedJobs.isNotEmpty) {
      job.wasDropped = true;
      job.planOutcome = PlanOutcome.dropped;
      if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
      job.notifyUnstartedOnce(machine, UnstartedEventReason.policyDropped);
      job.settleCaller();
      job.markRunSettled();
      return true;
    }

    final coord = slot.dispatch;
    final ancestors = job.ancestorRunIds;
    if (slot.hasDropWhile) {
      for (final lane in coord.dropWhileLanes) {
        if (_isLaneBusy(lane, excludeRunIds: ancestors)) {
          job.wasDropped = true;
          job.planOutcome = PlanOutcome.dropped;
          if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
          job.notifyUnstartedOnce(machine, UnstartedEventReason.policyDropped);
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
      }
      for (final group in coord.dropWhileGroups) {
        if (_isGroupBusy(group, ancestors)) {
          job.wasDropped = true;
          job.planOutcome = PlanOutcome.dropped;
          if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
          job.notifyUnstartedOnce(machine, UnstartedEventReason.policyDropped);
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
      }
    }

    if (!job.inEnsureCleanup &&
        slot.effectiveLane != null &&
        job.laneQueueBehavior == LaneQueueBehavior.dropIfBusy &&
        _hasSameSlotOnLane(slot.effectiveLane!, slot, ancestors)) {
      job.wasDropped = true;
      job.planOutcome = PlanOutcome.dropped;
      if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
      job.notifyUnstartedOnce(machine, UnstartedEventReason.policyDropped);
      job.settleCaller();
      job.markRunSettled();
      return true;
    }

    final useDirect =
        slot.usesDirectMachineToken &&
        job.externalCancelToken == null &&
        job.parentPlanToken == null &&
        !job.inEnsureCleanup;
    if (useDirect) {
      job.waitToken = machine.cancelToken;
    } else if (slot.needsJobCancel) {
      job.jobCancel = CancelSource(onListenerError: machine._reportError);
    }
    // Register in slot.admittedJobs before synchronous cancels so re-entrant
    // dispatches observe this job and preserve restartable/droppable rules.
    slot.admittedJobs.add(job);
    if (slot.isTemporaryPlanSlot) {
      _activeRunPlanJobs.add(job);
    }

    Set<_CoordinatedJob<S, E>>? barrierDeps;
    final replacedIds = machine._coordinationTaps != null ? <int>{} : null;
    if (policyKind == CommandPolicyKind.restartable &&
        slot.admittedJobs.length > 1) {
      final priorRestartable = <_CoordinatedJob<S, E>>[
        for (final active in slot.admittedJobs)
          if (!identical(active, job) && !ancestors.contains(active.runId))
            active,
      ];
      for (final active in priorRestartable) {
        if (!active.inEnsureCleanup) {
          try {
            active.jobCancel?.cancel(SupersededCancelReason(job.event));
          } catch (error, stack) {
            machine._reportError(error, stack);
          }
          if (active.jobCancel?.isCancelled ?? false) {
            active.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
          }
          active.settleCaller();
        }
        if (!active._runSettled &&
            active.activeEnsureCount > 0 &&
            slot.admittedJobs.contains(active)) {
          (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(active);
          replacedIds?.add(active.runId);
        }
      }
      if (!_acceptsJob(job) ||
          (!job.inEnsureCleanup && (job.jobCancel?.isCancelled ?? false))) {
        slot.admittedJobs.remove(job);
        if (slot.isTemporaryPlanSlot) _activeRunPlanJobs.remove(job);
        job.jobCancel?.dispose();
        job.wasCancelled = true;
        job.planOutcome ??= PlanOutcome.cancelled;
        if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
        job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
        job.settleCaller();
        job.markRunSettled();
        return true;
      }
    }

    if (slot.hasBarriers) {
      if (coord.cancelAndAwaitGroups.isNotEmpty) {
        for (final group in coord.cancelAndAwaitGroups) {
          for (final candidate in machine._orderedSlots) {
            if (candidate.cancelGroups.contains(group)) {
              candidate.cancelDebounced(reason: UnstartedEventReason.cancelled);
            }
          }
          final groupJobs = _groupRuns[group];
          final snapshot = groupJobs == null || groupJobs.isEmpty
              ? null
              : List<_CoordinatedJob<S, E>>.of(groupJobs);
          final previous = _groupControllers.remove(group);
          previous?.cancel(GroupCancelReason(group, job.event));
          previous?.dispose();
          if (snapshot != null) {
            final remaining = _groupRuns[group];
            for (final active in snapshot) {
              if (identical(active, job) || ancestors.contains(active.runId)) {
                continue;
              }
              if (!active.inEnsureCleanup) {
                if (active.waitToken?.isCancelled ?? false) {
                  active.notifyUnstartedOnce(
                    machine,
                    UnstartedEventReason.cancelled,
                  );
                }
                active.settleCaller();
              }
              if (remaining != null &&
                  remaining.contains(active) &&
                  !active._runSettled) {
                (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(active);
                replacedIds?.add(active.runId);
              }
            }
          }
        }
        if (!_acceptsJob(job) ||
            (!job.inEnsureCleanup && (job.jobCancel?.isCancelled ?? false))) {
          slot.admittedJobs.remove(job);
          if (slot.isTemporaryPlanSlot) _activeRunPlanJobs.remove(job);
          job.jobCancel?.dispose();
          job.wasCancelled = true;
          job.planOutcome ??= PlanOutcome.cancelled;
          if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
          job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
          job.settleCaller();
          job.markRunSettled();
          return true;
        }
        if (slot.hasDropWhile) {
          var dropped = false;
          for (final lane in coord.dropWhileLanes) {
            if (_isLaneBusy(lane, excludeRunIds: ancestors)) {
              dropped = true;
              break;
            }
          }
          if (!dropped) {
            for (final group in coord.dropWhileGroups) {
              if (_isGroupBusy(group, ancestors)) {
                dropped = true;
                break;
              }
            }
          }
          if (dropped) {
            slot.admittedJobs.remove(job);
            if (slot.isTemporaryPlanSlot) _activeRunPlanJobs.remove(job);
            job.jobCancel?.dispose();
            job.wasDropped = true;
            job.planOutcome = PlanOutcome.dropped;
            if (slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
            job.notifyUnstartedOnce(
              machine,
              UnstartedEventReason.policyDropped,
            );
            job.settleCaller();
            job.markRunSettled();
            return true;
          }
        }
      }

      if (coord.afterLanes.isNotEmpty) {
        for (final lane in coord.afterLanes) {
          final active = _laneRuns[lane];
          if (active != null && active.isNotEmpty) {
            for (final dep in active) {
              if (!identical(dep, job) && !ancestors.contains(dep.runId)) {
                (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(dep);
              }
            }
          }
        }
      }
      if (coord.afterGroups.isNotEmpty) {
        for (final group in coord.afterGroups) {
          final active = _groupRuns[group];
          if (active != null && active.isNotEmpty) {
            for (final dep in active) {
              if (!identical(dep, job) && !ancestors.contains(dep.runId)) {
                (barrierDeps ??= <_CoordinatedJob<S, E>>{}).add(dep);
              }
            }
          }
        }
      }
    }

    if (replacedIds != null && replacedIds.isNotEmpty) {
      job.replacedRunIds = Set<int>.unmodifiable(replacedIds);
    }

    if (!useDirect) {
      job.waitToken = _buildJobToken(slot, job);
    }
    _registerLaneAndGroups(job);

    if (barrierDeps != null && barrierDeps.isNotEmpty) {
      _enterWaitingBarriers(job, barrierDeps);
    } else {
      _acquireLaneOrRun(job);
    }
    return job.isCallerSettled;
  }

  CancelToken _buildJobToken(
    _CommandSlot<S, E> slot,
    _CoordinatedJob<S, E> job,
  ) {
    if (job.inEnsureCleanup) return CancelToken.never;
    final jobCancel = job.jobCancel;
    final external = job.externalCancelToken;
    final parentPlan = job.parentPlanToken;
    if (slot.cancelsSelfGroups) {
      final nonSelfGroups = <CancelGroup>[
        for (final group in slot.cancelGroups)
          if (!slot.cancelsGroups.contains(group)) group,
      ];
      final nonSelf =
          nonSelfGroups.isEmpty &&
              external == null &&
              parentPlan == null &&
              jobCancel == null
          ? machine.cancelToken
          : CancelToken.any(<CancelToken>[
              machine.cancelToken,
              if (jobCancel != null) jobCancel.token,
              ?external,
              ?parentPlan,
              for (final group in nonSelfGroups) groupToken(group),
            ], onListenerError: machine._reportError);
      job.nonSelfWaitToken = nonSelf;
      return CancelToken.any(<CancelToken>[
        nonSelf,
        for (final group in slot.cancelGroups)
          if (slot.cancelsGroups.contains(group)) groupToken(group),
      ], onListenerError: machine._reportError);
    }
    if (slot.cancelGroups.isEmpty && external == null && parentPlan == null) {
      if (jobCancel == null) return machine.cancelToken;
      return CancelToken.any(<CancelToken>[
        machine.cancelToken,
        jobCancel.token,
      ], onListenerError: machine._reportError);
    }
    return CancelToken.any(<CancelToken>[
      machine.cancelToken,
      if (jobCancel != null) jobCancel.token,
      ?external,
      ?parentPlan,
      for (final group in slot.cancelGroups) groupToken(group),
    ], onListenerError: machine._reportError);
  }

  void _registerLaneAndGroups(_CoordinatedJob<S, E> job) {
    final slot = job.slot;
    final lane = slot.effectiveLane;
    if (lane != null) {
      (_laneRuns[lane] ??= <_CoordinatedJob<S, E>>{}).add(job);
    }
    for (final group in slot.cancelGroups) {
      (_groupRuns[group] ??= <_CoordinatedJob<S, E>>{}).add(job);
    }
  }

  void _unregisterJob(_CoordinatedJob<S, E> job) {
    final slot = job.slot;
    slot.admittedJobs.remove(job);
    if (slot.isTemporaryPlanSlot) {
      _activeRunPlanJobs.remove(job);
    }
    final lane = slot.effectiveLane;
    if (lane != null) {
      final runs = _laneRuns[lane];
      if (runs != null) {
        runs.remove(job);
        if (runs.isEmpty) _laneRuns.remove(lane);
      }
    }
    for (final group in slot.cancelGroups) {
      final runs = _groupRuns[group];
      if (runs != null) {
        runs.remove(job);
        if (runs.isEmpty) _groupRuns.remove(group);
      }
    }
  }

  void _enterWaitingBarriers(
    _CoordinatedJob<S, E> job,
    Set<_CoordinatedJob<S, E>> barrierDeps,
  ) {
    if (!_acceptsJob(job) || job.waitToken!.isCancelled) {
      _cancelBeforeStart(job);
      return;
    }
    if (machine._coordinationTaps != null) {
      _tapRunWaiting(
        machine,
        job.runId,
        job.ancestorRunIds,
        job.slot.effectiveLane,
        Set<int>.unmodifiable(<int>{for (final d in barrierDeps) d.runId}),
        job.slot.dispatch.afterGroups,
      );
    }
    var completed = false;
    final barrierCleanups = <VoidCallback>[];
    late final VoidCallback detachToken;
    void onCancelled() {
      if (completed) return;
      completed = true;
      detachToken();
      for (final detach in barrierCleanups) {
        detach();
      }
      job.detachWaitCancel = null;
      _cancelBeforeStart(job);
    }

    detachToken = job.waitToken!.addListener(onCancelled);
    if (completed) return;
    job.detachWaitCancel = () {
      completed = true;
      detachToken();
      for (final detach in barrierCleanups) {
        detach();
      }
    };

    var remaining = barrierDeps.length;
    for (final dep in barrierDeps) {
      barrierCleanups.add(
        dep.addRunSettledListener(() {
          if (completed) return;
          remaining--;
          if (remaining == 0) {
            completed = true;
            final detach = job.detachWaitCancel;
            job.detachWaitCancel = null;
            detach?.call();
            _acquireLaneOrRun(job);
          }
        }),
      );
    }
  }

  void _acquireLaneOrRun(_CoordinatedJob<S, E> job) {
    if (!_acceptsJob(job) || job.waitToken!.isCancelled) {
      _cancelBeforeStart(job);
      return;
    }
    final lane = job.slot.effectiveLane;
    if (lane != null) {
      if (!job.inEnsureCleanup) {
        final behavior = job.laneQueueBehavior;
        if (behavior == LaneQueueBehavior.dropIfBusy) {
          final existing = _laneQueues[lane];
          if (existing != null &&
              _hasSameSlotInLaneState(existing, job.slot, job.ancestorRunIds)) {
            _dropBeforeStart(job);
            return;
          }
        } else if (behavior == LaneQueueBehavior.replaceQueued) {
          final existing = _laneQueues[lane];
          if (existing != null && existing.queue.isNotEmpty) {
            List<_CoordinatedJob<S, E>>? evicted;
            existing.queue.removeWhere((queued) {
              if (identical(queued.slot, job.slot) &&
                  !queued.inEnsureCleanup &&
                  !job.ancestorRunIds.contains(queued.runId)) {
                (evicted ??= <_CoordinatedJob<S, E>>[]).add(queued);
                return true;
              }
              return false;
            });
            if (evicted != null) {
              if (identical(_laneQueues[lane], existing) &&
                  existing.holder == null &&
                  existing.queue.isEmpty) {
                _laneQueues.remove(lane);
              }
              for (final queued in evicted!) {
                _tapLaneQueueReplaced(
                  machine,
                  job.runId,
                  queued.runId,
                  lane,
                  queued.inEnsureCleanup,
                );
                _dropBeforeStart(queued);
              }
              if (!_acceptsJob(job) || job.waitToken!.isCancelled) {
                _cancelBeforeStart(job);
                return;
              }
            }
          }
        }
      }
      final laneState = _laneQueues[lane] ??= _LaneState<S, E>();
      final holder = laneState.holder;
      if (holder != null && job.ancestorRunIds.contains(holder.runId)) {
        // Re-entrant child dispatch shares the ancestor's lane hold so it
        // neither queues behind external waiters nor releases the lane early.
        job.ownsLaneHolder = false;
      } else if (holder != null || laneState.queue.isNotEmpty) {
        laneState.queue.addLast(job);
        if (!job.slot.usesDirectMachineToken ||
            job.externalCancelToken != null ||
            job.parentPlanToken != null) {
          var removed = false;
          late final VoidCallback detachToken;
          void onQueuedCancel() {
            if (removed) return;
            removed = true;
            detachToken();
            laneState.queue.remove(job);
            if (identical(_laneQueues[lane], laneState) &&
                laneState.holder == null &&
                laneState.queue.isEmpty) {
              _laneQueues.remove(lane);
            }
            job.detachWaitCancel = null;
            _cancelBeforeStart(job);
          }

          detachToken = job.waitToken!.addListener(onQueuedCancel);
          if (!removed) {
            job.detachWaitCancel = () {
              removed = true;
              detachToken();
            };
          }
        }
        return;
      } else {
        laneState.holder = job;
        job.ownsLaneHolder = true;
        _tapLaneAcquired(machine, job.runId, lane, job.ancestorRunIds);
      }
    }
    if (_deferBarrierLaunchDepth > 0) {
      (_deferredBarrierLaunches ??= <_CoordinatedJob<S, E>>[]).add(job);
      return;
    }
    _runNow(job);
  }

  void _dropBeforeStart(_CoordinatedJob<S, E> job) {
    final detach = job.detachWaitCancel;
    job.detachWaitCancel = null;
    detach?.call();
    _unregisterJob(job);
    job.jobCancel?.dispose();
    job.wasDropped = true;
    job.planOutcome ??= PlanOutcome.dropped;
    if (job.slot.isPlan) _tapPlanAborted(machine, job.runId, 'dropped');
    _tapRunAfterCompleted(machine, job.runId, job.slot.effectiveLane);
    job.notifyUnstartedOnce(machine, UnstartedEventReason.policyDropped);
    job.settleCaller();
    job.markRunSettled();
  }

  void _cancelBeforeStart(_CoordinatedJob<S, E> job) {
    final detach = job.detachWaitCancel;
    job.detachWaitCancel = null;
    detach?.call();
    _unregisterJob(job);
    job.jobCancel?.dispose();
    job.wasCancelled = true;
    job.planOutcome ??= PlanOutcome.cancelled;
    if (job.slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
    _tapRunAfterCompleted(machine, job.runId, job.slot.effectiveLane);
    job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
    job.settleCaller();
    job.markRunSettled();
  }

  void _runNow(_CoordinatedJob<S, E> job) {
    final slot = job.slot;
    final command = slot.command;
    final lane = slot.effectiveLane;
    if (!_acceptsJob(job) || job.waitToken!.isCancelled) {
      _abortBeforeCommand(job, lane);
      return;
    }
    for (final group in slot.cancelsGroups) {
      cancelGroup(group, GroupCancelReason(group, job.event), excludeJob: job);
    }
    final CancelToken effectiveToken;
    if (job.inEnsureCleanup) {
      effectiveToken = CancelToken.never;
    } else if (slot.cancelsSelfGroups) {
      final nonSelf = job.nonSelfWaitToken;
      if (nonSelf != null && nonSelf.isCancelled) {
        _abortBeforeCommand(job, lane);
        return;
      }
      effectiveToken = CancelToken.any(<CancelToken>[
        nonSelf ?? machine.cancelToken,
        for (final group in slot.cancelGroups)
          if (slot.cancelsGroups.contains(group)) groupToken(group),
      ], onListenerError: machine._reportError);
    } else {
      effectiveToken = job.waitToken!;
    }
    job.effectiveToken = effectiveToken;
    if (!_acceptsJob(job) || effectiveToken.isCancelled) {
      _abortBeforeCommand(job, lane);
      return;
    }

    if (command is _PlanCommand<S, E, dynamic>) {
      _runPlanJob(job, command, lane, effectiveToken);
      return;
    }

    final source = _Context<S, E>(
      machine,
      job.event,
      effectiveToken,
      emitFn: job.inEnsureCleanup ? machine._emitForCleanup : machine._emit,
      inEnsureCleanup: job.inEnsureCleanup,
    );
    var activeToken = effectiveToken;
    var cancelled = false;
    var hasError = false;
    void notifyCancel() {
      if (cancelled) return;
      cancelled = true;
      machine._notifyCommandCancel(
        command,
        job.event,
        activeToken.reason ?? const ExternalCancelReason(),
      );
    }

    var removeCancelListener = machine._commandObserverCount > 0
        ? activeToken.addListener(notifyCancel)
        : null;
    machine._notifyCommandStart(command, job.event);
    if (!_acceptsJob(job)) {
      removeCancelListener?.call();
      source.emitter.finish();
      _abortBeforeCommand(job, lane);
      return;
    }

    job.markExecutionStarted(machine);
    _tapRunStarted(
      machine,
      job.runId,
      job.event,
      lane,
      job.ancestorRunIds,
      job.replacedRunIds,
      job.inEnsureCleanup,
    );

    void finish() {
      removeCancelListener?.call();
      source.emitter.finish();
      job.jobCancel?.dispose();
      job.wasCancelled = cancelled || activeToken.isCancelled;
      _unregisterJob(job);
      _tapRunAfterCompleted(machine, job.runId, lane);
      // Settle barrier waiters while still holding the lane so waiters on this
      // lane enqueue ahead of synchronous observer dispatches.
      _deferBarrierLaunchDepth++;
      try {
        job.markRunSettled();
      } finally {
        _deferBarrierLaunchDepth--;
      }
      if (!hasError && !cancelled && !activeToken.isCancelled) {
        machine._notifyCommandComplete(command, job.event);
      }
      job.settleCaller();
      if (lane != null && job.ownsLaneHolder) {
        final laneState = _laneQueues[lane];
        if (laneState != null && identical(laneState.holder, job)) {
          laneState.holder = null;
          job.ownsLaneHolder = false;
          _tapLaneReleased(machine, job.runId, lane);
        }
      }
      if (_deferBarrierLaunchDepth == 0) {
        final deferred = _deferredBarrierLaunches;
        _deferredBarrierLaunches = null;
        if (deferred != null) {
          for (final ready in deferred) {
            if (!_acceptsJob(ready) ||
                (ready.waitToken?.isCancelled ?? false)) {
              _abortBeforeCommand(ready, ready.slot.effectiveLane);
            } else {
              _runNow(ready);
            }
          }
        }
      }
      if (lane != null) {
        _promoteLane(lane);
      }
    }

    final CommandContext<dynamic, dynamic> context;
    try {
      context = command.bindContext(source);
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        finish();
        rethrow;
      }
      hasError = true;
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
      machine._reportCommandError(command, job.event, error, stack);
      finish();
      return;
    }
    if (!identical(context.cancelToken, activeToken)) {
      removeCancelListener?.call();
      activeToken = context.cancelToken;
      removeCancelListener = machine._commandObserverCount > 0
          ? activeToken.addListener(notifyCancel)
          : null;
    }

    void markError() => hasError = true;
    void recordFailure(Object error, StackTrace stack) {
      hasError = true;
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
    }

    void recordAfterFailure(Object error, StackTrace stack) {
      if (job.failedError == null) {
        job.failedError = error;
        job.failedStack = stack;
        job.failedErrorReported = true;
      }
    }

    try {
      if (!context.cancelToken.isCancelled) {
        final beforeResult = command.before(context);
        if (beforeResult is Future<void>) {
          unawaited(
            _awaitBeforeExecuteAndFinish(
              beforeResult,
              command,
              context,
              job,
              markError,
              recordFailure,
              recordAfterFailure,
              finish,
            ),
          );
          return;
        }
        if (!context.cancelToken.isCancelled) {
          final executeResult = command.execute(context);
          if (executeResult is Future<void>) {
            unawaited(
              _awaitExecuteAndFinish(
                executeResult,
                command,
                context,
                job,
                markError,
                recordFailure,
                recordAfterFailure,
                finish,
              ),
            );
            return;
          }
        }
      }
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        try {
          final afterResult = _runAfter(
            command,
            context,
            job.event,
            markError,
            onErrorRecorded: recordAfterFailure,
          );
          if (afterResult is Future<void>) {
            unawaited(afterResult.whenComplete(finish));
          } else {
            finish();
          }
        } catch (_) {
          finish();
        }
        rethrow;
      }
      final FutureOr<void> recovery;
      try {
        recovery = _handleCommandFailure(
          command,
          context,
          job.event,
          error,
          stack,
          markError: markError,
          recordFailure: recordFailure,
        );
      } catch (innerError, innerStack) {
        if (_isTemporalViolation(innerError)) {
          job.temporalViolation = innerError;
          job.temporalViolationStack = innerStack;
          try {
            final afterResult = _runAfter(
              command,
              context,
              job.event,
              markError,
              onErrorRecorded: recordAfterFailure,
            );
            if (afterResult is Future<void>) {
              unawaited(afterResult.whenComplete(finish));
            } else {
              finish();
            }
          } catch (_) {
            finish();
          }
          rethrow;
        }
        finish();
        rethrow;
      }
      if (recovery is Future<void>) {
        unawaited(
          _awaitRecoveryAfterAndFinish(
            recovery,
            command,
            context,
            job,
            markError,
            recordAfterFailure,
            finish,
          ),
        );
        return;
      }
    }

    final FutureOr<void> afterResult;
    try {
      afterResult = _runAfter(
        command,
        context,
        job.event,
        markError,
        onErrorRecorded: recordAfterFailure,
      );
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
      }
      finish();
      rethrow;
    }
    if (afterResult is Future<void>) {
      unawaited(
        afterResult.then<void>(
          (_) => finish(),
          onError: (Object error, StackTrace stack) {
            if (_isTemporalViolation(error)) {
              job.temporalViolation = error;
              job.temporalViolationStack = stack;
            }
            finish();
            Error.throwWithStackTrace(error, stack);
          },
        ),
      );
    } else {
      finish();
    }
  }

  void _runPlanJob(
    _CoordinatedJob<S, E> job,
    _PlanCommand<S, E, dynamic> command,
    CommandLane? lane,
    CancelToken effectiveToken,
  ) {
    job.markExecutionStarted(machine);
    _tapRunStarted(
      machine,
      job.runId,
      job.event,
      lane,
      job.ancestorRunIds,
      job.replacedRunIds,
      job.inEnsureCleanup,
    );

    void finish(PlanOutcome outcome) {
      job.planOutcome = outcome;
      job.wasCancelled = outcome == PlanOutcome.cancelled;
      job.wasDropped = outcome == PlanOutcome.dropped;
      job.jobCancel?.dispose();
      _unregisterJob(job);
      _tapRunAfterCompleted(machine, job.runId, lane);
      _deferBarrierLaunchDepth++;
      try {
        job.markRunSettled();
      } finally {
        _deferBarrierLaunchDepth--;
      }
      job.settleCaller();
      if (lane != null && job.ownsLaneHolder) {
        final laneState = _laneQueues[lane];
        if (laneState != null && identical(laneState.holder, job)) {
          laneState.holder = null;
          job.ownsLaneHolder = false;
          _tapLaneReleased(machine, job.runId, lane);
        }
      }
      if (_deferBarrierLaunchDepth == 0) {
        final deferred = _deferredBarrierLaunches;
        _deferredBarrierLaunches = null;
        if (deferred != null) {
          for (final ready in deferred) {
            if (!_acceptsJob(ready) ||
                (ready.waitToken?.isCancelled ?? false)) {
              _abortBeforeCommand(ready, ready.slot.effectiveLane);
            } else {
              _runNow(ready);
            }
          }
        }
      }
      if (lane != null) {
        _promoteLane(lane);
      }
    }

    final CommandPlan<S, E> plan;
    try {
      plan = command.buildForEvent(job.event);
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        finish(PlanOutcome.failed);
        if (!job.slot.isTemporaryPlanSlot) {
          rethrow;
        }
        return;
      }
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
      _tapPlanAborted(machine, job.runId, 'failed');
      machine._reportError(error, stack);
      finish(PlanOutcome.failed);
      return;
    }

    final runner = _PlanRunner<S, E>(machine, job, lane);
    final rootErrors = _PlanErrorSlot();
    final FutureOr<PlanOutcome> result;
    try {
      result = runner.execute(
        plan,
        cancelToken: effectiveToken,
        inEnsureCleanup: job.inEnsureCleanup,
        errorSlot: rootErrors,
        suppressAbortTap: false,
      );
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        job.temporalViolation = error;
        job.temporalViolationStack = stack;
        finish(PlanOutcome.failed);
        if (!job.slot.isTemporaryPlanSlot) {
          rethrow;
        }
        return;
      }
      job.failedError = error;
      job.failedStack = stack;
      job.failedErrorReported = true;
      _tapPlanAborted(machine, job.runId, 'failed');
      machine._reportError(error, stack);
      finish(PlanOutcome.failed);
      return;
    }

    void completePlan(PlanOutcome outcome) {
      if (outcome == PlanOutcome.failed && rootErrors.error != null) {
        job.failedError = rootErrors.error;
        job.failedStack = rootErrors.stackTrace ?? StackTrace.current;
        job.failedErrorReported = rootErrors.reported;
        if (!rootErrors.reported) {
          rootErrors.reported = true;
          machine._reportError(job.failedError!, job.failedStack!);
        }
      }
      finish(outcome);
    }

    if (result is Future<PlanOutcome>) {
      unawaited(
        result.then<void>(
          completePlan,
          onError: (Object error, StackTrace stack) {
            if (_isTemporalViolation(error)) {
              job.temporalViolation = error;
              job.temporalViolationStack = stack;
              finish(PlanOutcome.failed);
              if (!job.slot.isTemporaryPlanSlot) {
                Error.throwWithStackTrace(error, stack);
              }
              return;
            }
            job.failedError = error;
            job.failedStack = stack;
            job.failedErrorReported = true;
            _tapPlanAborted(machine, job.runId, 'failed');
            machine._reportError(error, stack);
            finish(PlanOutcome.failed);
          },
        ),
      );
    } else {
      completePlan(result);
    }
  }

  FutureOr<void> _handleCommandFailure(
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    Object error,
    StackTrace stack, {
    required void Function() markError,
    void Function(Object error, StackTrace stack)? recordFailure,
  }) {
    if (error is CancelledException && context.cancelToken.isCancelled) {
      return null;
    }
    if (recordFailure != null) {
      recordFailure(error, stack);
    } else {
      markError();
    }
    machine._reportCommandError(command, event, error, stack);
    if (context.cancelToken.isCancelled) return null;
    return machine._consumeCommand(
      command,
      event,
      () => command.onError(context, error, stack),
      onThrown: markError,
    );
  }

  FutureOr<void> _runAfter(
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    Object? event,
    void Function() markError, {
    void Function(Object error, StackTrace stack)? onErrorRecorded,
  }) => machine._consumeCommand(
    command,
    event,
    () => command.after(context),
    onThrown: markError,
    onErrorRecorded: onErrorRecorded,
  );

  Future<void> _awaitBeforeExecuteAndFinish(
    Future<void> pendingBefore,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    _CoordinatedJob<S, E> job,
    void Function() markError,
    void Function(Object error, StackTrace stack) recordFailure,
    void Function(Object error, StackTrace stack) recordAfterFailure,
    VoidCallback finish,
  ) async {
    Object? violation;
    StackTrace? violationStack;
    try {
      try {
        await pendingBefore;
        if (!context.cancelToken.isCancelled) {
          final execResult = command.execute(context);
          if (execResult is Future<void>) {
            await execResult;
          }
        }
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          violation = error;
          violationStack = stack;
          job.temporalViolation = error;
          job.temporalViolationStack = stack;
        } else {
          try {
            final recovery = _handleCommandFailure(
              command,
              context,
              job.event,
              error,
              stack,
              markError: markError,
              recordFailure: recordFailure,
            );
            if (recovery is Future<void>) {
              await recovery;
            }
          } catch (innerError, innerStack) {
            if (_isTemporalViolation(innerError)) {
              violation = innerError;
              violationStack = innerStack;
              job.temporalViolation = innerError;
              job.temporalViolationStack = innerStack;
            } else {
              rethrow;
            }
          }
        }
      }
      try {
        final afterResult = _runAfter(
          command,
          context,
          job.event,
          markError,
          onErrorRecorded: recordAfterFailure,
        );
        if (afterResult is Future<void>) {
          await afterResult;
        }
      } catch (error, stack) {
        if (violation == null) {
          if (_isTemporalViolation(error)) {
            job.temporalViolation = error;
            job.temporalViolationStack = stack;
          }
          rethrow;
        }
      }
      if (violation != null) {
        Error.throwWithStackTrace(violation, violationStack!);
      }
    } finally {
      finish();
    }
  }

  Future<void> _awaitExecuteAndFinish(
    Future<void> pendingExecute,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    _CoordinatedJob<S, E> job,
    void Function() markError,
    void Function(Object error, StackTrace stack) recordFailure,
    void Function(Object error, StackTrace stack) recordAfterFailure,
    VoidCallback finish,
  ) async {
    Object? violation;
    StackTrace? violationStack;
    try {
      try {
        await pendingExecute;
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          violation = error;
          violationStack = stack;
          job.temporalViolation = error;
          job.temporalViolationStack = stack;
        } else {
          try {
            final recovery = _handleCommandFailure(
              command,
              context,
              job.event,
              error,
              stack,
              markError: markError,
              recordFailure: recordFailure,
            );
            if (recovery is Future<void>) {
              await recovery;
            }
          } catch (innerError, innerStack) {
            if (_isTemporalViolation(innerError)) {
              violation = innerError;
              violationStack = innerStack;
              job.temporalViolation = innerError;
              job.temporalViolationStack = innerStack;
            } else {
              rethrow;
            }
          }
        }
      }
      try {
        final afterResult = _runAfter(
          command,
          context,
          job.event,
          markError,
          onErrorRecorded: recordAfterFailure,
        );
        if (afterResult is Future<void>) {
          await afterResult;
        }
      } catch (error, stack) {
        if (violation == null) {
          if (_isTemporalViolation(error)) {
            job.temporalViolation = error;
            job.temporalViolationStack = stack;
          }
          rethrow;
        }
      }
      if (violation != null) {
        Error.throwWithStackTrace(violation, violationStack!);
      }
    } finally {
      finish();
    }
  }

  Future<void> _awaitRecoveryAfterAndFinish(
    Future<void> pendingRecovery,
    Command<dynamic, dynamic> command,
    CommandContext<dynamic, dynamic> context,
    _CoordinatedJob<S, E> job,
    void Function() markError,
    void Function(Object error, StackTrace stack) recordAfterFailure,
    VoidCallback finish,
  ) async {
    Object? violation;
    StackTrace? violationStack;
    try {
      try {
        await pendingRecovery;
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          violation = error;
          violationStack = stack;
          job.temporalViolation = error;
          job.temporalViolationStack = stack;
        } else {
          rethrow;
        }
      }
      try {
        final afterResult = _runAfter(
          command,
          context,
          job.event,
          markError,
          onErrorRecorded: recordAfterFailure,
        );
        if (afterResult is Future<void>) {
          await afterResult;
        }
      } catch (error, stack) {
        if (violation == null) {
          if (_isTemporalViolation(error)) {
            job.temporalViolation = error;
            job.temporalViolationStack = stack;
          }
          rethrow;
        }
      }
      if (violation != null) {
        Error.throwWithStackTrace(violation, violationStack!);
      }
    } finally {
      finish();
    }
  }

  void _abortBeforeCommand(_CoordinatedJob<S, E> job, CommandLane? lane) {
    _unregisterJob(job);
    job.wasCancelled = true;
    job.planOutcome ??= PlanOutcome.cancelled;
    if (job.slot.isPlan) _tapPlanAborted(machine, job.runId, 'cancelled');
    _tapRunAfterCompleted(machine, job.runId, lane);
    if (lane != null && job.ownsLaneHolder) {
      final laneState = _laneQueues[lane];
      if (laneState != null && identical(laneState.holder, job)) {
        laneState.holder = null;
        job.ownsLaneHolder = false;
        _tapLaneReleased(machine, job.runId, lane);
      }
    }
    job.jobCancel?.dispose();
    job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
    job.settleCaller();
    job.markRunSettled();
    if (lane != null) {
      _promoteLane(lane);
    }
  }

  void _promoteLane(CommandLane lane) {
    if (_promotingLanes.contains(lane)) return;
    _promotingLanes.add(lane);
    try {
      while (true) {
        final laneState = _laneQueues[lane];
        if (laneState == null) return;
        if (laneState.holder != null || laneState.queue.isEmpty) {
          if (identical(_laneQueues[lane], laneState) &&
              laneState.holder == null &&
              laneState.queue.isEmpty) {
            _laneQueues.remove(lane);
          }
          return;
        }
        final next = laneState.queue.removeFirst();
        final detachWait = next.detachWaitCancel;
        next.detachWaitCancel = null;
        detachWait?.call();
        if (!_acceptsJob(next) || (next.waitToken?.isCancelled ?? false)) {
          _cancelBeforeStart(next);
          continue;
        }
        laneState.holder = next;
        next.ownsLaneHolder = true;
        _tapLaneAcquired(machine, next.runId, lane, next.ancestorRunIds);
        _runNow(next);
      }
    } finally {
      _promotingLanes.remove(lane);
    }
  }

  void cancelAll(CancelReason reason) {
    for (final slot in machine._orderedSlots) {
      slot.cancelDebounced(reason: UnstartedEventReason.cancelled);
    }
    final deferred = _deferredBarrierLaunches;
    if (deferred != null && deferred.isNotEmpty) {
      final keptDeferred = <_CoordinatedJob<S, E>>[];
      final abortedDeferred = <_CoordinatedJob<S, E>>[];
      for (final ready in List<_CoordinatedJob<S, E>>.of(deferred)) {
        if (ready.inEnsureCleanup) {
          keptDeferred.add(ready);
        } else {
          abortedDeferred.add(ready);
        }
      }
      _deferredBarrierLaunches = keptDeferred.isEmpty ? null : keptDeferred;
      for (final ready in abortedDeferred) {
        _abortBeforeCommand(ready, ready.slot.effectiveLane);
      }
    }
    if (_laneQueues.isNotEmpty) {
      for (final laneState in List<_LaneState<S, E>>.of(_laneQueues.values)) {
        final kept = Queue<_CoordinatedJob<S, E>>();
        while (laneState.queue.isNotEmpty) {
          final queued = laneState.queue.removeFirst();
          if (queued.inEnsureCleanup) {
            kept.addLast(queued);
          } else {
            _cancelBeforeStart(queued);
          }
        }
        laneState.queue.addAll(kept);
      }
      _laneQueues.removeWhere(
        (_, laneState) => laneState.holder == null && laneState.queue.isEmpty,
      );
    }
    for (final slot in machine._orderedSlots) {
      if (slot.admittedJobs.isEmpty) continue;
      for (final job in List<_CoordinatedJob<S, E>>.of(slot.admittedJobs)) {
        if (job.inEnsureCleanup) continue;
        try {
          job.jobCancel?.cancel(reason);
        } catch (error, stack) {
          machine._reportError(error, stack);
        }
        job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
        job.settleCaller();
      }
    }
    if (_activeRunPlanJobs.isNotEmpty) {
      for (final job in List<_CoordinatedJob<S, E>>.of(_activeRunPlanJobs)) {
        if (job.inEnsureCleanup) continue;
        try {
          job.jobCancel?.cancel(reason);
        } catch (error, stack) {
          machine._reportError(error, stack);
        }
        job.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
        job.settleCaller();
      }
    }
  }

  void dispose() {
    for (final groupController in _groupControllers.values) {
      groupController.dispose();
    }
    _groupControllers.clear();
    _groupRuns.clear();
    _laneRuns.clear();
    if (_laneQueues.isNotEmpty) {
      for (final entry in List<MapEntry<CommandLane, _LaneState<S, E>>>.of(
        _laneQueues.entries,
      )) {
        final holder = entry.value.holder;
        if (holder != null && holder.ownsLaneHolder) {
          entry.value.holder = null;
          holder.ownsLaneHolder = false;
          _tapLaneReleased(machine, holder.runId, entry.key);
        }
      }
    }
    _laneQueues.clear();
    _promotingLanes.clear();
    _activeRunPlanJobs.clear();
    final deferred = _deferredBarrierLaunches;
    _deferredBarrierLaunches = null;
    if (deferred != null) {
      for (final ready in deferred) {
        ready.wasCancelled = true;
        ready.planOutcome ??= PlanOutcome.cancelled;
        ready.jobCancel?.dispose();
        ready.notifyUnstartedOnce(machine, UnstartedEventReason.cancelled);
        ready.settleCaller();
        ready.markRunSettled();
      }
    }
  }
}
