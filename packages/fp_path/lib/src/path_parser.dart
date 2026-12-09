part of 'path.dart';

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
      assert(
        primary._aliasesMatchPrimaryParams(primary.aliases),
        'Every alias of $primary must declare every PathParam of the primary '
        'pattern.',
      );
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
        final pathValues = <PathParamValue<Object?>>[];
        var valid = true;
        for (var i = 0; i < segments.length; i++) {
          switch (template.segments[i]) {
            case LiteralSegment(:final value):
              if (value != segments[i]) valid = false;
            case ParamSegment<dynamic>(:final param):
              final binding = param._decodeValue(segments[i]);
              if (binding == null) {
                valid = false;
              } else {
                pathValues.add(binding);
              }
          }
          if (!valid) break;
        }
        if (!valid) continue;
        final queryValues = <QuerySlotValue<Object?>>[];
        for (final slot in entry.primary.querySlots) {
          final raw = uri.queryParameters[slot.name];
          if (raw == null) {
            if (slot.isRequired) valid = false;
          } else {
            final binding = slot._decodeValue(raw);
            if (binding == null) {
              valid = false;
            } else {
              queryValues.add(binding);
            }
          }
        }
        if (!valid) continue;
        return entry.primary.toCanonical(path: pathValues, query: queryValues);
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
