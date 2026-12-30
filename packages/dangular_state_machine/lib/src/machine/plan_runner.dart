part of 'command_state_machine.dart';

final class _DirectPlanEvent {
  const _DirectPlanEvent();
}

final class _PlanCommand<S, E, Ev> extends Command<S, Ev> {
  const _PlanCommand(this.buildPlan, this.policy);

  final CommandPlan<S, E> Function(Ev event) buildPlan;
  @override
  final CommandPolicy policy;

  @override
  Type get eventType => Ev;

  CommandPlan<S, E> buildForEvent(Object? event) => buildPlan(event as Ev);

  @override
  void execute(CommandContext<S, Ev> context) {}
}

final class _PlanErrorSlot {
  Object? error;
  StackTrace? stackTrace;
  bool reported = false;

  void set(Object err, StackTrace stack, {required bool reported}) {
    error = err;
    stackTrace = stack;
    this.reported = reported;
  }

  void clear() {
    error = null;
    stackTrace = null;
    reported = false;
  }
}

final class _PlanContext<S, E> implements CommandPlanContext<S, E> {
  const _PlanContext(this._machine, this.cancelToken, this._inEnsureCleanup);

  final CommandStateMachine<S, E> _machine;
  final bool _inEnsureCleanup;

  @override
  final CancelToken cancelToken;

  @override
  S get currentState => _machine.state.value;

  @override
  S? get currentStateOrNull => _machine.state.valueOrNull;

  @override
  bool get hasState => _machine.state.hasValue;

  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      _machine.reportError(error, stackTrace);

  @override
  T? capability<T extends Object>() => _inEnsureCleanup
      ? _machine._capabilityForCleanup<T>()
      : _machine.capability<T>();
}

final class _PlanRunner<S, E> {
  _PlanRunner(this.machine, this.parentJob, this.lane)
    : childAncestors = Set<int>.unmodifiable(<int>{
        ...parentJob.ancestorRunIds,
        parentJob.runId,
      });

  final CommandStateMachine<S, E> machine;
  final _CoordinatedJob<S, E> parentJob;
  final CommandLane? lane;
  final Set<int> childAncestors;
  int _stepIndex = 0;

  int _nextStepIndex() => _stepIndex++;

  FutureOr<PlanOutcome> execute(
    CommandPlan<S, E> plan, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    switch (plan) {
      case EmptyCommandPlan<S, E>():
        return PlanOutcome.completed;

      case GuardCommandPlan<S, E>(:final predicate):
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapPlanStepStarted(
          machine,
          parentJob.runId,
          'guard',
          _nextStepIndex(),
        );
        final bool passed;
        try {
          passed = predicate(
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (error, stack) {
          if (_isTemporalViolation(error)) rethrow;
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        if (!passed) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'dropped');
          }
          return PlanOutcome.dropped;
        }
        return PlanOutcome.completed;

      case WhenCommandPlan<S, E>(
        :final predicate,
        :final thenPlan,
        :final elsePlan,
      ):
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapPlanStepStarted(machine, parentJob.runId, 'when', _nextStepIndex());
        final bool takeThen;
        try {
          takeThen = predicate(
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (error, stack) {
          if (_isTemporalViolation(error)) rethrow;
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return execute(
          takeThen ? thenPlan : elsePlan,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case BranchCommandPlan<S, E>(:final select):
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapPlanStepStarted(
          machine,
          parentJob.runId,
          'branch',
          _nextStepIndex(),
        );
        final CommandPlan<S, E> chosen;
        try {
          chosen = select(
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (error, stack) {
          if (_isTemporalViolation(error)) rethrow;
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return execute(
          chosen,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case SequenceCommandPlan<S, E>(:final steps):
        return _executeSequence(
          steps,
          0,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case DispatchCommandPlan<S, E>(:final event, :final onDrop):
        return _executeDispatch(
          event,
          onDrop,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case AwaitEffectCommandPlan<dynamic, dynamic, dynamic>():
        return (plan as AwaitEffectCommandPlan<S, E, dynamic>)
            .withEffectType<FutureOr<PlanOutcome>>(
              <EffectR>(typed) => _executeAwaitEffect<EffectR>(
                typed,
                cancelToken: cancelToken,
                inEnsureCleanup: inEnsureCleanup,
                errorSlot: errorSlot,
                suppressAbortTap: suppressAbortTap,
              ),
            );

      case RecoverCommandPlan<S, E>(:final body, :final onError):
        return _executeRecover(
          body,
          onError,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );

      case EnsureCommandPlan<S, E>(:final body, :final cleanup):
        return _executeEnsure(
          body,
          cleanup,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );
    }
  }

  FutureOr<PlanOutcome> _executeSequence(
    List<CommandPlan<S, E>> steps,
    int index, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    for (var i = index; i < steps.length; i++) {
      if (cancelToken.isCancelled) {
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      final result = execute(
        steps[i],
        cancelToken: cancelToken,
        inEnsureCleanup: inEnsureCleanup,
        errorSlot: errorSlot,
        suppressAbortTap: suppressAbortTap,
      );
      if (result is Future<PlanOutcome>) {
        return result.then((outcome) {
          if (outcome != PlanOutcome.completed) return outcome;
          return _executeSequence(
            steps,
            i + 1,
            cancelToken: cancelToken,
            inEnsureCleanup: inEnsureCleanup,
            errorSlot: errorSlot,
            suppressAbortTap: suppressAbortTap,
          );
        });
      }
      if (result != PlanOutcome.completed) return result;
    }
    return PlanOutcome.completed;
  }

  bool _hasCompletable(Object? candidate) {
    if (candidate is CompletableEvent) return true;
    return candidate is DelegatableEvent && candidate.event is CompletableEvent;
  }

  FutureOr<PlanOutcome> _executeDispatch(
    E event,
    PlanDropBehavior onDrop, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    final dispatchId = ++machine._nextDispatchId;
    _tapEventDispatched(machine, dispatchId, event);
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      machine._notifyUnstartedEvent(
        event,
        UnstartedEventReason.cancelled,
        dispatchId: dispatchId,
      );
      _settleOrphanCompletable(event);
      return PlanOutcome.cancelled;
    }
    _tapPlanStepStarted(machine, parentJob.runId, 'dispatch', _nextStepIndex());
    final unwrapped = machine._safeUnwrap(event);
    final hasSeparateUnwrapped =
        unwrapped != null && !identical(unwrapped, event);
    void settleChildCompletable() {
      _settleOrphanCompletable(event);
      if (hasSeparateUnwrapped) {
        _settleOrphanCompletable(unwrapped);
      }
    }

    final eventToken = inEnsureCleanup
        ? null
        : machine._safeEventCancelToken(event);
    if (eventToken != null && eventToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      machine._notifyUnstartedEvent(
        event,
        UnstartedEventReason.cancelled,
        dispatchId: dispatchId,
      );
      settleChildCompletable();
      return PlanOutcome.cancelled;
    }

    final resolved = machine._resolveRunner(event, unwrapped);
    if (resolved == null) {
      errorSlot.set(
        StateError('No command for ${event.runtimeType}.'),
        StackTrace.current,
        reported: false,
      );
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'failed');
      }
      machine._notifyUnstartedEvent(
        event,
        UnstartedEventReason.unhandled,
        dispatchId: dispatchId,
      );
      settleChildCompletable();
      return PlanOutcome.failed;
    }
    final (slot, matchedEvent) = resolved;
    final queueBehavior = inEnsureCleanup
        ? LaneQueueBehavior.enqueue
        : machine._safeLaneQueueBehavior(event);
    final needsSettlement =
        _hasCompletable(event) ||
        (hasSeparateUnwrapped && _hasCompletable(unwrapped));
    final childJob = slot.addChild(
      matchedEvent,
      originalEvent: event,
      dispatchId: dispatchId,
      ancestorRunIds: childAncestors,
      inEnsureCleanup: inEnsureCleanup,
      parentPlanToken: cancelToken,
      externalCancelToken: eventToken,
      laneQueueBehavior: queueBehavior,
      onSettled: needsSettlement ? settleChildCompletable : null,
      parentJob: parentJob,
    );

    PlanOutcome interpret() {
      if (childJob.temporalViolation != null) {
        Error.throwWithStackTrace(
          childJob.temporalViolation!,
          childJob.temporalViolationStack ?? StackTrace.current,
        );
      }
      if (childJob.wasDropped) {
        if (onDrop == PlanDropBehavior.continuePlan) {
          return PlanOutcome.completed;
        }
        if (inEnsureCleanup) {
          machine._reportError(
            StateError(
              'CommandPlan.ensure cleanup dispatch ${event.runtimeType} was '
              'dropped.',
            ),
            StackTrace.current,
          );
        }
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'dropped');
        }
        return PlanOutcome.dropped;
      }
      if (childJob.failedError != null) {
        errorSlot.set(
          childJob.failedError!,
          childJob.failedStack ?? StackTrace.current,
          reported: childJob.failedErrorReported,
        );
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'failed');
        }
        return PlanOutcome.failed;
      }
      if (childJob.wasCancelled || cancelToken.isCancelled) {
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      return PlanOutcome.completed;
    }

    if (childJob._runSettled) return interpret();
    final done = Completer<PlanOutcome>();
    childJob.addRunSettledListener(() {
      if (done.isCompleted) return;
      try {
        done.complete(interpret());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  FutureOr<PlanOutcome> _executeAwaitEffect<EffectR>(
    AwaitEffectCommandPlan<S, E, EffectR> node, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      return PlanOutcome.cancelled;
    }
    _tapPlanStepStarted(
      machine,
      parentJob.runId,
      'awaitEffect',
      _nextStepIndex(),
    );

    final planCtx = _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup);
    var cancelFired = false;
    var finished = false;
    Completer<PlanOutcome>? race;
    VoidCallback? detachCancel;

    void handleCancel() {
      if (finished || cancelFired) return;
      cancelFired = true;
      detachCancel?.call();
      detachCancel = null;
      FutureOr<void> cancelRes;
      try {
        cancelRes = node.onCancel?.call();
      } catch (error, stack) {
        if (_isTemporalViolation(error)) {
          final activeRace = race;
          if (activeRace != null && !activeRace.isCompleted) {
            activeRace.completeError(error, stack);
            return;
          }
          rethrow;
        }
        machine._reportError(error, stack);
        cancelRes = null;
      }
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      if (cancelRes is Future<void>) {
        unawaited(
          cancelRes.then<void>(
            (_) {
              final activeRace = race;
              if (activeRace != null && !activeRace.isCompleted) {
                activeRace.complete(PlanOutcome.cancelled);
              }
            },
            onError: (Object error, StackTrace stack) {
              final activeRace = race;
              if (_isTemporalViolation(error)) {
                if (activeRace != null && !activeRace.isCompleted) {
                  activeRace.completeError(error, stack);
                }
                return;
              }
              machine._reportError(error, stack);
              if (activeRace != null && !activeRace.isCompleted) {
                activeRace.complete(PlanOutcome.cancelled);
              }
            },
          ),
        );
      } else {
        final activeRace = race;
        if (activeRace != null && !activeRace.isCompleted) {
          activeRace.complete(PlanOutcome.cancelled);
        }
      }
    }

    PlanOutcome continueWith(EffectR value) {
      return PlanOutcome.completed;
    }

    FutureOr<PlanOutcome> afterValue(EffectR value) {
      if (cancelFired || cancelToken.isCancelled) {
        if (!suppressAbortTap && !cancelFired) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      final next = node.next;
      if (next == null) return continueWith(value);
      final CommandPlan<S, E> nextPlan;
      try {
        nextPlan = next(value, planCtx);
      } catch (error, stack) {
        if (_isTemporalViolation(error)) rethrow;
        errorSlot.set(error, stack, reported: false);
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'failed');
        }
        return PlanOutcome.failed;
      }
      return execute(
        nextPlan,
        cancelToken: cancelToken,
        inEnsureCleanup: inEnsureCleanup,
        errorSlot: errorSlot,
        suppressAbortTap: suppressAbortTap,
      );
    }

    FutureOr<EffectR> effectResult;
    try {
      effectResult = node.run(planCtx);
    } catch (error, stack) {
      finished = true;
      if (_isTemporalViolation(error)) rethrow;
      if (error is CancelledException && cancelToken.isCancelled) {
        if (!suppressAbortTap) {
          _tapPlanAborted(machine, parentJob.runId, 'cancelled');
        }
        return PlanOutcome.cancelled;
      }
      errorSlot.set(error, stack, reported: false);
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'failed');
      }
      return PlanOutcome.failed;
    }

    if (effectResult is Future<EffectR>) {
      final activeRace = Completer<PlanOutcome>();
      race = activeRace;
      detachCancel = cancelToken.addListener(handleCancel);
      effectResult.then<void>(
        (value) {
          if (finished || cancelFired) return;
          finished = true;
          detachCancel?.call();
          detachCancel = null;
          try {
            final nextOutcome = afterValue(value);
            if (nextOutcome is Future<PlanOutcome>) {
              unawaited(
                nextOutcome.then<void>(
                  (o) {
                    if (!activeRace.isCompleted) activeRace.complete(o);
                  },
                  onError: (Object error, StackTrace stack) {
                    if (!activeRace.isCompleted) {
                      activeRace.completeError(error, stack);
                    }
                  },
                ),
              );
            } else if (!activeRace.isCompleted) {
              activeRace.complete(nextOutcome);
            }
          } catch (error, stack) {
            if (!activeRace.isCompleted) activeRace.completeError(error, stack);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (finished || cancelFired) return;
          finished = true;
          detachCancel?.call();
          detachCancel = null;
          if (_isTemporalViolation(error)) {
            if (!activeRace.isCompleted) activeRace.completeError(error, stack);
            return;
          }
          if (error is CancelledException && cancelToken.isCancelled) {
            if (!suppressAbortTap) {
              _tapPlanAborted(machine, parentJob.runId, 'cancelled');
            }
            if (!activeRace.isCompleted) {
              activeRace.complete(PlanOutcome.cancelled);
            }
            return;
          }
          errorSlot.set(error, stack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          if (!activeRace.isCompleted) {
            activeRace.complete(PlanOutcome.failed);
          }
        },
      );
      return activeRace.future;
    }

    finished = true;
    return afterValue(effectResult);
  }

  FutureOr<PlanOutcome> _executeRecover(
    CommandPlan<S, E> body,
    CommandPlan<S, E> Function(
      Object error,
      StackTrace stackTrace,
      CommandPlanContext<S, E> context,
    )
    onError, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      return PlanOutcome.cancelled;
    }
    final bodyErrors = _PlanErrorSlot();
    final bodyResult = execute(
      body,
      cancelToken: cancelToken,
      inEnsureCleanup: inEnsureCleanup,
      errorSlot: bodyErrors,
      suppressAbortTap: true,
    );

    FutureOr<PlanOutcome> handleOutcome(PlanOutcome outcome) {
      if (outcome == PlanOutcome.failed) {
        if (cancelToken.isCancelled) {
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'cancelled');
          }
          return PlanOutcome.cancelled;
        }
        _tapRecoverStarted(machine, parentJob.runId);
        final err = bodyErrors.error ?? StateError('Plan step failed.');
        final stack = bodyErrors.stackTrace ?? StackTrace.current;
        final CommandPlan<S, E> fallback;
        try {
          fallback = onError(
            err,
            stack,
            _PlanContext<S, E>(machine, cancelToken, inEnsureCleanup),
          );
        } catch (fallbackErr, fallbackStack) {
          if (_isTemporalViolation(fallbackErr)) rethrow;
          errorSlot.set(fallbackErr, fallbackStack, reported: false);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return execute(
          fallback,
          cancelToken: cancelToken,
          inEnsureCleanup: inEnsureCleanup,
          errorSlot: errorSlot,
          suppressAbortTap: suppressAbortTap,
        );
      }
      if (outcome != PlanOutcome.completed && !suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, outcome.name);
      }
      return outcome;
    }

    if (bodyResult is Future<PlanOutcome>) {
      return bodyResult.then(handleOutcome);
    }
    return handleOutcome(bodyResult);
  }

  FutureOr<PlanOutcome> _executeEnsure(
    CommandPlan<S, E> body,
    CommandPlan<S, E> cleanup, {
    required CancelToken cancelToken,
    required bool inEnsureCleanup,
    required _PlanErrorSlot errorSlot,
    required bool suppressAbortTap,
  }) {
    if (cancelToken.isCancelled) {
      if (!suppressAbortTap) {
        _tapPlanAborted(machine, parentJob.runId, 'cancelled');
      }
      return PlanOutcome.cancelled;
    }
    final ensureCompleter = Completer<void>();
    final ensureFuture = ensureCompleter.future;
    machine._activeEnsures.add(ensureFuture);
    parentJob.incrementActiveEnsure();
    var ensureReleased = false;

    void releaseEnsureHandle() {
      if (ensureReleased) return;
      ensureReleased = true;
      machine._activeEnsures.remove(ensureFuture);
      parentJob.decrementActiveEnsure();
      if (!ensureCompleter.isCompleted) {
        ensureCompleter.complete();
      }
    }

    FutureOr<PlanOutcome> runCleanup(PlanOutcome bodyOutcome) {
      _tapEnsureStarted(machine, parentJob.runId, lane);
      final cleanupErrors = _PlanErrorSlot();
      void finishCleanupTap() {
        _tapEnsureCompleted(machine, parentJob.runId, lane);
        releaseEnsureHandle();
      }

      PlanOutcome combine(PlanOutcome cleanupOutcome) {
        if (cleanupOutcome == PlanOutcome.failed &&
            cleanupErrors.error != null) {
          if (!cleanupErrors.reported) {
            cleanupErrors.reported = true;
            machine._reportError(
              cleanupErrors.error!,
              cleanupErrors.stackTrace ?? StackTrace.current,
            );
          }
          if (bodyOutcome == PlanOutcome.completed) {
            errorSlot.set(
              cleanupErrors.error!,
              cleanupErrors.stackTrace ?? StackTrace.current,
              reported: true,
            );
            if (!suppressAbortTap) {
              _tapPlanAborted(machine, parentJob.runId, 'failed');
            }
            return PlanOutcome.failed;
          }
        }
        return bodyOutcome;
      }

      FutureOr<PlanOutcome> cleanupResult;
      try {
        cleanupResult = execute(
          cleanup,
          cancelToken: CancelToken.never,
          inEnsureCleanup: true,
          errorSlot: cleanupErrors,
          suppressAbortTap: true,
        );
      } catch (error, stack) {
        finishCleanupTap();
        if (_isTemporalViolation(error)) rethrow;
        machine._reportError(error, stack);
        if (bodyOutcome == PlanOutcome.completed) {
          errorSlot.set(error, stack, reported: true);
          if (!suppressAbortTap) {
            _tapPlanAborted(machine, parentJob.runId, 'failed');
          }
          return PlanOutcome.failed;
        }
        return bodyOutcome;
      }
      if (cleanupResult is Future<PlanOutcome>) {
        return cleanupResult.then(
          (outcome) {
            finishCleanupTap();
            return combine(outcome);
          },
          onError: (Object error, StackTrace stack) {
            finishCleanupTap();
            if (_isTemporalViolation(error)) {
              Error.throwWithStackTrace(error, stack);
            }
            machine._reportError(error, stack);
            if (bodyOutcome == PlanOutcome.completed) {
              errorSlot.set(error, stack, reported: true);
              if (!suppressAbortTap) {
                _tapPlanAborted(machine, parentJob.runId, 'failed');
              }
              return PlanOutcome.failed;
            }
            return bodyOutcome;
          },
        );
      }
      finishCleanupTap();
      return combine(cleanupResult);
    }

    FutureOr<PlanOutcome> bodyResult;
    try {
      bodyResult = execute(
        body,
        cancelToken: cancelToken,
        inEnsureCleanup: inEnsureCleanup,
        errorSlot: errorSlot,
        suppressAbortTap: suppressAbortTap,
      );
    } catch (error, stack) {
      if (_isTemporalViolation(error)) {
        releaseEnsureHandle();
        rethrow;
      }
      errorSlot.set(error, stack, reported: false);
      return runCleanup(PlanOutcome.failed);
    }
    if (bodyResult is Future<PlanOutcome>) {
      return bodyResult.then(
        runCleanup,
        onError: (Object error, StackTrace stack) {
          if (_isTemporalViolation(error)) {
            releaseEnsureHandle();
            Error.throwWithStackTrace(error, stack);
          }
          errorSlot.set(error, stack, reported: false);
          return runCleanup(PlanOutcome.failed);
        },
      );
    }
    return runCleanup(bodyResult);
  }
}
