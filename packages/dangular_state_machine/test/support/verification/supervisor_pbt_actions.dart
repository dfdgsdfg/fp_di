part of 'atomic_pbt_actions.dart';

/// Reusable one-operation [PbtAction] builders for [StateMachineSupervisor]
/// and [StateMachinePlanKeySource] harnesses.
abstract final class SupervisorPbtActions {
  /// Builds an atomic action starting `supervisor.init()` without blocking.
  static PbtAction<H> init<H, K, S, E>({
    String name = 'supervisor_init',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    bool allowAlreadyInitialized = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final sup = supervisorOf(host);
      return (allowAlreadyInitialized || !sup.isInitialized) &&
          (allowClosed ||
              (!sup.isDisposing && !sup.isDisposed && !sup.isCancelled)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final future = supervisorOf(host).init();
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `transitionTo` or `tryTransitionTo`.
  static PbtAction<H> transitionTo<H, K, S, E>({
    String name = 'supervisor_transition',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    required K Function(H host, PbtContext ctx) targetOf,
    bool useTry = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, K target, Future<Object?> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, K target)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final sup = supervisorOf(host);
      return (allowClosed ||
              (!sup.isDisposing && !sup.isDisposed && !sup.isCancelled)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final sup = supervisorOf(host);
      final target = targetOf(host, ctx);
      final Future<Object?> future = useTry
          ? sup.tryTransitionTo(target)
          : sup.transitionTo(target);
      if (onPending != null) {
        onPending(host, target, _guardObjectFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, target);
    },
  );

  /// Builds an atomic action calling `supervisor.reboot()` without blocking.
  static PbtAction<H> reboot<H, K, S, E>({
    String name = 'supervisor_reboot',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final sup = supervisorOf(host);
      return (allowClosed ||
              (!sup.isDisposing && !sup.isDisposed && !sup.isCancelled)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final future = supervisorOf(host).reboot();
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `supervisor.resync()` without blocking.
  static PbtAction<H> resync<H, K, S, E>({
    String name = 'supervisor_resync',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final sup = supervisorOf(host);
      return (allowClosed ||
              (!sup.isDisposing && !sup.isDisposed && !sup.isCancelled)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final future = supervisorOf(host).resync();
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action dispatching a single event through a
  /// [StateMachineSupervisor].
  static PbtAction<H> dispatch<H, K, S, E>({
    String name = 'supervisor_dispatch',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    required E Function(H host, PbtContext ctx) buildEvent,
    bool useCompletable = true,
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    bool Function(H host)? guard,
    void Function(H host, E event, Future<void> future)? onPending,
    void Function(H host, E event, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, E event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final sup = supervisorOf(host);
      return (allowUninitialized || sup.isInitialized) &&
          (allowClosed ||
              (!sup.isDisposing && !sup.isDisposed && !sup.isCancelled)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final sup = supervisorOf(host);
      final event = buildEvent(host, ctx);
      final ok = StateMachinePbtActions._dispatchOne(
        host: host,
        machine: sup,
        event: event,
        useCompletable: useCompletable,
        onPending: onPending,
        onError: onError,
      );
      if (!ok) return;
      onAfter?.call(host, event);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
      }
    },
  );

  /// Builds an atomic action awaiting [StateMachineSupervisor.settled].
  static PbtAction<H> awaitSettled<H, K, S, E>({
    String name = 'supervisor_await_settled',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      try {
        await supervisorOf(host).settled;
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action moving a [StateMachinePlanKeySource] along one
  /// legal edge.
  static PbtAction<H> mutateKeySource<H, K>({
    String name = 'mutate_key_signal',
    int weight = 1,
    required StateMachinePlanKeySource<K> Function(H host) sourceOf,
    K Function(H host, PbtContext ctx)? targetOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, K target)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final source = sourceOf(host);
      final hasTarget =
          targetOf != null ||
          source.plan.targetsOf(source.currentKey).isNotEmpty;
      return (allowDisposed || !source.isDisposed) &&
          hasTarget &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final source = sourceOf(host);
      final K target;
      if (targetOf != null) {
        target = targetOf(host, ctx);
      } else {
        final choices = source.plan.targetsOf(source.currentKey).toList();
        target = choices[ctx.rng.nextInt(choices.length)];
      }
      final ok = _runWithOptionalError(
        host,
        () => source.transitionTo(target),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, target);
    },
  );

  /// Builds an atomic action attempting a [StateMachinePlanKeySource]
  /// transition via `tryTransitionTo`, allowing legal and illegal targets.
  static PbtAction<H> tryMutateKeySource<H, K>({
    String name = 'try_mutate_key_signal',
    int weight = 1,
    required StateMachinePlanKeySource<K> Function(H host) sourceOf,
    required K Function(H host, PbtContext ctx) targetOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, K target, bool accepted)? onResult,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, K target)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final source = sourceOf(host);
      return (allowDisposed || !source.isDisposed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final source = sourceOf(host);
      final target = targetOf(host, ctx);
      bool accepted;
      try {
        accepted = source.tryTransitionTo(target);
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onResult?.call(host, target, accepted);
      onAfter?.call(host, target);
    },
  );

  /// Builds an atomic action coalescing multiple [StateMachinePlanKeySource]
  /// transitions inside a single [SignalBatch].
  static PbtAction<H> batchCoalesceKeySource<H, K>({
    String name = 'batch_coalesce_key_signal',
    int weight = 1,
    required StateMachinePlanKeySource<K> Function(H host) sourceOf,
    required List<K> Function(H host, PbtContext ctx) stepsOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, List<K> steps)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final source = sourceOf(host);
      return (allowDisposed || !source.isDisposed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      final steps = stepsOf(host, ctx);
      if (steps.isEmpty) return;
      if (classification != null) ctx.classify(classification);
      final source = sourceOf(host);
      final ok = _runWithOptionalError(
        host,
        () => SignalBatch.run(() {
          for (final key in steps) {
            source.transitionTo(key);
          }
        }),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, steps);
    },
  );

  /// Builds an atomic action cancelling a [CancelGroup] on the supervisor's
  /// active [CommandStateMachine] child when one exists.
  static PbtAction<H> cancelActiveChildGroup<H, K, S, E>({
    String name = 'supervisor_cancel_child_group',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    required CancelGroup Function(H host, PbtContext ctx) groupOf,
    CancelReason Function(H host, PbtContext ctx)? reasonOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, CancelGroup group)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final active = supervisorOf(host).activeMachine;
      return active is CommandStateMachine<S, E> &&
          (allowClosed || (!active.isDisposing && !active.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      final active = supervisorOf(host).activeMachine;
      if (active is! CommandStateMachine<S, E>) return;
      if (classification != null) ctx.classify(classification);
      final group = groupOf(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => active.cancelGroup(group, reason: reasonOf?.call(host, ctx)),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, group);
    },
  );

  /// Builds an atomic action starting a [CommandPlan] on the supervisor's
  /// active [CommandStateMachine] child without blocking on its completion.
  static PbtAction<H> runActiveChildPlan<H, K, S, E>({
    String name = 'supervisor_run_active_child_plan',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
    required CommandPlan<S, E> Function(H host, PbtContext ctx) buildPlan,
    DispatchPolicy Function(H host, PbtContext ctx)? dispatchOf,
    CancelSource? Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host, PbtContext ctx)? preCancel,
    CancelReason Function(H host, PbtContext ctx)? preCancelReasonOf,
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    bool Function(H host)? guard,
    void Function(H host, Future<PlanOutcome> future, CancelSource? source)?
    onStarted,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final active = supervisorOf(host).activeMachine;
      return active is CommandStateMachine<S, E> &&
          (allowUninitialized || active.isInitialized) &&
          (allowClosed || (!active.isDisposing && !active.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      final active = supervisorOf(host).activeMachine;
      if (active is! CommandStateMachine<S, E>) return;
      if (classification != null) ctx.classify(classification);
      final source = createCancelSource?.call(host, ctx);
      if (source != null && (preCancel?.call(host, ctx) ?? false)) {
        source.cancel(
          preCancelReasonOf?.call(host, ctx) ??
              ExternalCancelReason('pbt_pre_cancel:$name'),
        );
      }
      Future<PlanOutcome> future;
      try {
        future = active.runPlan(
          buildPlan(host, ctx),
          dispatch: dispatchOf?.call(host, ctx) ?? const DispatchPolicy.none(),
          cancelToken: source?.token,
        );
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (onStarted != null) {
        if (onError != null) {
          unawaited(
            future.then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {
                if (error is TemporalViolation) {
                  Error.throwWithStackTrace(error, stack);
                }
                onError(host, error, stack);
              },
            ),
          );
        }
        onStarted(host, future, source);
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
      }
    },
  );

  /// Builds an atomic action disposing a [StateMachinePlanKeySource].
  static PbtAction<H> disposeKeySource<H, K>({
    String name = 'dispose_key_source',
    int weight = 1,
    required StateMachinePlanKeySource<K> Function(H host) sourceOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final source = sourceOf(host);
      return (allowDisposed || !source.isDisposed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      sourceOf(host).dispose();
      onAfter?.call(host);
    },
  );
}
