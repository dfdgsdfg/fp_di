import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/testing.dart';
import 'package:flutter/foundation.dart' show Listenable;
import 'package:temporal_prop/temporal_prop.dart';

bool _runVmWithOptionalError<H>(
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

bool _isVmLifecycleOpen(Object target) {
  if (target is LifecycleManageable) {
    return !target.isDisposing && !target.isDisposed;
  }
  return true;
}

final class _ThrowingViewModelObserver extends StateMachineObserver
    with ViewModelObserver {
  _ThrowingViewModelObserver({
    required this.buildError,
    required this.throwOnCreate,
    required this.throwOnEvent,
    required this.throwOnChange,
    required this.throwOnTransition,
    required this.throwOnNotification,
    required this.throwOnError,
    required this.throwOnDispose,
    required this.oneShot,
  });

  final Object Function() buildError;
  final bool throwOnCreate;
  final bool throwOnEvent;
  final bool throwOnChange;
  final bool throwOnTransition;
  final bool throwOnNotification;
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
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => _maybeThrow(throwOnTransition);

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) => _maybeThrow(throwOnNotification);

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

/// Reusable one-operation [PbtAction] builders for `ViewModel` harnesses
/// under [TemporalGenerator].
abstract final class ViewModelPbtActions {
  /// Builds an atomic action emitting a single state value [S] on a live
  /// `ViewModel` target (such as [FakeViewModel]).
  static PbtAction<H> emitState<H, S>({
    String name = 'emit_state',
    int weight = 1,
    required LifecycleManageable Function(H host) targetOf,
    required S Function(H host, PbtContext ctx) stateOf,
    required void Function(H host, S state) emit,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, S state)? onAfter,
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
      final state = stateOf(host, ctx);
      final ok = _runVmWithOptionalError(
        host,
        () => emit(host, state),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, state);
    },
  );

  /// Builds an atomic action emitting a single [TransitionStatus] on a live
  /// `ViewModel` target.
  static PbtAction<H> emitTransition<H>({
    String name = 'emit_transition',
    int weight = 1,
    required LifecycleManageable Function(H host) targetOf,
    required TransitionStatus Function(H host, PbtContext ctx) statusOf,
    required void Function(H host, TransitionStatus status) emit,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, TransitionStatus status)? onAfter,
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
      final status = statusOf(host, ctx);
      final ok = _runVmWithOptionalError(
        host,
        () => emit(host, status),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, status);
    },
  );

  /// Builds an atomic action emitting a single notification [N] on a live
  /// `ViewModel` target.
  static PbtAction<H> emitNotification<H, N>({
    String name = 'emit_notification',
    int weight = 1,
    required LifecycleManageable Function(H host) targetOf,
    required N Function(H host, PbtContext ctx) noticeOf,
    required void Function(H host, N notice) emit,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, N notice)? onAfter,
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
      final notice = noticeOf(host, ctx);
      final ok = _runVmWithOptionalError(
        host,
        () => emit(host, notice),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, notice);
    },
  );

  /// Builds an atomic action executing one synchronous [ListenableBatch.run]
  /// mutation block.
  static PbtAction<H> runListenableBatch<H>({
    String name = 'run_listenable_batch',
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
      final ok = _runVmWithOptionalError(
        host,
        () => ListenableBatch.run(() => body(host, ctx)),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action updating a [BatchValueNotifier] value.
  static PbtAction<H> mutateNotifier<H, T>({
    String name = 'mutate_notifier',
    int weight = 1,
    required BatchValueNotifier<T> Function(H host) notifierOf,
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
      final notifier = notifierOf(host);
      return (allowDisposed || !notifier.isDisposed) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final value = nextValueOf(host, ctx);
      final ok = _runVmWithOptionalError(
        host,
        () => notifierOf(host).value = value,
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, value);
    },
  );

  /// Builds an atomic action attaching a [VoidCallback] listener to a Flutter
  /// [Listenable].
  static PbtAction<H> attachListenableListener<H>({
    String name = 'attach_listenable_listener',
    int weight = 1,
    required Listenable Function(H host) listenableOf,
    void Function(H host)? onChanged,
    VoidCallback Function(H host, PbtContext ctx)? createListener,
    void Function(H host, VoidCallback listener)? onAttached,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, VoidCallback listener)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final listener =
          createListener?.call(host, ctx) ?? () => onChanged?.call(host);
      listenableOf(host).addListener(listener);
      onAttached?.call(host, listener);
      onAfter?.call(host, listener);
    },
  );

  /// Builds an atomic action removing a [VoidCallback] listener from a Flutter
  /// [Listenable].
  static PbtAction<H> detachListenableListener<H>({
    String name = 'detach_listenable_listener',
    int weight = 1,
    required Listenable Function(H host) listenableOf,
    required VoidCallback? Function(H host, PbtContext ctx) selectListener,
    void Function(H host, VoidCallback listener)? onDetached,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, VoidCallback listener)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final listener = selectListener(host, ctx);
      if (listener == null) return;
      if (classification != null) ctx.classify(classification);
      listenableOf(host).removeListener(listener);
      onDetached?.call(host, listener);
      onAfter?.call(host, listener);
    },
  );

  /// Builds an atomic action subscribing dynamically to
  /// [NotificationReadable.notification].
  ///
  /// Setting [pauseOnData] to `true` pauses the subscription when the first
  /// notification arrives to simulate an `await for` body suspending disposal.
  static PbtAction<H> subscribeNotification<H, N>({
    String name = 'subscribe_notification',
    int weight = 1,
    required NotificationReadable<N> Function(H host) sourceOf,
    bool pauseOnData = false,
    bool allowClosed = false,
    void Function(H host, N notification)? onData,
    void Function(H host, Object error, StackTrace stack)? onStreamError,
    void Function(H host)? onDone,
    void Function(H host, StreamSubscription<N> subscription)? onSubscribed,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, StreamSubscription<N> subscription)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final source = sourceOf(host);
      return (allowClosed || _isVmLifecycleOpen(source)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      late final StreamSubscription<N> subscription;
      var paused = false;
      subscription = sourceOf(host).notification.listen(
        (notification) {
          onData?.call(host, notification);
          if (pauseOnData && !paused) {
            paused = true;
            subscription.pause();
          }
        },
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

  /// Builds an atomic action overriding a seeded transition [StateSelector].
  static PbtAction<H> overrideTransitionSelector<H, R>({
    String name = 'override_transition_selector',
    int weight = 1,
    required StateSelector<TransitionStatus, R> Function(H host, PbtContext ctx)
    selectorOf,
    required Signal<R> Function(H host, PbtContext ctx) replacementOf,
    required void Function(
      H host,
      StateSelector<TransitionStatus, R> selector,
      Signal<R> replacement,
    )
    apply,
    LifecycleManageable Function(H host)? targetOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(
      H host,
      StateSelector<TransitionStatus, R> selector,
      Signal<R> replacement,
    )?
    onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf?.call(host);
      if (target != null && !allowClosed && !_isVmLifecycleOpen(target)) {
        return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final selector = selectorOf(host, ctx);
      final replacement = replacementOf(host, ctx);
      final ok = _runVmWithOptionalError(
        host,
        () => apply(host, selector, replacement),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, selector, replacement);
    },
  );

  /// Builds a fault-injection action registering a [ViewModelObserver] that
  /// throws on the selected callbacks.
  static PbtAction<H> registerThrowingViewObserver<H>({
    String name = 'register_throwing_view_observer',
    int weight = 1,
    required ObserverManageable Function(H host) targetOf,
    bool throwOnCreate = false,
    bool throwOnEvent = false,
    bool throwOnChange = false,
    bool throwOnTransition = true,
    bool throwOnNotification = false,
    bool throwOnError = false,
    bool throwOnDispose = false,
    bool oneShot = true,
    bool allowClosed = false,
    Object Function(H host, PbtContext ctx)? buildError,
    bool Function(H host)? guard,
    void Function(H host, ViewModelObserver observer)? onRegistered,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, ViewModelObserver observer)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final target = targetOf(host);
      return (allowClosed || _isVmLifecycleOpen(target)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final observer = _ThrowingViewModelObserver(
        buildError: () =>
            buildError?.call(host, ctx) ??
            StateError('pbt_throwing_view_observer:$name'),
        throwOnCreate: throwOnCreate,
        throwOnEvent: throwOnEvent,
        throwOnChange: throwOnChange,
        throwOnTransition: throwOnTransition,
        throwOnNotification: throwOnNotification,
        throwOnError: throwOnError,
        throwOnDispose: throwOnDispose,
        oneShot: oneShot,
      );
      final ok = _runVmWithOptionalError(
        host,
        () => targetOf(host).registerObserver(observer),
        onError,
      );
      if (!ok) return;
      onRegistered?.call(host, observer);
      onAfter?.call(host, observer);
    },
  );

  /// Builds an atomic action dynamically registering a [BatchValueNotifier] on
  /// a [CommandViewModel].
  static PbtAction<H> registerNotifier<H, T>({
    String name = 'register_notifier',
    int weight = 1,
    required CommandViewModel<dynamic, dynamic, dynamic> Function(H host)
    viewModelOf,
    required T Function(H host, PbtContext ctx) initialValueOf,
    ValueEquals<T>? equals,
    String? debugLabel,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, BatchValueNotifier<T> notifier)? onRegistered,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, BatchValueNotifier<T> notifier)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final vm = viewModelOf(host);
      return (allowClosed || (!vm.isDisposing && !vm.isDisposed)) &&
          (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final vm = viewModelOf(host);
      final initialValue = initialValueOf(host, ctx);
      BatchValueNotifier<T> notifier;
      try {
        notifier = vm.registerNotifier<T>(
          initialValue,
          equals: equals,
          debugLabel: debugLabel,
        );
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onRegistered?.call(host, notifier);
      onAfter?.call(host, notifier);
    },
  );

  /// Builds an atomic action disposing a [BatchValueNotifier].
  static PbtAction<H> disposeNotifier<H, T>({
    String name = 'dispose_notifier',
    int weight = 1,
    BatchValueNotifier<T>? Function(H host, PbtContext ctx)? selectNotifier,
    Iterable<BatchValueNotifier<T>> Function(H host)? notifiersOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, BatchValueNotifier<T> notifier)? onDisposed,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, BatchValueNotifier<T> notifier)? onAfter,
  }) {
    assert(
      selectNotifier != null || notifiersOf != null,
      'Provide selectNotifier or notifiersOf.',
    );
    return PbtAction<H>.guided(
      name: name,
      weight: weight,
      guard: (host) {
        if (!(guard?.call(host) ?? true)) return false;
        if (notifiersOf != null) {
          return notifiersOf(
            host,
          ).any((notifier) => allowDisposed || !notifier.isDisposed);
        }
        return true;
      },
      run: (host, ctx) {
        BatchValueNotifier<T>? notifier;
        if (selectNotifier != null) {
          notifier = selectNotifier(host, ctx);
        } else if (notifiersOf != null) {
          final candidates = [
            for (final candidate in notifiersOf(host))
              if (allowDisposed || !candidate.isDisposed) candidate,
          ];
          if (candidates.isNotEmpty) {
            notifier = candidates[ctx.rng.nextInt(candidates.length)];
          }
        }
        if (notifier == null || (!allowDisposed && notifier.isDisposed)) return;
        if (classification != null) ctx.classify(classification);
        final ok = _runVmWithOptionalError(host, notifier.dispose, onError);
        if (!ok) return;
        onDisposed?.call(host, notifier);
        onAfter?.call(host, notifier);
      },
    );
  }

  /// Builds an atomic action attaching a [TemporalViewModelObserver] to a
  /// [StateMachine].
  static PbtAction<H> attachTemporalObserver<H, S, N, E, ExtE, ExtN>({
    String name = 'attach_temporal_observer',
    int weight = 1,
    required TemporalViewModelObserver<S, N, E, ExtE, ExtN> Function(H host)
    observerOf,
    required StateMachine<S, E> Function(H host) machineOf,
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
      final ok = _runVmWithOptionalError(
        host,
        () => observerOf(host).attachTo(machineOf(host)),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action detaching a [TemporalViewModelObserver] from a
  /// [StateMachine].
  static PbtAction<H> detachTemporalObserver<H, S, N, E, ExtE, ExtN>({
    String name = 'detach_temporal_observer',
    int weight = 1,
    required TemporalViewModelObserver<S, N, E, ExtE, ExtN> Function(H host)
    observerOf,
    required StateMachine<S, E> Function(H host) machineOf,
    bool recordDispose = false,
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
      final ok = _runVmWithOptionalError(
        host,
        () => observerOf(
          host,
        ).detachFrom(machineOf(host), recordDispose: recordDispose),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host);
    },
  );
}
