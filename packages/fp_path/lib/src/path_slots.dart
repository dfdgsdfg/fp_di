/// Converts a typed slot value to and from its unescaped URL representation.
final class PathCodec<T> {
  /// Creates a [PathCodec] from [encode] and [decode] functions.
  const PathCodec({
    required String Function(T) encode,
    required T? Function(String) decode,
  }) : _encode = encode,
       _decode = decode;

  final String Function(T) _encode;
  final T? Function(String) _decode;

  /// Encodes a typed [value] to its unescaped string representation.
  String encode(T value) => _encode(value);

  /// Decodes a raw URL [value] into [T], or `null` if invalid.
  T? decode(String value) => _decode(value);
}

/// Built-in [PathCodec] implementations for common primitive and enum types.
abstract final class PathCodecs {
  /// Identity codec for [String] values.
  static final string = PathCodec<String>(encode: (v) => v, decode: (v) => v);

  /// Codec for base-10 [int] values.
  static final integer = PathCodec<int>(
    encode: (v) => v.toString(),
    decode: int.tryParse,
  );

  /// Codec for [double] values.
  static final doubleValue = PathCodec<double>(
    encode: (v) => v.toString(),
    decode: double.tryParse,
  );

  /// Codec for `'true'` and `'false'` [bool] values.
  static final boolean = PathCodec<bool>(
    encode: (v) => v.toString(),
    decode: (v) => switch (v) {
      'true' => true,
      'false' => false,
      _ => null,
    },
  );

  /// Creates a codec that matches enum [values] by their `.name`.
  static PathCodec<E> enumByName<E extends Enum>(List<E> values) {
    final snapshot = List<E>.unmodifiable(values);
    return PathCodec<E>(
      encode: (v) => v.name,
      decode: (name) {
        for (final value in snapshot) {
          if (value.name == name) return value;
        }
        return null;
      },
    );
  }
}

/// Typed named segment parameter in a [PatternPath].
final class PathParam<T> {
  /// Creates a [PathParam] with [name], [codec], and optional [metadata].
  const PathParam({required this.name, required this.codec, this.metadata});

  /// Unique parameter name within a route pattern.
  final String name;

  /// Codec used to serialize and parse this segment.
  final PathCodec<T> codec;

  /// Optional application metadata attached to this slot.
  final Object? metadata;

  @override
  bool operator ==(Object other) =>
      other is PathParam<T> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec &&
      metadata == other.metadata;

  @override
  int get hashCode => Object.hash(T, name, codec, metadata);
}

/// Base class for typed query parameter slots on a [PatternPath].
sealed class QuerySlot<T> {
  /// Creates a [QuerySlot] with [name], [codec], and optional [metadata].
  const QuerySlot({required this.name, required this.codec, this.metadata});

  /// Query parameter key.
  final String name;

  /// Codec used to serialize and parse this query parameter.
  final PathCodec<T> codec;

  /// Optional application metadata attached to this slot.
  final Object? metadata;

  /// Whether this query parameter is required when binding or parsing.
  bool get isRequired => this is QueryParam<T>;

  @override
  bool operator ==(Object other) =>
      other is QuerySlot<T> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec &&
      metadata == other.metadata;

  @override
  int get hashCode => Object.hash(runtimeType, name, codec, metadata);
}

/// Required typed query parameter slot.
final class QueryParam<T> extends QuerySlot<T> {
  /// Creates a required [QueryParam].
  const QueryParam({required super.name, required super.codec, super.metadata});
}

/// Optional typed query parameter slot.
final class OptionalQueryParam<T> extends QuerySlot<T> {
  /// Creates an [OptionalQueryParam].
  const OptionalQueryParam({
    required super.name,
    required super.codec,
    super.metadata,
  });
}

/// Creates a [PathParam] with [name], [codec], and optional [metadata].
PathParam<T> pathParam<T>({
  required String name,
  required PathCodec<T> codec,
  Object? metadata,
}) => PathParam(name: name, codec: codec, metadata: metadata);

/// Creates a required [QueryParam] with [name], [codec], and [metadata].
QueryParam<T> queryParam<T>({
  required String name,
  required PathCodec<T> codec,
  Object? metadata,
}) => QueryParam(name: name, codec: codec, metadata: metadata);

/// Creates an [OptionalQueryParam] with [name], [codec], and [metadata].
OptionalQueryParam<T> optionalQueryParam<T>({
  required String name,
  required PathCodec<T> codec,
  Object? metadata,
}) => OptionalQueryParam(name: name, codec: codec, metadata: metadata);
