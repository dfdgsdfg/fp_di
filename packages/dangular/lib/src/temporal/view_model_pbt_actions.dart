import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Reusable one-operation [PbtAction] builders for `ViewModel` harnesses
/// under [TemporalGenerator].
abstract final class ViewModelPbtActions {
  /// Builds an atomic action emitting a single [TransitionStatus] on a live
  /// `ViewModel` target.
  static PbtAction<H> emitTransition<H>({
    String name = 'emit_transition',
    int weight = 1,
    required LifecycleManageable Function(H host) targetOf,
    required TransitionStatus Function(H host, PbtContext ctx) statusOf,
    required void Function(H host, TransitionStatus status) emit,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, TransitionStatus status)? onAfter,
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
      final status = statusOf(host, ctx);
      emit(host, status);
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
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, N notice)? onAfter,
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
      final notice = noticeOf(host, ctx);
      emit(host, notice);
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
    String? classification,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      if (classification != null) ctx.classify(classification);
      ListenableBatch.run(() => body(host, ctx));
      onAfter?.call(host);
    },
  );
}
