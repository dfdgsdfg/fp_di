import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Converts inbound URLs to route stacks using registered [RouteDefinition]s.
class PatternRouteParser implements RouteParser {
  /// Creates a [PatternRouteParser] from [definitions].
  PatternRouteParser(List<RouteDefinition<Object?>> definitions)
    : definitions = List.unmodifiable(definitions),
      _parser = PatternPathParser(definitions.map((d) => d.pattern).toList());

  /// Registered route definitions used to match and build route stacks.
  final List<RouteDefinition<Object?>> definitions;
  final PatternPathParser _parser;

  @override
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
    final routes = definition.buildIfMatched(path);
    if (routes == null || routes.isEmpty) {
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
