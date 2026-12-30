import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/services.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

/// Reusable one-operation [WidgetPbtAction] builders for router and overlay
/// widget harnesses running inside [widgetPropertyTest] or
/// [runWidgetPropertyTest].
abstract final class RouterOverlayWidgetPbtActions {
  /// Lifts a pure-Dart [PbtAction] (from `RouterPbtActions`,
  /// `OverlayPbtActions`, `SessionRouterPbtActions`, or `FuzzPbtActions`) into
  /// a [WidgetPbtAction], forwarding RNG, [AsyncFuzzController], tags, and
  /// classifications.
  static WidgetPbtAction<H> fromPbtAction<H>(
    PbtAction<H> action, {
    String? name,
    int? weight,
    bool Function(H host)? guard,
    FutureOr<void> Function(H host)? afterExecute,
  }) => WidgetPbtAction<H>.guided(
    name: name ?? action.name,
    weight: weight ?? action.weight,
    guard: (host) => (guard?.call(host) ?? true) && action.isEnabled(host),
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
    String name = 'router_overlay_pump_widget',
    int weight = 1,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) pumpWidget,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      await pumpWidget(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action advancing frames by [durationOf].
  static WidgetPbtAction<H> pump<H>({
    String name = 'router_overlay_pump',
    int weight = 1,
    Duration Function(H host, WidgetPbtContext ctx)? durationOf,
    required FutureOr<void> Function(H host, Duration duration) pump,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, Duration duration)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final duration = durationOf?.call(host, ctx) ?? Duration.zero;
      await pump(host, duration);
      onAfter?.call(host, duration);
    },
  );

  /// Builds a widget action mounting a router/overlay host subtree when
  /// unmounted.
  static WidgetPbtAction<H> mountHost<H>({
    String name = 'router_overlay_mount_host',
    int weight = 1,
    required bool Function(H host) isMounted,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) mount,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => (guard?.call(host) ?? true) && !isMounted(host),
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      await mount(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action unmounting a router/overlay host subtree when
  /// mounted.
  static WidgetPbtAction<H> unmountHost<H>({
    String name = 'router_overlay_unmount_host',
    int weight = 1,
    required bool Function(H host) isMounted,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) unmount,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => (guard?.call(host) ?? true) && isMounted(host),
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      await unmount(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action invoking
  /// `delegate.navigatorKey.currentState!.pop()` to exercise imperative
  /// Navigator removals and `onDidRemovePage`.
  static WidgetPbtAction<H> imperativeNavigatorPop<H>({
    String name = 'router_overlay_imperative_pop',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    Object? Function(H host, WidgetPbtContext ctx)? resultOf,
    bool Function(H host)? guard,
    FutureOr<void> Function(H host)? afterPop,
    String? label,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (delegateOf(host).navigatorKey.currentState?.canPop() ?? false),
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final navState = delegateOf(host).navigatorKey.currentState;
      if (navState != null && navState.canPop()) {
        navState.pop(resultOf?.call(host, ctx));
      }
      await afterPop?.call(host);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action invoking `delegate.popRoute()` to test 4-tier
  /// system back precedence.
  static WidgetPbtAction<H> systemBack<H>({
    String name = 'router_overlay_system_back',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    bool Function(H host)? guard,
    FutureOr<void> Function(H host, bool consumed)? onResult,
    String? label,
    void Function(H host, bool consumed)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final consumed = await delegateOf(host).popRoute();
      await onResult?.call(host, consumed);
      onAfter?.call(host, consumed);
    },
  );

  /// Builds a widget action dispatching a logical key event (such as
  /// [LogicalKeyboardKey.enter] or [LogicalKeyboardKey.escape]) to test modal
  /// focus trapping.
  static WidgetPbtAction<H> sendKeyEvent<H>({
    String name = 'router_overlay_send_key',
    int weight = 1,
    required LogicalKeyboardKey Function(H host, WidgetPbtContext ctx) keyOf,
    required FutureOr<void> Function(H host, LogicalKeyboardKey key) send,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, LogicalKeyboardKey key)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final key = keyOf(host, ctx);
      await send(host, key);
      onAfter?.call(host, key);
    },
  );

  /// Builds a widget action performing a user tap via [tap] (for example
  /// tapping a modal barrier or an underlying page button).
  static WidgetPbtAction<H> tapWidget<H>({
    String name = 'router_overlay_tap_widget',
    int weight = 1,
    required FutureOr<void> Function(H host, WidgetPbtContext ctx) tap,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      await tap(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action invoking `delegate.setInitialRoutePath(path)`.
  static WidgetPbtAction<H> setInitialRoutePath<H>({
    String name = 'router_overlay_initial_path',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required String Function(H host, WidgetPbtContext ctx) pathOf,
    FutureOr<void> Function(H host)? afterExecute,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, String path)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final path = pathOf(host, ctx);
      await delegateOf(host).setInitialRoutePath(path);
      if (afterExecute != null) await afterExecute(host);
      onAfter?.call(host, path);
    },
  );

  /// Builds a widget action invoking `delegate.setRestoredRoutePath(path)`.
  static WidgetPbtAction<H> restoreRoutePath<H>({
    String name = 'router_overlay_restore_path',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required String Function(H host, WidgetPbtContext ctx) pathOf,
    FutureOr<void> Function(H host)? afterExecute,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, String path)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final path = pathOf(host, ctx);
      await delegateOf(host).setRestoredRoutePath(path);
      if (afterExecute != null) await afterExecute(host);
      onAfter?.call(host, path);
    },
  );

  /// Builds a widget action invoking `delegate.setNewRoutePath(path)`.
  static WidgetPbtAction<H> setNewRoutePath<H>({
    String name = 'router_overlay_new_path',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required String Function(H host, WidgetPbtContext ctx) pathOf,
    FutureOr<void> Function(H host)? afterExecute,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, String path)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final path = pathOf(host, ctx);
      await delegateOf(host).setNewRoutePath(path);
      if (afterExecute != null) await afterExecute(host);
      onAfter?.call(host, path);
    },
  );

  /// Builds a widget action installing or clearing `delegate.onNewRoutePath`.
  static WidgetPbtAction<H> setOnNewRoutePath<H>({
    String name = 'router_overlay_set_path_handler',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required FutureOr<void> Function(String path)? Function(
      H host,
      WidgetPbtContext ctx,
    )
    handlerOf,
    FutureOr<void> Function(H host)? afterExecute,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      delegateOf(host).onNewRoutePath = handlerOf(host, ctx);
      if (afterExecute != null) await afterExecute(host);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action completing a retained exiting overlay transition
  /// (invoking `OverlayRouteViewContext.onExitComplete`).
  static WidgetPbtAction<H> completeOverlayExit<H>({
    String name = 'router_overlay_complete_exit',
    int weight = 1,
    required void Function()? Function(H host, WidgetPbtContext ctx) callbackOf,
    FutureOr<void> Function(H host)? afterExecute,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final callback = callbackOf(host, ctx);
      if (callback == null) return;
      callback();
      if (afterExecute != null) await afterExecute(host);
      onAfter?.call(host);
    },
  );

  /// Builds a widget action switching `PageOverlayHost.useOverlayPortal`
  /// between `true` and `false` and re-pumping the widget tree.
  static WidgetPbtAction<H> setOverlayPortal<H>({
    String name = 'router_overlay_set_portal',
    int weight = 1,
    required bool Function(H host, WidgetPbtContext ctx) usePortalOf,
    required FutureOr<void> Function(H host, bool usePortal) apply,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, bool usePortal)? onAfter,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) async {
      if (label != null) ctx.classify(label);
      final next = usePortalOf(host, ctx);
      await apply(host, next);
      onAfter?.call(host, next);
    },
  );
}
