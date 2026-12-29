import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:fp_listenable/fp_listenable.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

/// Reusable one-operation [WidgetPbtAction] builders for
/// `ValueListenableSelector`, [BatchValueNotifier], and [ListenableBatch]
/// widget harnesses running inside `widgetPropertyTest` or
/// `runWidgetPropertyTest`.
///
/// {@category Verification}
abstract final class ListenableWidgetPbtActions {
  /// Lifts a pure-foundation [PbtAction] into a [WidgetPbtAction], forwarding
  /// RNG, [AsyncFuzzController], classification, and tag callbacks.
  static WidgetPbtAction<H> fromPbtAction<H>(
    PbtAction<H> action, {
    String? name,
    int? weight,
    bool Function(H host)? guard,
    FutureOr<void> Function(H host)? afterExecute,
  }) => WidgetPbtAction<H>.guided(
    name: name ?? action.name,
    weight: weight ?? action.weight,
    guard: (host) => action.isEnabled(host) && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      final pbtContext = PbtContext(
        rng: ctx.rng,
        fuzz: ctx.fuzz,
        onClassify: ctx.classify,
        onTag: ctx.tag,
      );
      await action.execute(host, pbtContext);
      if (afterExecute != null) {
        await afterExecute(host);
      }
    },
  );

  /// Builds a widget action pumping or replacing the widget tree.
  static WidgetPbtAction<H> pumpWidget<H>({
    String name = 'listenable_pump_widget',
    int weight = 2,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) pumpWidget,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await pumpWidget(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action advancing frames by [durationOf].
  static WidgetPbtAction<H> pump<H>({
    String name = 'listenable_pump_frame',
    int weight = 1,
    Duration Function(H host, WidgetPbtContext ctx)? durationOf,
    required FutureOr<void> Function(H host, Duration duration) pump,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, Duration duration)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final duration = durationOf?.call(host, ctx) ?? Duration.zero;
      await pump(host, duration);
      onAfter?.call(host, duration);
    },
  );

  /// Builds a widget action pumping frames until scheduled animations settle.
  static WidgetPbtAction<H> pumpAndSettle<H>({
    String name = 'listenable_pump_and_settle',
    int weight = 1,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx)
    pumpAndSettle,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await pumpAndSettle(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action mutating `notifierOf(host)` and pumping a frame.
  static WidgetPbtAction<H> writeAndPump<H, T>({
    String name = 'listenable_write_and_pump',
    int weight = 3,
    required ValueNotifier<T>? Function(H host) notifierOf,
    required T Function(H host, WidgetPbtContext ctx) valueOf,
    required FutureOr<void> Function(H host) pump,
    bool allowDisposed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, T nextValue)? onAfter,
  }) => WidgetPbtAction<H>.guided(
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
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final notifier = notifierOf(host)!;
      final next = valueOf(host, ctx);
      try {
        notifier.value = next;
        await pump(host);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host, next);
    },
  );

  /// Builds a widget action running `body(host, ctx)` inside
  /// [ListenableBatch.run] and pumping a frame.
  static WidgetPbtAction<H> runBatchAndPump<H>({
    String name = 'listenable_batch_and_pump',
    int weight = 3,
    required void Function(H host, WidgetPbtContext ctx) body,
    required FutureOr<void> Function(H host) pump,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      try {
        ListenableBatch.run(() => body(host, ctx));
        await pump(host);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );
}
