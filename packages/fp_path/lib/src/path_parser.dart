part of 'path.dart';

/// Parses inbound [Uri] values against registered [PatternPath] schemas.
abstract interface class RouteablePathParser {
  /// Parses [uri] into a matching [CanonicalPath], or `null` if unmatched.
  CanonicalPath<Object?>? toCanonicalPath(Uri uri);

  /// Parses [uri] and returns its matching primary [PatternPath], or `null`.
  PatternPath<Object?>? toPatternPath(Uri uri);

  /// Whether [path] matches a pattern or alias registered in this parser.
  bool isRegistered(RouteablePath<Object?> path);
}

int _compareTemplateSegments(List<PathSegment> left, List<PathSegment> right) {
  for (var i = 0; i < left.length && i < right.length; i++) {
    final comparison = (left[i] is LiteralSegment ? 0 : 1).compareTo(
      right[i] is LiteralSegment ? 0 : 1,
    );
    if (comparison != 0) return comparison;
  }
  return left.length.compareTo(right.length);
}

final class _ParserEntry<P> {
  const _ParserEntry({required this.primary, required this.template});

  final PatternPath<P> primary;
  final PatternPath<P> template;

  CanonicalPath<P>? tryMatch(List<String> segments, Map<String, String> query) {
    final decoded = template._decodeTemplate(segments, query);
    if (!decoded.ok) return null;
    return primary._toCanonical(decoded.value as P);
  }
}

/// Default [RouteablePathParser] matching ordered [PatternPath] templates.
final class PatternPathParser implements RouteablePathParser {
  /// Creates a parser over [patterns], rejecting duplicate route templates.
  PatternPathParser(List<PatternPath<Object?>> patterns)
    : patterns = List.unmodifiable(patterns) {
    final templates = <String>{};
    for (final primary in patterns) {
      for (final entry in primary._toParserEntries()) {
        final key = entry.template.segments
            .map(
              (s) => switch (s) {
                LiteralSegment(:final value) => 'L${value.length}:$value',
                ParamSegment<Object?>() => 'P',
              },
            )
            .join('/');
        if (!templates.add(key)) {
          throw ArgumentError('Duplicate path template: $key');
        }
        _entries.add(entry);
      }
    }
    _entries.sort(
      (a, b) =>
          _compareTemplateSegments(a.template.segments, b.template.segments),
    );
  }

  /// Unmodifiable list of primary patterns registered in this parser.
  final List<PatternPath<Object?>> patterns;
  final _entries = <_ParserEntry<Object?>>[];

  @override
  CanonicalPath<Object?>? toCanonicalPath(Uri uri) {
    try {
      final segments = uri.pathSegments.toList();
      // A trailing separator does not change a route template.
      if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast();
      final query = uri.queryParameters;
      for (final entry in _entries) {
        final matched = entry.tryMatch(segments, query);
        if (matched != null) return matched;
      }
    } catch (_) {
      // User codecs can throw format or type errors for invalid inbound data.
      return null;
    }
    return null;
  }

  @override
  PatternPath<Object?>? toPatternPath(Uri uri) =>
      toCanonicalPath(uri)?.boundPattern;

  @override
  bool isRegistered(RouteablePath<Object?> path) => switch (path) {
    PatternPath<Object?>() => _entries.any(
      (e) => e.primary == path || e.template == path,
    ),
    CanonicalPath<Object?>(:final boundPattern) =>
      boundPattern != null
          ? isRegistered(boundPattern)
          : toCanonicalPath(path.toUri()) != null,
  };
}
