import 'dart:async';

import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../cancel/contract.dart';
import '../coordination/contract.dart';
import '../machine/command_state_machine.dart';
import '../machine/contract.dart';
import '../mixins/contract.dart';
import '../supervisor/state_machine_plan_key_source.dart';
import '../supervisor/state_machine_supervisor.dart';

void _handleAsyncFailure<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  unawaited(
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        if (onError != null) {
          onError(host, error, stack);
        }
      },
    ),
  );
}

/// Reusable one-operation [PbtAction] builders for [CommandStateMachine]
/// hosts and harnesses under [TemporalGenerator].
abstract final class StateMachinePbtActions {
  /// Builds an atomic action calling `init()` once on the target machine.
  static PbtAction<H> init<H, S, E>({
    String name = 'init',
    int weight = 1,
    required CommandStateMachine<S, E> Function(H host) machineOf,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return !machine.isInitialized &&
          !machine.isDisposing &&
          !machine.isDisposed &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final result = machineOf(host).init();
      if (result is Future<void>) {
        if (onPending != null) {
          final handled = result.then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) {
              onError?.call(host, error, stack);
            },
          );
          onPending(host, handled);
        } else {
          _handleAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action dispatching a single event without blocking on
  /// fuzz-gated work.
  static PbtAction<H> dispatch<H, S, E>({
    required String name,
    int weight = 1,
    required CommandStateMachine<S, E> Function(H host) machineOf,
    required E Function(H host, PbtContext ctx) buildEvent,
    bool Function(H host)? guard,
    bool useCompletable = true,
    bool yieldMicrotask = false,
    void Function(H host, E event, Future<void> future)? onPending,
    String? classification,
    void Function(H host, E event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return machine.isInitialized &&
          !machine.isDisposing &&
          !machine.isDisposed &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final machine = machineOf(host);
      final event = buildEvent(host, ctx);
      if (useCompletable) {
        final future = machine.addCompletable(event);
        if (onPending != null) {
          onPending(host, event, future);
        } else {
          unawaited(future);
        }
      } else {
        machine.add(event);
      }
      onAfter?.call(host, event);
      if (yieldMicrotask) {
        await Future<void>.delayed(Duration.zero);
      }
    },
  );

  /// Builds an atomic action starting a single `CommandPlan` without blocking
  /// on its completion.
  static PbtAction<H> runPlan<H, S, E>({
    required String name,
    int weight = 1,
    required CommandStateMachine<S, E> Function(H host) machineOf,
    required CommandPlan<S, E> Function(H host, PbtContext ctx) buildPlan,
    CommandCoordination Function(H host, PbtContext ctx)? coordinationOf,
    Iterable<CancelGroup> Function(H host, PbtContext ctx)? cancelGroupsOf,
    CancelSource Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host)? guard,
    bool yieldMicrotask = false,
    void Function(H host, Future<PlanOutcome> future, CancelSource? source)?
    onStarted,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return machine.isInitialized &&
          !machine.isDisposing &&
          !machine.isDisposed &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final machine = machineOf(host);
      final source = createCancelSource?.call(host, ctx);
      final future = machine.runPlan(
        buildPlan(host, ctx),
        coordination:
            coordinationOf?.call(host, ctx) ?? const CommandCoordination.none(),
        cancelGroups: cancelGroupsOf?.call(host, ctx) ?? const [],
        cancelToken: source?.token,
      );
      if (onStarted != null) {
        onStarted(host, future, source);
      } else {
        unawaited(future);
      }
      onAfter?.call(host);
      if (yieldMicrotask) {
        await Future<void>.delayed(Duration.zero);
      }
    },
  );

  /// Builds an atomic action cancelling a single [CancelGroup] once.
  static PbtAction<H> cancelGroup<H, S, E>({
    String name = 'cancel_group',
    int weight = 1,
    required CommandStateMachine<S, E> Function(H host) machineOf,
    required CancelGroup Function(H host, PbtContext ctx) groupOf,
    CancelReason Function(H host, PbtContext ctx)? reasonOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, CancelGroup group)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return !machine.isDisposing &&
          !machine.isDisposed &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final group = groupOf(host, ctx);
      machineOf(host).cancelGroup(group, reason: reasonOf?.call(host, ctx));
      onAfter?.call(host, group);
    },
  );

  /// Builds an atomic action cancelling a single active [CancelSource].
  static PbtAction<H> cancelToken<H>({
    String name = 'cancel_token',
    int weight = 1,
    required CancelSource? Function(H host, PbtContext ctx) selectSource,
    CancelReason Function(H host, PbtContext ctx)? reasonOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, CancelSource source)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final source = selectSource(host, ctx);
      if (source == null || source.token.isCancelled) return;
      if (classification != null) ctx.classify(classification);
      source.cancel(
        reasonOf?.call(host, ctx) ?? ExternalCancelReason('pbt_cancel:$name'),
      );
      onAfter?.call(host, source);
    },
  );

  /// Builds an atomic action delivering one inbound external event.
  static PbtAction<H> externalEvent<H, ExtE>({
    required String name,
    int weight = 1,
    required ExternalEventSink<ExtE> Function(H host) sinkOf,
    required ExtE Function(H host, PbtContext ctx) buildEvent,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, ExtE event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final sink = sinkOf(host);
      if (sink is LifecycleManageable) {
        final lifecycle = sink as LifecycleManageable;
        if (lifecycle.isDisposing || lifecycle.isDisposed) return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final event = buildEvent(host, ctx);
      sinkOf(host).onExternalEvent(event);
      onAfter?.call(host, event);
    },
  );

  /// Builds an atomic action triggering `dispose()` once on a lifecycle target.
  static PbtAction<H> dispose<H>({
    String name = 'dispose',
    int weight = 1,
    required LifecycleManageable Function(H host) targetOf,
    bool Function(H host)? guard,
    FutureOr<void> Function(H host)? customDispose,
    void Function(H host, Future<void> future)? onPending,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf(host);
      return !target.isDisposing &&
          !target.isDisposed &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final result = customDispose != null
          ? customDispose(host)
          : targetOf(host).dispose();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, result);
        } else {
          unawaited(result);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action pausing one active [StreamSubscription].
  static PbtAction<H> pauseSubscription<H>({
    String name = 'pause_subscription',
    int weight = 1,
    required StreamSubscription<dynamic>? Function(H host) subscriptionOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      // ignore: cancel_subscriptions
      final sub = subscriptionOf(host);
      return sub != null && !sub.isPaused && (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      subscriptionOf(host)?.pause();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action resuming one paused [StreamSubscription].
  static PbtAction<H> resumeSubscription<H>({
    String name = 'resume_subscription',
    int weight = 1,
    required StreamSubscription<dynamic>? Function(H host) subscriptionOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      // ignore: cancel_subscriptions
      final sub = subscriptionOf(host);
      return sub != null && sub.isPaused && (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      subscriptionOf(host)?.resume();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action cancelling one [StreamSubscription] without
  /// blocking on paused streams.
  static PbtAction<H> cancelSubscription<H>({
    String name = 'cancel_subscription',
    int weight = 1,
    required StreamSubscription<dynamic>? Function(H host) subscriptionOf,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        subscriptionOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final sub = subscriptionOf(host);
      if (sub != null) {
        unawaited(sub.cancel());
      }
      onAfter?.call(host);
    },
  );
}

/// Reusable one-operation [PbtAction] builders for [StateMachineSupervisor]
/// and [StateMachinePlanKeySource] harnesses.
abstract final class SupervisorPbtActions {
  /// Builds an atomic action starting `supervisor.init()` without blocking.
  static PbtAction<H> init<H, K, S, E>({
    String name = 'supervisor_init',
    int weight = 1,
    required StateMachineSupervisor<K, S, E> Function(H host) supervisorOf,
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
      return !sup.isInitialized &&
          !sup.isDisposing &&
          !sup.isDisposed &&
          !sup.isCancelled &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final future = supervisorOf(host).init();
      if (onPending != null) {
        final handled = future.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            onError?.call(host, error, stack);
          },
        );
        onPending(host, handled);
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
      return !sup.isDisposing &&
          !sup.isDisposed &&
          !sup.isCancelled &&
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
        final handled = future.then<Object?>(
          (value) => value,
          onError: (Object error, StackTrace stack) {
            onError?.call(host, error, stack);
            return null;
          },
        );
        onPending(host, target, handled);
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
      return !sup.isDisposing &&
          !sup.isDisposed &&
          !sup.isCancelled &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final future = supervisorOf(host).reboot();
      if (onPending != null) {
        final handled = future.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            onError?.call(host, error, stack);
          },
        );
        onPending(host, handled);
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
      return !sup.isDisposing &&
          !sup.isDisposed &&
          !sup.isCancelled &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final future = supervisorOf(host).resync();
      if (onPending != null) {
        final handled = future.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            onError?.call(host, error, stack);
          },
        );
        onPending(host, handled);
      } else {
        _handleAsyncFailure(host, future, onError);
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
    bool Function(H host)? guard,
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
      return hasTarget && (guard?.call(host) ?? true);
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
      source.transitionTo(target);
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
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, List<K> steps)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final steps = stepsOf(host, ctx);
      if (steps.isEmpty) return;
      if (classification != null) ctx.classify(classification);
      final source = sourceOf(host);
      SignalBatch.run(() {
        for (final key in steps) {
          source.transitionTo(key);
        }
      });
      onAfter?.call(host, steps);
    },
  );
}

/// Reusable [PbtAction] builders for [AsyncFuzzController] scheduling and
/// one-shot test hook arming.
abstract final class FuzzPbtActions {
  /// Builds an atomic action completing one pending fuzz task.
  static PbtAction<H> completeOne<H>({
    String name = 'complete_one_fuzz',
    int weight = 3,
    required AsyncFuzzController Function(H host) fuzzOf,
    bool Function(H host)? guard,
    bool yieldMicrotask = true,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => fuzzOf(host).hasPending && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      unawaited(fuzzOf(host).completeRandom(ctx.rng));
      onAfter?.call(host);
      if (yieldMicrotask) {
        await Future<void>.delayed(Duration.zero);
      }
    },
  );

  /// Builds an action draining pending fuzz tasks synchronously before each
  /// microtask yield.
  static PbtAction<H> completeAllPending<H>({
    String name = 'drain_fuzz',
    int weight = 1,
    required AsyncFuzzController Function(H host) fuzzOf,
    bool Function(H host)? guard,
    int maxTurns = 60,
    FutureOr<void> Function(H host)? onBeforeDrain,
    FutureOr<void> Function(H host)? onAfterDrain,
    String? classification,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      if (onBeforeDrain != null) {
        await onBeforeDrain(host);
      }
      final fuzz = fuzzOf(host);
      for (var turn = 0; turn < maxTurns; turn++) {
        var drainedAny = false;
        var inner = 0;
        while (fuzz.hasPending && inner < 400) {
          unawaited(fuzz.completeRandom(ctx.rng));
          drainedAny = true;
          inner++;
        }
        await Future<void>.delayed(Duration.zero);
        if (!fuzz.hasPending && !drainedAny) break;
      }
      if (onAfterDrain != null) {
        await onAfterDrain(host);
      }
    },
  );

  /// Builds an atomic action arming a one-shot test hook without firing it.
  static PbtAction<H> armToggle<H, M>({
    required String name,
    int weight = 1,
    required M Function(H host, PbtContext ctx) modeOf,
    required void Function(H host, M mode) apply,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, M mode)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final mode = modeOf(host, ctx);
      apply(host, mode);
      onAfter?.call(host, mode);
    },
  );
}
