import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Reusable one-operation [PbtAction] builders for [Signal], [MutableSignal],
/// [SignalBatch], and [SignalTemporalObserver] harnesses under
/// [TemporalGenerator].
///
/// {@category Verification}
abstract final class SignalPbtActions {
  static void _nop() {}

  /// Builds an atomic action writing `valueOf(host, ctx)` to `signalOf(host)`.
  static PbtAction<H> write<H, T>({
    String name = 'signal_write',
    int weight = 3,
    required MutableSignal<T>? Function(H host) signalOf,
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
      final signal = signalOf(host);
      if (signal == null) return false;
      if (!allowDisposed && signal.isDisposed) return false;
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final signal = signalOf(host)!;
      final next = valueOf(host, ctx);
      try {
        signal.value = next;
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host, next);
    },
  );

  /// Builds an atomic action attaching a listener to `signalOf(host)`.
  static PbtAction<H> attach<H>({
    String name = 'signal_attach',
    int weight = 3,
    required Signal<Object?>? Function(H host) signalOf,
    SignalListener Function(H host, PbtContext ctx)? listenerOf,
    required void Function(H host, SignalListener listener) onAttached,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => signalOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final signal = signalOf(host)!;
      final listener = listenerOf?.call(host, ctx) ?? (() {});
      try {
        signal.addListener(listener);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAttached(host, listener);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action detaching one listener from `signalOf(host)`.
  static PbtAction<H> detach<H>({
    String name = 'signal_detach',
    int weight = 2,
    required Signal<Object?>? Function(H host) signalOf,
    required SignalListener? Function(H host, PbtContext ctx) takeListener,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => signalOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final signal = signalOf(host)!;
      final listener = takeListener(host, ctx);
      if (listener == null) return;
      try {
        signal.removeListener(listener);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `removeListener` with an unregistered
  /// callback on `signalOf(host)`.
  static PbtAction<H> removeUnregistered<H>({
    String name = 'signal_remove_unregistered',
    int weight = 1,
    required Signal<Object?>? Function(H host) signalOf,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => signalOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        signalOf(host)!.removeListener(_nop);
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
    String name = 'signal_read',
    int weight = 2,
    required Signal<T>? Function(H host) signalOf,
    void Function(H host, T first, T second)? onRead,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => signalOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final signal = signalOf(host)!;
      final T first;
      final T second;
      try {
        first = signal.value;
        second = signal.value;
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onRead?.call(host, first, second);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action running `body(host, ctx)` in [SignalBatch.run].
  static PbtAction<H> runBatch<H>({
    String name = 'signal_run_batch',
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
        SignalBatch.run(() => body(host, ctx));
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action verifying that returning a [Future] from
  /// [SignalBatch.run] throws [ArgumentError] without leaking an unhandled
  /// async error.
  static PbtAction<H> runAsyncRejectBatch<H>({
    String name = 'signal_async_reject_batch',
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
        SignalBatch.run(() async {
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

  /// Builds an atomic action disposing `signalOf(host)`.
  static PbtAction<H> dispose<H>({
    String name = 'signal_dispose',
    int weight = 1,
    required MutableSignal<Object?>? Function(H host) signalOf,
    bool allowRepeat = true,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final signal = signalOf(host);
      if (signal == null) return false;
      if (!allowRepeat && signal.isDisposed) return false;
      return guard?.call(host) ?? true;
    },
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      try {
        signalOf(host)!.dispose();
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching or disposing a [SignalTemporalObserver].
  static PbtAction<H> toggleObserver<H, T>({
    String name = 'signal_toggle_observer',
    int weight = 2,
    required Signal<T>? Function(H host) signalOf,
    required SignalTemporalSpec<T> Function(H host) specOf,
    required SignalTemporalObserver<T>? Function(H host) observerOf,
    required void Function(H host, SignalTemporalObserver<T>? next) setObserver,
    SignalTemporalViolationHandler? onTemporalViolation,
    String observerName = 'SignalPbtObserver',
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => signalOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final existing = observerOf(host);
      try {
        if (existing != null) {
          setObserver(host, null);
          existing.dispose();
        } else {
          final created = SignalTemporalObserver.attach<T>(
            signalOf(host)!,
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

  /// Builds an atomic action arming or clearing a one-shot test fault or flag.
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
    guard: guard,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      final mode = modeOf(host, ctx);
      apply(host, mode);
      onAfter?.call(host, mode);
    },
  );
}
