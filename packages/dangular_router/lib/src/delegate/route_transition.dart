import '../resolver/contract.dart';
import '../route/contract.dart';

/// Immutable record describing a Navigator transition observed by
/// [NavigationRouterDelegate].
final class RouteTransition {
  /// Creates a [RouteTransition].
  RouteTransition({
    required this.type,
    required this.arriving,
    this.departing,
    required List<NavigationRoute> stack,
    this.reason,
  }) : stack = List<NavigationRoute>.unmodifiable(stack);

  /// Mutation kind corresponding to the Navigator callback.
  final RouteStackMutationType type;

  /// Top route remaining or arriving after the transition.
  final NavigationRoute arriving;

  /// Departing route replaced or popped, when identified.
  final NavigationRoute? departing;

  /// Unmodifiable stack snapshot at the time of the transition.
  final List<NavigationRoute> stack;

  /// Diagnostic description of the Navigator callback.
  final String? reason;

  @override
  String toString() =>
      'RouteTransition($type, arriving: ${arriving.path}, '
      'departing: ${departing?.path}, '
      'stack: [${stack.map((r) => r.path).join(', ')}])';
}
