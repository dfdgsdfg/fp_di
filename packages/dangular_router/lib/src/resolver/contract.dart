import '../parser/contract.dart';
import '../route/contract.dart';

/// Stack mutation operation requested or resolved for a route navigation.
enum RouteStackMutationType {
  /// Leave the current route stack unchanged.
  none,

  /// Push resolved routes onto the top of the stack.
  push,

  /// Pop the top route from the stack.
  pop,

  /// Pop routes until the top route matches the resolved target.
  popUntil,

  /// Replace the entire stack with the resolved routes.
  setStack,

  /// Replace the top route with the resolved routes.
  replaceTop,
}

/// Result produced by a [RouteResolver] for a parsed navigation attempt.
sealed class RouteResolveResult {
  /// Creates a [RouteResolveResult].
  const RouteResolveResult();
}

/// Resolution allowing navigation to proceed with [routes] and [mutationType].
final class RouteResolveProceed extends RouteResolveResult {
  /// Creates a [RouteResolveProceed].
  RouteResolveProceed(List<NavigationRoute> routes, this.mutationType)
    : routes = List.unmodifiable(routes);

  /// Target routes to apply to the stack.
  final List<NavigationRoute> routes;

  /// Stack mutation to apply with [routes].
  final RouteStackMutationType mutationType;
}

/// Resolution redirecting navigation to [routes] with [mutationType].
final class RouteResolveRedirect extends RouteResolveResult {
  /// Creates a [RouteResolveRedirect].
  RouteResolveRedirect(List<NavigationRoute> routes, this.mutationType)
    : routes = List.unmodifiable(routes);

  /// Redirected target routes to apply to the stack.
  final List<NavigationRoute> routes;

  /// Stack mutation to apply with [routes].
  final RouteStackMutationType mutationType;
}

/// Resolution rejecting navigation with a diagnostic [reason].
final class RouteResolveRejected extends RouteResolveResult {
  /// Creates a [RouteResolveRejected].
  const RouteResolveRejected(this.reason);

  /// Human-readable reason navigation was rejected.
  final String reason;
}

/// Policy interface resolving parsed routes for a navigation [Entry] context.
abstract interface class RouteResolver<Entry> {
  /// Resolves [parseResult] into a proceed, redirect, or rejected decision.
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required Entry entryType,
    required RouteStackMutationType mutationType,
  });
}
