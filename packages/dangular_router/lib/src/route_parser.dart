import 'package:fp_path/fp_path.dart';

import 'route.dart';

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
  RouteParseSuccess(this.path, List<AppRoute> routes)
    : routes = List.unmodifiable(routes);

  /// Canonicalized path matched from the inbound URI.
  final CanonicalPath path;

  /// Route stack produced by the matched [RouteDefinition].
  final List<AppRoute> routes;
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

/// Converts inbound URLs to route stacks without choosing fallback UX.
final class RouteParser {
  /// Creates a [RouteParser] from [definitions].
  RouteParser(List<RouteDefinition> definitions)
    : definitions = List.unmodifiable(definitions),
      _parser = PatternPathParser(definitions.map((d) => d.pattern).toList());

  /// Registered route definitions used to match and build route stacks.
  final List<RouteDefinition> definitions;
  final PatternPathParser _parser;

  /// Parses [uri] into a [RouteParseSuccess] or [RouteParseFailure].
  RouteParseResult parseResult(Uri uri) {
    final path = _parser.toCanonicalPath(uri);
    if (path == null) {
      return RouteParseFailure(
        uri,
        _matchesTemplate(uri)
            ? RouteParseFailureReason.invalidParameters
            : RouteParseFailureReason.notFound,
      );
    }
    final definition = definitions.firstWhere(
      (d) => d.pattern == path.boundPattern,
    );
    final routes = definition.builder(path);
    if (routes.isEmpty) {
      return RouteParseFailure(uri, RouteParseFailureReason.emptyRoutes);
    }
    return RouteParseSuccess(path, routes);
  }

  bool _matchesTemplate(Uri uri) {
    try {
      final segments = uri.pathSegments.toList();
      if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast();
      for (final definition in definitions) {
        for (final pattern in [
          definition.pattern,
          ...definition.pattern.aliases,
        ]) {
          if (pattern.segments.length != segments.length) continue;
          var matches = true;
          for (var i = 0; i < segments.length; i++) {
            final segment = pattern.segments[i];
            if (segment is LiteralSegment && segment.value != segments[i]) {
              matches = false;
              break;
            }
          }
          if (matches) return true;
        }
      }
    } on FormatException {
      return false;
    }
    return false;
  }
}
