import 'routeable_path.dart';

/// Parses inbound [Uri] values against registered [PatternPath] schemas.
abstract interface class RouteablePathParser {
  /// Parses [uri] into a matching [CanonicalPath], or `null` if unmatched.
  CanonicalPath? toCanonicalPath(Uri uri);

  /// Parses [uri] and returns its matching primary [PatternPath], or `null`.
  PatternPath? toPatternPath(Uri uri);

  /// Whether [path] matches a pattern or alias registered in this parser.
  bool isRegistered(RouteablePath path);
}

/// Default [RouteablePathParser] matching ordered [PatternPath] templates.
final class PatternPathParser implements RouteablePathParser {
  /// Creates a parser over [patterns], rejecting duplicate route templates.
  PatternPathParser(List<PatternPath> patterns)
    : patterns = List.unmodifiable(patterns) {
    final templates = <String>{};
    for (final primary in patterns) {
      for (final template in [primary, ...primary.aliases]) {
        final key = template.segments
            .map(
              (s) => switch (s) {
                LiteralSegment(:final value) => 'L${value.length}:$value',
                ParamSegment<dynamic>() => 'P',
              },
            )
            .join('/');
        if (!templates.add(key)) {
          throw ArgumentError('Duplicate path template: $key');
        }
        _entries.add((primary: primary, template: template));
      }
    }
    _entries.sort((a, b) {
      final left = a.template.segments;
      final right = b.template.segments;
      for (var i = 0; i < left.length && i < right.length; i++) {
        final comparison = (left[i] is LiteralSegment ? 0 : 1).compareTo(
          right[i] is LiteralSegment ? 0 : 1,
        );
        if (comparison != 0) return comparison;
      }
      return left.length.compareTo(right.length);
    });
  }

  /// Unmodifiable list of primary patterns registered in this parser.
  final List<PatternPath> patterns;
  final _entries = <({PatternPath primary, PatternPath template})>[];

  @override
  CanonicalPath? toCanonicalPath(Uri uri) {
    try {
      final segments = uri.pathSegments.toList();
      // A trailing separator does not change a route template.
      if (segments.isNotEmpty && segments.last.isEmpty) segments.removeLast();
      for (final entry in _entries) {
        final template = entry.template;
        if (segments.length != template.segments.length) continue;
        final path = <String, Object?>{};
        var valid = true;
        for (var i = 0; i < segments.length; i++) {
          switch (template.segments[i]) {
            case LiteralSegment(:final value):
              if (value != segments[i]) valid = false;
            case ParamSegment<dynamic>(:final param):
              final value = param.codec.decode(segments[i]);
              if (value == null) valid = false;
              path[param.name] = value;
          }
          if (!valid) break;
        }
        if (!valid) continue;
        final query = <String, Object?>{};
        for (final slot in entry.primary.querySlots) {
          final raw = uri.queryParameters[slot.name];
          if (raw == null) {
            if (slot.isRequired) valid = false;
          } else {
            final value = slot.codec.decode(raw);
            if (value == null) valid = false;
            query[slot.name] = value;
          }
        }
        if (!valid) continue;
        return entry.primary.toCanonical(path: path, query: query);
      }
    } catch (_) {
      // User codecs can throw format or type errors for invalid inbound data.
      return null;
    }
    return null;
  }

  @override
  PatternPath? toPatternPath(Uri uri) => toCanonicalPath(uri)?.boundPattern;

  @override
  bool isRegistered(RouteablePath path) => switch (path) {
    PatternPath() => _entries.any(
      (e) => e.primary == path || e.template == path,
    ),
    CanonicalPath(:final boundPattern) =>
      boundPattern != null
          ? isRegistered(boundPattern)
          : toCanonicalPath(path.toUri()) != null,
  };
}
