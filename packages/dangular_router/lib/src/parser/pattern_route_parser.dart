import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Converts inbound URLs to route stacks using registered [RouteDefinition]s.
final class PatternRouteParser implements RouteParser {
  /// Creates a [PatternRouteParser] from [definitions].
  PatternRouteParser(
    List<RouteDefinition<Object?>> definitions, {
    this.onAliasMatched,
  }) : definitions = List.unmodifiable(definitions),
       _parser = PatternPathParser(definitions.map((d) => d.pattern).toList()),
       _definitionsByPattern = _indexDefinitions(definitions),
       _allPatterns = List<PatternPath<Object?>>.unmodifiable([
         for (final definition in definitions) ...[
           definition.pattern,
           ...definition.pattern.aliases,
         ],
       ]);

  /// Registered route definitions used to match and build route stacks.
  final List<RouteDefinition<Object?>> definitions;

  /// Optional callback invoked when a URL resolves through a pattern alias.
  final void Function(Uri uri, PatternPath<Object?> canonicalPattern)?
  onAliasMatched;

  final PatternPathParser _parser;
  final Map<PatternPath<Object?>, RouteDefinition<Object?>>
  _definitionsByPattern;
  final List<PatternPath<Object?>> _allPatterns;

  static Map<PatternPath<Object?>, RouteDefinition<Object?>> _indexDefinitions(
    List<RouteDefinition<Object?>> definitions,
  ) {
    final map = <PatternPath<Object?>, RouteDefinition<Object?>>{};
    for (final definition in definitions) {
      map.putIfAbsent(definition.pattern, () => definition);
    }
    return map;
  }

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
    final definition =
        _definitionsByPattern[path.boundPattern] ??
        definitions.firstWhere((d) => d.pattern == path.boundPattern);
    final aliasHook = onAliasMatched;
    if (aliasHook != null && definition.pattern.aliases.isNotEmpty) {
      if (!_matchesPrimaryTemplate(uri, definition.pattern)) {
        aliasHook(uri, definition.pattern);
      }
    }
    final routes = definition.buildIfMatched(path);
    if (routes == null || routes.isEmpty) {
      return RouteParseFailure(uri, RouteParseFailureReason.emptyRoutes);
    }
    return RouteParseSuccess(path, routes);
  }

  bool _matchesPrimaryTemplate(Uri uri, PatternPath<Object?> primary) {
    final (rawSegments, length) = _normalizedSegments(uri);
    if (!_matchesSinglePattern(primary, rawSegments, length)) return false;
    for (var i = 0; i < length; i++) {
      final segment = primary.segments[i];
      if (segment is ParamSegment<Object?>) {
        try {
          if (segment.param.codec.decode(rawSegments[i]) == null) return false;
        } catch (_) {
          return false;
        }
      }
    }
    return true;
  }

  static (List<String>, int) _normalizedSegments(Uri uri) {
    final rawSegments = uri.pathSegments;
    final length = rawSegments.isNotEmpty && rawSegments.last.isEmpty
        ? rawSegments.length - 1
        : rawSegments.length;
    return (rawSegments, length);
  }

  static bool _matchesSinglePattern(
    PatternPath<Object?> pattern,
    List<String> rawSegments,
    int length,
  ) {
    if (pattern.segments.length != length) return false;
    for (var i = 0; i < length; i++) {
      final segment = pattern.segments[i];
      if (segment is LiteralSegment && segment.value != rawSegments[i]) {
        return false;
      }
    }
    return true;
  }

  bool _matchesTemplate(Uri uri) {
    try {
      final (rawSegments, length) = _normalizedSegments(uri);
      for (final pattern in _allPatterns) {
        if (_matchesSinglePattern(pattern, rawSegments, length)) return true;
      }
    } on FormatException {
      return false;
    }
    return false;
  }
}
