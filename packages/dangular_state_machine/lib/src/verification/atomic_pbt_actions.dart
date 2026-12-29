import 'dart:async';

import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../cancel/contract.dart';
import '../coordination/contract.dart';
import '../machine/command_state_machine.dart';
import '../machine/contract.dart';
import '../mixins/contract.dart';
import '../state/contract.dart';
import '../supervisor/state_machine_plan_key_source.dart';
import '../supervisor/state_machine_supervisor.dart';

part 'fuzz_pbt_actions.dart';
part 'supervisor_pbt_actions.dart';

void _handleAsyncFailure<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  unawaited(
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        if (error is TemporalViolation) {
          Error.throwWithStackTrace(error, stack);
        }
        onError?.call(host, error, stack);
      },
    ),
  );
}

Future<void> _guardVoidFuture<H>(
  H host,
  Future<void> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) => future.then<void>(
  (_) {},
  onError: (Object error, StackTrace stack) {
    if (error is TemporalViolation) {
      Error.throwWithStackTrace(error, stack);
    }
    onError?.call(host, error, stack);
  },
);

Future<Object?> _guardObjectFuture<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) => future.then<Object?>(
  (value) => value,
  onError: (Object error, StackTrace stack) {
    if (error is TemporalViolation) {
      Error.throwWithStackTrace(error, stack);
    }
    onError?.call(host, error, stack);
    return null;
  },
);

Future<void> _yieldTurn<H>(
  H host,
  FutureOr<void> Function(H host)? flush,
) async {
  if (flush != null) {
    await flush(host);
  } else {
    await Future<void>.delayed(Duration.zero);
  }
}

bool _runWithOptionalError<H>(
  H host,
  void Function() action,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  try {
    action();
    return true;
  } catch (error, stack) {
    if (error is TemporalViolation || onError == null) rethrow;
    onError(host, error, stack);
    return false;
  }
}

bool _isLifecycleOpen(Object target) {
  if (target is LifecycleManageable) {
    return !target.isDisposing && !target.isDisposed;
  }
  return true;
}

final class _ThrowingStateMachineObserver extends StateMachineObserver {
  _ThrowingStateMachineObserver({
    required this.buildError,
    required this.throwOnCreate,
    required this.throwOnEvent,
    required this.throwOnChange,
    required this.throwOnError,
    required this.throwOnDispose,
    required this.oneShot,
  });

  final Object Function() buildError;
  final bool throwOnCreate;
  final bool throwOnEvent;
  final bool throwOnChange;
  final bool throwOnError;
  final bool throwOnDispose;
  final bool oneShot;
  bool _fired = false;

  void _maybeThrow(bool enabled) {
    if (!enabled) return;
    if (oneShot && _fired) return;
    _fired = true;
    Error.throwWithStackTrace(buildError(), StackTrace.current);
  }

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) =>
      _maybeThrow(throwOnCreate);

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) =>
      _maybeThrow(throwOnEvent);

  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) => _maybeThrow(throwOnChange);

  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => _maybeThrow(throwOnError);

  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) =>
      _maybeThrow(throwOnDispose);
}

/// Reusable one-operation [PbtAction] builders for [StateMachine] and
/// [CommandStateMachine] hosts and harnesses under [TemporalGenerator].
abstract final class StateMachinePbtActions {
  /// Builds an atomic action calling `init()` once on the target machine.
  static PbtAction<H> init<H, S, E>({
    String name = 'init',
    int weight = 1,
    required StateMachine<S, E> Function(H host) machineOf,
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
      final machine = machineOf(host);
      return (allowAlreadyInitialized || !machine.isInitialized) &&
          (allowClosed || (!machine.isDisposing && !machine.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      FutureOr<void> result;
      try {
        result = machineOf(host).init();
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardVoidFuture(host, result, onError));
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
    required StateMachine<S, E> Function(H host) machineOf,
    required E Function(H host, PbtContext ctx) buildEvent,
    bool Function(H host)? guard,
    bool useCompletable = true,
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    void Function(H host, E event, Future<void> future)? onPending,
    void Function(H host, E event, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, E event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return (allowUninitialized || machine.isInitialized) &&
          (allowClosed || (!machine.isDisposing && !machine.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final machine = machineOf(host);
      final event = buildEvent(host, ctx);
      final ok = _dispatchOne(
        host: host,
        machine: machine,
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

  /// Builds an atomic action synchronously dispatching a burst of events in
  /// one turn without awaiting between them.
  static PbtAction<H> burstDispatch<H, S, E>({
    required String name,
    int weight = 1,
    required StateMachine<S, E> Function(H host) machineOf,
    required List<E> Function(H host, PbtContext ctx) buildEvents,
    bool Function(H host)? guard,
    bool useCompletable = true,
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    void Function(H host, E event, Future<void> future)? onPending,
    void Function(H host, E event, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, List<E> events)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return (allowUninitialized || machine.isInitialized) &&
          (allowClosed || (!machine.isDisposing && !machine.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final machine = machineOf(host);
      final events = buildEvents(host, ctx);
      for (final event in events) {
        _dispatchOne(
          host: host,
          machine: machine,
          event: event,
          useCompletable: useCompletable,
          onPending: onPending,
          onError: onError,
        );
      }
      onAfter?.call(host, events);
      if (yieldMicrotask) {
        await _yieldTurn(host, flush);
      }
    },
  );

  static bool _dispatchOne<H, S, E>({
    required H host,
    required StateMachine<S, E> machine,
    required E event,
    required bool useCompletable,
    required void Function(H host, E event, Future<void> future)? onPending,
    required void Function(H host, E event, Object error, StackTrace stack)?
    onError,
  }) {
    final void Function(H host, Object error, StackTrace stack)? wrappedError =
        onError == null
        ? null
        : (h, error, stack) => onError(h, event, error, stack);
    if (useCompletable) {
      Future<void> future;
      try {
        future = machine.addCompletable(event);
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, event, error, stack);
        return false;
      }
      if (onPending != null) {
        onPending(
          host,
          event,
          wrappedError == null
              ? future
              : _guardVoidFuture(host, future, wrappedError),
        );
      } else {
        _handleAsyncFailure(host, future, wrappedError);
      }
      return true;
    }
    return _runWithOptionalError(host, () => machine.add(event), wrappedError);
  }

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
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    bool yieldMicrotask = false,
    FutureOr<void> Function(H host)? flush,
    void Function(H host, Future<PlanOutcome> future, CancelSource? source)?
    onStarted,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return (allowUninitialized || machine.isInitialized) &&
          (allowClosed || (!machine.isDisposing && !machine.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final machine = machineOf(host);
      final source = createCancelSource?.call(host, ctx);
      Future<PlanOutcome> future;
      try {
        future = machine.runPlan(
          buildPlan(host, ctx),
          coordination:
              coordinationOf?.call(host, ctx) ??
              const CommandCoordination.none(),
          cancelGroups: cancelGroupsOf?.call(host, ctx) ?? const [],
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

  /// Builds an atomic action executing one synchronous [SignalBatch.run] block.
  static PbtAction<H> runSignalBatch<H>({
    String name = 'run_signal_batch',
    int weight = 1,
    required void Function(H host, PbtContext ctx) body,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final ok = _runWithOptionalError(
        host,
        () => SignalBatch.run(() => body(host, ctx)),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action cancelling a single [CancelGroup] once.
  static PbtAction<H> cancelGroup<H, S, E>({
    String name = 'cancel_group',
    int weight = 1,
    required CommandStateMachine<S, E> Function(H host) machineOf,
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
      final machine = machineOf(host);
      return (allowClosed || (!machine.isDisposing && !machine.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final group = groupOf(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => machineOf(
          host,
        ).cancelGroup(group, reason: reasonOf?.call(host, ctx)),
        onError,
      );
      if (!ok) return;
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

  /// Builds an atomic action dynamically registering a [StateMachineObserver].
  static PbtAction<H> registerObserver<H>({
    String name = 'register_observer',
    int weight = 1,
    required ObserverManageable Function(H host) targetOf,
    required StateMachineObserver Function(H host, PbtContext ctx)
    createObserver,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, StateMachineObserver observer)? onRegistered,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, StateMachineObserver observer)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf(host);
      return (allowClosed || _isLifecycleOpen(target)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final target = targetOf(host);
      final observer = createObserver(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => target.registerObserver(observer),
        onError,
      );
      if (!ok) return;
      onRegistered?.call(host, observer);
      onAfter?.call(host, observer);
    },
  );

  /// Builds an atomic action unregistering a tracked [StateMachineObserver].
  static PbtAction<H> unregisterObserver<H>({
    String name = 'unregister_observer',
    int weight = 1,
    required ObserverManageable Function(H host) targetOf,
    required StateMachineObserver? Function(H host, PbtContext ctx)
    selectObserver,
    bool Function(H host)? guard,
    void Function(H host, StateMachineObserver observer)? onUnregistered,
    String? classification,
    void Function(H host, StateMachineObserver observer)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final observer = selectObserver(host, ctx);
      if (observer == null) return;
      if (classification != null) ctx.classify(classification);
      targetOf(host).unregisterObserver(observer);
      onUnregistered?.call(host, observer);
      onAfter?.call(host, observer);
    },
  );

  /// Builds a fault-injection action registering a [StateMachineObserver] that
  /// throws on the selected callbacks.
  static PbtAction<H> registerThrowingObserver<H>({
    String name = 'register_throwing_observer',
    int weight = 1,
    required ObserverManageable Function(H host) targetOf,
    bool throwOnCreate = false,
    bool throwOnEvent = false,
    bool throwOnChange = true,
    bool throwOnError = false,
    bool throwOnDispose = false,
    bool oneShot = true,
    bool allowClosed = false,
    Object Function(H host, PbtContext ctx)? buildError,
    bool Function(H host)? guard,
    void Function(H host, StateMachineObserver observer)? onRegistered,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, StateMachineObserver observer)? onAfter,
  }) => registerObserver<H>(
    name: name,
    weight: weight,
    targetOf: targetOf,
    allowClosed: allowClosed,
    guard: guard,
    onRegistered: onRegistered,
    onError: onError,
    classification: classification,
    onAfter: onAfter,
    createObserver: (host, ctx) => _ThrowingStateMachineObserver(
      buildError: () =>
          buildError?.call(host, ctx) ??
          StateError('pbt_throwing_observer:$name'),
      throwOnCreate: throwOnCreate,
      throwOnEvent: throwOnEvent,
      throwOnChange: throwOnChange,
      throwOnError: throwOnError,
      throwOnDispose: throwOnDispose,
      oneShot: oneShot,
    ),
  );

  /// Builds an atomic action attaching a synchronous listener to a
  /// [StateSource].
  static PbtAction<H> attachStateListener<H, S>({
    String name = 'attach_state_listener',
    int weight = 1,
    required StateSource<S> Function(H host) sourceOf,
    required void Function(H host, S state) onState,
    void Function(H host, VoidCallback detach)? onAttached,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, VoidCallback detach)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final detach = sourceOf(host).listen((state) => onState(host, state));
      onAttached?.call(host, detach);
      onAfter?.call(host, detach);
    },
  );

  /// Builds an atomic action detaching a previously attached [StateSource]
  /// listener.
  static PbtAction<H> detachStateListener<H>({
    String name = 'detach_state_listener',
    int weight = 1,
    required VoidCallback? Function(H host, PbtContext ctx) selectDetach,
    void Function(H host, VoidCallback detach)? onDetached,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, VoidCallback detach)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final detach = selectDetach(host, ctx);
      if (detach == null) return;
      if (classification != null) ctx.classify(classification);
      detach();
      onDetached?.call(host, detach);
      onAfter?.call(host, detach);
    },
  );

  /// Builds a fault-injection action attaching a [StateSource.listen] callback
  /// that throws when invoked.
  static PbtAction<H> attachThrowingStateListener<H, S>({
    String name = 'attach_throwing_state_listener',
    int weight = 1,
    required StateSource<S> Function(H host) sourceOf,
    bool oneShot = true,
    Object Function(H host, S state)? buildError,
    void Function(H host, VoidCallback detach)? onAttached,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, VoidCallback detach)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      var fired = false;
      final detach = sourceOf(host).listen((state) {
        if (oneShot && fired) return;
        fired = true;
        Error.throwWithStackTrace(
          buildError?.call(host, state) ??
              StateError('pbt_throwing_state_listener:$name'),
          StackTrace.current,
        );
      });
      onAttached?.call(host, detach);
      onAfter?.call(host, detach);
    },
  );

  /// Builds an atomic action creating a new subscription on a [Stream].
  static PbtAction<H> subscribeStream<H, T>({
    String name = 'subscribe_stream',
    int weight = 1,
    required Stream<T> Function(H host) streamOf,
    void Function(H host, T value)? onData,
    void Function(H host, Object error, StackTrace stack)? onStreamError,
    void Function(H host)? onDone,
    void Function(H host, StreamSubscription<T> subscription)? onSubscribed,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, StreamSubscription<T> subscription)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final subscription = streamOf(host).listen(
        (value) => onData?.call(host, value),
        onError: onStreamError == null
            ? null
            : (Object error, StackTrace stack) =>
                  onStreamError(host, error, stack),
        onDone: onDone == null ? null : () => onDone(host),
      );
      onSubscribed?.call(host, subscription);
      onAfter?.call(host, subscription);
    },
  );

  /// Builds an atomic action attaching a [SignalListener] to a [Signal].
  static PbtAction<H> attachSignalListener<H, T>({
    String name = 'attach_signal_listener',
    int weight = 1,
    required Signal<T> Function(H host) signalOf,
    void Function(H host)? onChanged,
    SignalListener Function(H host, PbtContext ctx)? createListener,
    void Function(H host, SignalListener listener)? onAttached,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, SignalListener listener)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final listener =
          createListener?.call(host, ctx) ?? () => onChanged?.call(host);
      signalOf(host).addListener(listener);
      onAttached?.call(host, listener);
      onAfter?.call(host, listener);
    },
  );

  /// Builds an atomic action detaching a [SignalListener] from a [Signal].
  static PbtAction<H> detachSignalListener<H, T>({
    String name = 'detach_signal_listener',
    int weight = 1,
    required Signal<T> Function(H host) signalOf,
    required SignalListener? Function(H host, PbtContext ctx) selectListener,
    void Function(H host, SignalListener listener)? onDetached,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, SignalListener listener)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final listener = selectListener(host, ctx);
      if (listener == null) return;
      if (classification != null) ctx.classify(classification);
      signalOf(host).removeListener(listener);
      onDetached?.call(host, listener);
      onAfter?.call(host, listener);
    },
  );

  /// Builds an atomic action registering a replacement [Signal] for a
  /// [StateSelector].
  static PbtAction<H> overrideSelector<H, S, R>({
    String name = 'override_selector',
    int weight = 1,
    required StateSelector<S?, R> Function(H host, PbtContext ctx) selectorOf,
    required Signal<R> Function(H host, PbtContext ctx) replacementOf,
    required void Function(
      H host,
      StateSelector<S?, R> selector,
      Signal<R> replacement,
    )
    apply,
    LifecycleManageable Function(H host)? targetOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, StateSelector<S?, R> selector, Signal<R> replacement)?
    onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf?.call(host);
      if (target != null && !allowClosed && !_isLifecycleOpen(target)) {
        return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final selector = selectorOf(host, ctx);
      final replacement = replacementOf(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => apply(host, selector, replacement),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, selector, replacement);
    },
  );

  /// Builds an atomic action registering a disposer callback on a
  /// [CommandStateMachine].
  static PbtAction<H> registerDisposer<H, S, E>({
    String name = 'register_disposer',
    int weight = 1,
    required CommandStateMachine<S, E> Function(H host) machineOf,
    required FutureOr<void> Function() Function(H host, PbtContext ctx)
    buildDisposer,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final machine = machineOf(host);
      return (allowClosed || (!machine.isDisposing && !machine.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final disposer = buildDisposer(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => machineOf(host).registerDisposer(disposer),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action delivering one inbound external event.
  static PbtAction<H> externalEvent<H, ExtE>({
    required String name,
    int weight = 1,
    required ExternalEventSink<ExtE> Function(H host) sinkOf,
    required ExtE Function(H host, PbtContext ctx) buildEvent,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, ExtE event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final sink = sinkOf(host);
      return (allowClosed || _isLifecycleOpen(sink)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final event = buildEvent(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => sinkOf(host).onExternalEvent(event),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, event);
    },
  );

  /// Builds an atomic action emitting one outbound external notification.
  static PbtAction<H> emitExternalNotification<H, ExtN>({
    String name = 'emit_external_notification',
    int weight = 1,
    required ExternalNotificationEmitter<ExtN> Function(H host) emitterOf,
    required ExtN Function(H host, PbtContext ctx) buildNotification,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, ExtN notification)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final emitter = emitterOf(host);
      return (allowClosed || _isLifecycleOpen(emitter)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final notification = buildNotification(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => emitterOf(host).emitExternalNotification(notification),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, notification);
    },
  );

  /// Builds an atomic action starting periodic events on a
  /// [PeriodicEventControllable] host.
  static PbtAction<H> startPeriodicEvent<H>({
    String name = 'start_periodic_event',
    int weight = 1,
    required PeriodicEventControllable Function(H host) targetOf,
    Duration? Function(H host, PbtContext ctx)? intervalOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, Duration? interval)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf(host);
      return (allowClosed || _isLifecycleOpen(target)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final interval = intervalOf?.call(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => targetOf(host).startPeriodicEvent(interval),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, interval);
    },
  );

  /// Builds an atomic action stopping periodic events on a
  /// [PeriodicEventControllable] host.
  static PbtAction<H> stopPeriodicEvent<H>({
    String name = 'stop_periodic_event',
    int weight = 1,
    required PeriodicEventControllable Function(H host) targetOf,
    bool allowClosed = true,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf(host);
      return (allowClosed || _isLifecycleOpen(target)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      targetOf(host).stopPeriodicEvent();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action assigning [ShadowStateAccess.shadowState].
  static PbtAction<H> writeShadowState<H, U>({
    String name = 'write_shadow_state',
    int weight = 1,
    required ShadowStateAccess<U> Function(H host) targetOf,
    required U Function(H host, PbtContext ctx) buildValue,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, U value)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf(host);
      return (allowClosed || _isLifecycleOpen(target)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final value = buildValue(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => targetOf(host).shadowState = value,
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, value);
    },
  );

  /// Builds an atomic action reading [ShadowStateAccess.shadowState].
  static PbtAction<H> readShadowState<H, U>({
    String name = 'read_shadow_state',
    int weight = 1,
    required ShadowStateAccess<U> Function(H host) targetOf,
    void Function(H host, U value)? onRead,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      U value;
      try {
        value = targetOf(host).shadowState;
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onRead?.call(host, value);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action updating a [MutableSignal] value.
  static PbtAction<H> mutateSignal<H, T>({
    String name = 'mutate_signal',
    int weight = 1,
    required MutableSignal<T> Function(H host) signalOf,
    required T Function(H host, PbtContext ctx) nextValueOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, T value)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final signal = signalOf(host);
      return (allowDisposed || !signal.isDisposed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final value = nextValueOf(host, ctx);
      final ok = _runWithOptionalError(
        host,
        () => signalOf(host).value = value,
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, value);
    },
  );

  /// Builds an atomic action pulsing a boolean [MutableSignal]
  /// (`true` then `false`) within one synchronous turn.
  static PbtAction<H> pulseBooleanSignal<H>({
    String name = 'pulse_boolean_signal',
    int weight = 1,
    required MutableSignal<bool> Function(H host) signalOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final signal = signalOf(host);
      return (allowDisposed || !signal.isDisposed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final signal = signalOf(host);
      final ok = _runWithOptionalError(host, () {
        signal.value = true;
        signal.value = false;
      }, onError);
      if (!ok) return;
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action triggering `dispose()` once on a lifecycle target.
  static PbtAction<H> dispose<H>({
    String name = 'dispose',
    int weight = 1,
    required LifecycleManageable Function(H host) targetOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    FutureOr<void> Function(H host)? customDispose,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf(host);
      return (allowClosed || (!target.isDisposing && !target.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      FutureOr<void> result;
      try {
        result = customDispose != null
            ? customDispose(host)
            : targetOf(host).dispose();
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardVoidFuture(host, result, onError));
        } else {
          _handleAsyncFailure(host, result, onError);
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
