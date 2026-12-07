import 'path_slots.dart';

/// Common base type for [PatternPath] and [CanonicalPath].
sealed class RouteablePath {
  /// Creates a [RouteablePath].
  const RouteablePath();

  /// Serializes this path to a [Uri].
  Uri toUri();
}

/// Segment in a [PatternPath].
sealed class PathSegment {
  /// Creates a [PathSegment].
  const PathSegment();
}

/// Fixed literal path segment.
final class LiteralSegment extends PathSegment {
  /// Creates a [LiteralSegment] matching [value].
  const LiteralSegment(this.value);

  /// Literal segment text.
  final String value;
  @override
  bool operator ==(Object other) =>
      other is LiteralSegment && value == other.value;
  @override
  int get hashCode => Object.hash(LiteralSegment, value);
}

/// Parameterized path segment backed by a [PathParam].
final class ParamSegment<T> extends PathSegment {
  /// Creates a [ParamSegment] for [param].
  const ParamSegment(this.param);

  /// Typed parameter definition for this segment.
  final PathParam<T> param;
  @override
  bool operator ==(Object other) =>
      other is ParamSegment<T> && param == other.param;
  @override
  int get hashCode => Object.hash(ParamSegment, param);
}

String _literal(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.contains('/')) {
    throw ArgumentError.value(
      value,
      'segment',
      'Expected a nonempty literal without /',
    );
  }
  return trimmed;
}

bool _listEquals(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _mapEquals(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// Typed URL route schema composed of [segments], [querySlots], and [aliases].
final class PatternPath extends RouteablePath {
  PatternPath._(
    Iterable<PathSegment> segments,
    Iterable<QuerySlot<dynamic>> querySlots,
    Iterable<PatternPath> aliases,
  ) : segments = List.unmodifiable(segments),
      querySlots = List.unmodifiable(querySlots),
      aliases = List.unmodifiable(aliases);

  /// Empty root pattern `/`.
  static final root = PatternPath._(const [], const [], const []);

  /// Ordered path segments of this pattern.
  final List<PathSegment> segments;

  /// Declared query parameter slots of this pattern.
  final List<QuerySlot<dynamic>> querySlots;

  /// Alternative route patterns that map to this primary pattern.
  final List<PatternPath> aliases;

  /// Appends a literal `String` or [PathParam] [segment] to this pattern.
  PatternPath operator /(Object segment) {
    final PathSegment next;
    if (segment is String) {
      next = LiteralSegment(_literal(segment));
    } else if (segment is PathParam) {
      if (segment.name.isEmpty ||
          segments.whereType<ParamSegment<dynamic>>().any(
            (s) => s.param.name == segment.name,
          )) {
        throw ArgumentError.value(
          segment.name,
          'name',
          'Path slot names must be nonempty and unique',
        );
      }
      next = ParamSegment<dynamic>(segment);
    } else {
      throw ArgumentError.value(
        segment,
        'segment',
        'Expected a String or PathParam',
      );
    }
    return PatternPath._([...segments, next], querySlots, aliases);
  }

  /// Appends a query [slot] to this pattern.
  PatternPath operator &(QuerySlot<dynamic> slot) {
    if (slot.name.isEmpty || querySlots.any((s) => s.name == slot.name)) {
      throw ArgumentError.value(
        slot.name,
        'name',
        'Query slot names must be nonempty and unique',
      );
    }
    return PatternPath._(segments, [...querySlots, slot], aliases);
  }

  /// Returns a copy of this pattern with [aliases] attached.
  PatternPath withAliases(List<PatternPath> aliases) =>
      PatternPath._(segments, querySlots, aliases);

  /// Instantiates a [CanonicalPath] by encoding [path] and [query] slot values.
  CanonicalPath toCanonical({
    Map<String, Object?> path = const {},
    Map<String, Object?> query = const {},
  }) {
    final values = <String>[];
    final rawPath = <String, String>{};
    final rawQuery = <String, String>{};
    final typedPath = <String, Object?>{};
    final typedQuery = <String, Object?>{};
    String encode(PathCodec<dynamic> codec, String name, Object? value) {
      if (value == null) throw StateError('Missing required slot: $name');
      try {
        return codec.encode(value);
      } catch (error) {
        throw StateError('Cannot encode slot $name: $error');
      }
    }

    for (final segment in segments) {
      switch (segment) {
        case LiteralSegment(:final value):
          values.add(value);
        case ParamSegment<dynamic>(:final param):
          final value = encode(param.codec, param.name, path[param.name]);
          values.add(value);
          rawPath[param.name] = value;
          typedPath[param.name] = path[param.name];
      }
    }
    for (final slot in querySlots) {
      final value = query[slot.name];
      if (value == null && !slot.isRequired) continue;
      rawQuery[slot.name] = encode(slot.codec, slot.name, value);
      typedQuery[slot.name] = value;
    }
    return CanonicalPath._(
      this,
      values,
      rawQuery,
      rawPath,
      typedPath,
      typedQuery,
    );
  }

  @override
  Uri toUri() => toCanonical().toUri();

  @override
  bool operator ==(Object other) =>
      other is PatternPath &&
      _listEquals(segments, other.segments) &&
      _listEquals(querySlots, other.querySlots) &&
      _listEquals(aliases, other.aliases);
  @override
  int get hashCode => Object.hash(
    PatternPath,
    Object.hashAll(segments),
    Object.hashAll(querySlots),
    Object.hashAll(aliases),
  );
}

/// Concrete URL path with optional bound [PatternPath] and typed slot values.
final class CanonicalPath extends RouteablePath {
  CanonicalPath._(
    this.boundPattern,
    Iterable<String> segments,
    Map<String, String> query,
    Map<String, String> rawPath,
    Map<String, Object?> typedPath,
    Map<String, Object?> typedQuery,
  ) : segments = List.unmodifiable(segments),
      query = Map.unmodifiable(query),
      _rawPath = Map.unmodifiable(rawPath),
      _typedPath = Map.unmodifiable(typedPath),
      _typedQuery = Map.unmodifiable(typedQuery);

  /// Empty canonical root path `/`.
  static final root = CanonicalPath._(
    null,
    const [],
    const {},
    const {},
    const {},
    const {},
  );

  /// Pattern this canonical path was bound from, if any.
  final PatternPath? boundPattern;

  /// Unescaped segments; URI serialization applies percent encoding once.
  final List<String> segments;

  /// Unescaped query parameters keyed by parameter name.
  final Map<String, String> query;
  final Map<String, String> _rawPath;
  final Map<String, Object?> _typedPath;
  final Map<String, Object?> _typedQuery;

  /// Whether this path carries named parameter bindings.
  bool get hasNamedParams => boundPattern != null || _rawPath.isNotEmpty;

  /// Appends a [literal] segment to this canonical path.
  CanonicalPath operator /(String literal) => CanonicalPath._(
    boundPattern,
    [...segments, _literal(literal)],
    query,
    _rawPath,
    _typedPath,
    _typedQuery,
  );

  /// Returns a copy with query parameter [name] set to [value].
  CanonicalPath withQuery(String name, String value) => CanonicalPath._(
    boundPattern,
    segments,
    {...query, name: value},
    _rawPath,
    _typedPath,
    _typedQuery,
  );

  /// Returns [boundPattern] or builds a literal [PatternPath] from segments.
  PatternPath toPattern() =>
      boundPattern ?? segments.fold(PatternPath.root, (p, s) => p / s);

  /// Returns the decoded value for path [param], or `null` if absent.
  T? pathOf<T>(PathParam<T> param) => _typedPath[param.name] as T?;

  /// Returns the decoded value for query [slot], or `null` if absent.
  T? queryOf<T>(QuerySlot<T> slot) => _typedQuery[slot.name] as T?;

  /// Returns the raw encoded path value for parameter [name], or `null`.
  String? rawPathValue(String name) => _rawPath[name];

  /// Returns the raw encoded query value for parameter [name], or `null`.
  String? rawQueryValue(String name) => query[name];

  @override
  Uri toUri() {
    final keys = query.keys.toList()..sort();
    return Uri(
      pathSegments: segments.isEmpty ? ['', ''] : ['', ...segments],
      queryParameters: query.isEmpty
          ? null
          : {for (final key in keys) key: query[key]!},
    );
  }

  @override
  String toString() => toUri().toString();

  @override
  bool operator ==(Object other) =>
      other is CanonicalPath &&
      boundPattern == other.boundPattern &&
      _listEquals(segments, other.segments) &&
      _mapEquals(query, other.query) &&
      _mapEquals(_rawPath, other._rawPath);
  @override
  int get hashCode => Object.hash(
    CanonicalPath,
    boundPattern,
    Object.hashAll(segments),
    Object.hashAllUnordered(
      query.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      _rawPath.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}
