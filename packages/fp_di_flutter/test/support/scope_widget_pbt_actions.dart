import 'dart:async';

import 'package:flutter/widgets.dart'
    show AppLifecycleState, BuildContext, ValueNotifier;
import 'package:fp_di/contract.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

/// Reusable one-operation [WidgetPbtAction] builders for `ScopeProvider`,
/// `ScopeBuilder`, `ScopeBoundary`, and `DiBuildContext` widget harnesses
/// running inside [widgetPropertyTest] or [runWidgetPropertyTest].
///
/// {@category Observation}
abstract final class ScopeWidgetPbtActions {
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

  /// Builds a widget action pumping frames until animations and scheduled
  /// frames settle.
  static WidgetPbtAction<H> pumpAndSettle<H>({
    String name = 'pump_and_settle',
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

  /// Builds a widget action swapping the [Scope] published by a
  /// `ScopeProvider.listenable` host [ValueNotifier].
  static WidgetPbtAction<H> swapProviderScope<H>({
    String name = 'swap_provider_scope',
    int weight = 1,
    required ValueNotifier<Scope>? Function(H host) notifierOf,
    required Scope? Function(H host, WidgetPbtContext ctx) nextScopeOf,
    FutureOr<void> Function(H host, Scope previous, Scope next)? afterSwap,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host, Scope previous, Scope next)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => notifierOf(host) != null && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      final notifier = notifierOf(host);
      if (notifier == null) return;
      final next = nextScopeOf(host, ctx);
      if (next == null) return;
      if (classification != null) ctx.classify(classification);
      final previous = notifier.value;
      try {
        notifier.value = next;
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (afterSwap != null) {
        await afterSwap(host, previous, next);
      }
      onAfter?.call(host, previous, next);
    },
  );

  /// Builds a widget action mounting a `ScopeBuilder` subtree when unmounted.
  static WidgetPbtAction<H> mountScopeBuilder<H>({
    String name = 'mount_scope_builder',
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

  /// Builds a widget action unmounting a `ScopeBuilder` subtree when mounted.
  static WidgetPbtAction<H> unmountScopeBuilder<H>({
    String name = 'unmount_scope_builder',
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

  /// Builds a widget action replacing the widget key of a `ScopeBuilder`.
  static WidgetPbtAction<H> replaceScopeBuilderKey<H, K>({
    String name = 'replace_scope_builder_key',
    int weight = 1,
    required bool Function(H host) isMounted,
    required K Function(H host, WidgetPbtContext ctx) keyOf,
    required FutureOr<void> Function(H host, K nextKey, WidgetPbtContext ctx)
    apply,
    bool requireMounted = true,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, K nextKey)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (!requireMounted || isMounted(host)) && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final nextKey = keyOf(host, ctx);
      await apply(host, nextKey, ctx);
      onAfter?.call(host, nextKey);
    },
  );

  /// Builds a widget action mounting a `ScopeBoundary` subtree when unmounted.
  static WidgetPbtAction<H> mountScopeBoundary<H>({
    String name = 'mount_scope_boundary',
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

  /// Builds a widget action unmounting a `ScopeBoundary` subtree when mounted.
  static WidgetPbtAction<H> unmountScopeBoundary<H>({
    String name = 'unmount_scope_boundary',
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

  /// Builds a widget action swapping the caller-owned [Scope] held by a
  /// `ScopeBoundary`.
  static WidgetPbtAction<H> swapScopeBoundaryScope<H>({
    String name = 'swap_scope_boundary_scope',
    int weight = 1,
    required bool Function(H host) isMounted,
    required Scope? Function(H host, WidgetPbtContext ctx) scopeOf,
    required FutureOr<void> Function(
      H host,
      Scope nextScope,
      WidgetPbtContext ctx,
    )
    apply,
    bool requireMounted = true,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, Scope nextScope)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (!requireMounted || isMounted(host)) && (guard?.call(host) ?? true),
    run: (host, ctx) async {
      final nextScope = scopeOf(host, ctx);
      if (nextScope == null) return;
      if (classification != null) ctx.classify(classification);
      await apply(host, nextScope, ctx);
      onAfter?.call(host, nextScope);
    },
  );

  /// Builds a widget action mounting a watcher consumer subtree when unmounted.
  static WidgetPbtAction<H> mountWatcher<H>({
    String name = 'mount_watcher',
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

  /// Builds a widget action unmounting a watcher consumer subtree when mounted.
  static WidgetPbtAction<H> unmountWatcher<H>({
    String name = 'unmount_watcher',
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

  /// Builds a widget action executing a [BuildContext] DI lookup against a
  /// mounted descendant context.
  static WidgetPbtAction<H> readContextLookup<H, T>({
    String name = 'read_context_lookup',
    int weight = 1,
    required BuildContext? Function(H host) contextOf,
    required T Function(BuildContext context) read,
    bool Function(H host)? guard,
    void Function(H host, T value)? onValue,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? classification,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      final context = contextOf(host);
      return context != null && context.mounted && (guard?.call(host) ?? true);
    },
    run: (host, ctx) {
      final context = contextOf(host);
      if (context == null || !context.mounted) return;
      if (classification != null) ctx.classify(classification);
      try {
        final value = read(context);
        onValue?.call(host, value);
      } on Object catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      onAfter?.call(host);
    },
  );

  /// Builds a widget action tapping a mounted widget.
  static WidgetPbtAction<H> tapWidget<H>({
    String name = 'tap_widget',
    int weight = 2,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) tap,
    FutureOr<void> Function(H host)? afterTap,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      await tap(host, ctx);
      if (afterTap != null) {
        await afterTap(host);
      }
      onAfter?.call(host);
    },
  );

  /// Builds a widget action transitioning [AppLifecycleState].
  static WidgetPbtAction<H> setAppLifecycleState<H>({
    String name = 'set_app_lifecycle_state',
    int weight = 1,
    AppLifecycleState Function(H host, WidgetPbtContext ctx)? stateOf,
    required FutureOr<void> Function(
      H host,
      AppLifecycleState state,
      WidgetPbtContext ctx,
    )
    apply,
    bool Function(H host)? guard,
    String? classification,
    void Function(H host, AppLifecycleState state)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (classification != null) ctx.classify(classification);
      final state =
          stateOf?.call(host, ctx) ??
          AppLifecycleState.values[ctx.rng.nextInt(
            AppLifecycleState.values.length,
          )];
      await apply(host, state, ctx);
      onAfter?.call(host, state);
    },
  );
}
