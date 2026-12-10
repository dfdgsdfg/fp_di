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
      runtimeType == other.runtimeType &&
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
      runtimeType == other.runtimeType &&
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

/// Typed named segment parameter in a [PatternPath].
sealed class PathParam<T> {
  /// Creates a [PathParam] with [name] and [codec].
  const factory PathParam({required String name, required PathCodec<T> codec}) =
      _PlainPathParam<T>;

  const PathParam._({required this.name, required this.codec});

  /// Unique parameter name within a route pattern.
  final String name;

  /// Codec used to serialize and parse this segment.
  final PathCodec<T> codec;
}

final class _PlainPathParam<T> extends PathParam<T> {
  const _PlainPathParam({required super.name, required super.codec})
    : super._();

  @override
  bool operator ==(Object other) =>
      other is _PlainPathParam<T> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec;

  @override
  int get hashCode => Object.hash(_PlainPathParam, T, name, codec);
}

/// [PathParam] carrying strongly-typed application [metadata] of type [M].
final class TaggedPathParam<T, M> extends PathParam<T> {
  /// Creates a [TaggedPathParam] with [name], [codec], and typed [metadata].
  const TaggedPathParam({
    required super.name,
    required super.codec,
    required this.metadata,
  }) : super._();

  /// Typed application metadata attached to this parameter.
  final M metadata;

  @override
  bool operator ==(Object other) =>
      other is TaggedPathParam<T, M> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec &&
      metadata == other.metadata;

  @override
  int get hashCode => Object.hash(TaggedPathParam, T, M, name, codec, metadata);
}

/// Base class for typed query parameter slots on a [PatternPath].
sealed class QuerySlot<T> {
  /// Creates a [QuerySlot] with [name] and [codec].
  const QuerySlot._({required this.name, required this.codec});

  /// Query parameter key.
  final String name;

  /// Codec used to serialize and parse this query parameter.
  final PathCodec<T> codec;

  /// Whether this query parameter is required when binding or parsing.
  bool get isRequired => this is QueryParam<T>;
}

/// Required typed query parameter slot.
sealed class QueryParam<T> extends QuerySlot<T> {
  /// Creates a required [QueryParam].
  const factory QueryParam({
    required String name,
    required PathCodec<T> codec,
  }) = _PlainQueryParam<T>;

  const QueryParam._({required super.name, required super.codec}) : super._();
}

final class _PlainQueryParam<T> extends QueryParam<T> {
  const _PlainQueryParam({required super.name, required super.codec})
    : super._();

  @override
  bool operator ==(Object other) =>
      other is _PlainQueryParam<T> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec;

  @override
  int get hashCode => Object.hash(_PlainQueryParam, T, name, codec);
}

/// Required [QueryParam] carrying strongly-typed [metadata] of type [M].
final class TaggedQueryParam<T, M> extends QueryParam<T> {
  /// Creates a [TaggedQueryParam] with [name], [codec], and typed [metadata].
  const TaggedQueryParam({
    required super.name,
    required super.codec,
    required this.metadata,
  }) : super._();

  /// Typed application metadata attached to this query parameter.
  final M metadata;

  @override
  bool operator ==(Object other) =>
      other is TaggedQueryParam<T, M> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec &&
      metadata == other.metadata;

  @override
  int get hashCode =>
      Object.hash(TaggedQueryParam, T, M, name, codec, metadata);
}

/// Optional typed query parameter slot.
sealed class OptionalQueryParam<T> extends QuerySlot<T> {
  /// Creates an [OptionalQueryParam].
  const factory OptionalQueryParam({
    required String name,
    required PathCodec<T> codec,
  }) = _PlainOptionalQueryParam<T>;

  const OptionalQueryParam._({required super.name, required super.codec})
    : super._();
}

final class _PlainOptionalQueryParam<T> extends OptionalQueryParam<T> {
  const _PlainOptionalQueryParam({required super.name, required super.codec})
    : super._();

  @override
  bool operator ==(Object other) =>
      other is _PlainOptionalQueryParam<T> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec;

  @override
  int get hashCode => Object.hash(_PlainOptionalQueryParam, T, name, codec);
}

/// Optional [OptionalQueryParam] carrying strongly-typed [metadata] of [M].
final class TaggedOptionalQueryParam<T, M> extends OptionalQueryParam<T> {
  /// Creates a [TaggedOptionalQueryParam] with [name], [codec], and
  /// [metadata].
  const TaggedOptionalQueryParam({
    required super.name,
    required super.codec,
    required this.metadata,
  }) : super._();

  /// Typed application metadata attached to this optional query parameter.
  final M metadata;

  @override
  bool operator ==(Object other) =>
      other is TaggedOptionalQueryParam<T, M> &&
      runtimeType == other.runtimeType &&
      name == other.name &&
      codec == other.codec &&
      metadata == other.metadata;

  @override
  int get hashCode =>
      Object.hash(TaggedOptionalQueryParam, T, M, name, codec, metadata);
}
