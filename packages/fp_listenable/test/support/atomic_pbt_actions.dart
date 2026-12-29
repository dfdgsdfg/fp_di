import 'package:flutter/foundation.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Reusable one-operation [PbtAction] builders for [BatchValueNotifier],
/// [ValueNotifier], [ListenableBatch], and [ListenableTemporalObserver]
/// harnesses under [TemporalGenerator].
///
/// Kept free of `package:flutter/widgets.dart` so pure-foundation harnesses can
/// import only these actions without widget-layer dependencies.
///
/// {@category Verification}
abstract final class ListenablePbtActions {
  static void _nop() {}

  /// Writes `valueOf(host, ctx)` to `notifierOf(host)`.
  static PbtAction<H> write<H, T>({
    String name = 'listenable_write',
    int weight = 3,
    required ValueNotifier<T>? Function(H host) notifierOf,
    required T Function(H host, PbtContext ctx) valueOf,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, T nextValue)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final notifier = notifierOf(host);
      if (notifier == null) return false;
      if (!allowDisposed &&
          notifier is BatchValueNotifier<T> &&
          notifier.isDisposed) {
        return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final notifier = notifierOf(host)!;
      final next = valueOf(host, ctx);
      try {
        notifier.value = next;
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host, next);
    },
  );

  /// Builds an atomic action forcing notification on a notifier supporting
  /// [forceNotify].
  static PbtAction<H> forceNotify<H, N>({
    String name = 'listenable_force_notify',
    int weight = 1,
    required N? Function(H host) targetOf,
    required void Function(N target) forceNotify,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => targetOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final target = targetOf(host);
      if (target == null) return;
      try {
        forceNotify(target);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching a listener to `listenableOf(host)`.
  static PbtAction<H> attach<H>({
    String name = 'listenable_attach',
    int weight = 3,
    required ValueListenable<Object?>? Function(H host) listenableOf,
    VoidCallback Function(H host, PbtContext ctx)? listenerOf,
    required void Function(H host, VoidCallback listener) onAttached,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => listenableOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final listenable = listenableOf(host)!;
      final listener = listenerOf?.call(host, ctx) ?? (() {});
      try {
        listenable.addListener(listener);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAttached(host, listener);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action detaching one listener from `listenableOf(host)`.
  static PbtAction<H> detach<H>({
    String name = 'listenable_detach',
    int weight = 2,
    required ValueListenable<Object?>? Function(H host) listenableOf,
    required VoidCallback? Function(H host, PbtContext ctx) takeListener,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => listenableOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final listenable = listenableOf(host)!;
      final listener = takeListener(host, ctx);
      if (listener == null) return;
      try {
        listenable.removeListener(listener);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `removeListener` with an unregistered
  /// callback on `listenableOf(host)`.
  static PbtAction<H> removeUnregistered<H>({
    String name = 'listenable_remove_unregistered',
    int weight = 1,
    required ValueListenable<Object?>? Function(H host) listenableOf,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => listenableOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        listenableOf(host)!.removeListener(_nop);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action performing a double idempotent `.value` read.
  static PbtAction<H> read<H, T>({
    String name = 'listenable_read',
    int weight = 2,
    required ValueListenable<T>? Function(H host) listenableOf,
    void Function(H host, T first, T second)? onRead,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => listenableOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final listenable = listenableOf(host)!;
      final T first;
      final T second;
      try {
        first = listenable.value;
        second = listenable.value;
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onRead?.call(host, first, second);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action running `body(host, ctx)` inside
  /// [ListenableBatch.run].
  static PbtAction<H> runBatch<H>({
    String name = 'listenable_run_batch',
    int weight = 3,
    required void Function(H host, PbtContext ctx) body,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        ListenableBatch.run(() => body(host, ctx));
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action verifying that returning a [Future] from
  /// [ListenableBatch.run] throws [ArgumentError] without leaking an unhandled
  /// async error.
  static PbtAction<H> runAsyncRejectBatch<H>({
    String name = 'listenable_async_reject_batch',
    int weight = 1,
    required void Function(H host, PbtContext ctx) body,
    bool Function(H host)? guard,
    void Function(H host, ArgumentError error)? onRejected,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        ListenableBatch.run(() async {
          try {
            body(host, ctx);
          } catch (_) {
            // Prevent discarded Future from rejecting as unhandled.
          }
        });
      } on ArgumentError catch (error) {
        onRejected?.call(host, error);
        onAfter?.call(host);
        return;
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing `notifierOf(host)`.
  static PbtAction<H> dispose<H>({
    String name = 'listenable_dispose',
    int weight = 1,
    required ChangeNotifier? Function(H host) notifierOf,
    bool allowRepeat = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final notifier = notifierOf(host);
      if (notifier == null) return false;
      if (!allowRepeat &&
          notifier is BatchValueNotifier<Object?> &&
          notifier.isDisposed) {
        return false;
      }
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        notifierOf(host)!.dispose();
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching or disposing a
  /// [ListenableTemporalObserver].
  static PbtAction<H> toggleObserver<H, T>({
    String name = 'listenable_toggle_observer',
    int weight = 2,
    required ValueListenable<T>? Function(H host) listenableOf,
    required SignalTemporalSpec<T> Function(H host) specOf,
    required ListenableTemporalObserver<T>? Function(H host) observerOf,
    required void Function(H host, ListenableTemporalObserver<T>? next)
    setObserver,
    SignalTemporalViolationHandler? onTemporalViolation,
    String observerName = 'ListenablePbtObserver',
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => listenableOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final existing = observerOf(host);
      try {
        if (existing != null) {
          setObserver(host, null);
          existing.dispose();
        } else {
          final created = ListenableTemporalObserver.attach<T>(
            listenableOf(host)!,
            spec: specOf(host),
            name: observerName,
            onTemporalViolation: onTemporalViolation,
          );
          setObserver(host, created);
        }
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );
}
