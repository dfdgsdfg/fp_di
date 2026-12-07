import 'package:flutter/widgets.dart' hide OverlayRoute;

import '../route/contract.dart';

/// Declarative overlay route scoped to a single page lifecycle.
class PageOverlayRoute<T> extends OverlayRoute<T> {
  /// Creates a [PageOverlayRoute].
  PageOverlayRoute({
    required this.id,
    required this.builder,
    this.priority = 0,
  });
  @override
  final String id;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  OverlayLayer get layer => OverlayLayer.dialog;
}

/// Target interface for pushing and dismissing page-scoped overlays.
abstract interface class PageOverlayTarget {
  /// Whether this target is initialized and not yet disposing or disposed.
  bool get isAlive;

  /// Pushes [route] onto the page overlay stack.
  void pushPageOverlay(PageOverlayRoute<dynamic> route);

  /// Dismisses the page overlay matching [id] with an optional [result].
  void popPageOverlay(String id, [Object? result]);

  /// Dismisses all overlays currently on this page target.
  void popAllPageOverlays();
}

/// Immutable snapshot of a page's active [PageOverlayRoute] stack.
final class PageOverlayState {
  /// Creates a [PageOverlayState] with an unmodifiable [stack].
  PageOverlayState({List<PageOverlayRoute<dynamic>> stack = const []})
    : stack = List.unmodifiable(stack);

  /// Active page-scoped overlay routes in insertion order.
  final List<PageOverlayRoute<dynamic>> stack;
}

/// Base class for events handled by a [PageOverlayTarget] machine.
abstract class PageOverlayEvent {
  /// Creates a [PageOverlayEvent].
  const PageOverlayEvent();
}

/// Event that pushes [route] onto the page overlay stack.
final class PushPageOverlayEvent extends PageOverlayEvent {
  /// Creates a [PushPageOverlayEvent] for [route].
  const PushPageOverlayEvent(this.route);

  /// Page overlay route to push.
  final PageOverlayRoute<dynamic> route;
}

/// Event that dismisses the page overlay matching [id] with [result].
final class PopPageOverlayEvent extends PageOverlayEvent {
  /// Creates a [PopPageOverlayEvent] for [id].
  const PopPageOverlayEvent(this.id, [this.result]);

  /// Identifier of the page overlay route to dismiss.
  final String id;

  /// Optional result passed to the route's completion future.
  final Object? result;
}

/// Event that clears all overlays from the page overlay stack.
final class PopAllPageOverlaysEvent extends PageOverlayEvent {
  /// Creates a [PopAllPageOverlaysEvent].
  const PopAllPageOverlaysEvent();
}
