part of 'path.dart';

/// Converts a typed slot value to and from its unescaped URL representation.
sealed class PathCodec<T> {
  /// Creates a [PathCodec] from [encode] and [decode] functions.
  const factory PathCodec({
    required String Function(T) encode,
    required T? Function(String) decode,
  }) = _FunctionPathCodec<T>;

  const PathCodec._();

  /// Encodes a typed [value] to its unescaped string representation.
  String encode(T value);

  /// Decodes a raw URL [value] into [T], or `null` if invalid.
  T? decode(String value);
}

final class _FunctionPathCodec<T> extends PathCodec<T> {
  const _FunctionPathCodec({
    required String Function(T) encode,
    required T? Function(String) decode,
  }) : _encode = encode,
       _decode = decode,
       super._();

  final String Function(T) _encode;
  final T? Function(String) _decode;

  @override
  String encode(T value) => _encode(value);

  @override
  T? decode(String value) => _decode(value);

  @override
  bool operator ==(Object other) =>
      other is _FunctionPathCodec<T> &&
      _encode == other._encode &&
      _decode == other._decode;

  @override
  int get hashCode => Object.hash(_FunctionPathCodec, T, _encode, _decode);
}

/// Derives a [PathCodec] for [T] over a [source] codec of [S].
final class MappedPathCodec<S, T> extends PathCodec<T> {
  /// Creates a [MappedPathCodec] over [source] with [decode] and [encode].
  const MappedPathCodec({
    required this.source,
    required T? Function(S value) decode,
    required S Function(T value) encode,
  }) : _decode = decode,
       _encode = encode,
       super._();

  /// Underlying codec producing and consuming [S] values.
  final PathCodec<S> source;
  final T? Function(S value) _decode;
  final S Function(T value) _encode;

  @override
  String encode(T value) => source.encode(_encode(value));

  @override
  T? decode(String value) {
    final raw = source.decode(value);
    return raw == null ? null : _decode(raw);
  }

  @override
  bool operator ==(Object other) =>
      other is MappedPathCodec<S, T> &&
      source == other.source &&
      _decode == other._decode &&
      _encode == other._encode;

  @override
  int get hashCode =>
      Object.hash(MappedPathCodec, S, T, source, _decode, _encode);
}

/// Invariant functor composition for [PathCodec].
extension PathCodecAlgebra<T> on PathCodec<T> {
  /// Derives a [PathCodec] for [R] using [decode] and [encode].
  PathCodec<R> imap<R>({
    required R? Function(T value) decode,
    required T Function(R value) encode,
  }) => MappedPathCodec<T, R>(source: this, decode: decode, encode: encode);
}

String _encodeString(String value) => value;
String _decodeString(String value) => value;
String _encodeInt(int value) => value.toString();
String _encodeDouble(double value) => value.toString();
String _encodeBool(bool value) => value.toString();
bool? _decodeBool(String value) => switch (value) {
  'true' => true,
  'false' => false,
  _ => null,
};

/// Built-in [PathCodec] implementations for common primitive and enum types.
abstract final class PathCodecs {
  /// Identity codec for [String] values.
  static const PathCodec<String> string = PathCodec<String>(
    encode: _encodeString,
    decode: _decodeString,
  );

  /// Codec for base-10 [int] values.
  static const PathCodec<int> integer = PathCodec<int>(
    encode: _encodeInt,
    decode: int.tryParse,
  );

  /// Codec for [double] values.
  static const PathCodec<double> doubleValue = PathCodec<double>(
    encode: _encodeDouble,
    decode: double.tryParse,
  );

  /// Codec for `'true'` and `'false'` [bool] values.
  static const PathCodec<bool> boolean = PathCodec<bool>(
    encode: _encodeBool,
    decode: _decodeBool,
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

/// Type-safe bound value for a [PathParam].
final class PathParamValue<T> {
  /// Creates a [PathParamValue] pairing [param] with [value].
  const PathParamValue(this.param, this.value);

  /// Path parameter declaration.
  final PathParam<T> param;

  /// Typed value bound to [param].
  final T value;

  String _encode() => param.codec.encode(value);

  @override
  bool operator ==(Object other) =>
      other is PathParamValue<T> &&
      param == other.param &&
      value == other.value;

  @override
  int get hashCode => Object.hash(PathParamValue, T, param, value);
}

/// Type-safe bound value for a [QuerySlot].
final class QuerySlotValue<T> {
  /// Creates a [QuerySlotValue] pairing [slot] with [value].
  const QuerySlotValue(this.slot, this.value);

  /// Query parameter declaration.
  final QuerySlot<T> slot;

  /// Typed value bound to [slot].
  final T value;

  String _encode() => slot.codec.encode(value);

  @override
  bool operator ==(Object other) =>
      other is QuerySlotValue<T> && slot == other.slot && value == other.value;

  @override
  int get hashCode => Object.hash(QuerySlotValue, T, slot, value);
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

  /// Pairs this parameter with a typed [value] for [PatternPath.toCanonical].
  PathParamValue<T> withValue(T value) => PathParamValue<T>(this, value);

  PathParamValue<T>? _decodeValue(String raw) {
    final decoded = codec.decode(raw);
    return decoded == null ? null : PathParamValue<T>(this, decoded);
  }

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

  /// Pairs this slot with a typed [value] for [PatternPath.toCanonical].
  QuerySlotValue<T> withValue(T value) => QuerySlotValue<T>(this, value);

  QuerySlotValue<T>? _decodeValue(String raw) {
    final decoded = codec.decode(raw);
    return decoded == null ? null : QuerySlotValue<T>(this, decoded);
  }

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
