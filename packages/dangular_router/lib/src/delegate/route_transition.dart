import '../resolver/contract.dart';
import '../route/contract.dart';

/// Immutable record describing a Navigator transition observed by
/// [AppRouterDelegate].
final class RouteTransition {
  /// Creates a [RouteTransition].
  RouteTransition({
    required this.type,
    required this.arriving,
    this.departing,
    required List<AppRoute> stack,
    this.reason,
  }) : stack = List<AppRoute>.unmodifiable(stack);

  /// Mutation kind corresponding to the Navigator callback.
  final RouteStackMutationType type;

  /// Top route remaining or arriving after the transition.
  final AppRoute arriving;

  /// Departing route replaced or popped, when identified.
  final AppRoute? departing;

  /// Unmodifiable stack snapshot at the time of the transition.
  final List<AppRoute> stack;

  /// Diagnostic description of the Navigator callback.
  final String? reason;

  @override
  String toString() =>
      'RouteTransition($type, arriving: ${arriving.path}, '
      'departing: ${departing?.path}, '
      'stack: [${stack.map((r) => r.path).join(', ')}])';
}
