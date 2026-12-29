import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

/// Reusable one-operation [WidgetPbtAction] builders for `ViewModel` scopes
/// and widgets running inside [widgetPropertyTest] or [runWidgetPropertyTest].
abstract final class ViewModelWidgetPbtActions {
  /// Lifts a pure-Dart [PbtAction] into a [WidgetPbtAction], forwarding RNG,
  /// [AsyncFuzzController], classification, and tag callbacks.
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
    String name = 'pump_widget',
    int weight = 1,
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
    String name = 'pump_frame',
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

  /// Builds a widget action mounting a scope subtree when unmounted.
  static WidgetPbtAction<H> mountScope<H>({
    String name = 'mount_scope',
    int weight = 1,
    required bool Function(H host) isMounted,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) mount,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => !isMounted(host) && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await mount(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action unmounting a scope subtree when mounted.
  static WidgetPbtAction<H> unmountScope<H>({
    String name = 'unmount_scope',
    int weight = 1,
    required bool Function(H host) isMounted,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) unmount,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => isMounted(host) && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await unmount(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action swapping a scope binding mode (such as `.value`
  /// versus `create`, notification sources, or event transform modes).
  static WidgetPbtAction<H> swapScopeBinding<H, Mode>({
    String name = 'swap_scope_binding',
    int weight = 1,
    required bool Function(H host) isMounted,
    required Mode Function(H host, WidgetPbtContext ctx) modeOf,
    required FutureOr<void> Function(H host, Mode mode, WidgetPbtContext ctx)
    apply,
    bool requireMounted = true,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, Mode mode)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (!requireMounted || isMounted(host)) && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final mode = modeOf(host, ctx);
      await apply(host, mode, ctx);
      onAfter?.call(host, mode);
    },
  );

  /// Builds a widget action emitting an event through a mounted
  /// `ViewEventTransformBuilder`.
  static WidgetPbtAction<H> emitTransformEvent<H, T>({
    String name = 'emit_transform_event',
    int weight = 1,
    required void Function(T event)? Function(H host) emitOf,
    required T Function(H host, WidgetPbtContext ctx) buildEvent,
    FutureOr<void> Function(H host, T event)? afterEmit,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, T event)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => emitOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      final emit = emitOf(host);
      if (emit == null) return;
      if (classification != null) ctx.classify(classification);
      final event = buildEvent(host, ctx);
      emit(event);
      if (afterEmit != null) {
        await afterEmit(host, event);
      }
      onAfter?.call(host, event);
    },
  );

  /// Builds a widget action swapping the ambient DI `Scope` or binding supplied
  /// to a `DiViewModelScope`.
  static WidgetPbtAction<H> updateAmbientScope<H, S>({
    String name = 'update_ambient_scope',
    int weight = 1,
    required bool Function(H host) isMounted,
    required S Function(H host, WidgetPbtContext ctx) scopeOf,
    required FutureOr<void> Function(H host, S nextScope, WidgetPbtContext ctx)
    apply,
    bool requireMounted = true,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, S nextScope)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (!requireMounted || isMounted(host)) && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final nextScope = scopeOf(host, ctx);
      await apply(host, nextScope, ctx);
      onAfter?.call(host, nextScope);
    },
  );
}
