import 'package:dangular_state_machine/contract.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;

import '../route/contract.dart';

/// Declarative overlay route scoped to a single page lifecycle.
class PageOverlayRoute<T> extends OverlayRoute<T> {
  /// Creates a [PageOverlayRoute].
  PageOverlayRoute({
    required this.key,
    required this.builder,
    this.priority = 0,
    this.userDismissResult,
  });
  @override
  final IdentityKey key;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;

  /// Optional result for user-initiated dismissals of this page overlay.
  ///
  /// [PageOverlayHost] does not render a default barrier or intercept system
  /// back; custom page overlay widgets read this value when dismissing via
  /// `OverlayRouteNavigator.of<T>(context).pop(route.userDismissResult)`.
  @override
  final T? userDismissResult;
  @override
  OverlayLayer get layer => OverlayLayer.dialog;
}

/// Target interface for pushing and dismissing page-scoped overlays.
abstract interface class PageOverlayTarget {
  /// Whether this target is initialized and not yet disposing or disposed.
  bool get isAlive;

  /// Pushes [route] onto the page overlay stack.
  void pushPageOverlay(PageOverlayRoute<dynamic> route);

  /// Dismisses the page overlay matching [key] with an optional [result].
  void popPageOverlay(IdentityKey key, [Object? result]);

  /// Dismisses all page overlays whose [PageOverlayRoute.key] starts with
  /// [prefix].
  void popPageOverlaysByPrefix(IdentityKey prefix);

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

/// Event that dismisses the page overlay matching [key] with [result].
final class PopPageOverlayEvent extends PageOverlayEvent {
  /// Creates a [PopPageOverlayEvent] for [key].
  const PopPageOverlayEvent(this.key, [this.result]);

  /// [IdentityKey] of the page overlay route to dismiss.
  final IdentityKey key;

  /// Optional result passed to the route's completion future.
  final Object? result;
}

/// Event that dismisses all page overlays matching [prefix].
final class PopPageOverlaysByPrefixEvent extends PageOverlayEvent {
  /// Creates a [PopPageOverlaysByPrefixEvent] for [prefix].
  const PopPageOverlaysByPrefixEvent(this.prefix);

  /// Hierarchical [IdentityKey] prefix matched via [IdentityKey.hasPrefix].
  ///
  /// Matches outer `/` segments (compose scoped overlay keys as `prefix / key`,
  /// not via `TypedIdentityKey.under(prefix)`).
  final IdentityKey prefix;
}

/// Event that clears all overlays from the page overlay stack.
final class PopAllPageOverlaysEvent extends PageOverlayEvent {
  /// Creates a [PopAllPageOverlaysEvent].
  const PopAllPageOverlaysEvent();
}

/// Wraps a [PageOverlayEvent] with a [CancelToken] verified before admission,
/// while queued on `commandLane`, and during execution.
final class CancelGuardedPageOverlayEvent extends PageOverlayEvent
    implements DelegatableEvent<PageOverlayEvent> {
  /// Creates a [CancelGuardedPageOverlayEvent] guarding [event] with
  /// [cancelToken].
  const CancelGuardedPageOverlayEvent(this.event, {required this.cancelToken});

  @override
  final PageOverlayEvent event;

  /// Token verified prior to and during execution of [event].
  final CancelToken cancelToken;
}
