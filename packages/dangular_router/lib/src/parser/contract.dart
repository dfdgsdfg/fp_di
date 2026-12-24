import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';

/// Reason a [RouteParser.parseResult] call failed to produce routes.
enum RouteParseFailureReason {
  /// No route definition template matched the URI path.
  notFound,

  /// A route template matched the path shape, but parameters were invalid.
  invalidParameters,

  /// The matched [RouteDefinition.builder] returned an empty route list.
  emptyRoutes,
}

/// Outcome of parsing an inbound [Uri] with [RouteParser].
sealed class RouteParseResult {
  /// Creates a [RouteParseResult].
  const RouteParseResult();
}

/// Successful parse result containing the canonical [path] and built [routes].
final class RouteParseSuccess extends RouteParseResult {
  /// Creates a [RouteParseSuccess] with an unmodifiable [routes] list.
  RouteParseSuccess(this.path, List<NavigationRoute> routes)
    : routes = List.unmodifiable(routes);

  /// Canonicalized path matched from the inbound URI.
  final CanonicalPath<Object?> path;

  /// Route stack produced by the matched [RouteDefinition].
  final List<NavigationRoute> routes;
}

/// Failed parse result capturing the input [uri] and failure [reason].
final class RouteParseFailure extends RouteParseResult {
  /// Creates a [RouteParseFailure].
  const RouteParseFailure(this.uri, this.reason);

  /// Inbound URI that failed to parse.
  final Uri uri;

  /// Categorized reason describing why parsing failed.
  final RouteParseFailureReason reason;
}

/// Converts inbound URIs into [RouteParseResult] values without UX policy.
abstract interface class RouteParser {
  /// Parses [uri] into a [RouteParseSuccess] or [RouteParseFailure].
  RouteParseResult parseResult(Uri uri);
}
