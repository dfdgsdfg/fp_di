part of 'path.dart';

/// Existential alias for a [RouteablePath] of any payload type.
typedef AnyRouteablePath = RouteablePath<Object?>;

/// Existential alias for a [PatternPath] of any payload type.
typedef AnyPatternPath = PatternPath<Object?>;

/// Existential alias for a [CanonicalPath] of any payload type.
typedef AnyCanonicalPath = CanonicalPath<Object?>;

/// Common base type for [PatternPath] and [CanonicalPath].
sealed class RouteablePath<P> {
  /// Creates a [RouteablePath].
  const RouteablePath();

  /// Pure-Dart hierarchical boundary [IdentityKey] for this routeable path.
  IdentityKey get identityKey;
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
      other is ParamSegment<T> &&
      runtimeType == other.runtimeType &&
      param == other.param;

  @override
  int get hashCode => Object.hash(ParamSegment, T, param);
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

sealed class _SlotEntry<T> {
  const _SlotEntry();

  String get name;

  void encodeInto(
    Object? rawValue,
    Map<String, String> rawPath,
    Map<String, String> rawQuery,
  );

  ({bool ok, Object? value}) decodeFrom(
    Map<String, String> pathValues,
    Map<String, String> queryValues,
  );
}

final class _PathSlotEntry<T> extends _SlotEntry<T> {
  const _PathSlotEntry(this.param);

  final PathParam<T> param;

  @override
  String get name => param.name;

  @override
  void encodeInto(
    Object? rawValue,
    Map<String, String> rawPath,
    Map<String, String> rawQuery,
  ) {
    rawPath[param.name] = param.codec.encode(rawValue as T);
  }

  @override
  ({bool ok, Object? value}) decodeFrom(
    Map<String, String> pathValues,
    Map<String, String> queryValues,
  ) {
    final raw = pathValues[param.name];
    if (raw == null) return (ok: false, value: null);
    final decoded = param.codec.decode(raw);
    return decoded == null
        ? (ok: false, value: null)
        : (ok: true, value: decoded);
  }

  @override
  bool operator ==(Object other) =>
      other is _PathSlotEntry<T> &&
      runtimeType == other.runtimeType &&
      param == other.param;

  @override
  int get hashCode => Object.hash(_PathSlotEntry, T, param);
}

final class _RequiredQuerySlotEntry<T> extends _SlotEntry<T> {
  const _RequiredQuerySlotEntry(this.slot);

  final QueryParam<T> slot;

  @override
  String get name => slot.name;

  @override
  void encodeInto(
    Object? rawValue,
    Map<String, String> rawPath,
    Map<String, String> rawQuery,
  ) {
    rawQuery[slot.name] = slot.codec.encode(rawValue as T);
  }

  @override
  ({bool ok, Object? value}) decodeFrom(
    Map<String, String> pathValues,
    Map<String, String> queryValues,
  ) {
    final raw = queryValues[slot.name];
    if (raw == null) return (ok: false, value: null);
    final decoded = slot.codec.decode(raw);
    return decoded == null
        ? (ok: false, value: null)
        : (ok: true, value: decoded);
  }

  @override
  bool operator ==(Object other) =>
      other is _RequiredQuerySlotEntry<T> &&
      runtimeType == other.runtimeType &&
      slot == other.slot;

  @override
  int get hashCode => Object.hash(_RequiredQuerySlotEntry, T, slot);
}

final class _OptionalQuerySlotEntry<T> extends _SlotEntry<T> {
  const _OptionalQuerySlotEntry(this.slot);

  final OptionalQueryParam<T> slot;

  @override
  String get name => slot.name;

  @override
  void encodeInto(
    Object? rawValue,
    Map<String, String> rawPath,
    Map<String, String> rawQuery,
  ) {
    if (rawValue == null) return;
    rawQuery[slot.name] = slot.codec.encode(rawValue as T);
  }

  @override
  ({bool ok, Object? value}) decodeFrom(
    Map<String, String> pathValues,
    Map<String, String> queryValues,
  ) {
    final raw = queryValues[slot.name];
    if (raw == null) return (ok: true, value: null);
    final decoded = slot.codec.decode(raw);
    return decoded == null
        ? (ok: false, value: null)
        : (ok: true, value: decoded);
  }

  @override
  bool operator ==(Object other) =>
      other is _OptionalQuerySlotEntry<T> &&
      runtimeType == other.runtimeType &&
      slot == other.slot;

  @override
  int get hashCode => Object.hash(_OptionalQuerySlotEntry, T, slot);
}

sealed class _PayloadCodec<P> {
  const _PayloadCodec();

  int get slotCount;

  ({bool ok, P? value}) decode(List<Object?> buffer, int offset);

  void encode(P value, List<Object?> out, int offset);
}

final class _UnitPayloadCodec extends _PayloadCodec<()> {
  const _UnitPayloadCodec();

  @override
  int get slotCount => 0;

  @override
  ({bool ok, ()? value}) decode(List<Object?> buffer, int offset) =>
      (ok: true, value: ());

  @override
  void encode(() value, List<Object?> out, int offset) {}

  @override
  bool operator ==(Object other) =>
      other is _UnitPayloadCodec && runtimeType == other.runtimeType;

  @override
  int get hashCode => (_UnitPayloadCodec).hashCode;
}

final class _SinglePayloadCodec<A> extends _PayloadCodec<A> {
  const _SinglePayloadCodec();

  @override
  int get slotCount => 1;

  @override
  ({bool ok, A? value}) decode(List<Object?> buffer, int offset) =>
      (ok: true, value: buffer[offset] as A);

  @override
  void encode(A value, List<Object?> out, int offset) {
    out[offset] = value;
  }

  @override
  bool operator ==(Object other) =>
      other is _SinglePayloadCodec<A> && runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_SinglePayloadCodec, A);
}

final class _Tuple2PayloadCodec<A, B> extends _PayloadCodec<(A, B)> {
  const _Tuple2PayloadCodec();

  @override
  int get slotCount => 2;

  @override
  ({bool ok, (A, B)? value}) decode(List<Object?> buffer, int offset) =>
      (ok: true, value: (buffer[offset] as A, buffer[offset + 1] as B));

  @override
  void encode((A, B) value, List<Object?> out, int offset) {
    out[offset] = value.$1;
    out[offset + 1] = value.$2;
  }

  @override
  bool operator ==(Object other) =>
      other is _Tuple2PayloadCodec<A, B> && runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_Tuple2PayloadCodec, A, B);
}

final class _Tuple3PayloadCodec<A, B, C> extends _PayloadCodec<(A, B, C)> {
  const _Tuple3PayloadCodec();

  @override
  int get slotCount => 3;

  @override
  ({bool ok, (A, B, C)? value}) decode(List<Object?> buffer, int offset) => (
    ok: true,
    value: (
      buffer[offset] as A,
      buffer[offset + 1] as B,
      buffer[offset + 2] as C,
    ),
  );

  @override
  void encode((A, B, C) value, List<Object?> out, int offset) {
    out[offset] = value.$1;
    out[offset + 1] = value.$2;
    out[offset + 2] = value.$3;
  }

  @override
  bool operator ==(Object other) =>
      other is _Tuple3PayloadCodec<A, B, C> && runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_Tuple3PayloadCodec, A, B, C);
}

final class _Tuple4PayloadCodec<A, B, C, D>
    extends _PayloadCodec<(A, B, C, D)> {
  const _Tuple4PayloadCodec();

  @override
  int get slotCount => 4;

  @override
  ({bool ok, (A, B, C, D)? value}) decode(List<Object?> buffer, int offset) => (
    ok: true,
    value: (
      buffer[offset] as A,
      buffer[offset + 1] as B,
      buffer[offset + 2] as C,
      buffer[offset + 3] as D,
    ),
  );

  @override
  void encode((A, B, C, D) value, List<Object?> out, int offset) {
    out[offset] = value.$1;
    out[offset + 1] = value.$2;
    out[offset + 2] = value.$3;
    out[offset + 3] = value.$4;
  }

  @override
  bool operator ==(Object other) =>
      other is _Tuple4PayloadCodec<A, B, C, D> &&
      runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_Tuple4PayloadCodec, A, B, C, D);
}

final class _Tuple5PayloadCodec<A, B, C, D, E>
    extends _PayloadCodec<(A, B, C, D, E)> {
  const _Tuple5PayloadCodec();

  @override
  int get slotCount => 5;

  @override
  ({bool ok, (A, B, C, D, E)? value}) decode(
    List<Object?> buffer,
    int offset,
  ) => (
    ok: true,
    value: (
      buffer[offset] as A,
      buffer[offset + 1] as B,
      buffer[offset + 2] as C,
      buffer[offset + 3] as D,
      buffer[offset + 4] as E,
    ),
  );

  @override
  void encode((A, B, C, D, E) value, List<Object?> out, int offset) {
    out[offset] = value.$1;
    out[offset + 1] = value.$2;
    out[offset + 2] = value.$3;
    out[offset + 3] = value.$4;
    out[offset + 4] = value.$5;
  }

  @override
  bool operator ==(Object other) =>
      other is _Tuple5PayloadCodec<A, B, C, D, E> &&
      runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_Tuple5PayloadCodec, A, B, C, D, E);
}

final class _Tuple6PayloadCodec<A, B, C, D, E, F>
    extends _PayloadCodec<(A, B, C, D, E, F)> {
  const _Tuple6PayloadCodec();

  @override
  int get slotCount => 6;

  @override
  ({bool ok, (A, B, C, D, E, F)? value}) decode(
    List<Object?> buffer,
    int offset,
  ) => (
    ok: true,
    value: (
      buffer[offset] as A,
      buffer[offset + 1] as B,
      buffer[offset + 2] as C,
      buffer[offset + 3] as D,
      buffer[offset + 4] as E,
      buffer[offset + 5] as F,
    ),
  );

  @override
  void encode((A, B, C, D, E, F) value, List<Object?> out, int offset) {
    out[offset] = value.$1;
    out[offset + 1] = value.$2;
    out[offset + 2] = value.$3;
    out[offset + 3] = value.$4;
    out[offset + 4] = value.$5;
    out[offset + 5] = value.$6;
  }

  @override
  bool operator ==(Object other) =>
      other is _Tuple6PayloadCodec<A, B, C, D, E, F> &&
      runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_Tuple6PayloadCodec, A, B, C, D, E, F);
}

final class _Tuple7PayloadCodec<A, B, C, D, E, F, G>
    extends _PayloadCodec<(A, B, C, D, E, F, G)> {
  const _Tuple7PayloadCodec();

  @override
  int get slotCount => 7;

  @override
  ({bool ok, (A, B, C, D, E, F, G)? value}) decode(
    List<Object?> buffer,
    int offset,
  ) => (
    ok: true,
    value: (
      buffer[offset] as A,
      buffer[offset + 1] as B,
      buffer[offset + 2] as C,
      buffer[offset + 3] as D,
      buffer[offset + 4] as E,
      buffer[offset + 5] as F,
      buffer[offset + 6] as G,
    ),
  );

  @override
  void encode((A, B, C, D, E, F, G) value, List<Object?> out, int offset) {
    out[offset] = value.$1;
    out[offset + 1] = value.$2;
    out[offset + 2] = value.$3;
    out[offset + 3] = value.$4;
    out[offset + 4] = value.$5;
    out[offset + 5] = value.$6;
    out[offset + 6] = value.$7;
  }

  @override
  bool operator ==(Object other) =>
      other is _Tuple7PayloadCodec<A, B, C, D, E, F, G> &&
      runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_Tuple7PayloadCodec, A, B, C, D, E, F, G);
}

final class _Tuple8PayloadCodec<A, B, C, D, E, F, G, H>
    extends _PayloadCodec<(A, B, C, D, E, F, G, H)> {
  const _Tuple8PayloadCodec();

  @override
  int get slotCount => 8;

  @override
  ({bool ok, (A, B, C, D, E, F, G, H)? value}) decode(
    List<Object?> buffer,
    int offset,
  ) => (
    ok: true,
    value: (
      buffer[offset] as A,
      buffer[offset + 1] as B,
      buffer[offset + 2] as C,
      buffer[offset + 3] as D,
      buffer[offset + 4] as E,
      buffer[offset + 5] as F,
      buffer[offset + 6] as G,
      buffer[offset + 7] as H,
    ),
  );

  @override
  void encode((A, B, C, D, E, F, G, H) value, List<Object?> out, int offset) {
    out[offset] = value.$1;
    out[offset + 1] = value.$2;
    out[offset + 2] = value.$3;
    out[offset + 3] = value.$4;
    out[offset + 4] = value.$5;
    out[offset + 5] = value.$6;
    out[offset + 6] = value.$7;
    out[offset + 7] = value.$8;
  }

  @override
  bool operator ==(Object other) =>
      other is _Tuple8PayloadCodec<A, B, C, D, E, F, G, H> &&
      runtimeType == other.runtimeType;

  @override
  int get hashCode => Object.hash(_Tuple8PayloadCodec, A, B, C, D, E, F, G, H);
}

final class _AppendFromUnitCodec<Next> extends _PayloadCodec<Next> {
  const _AppendFromUnitCodec(this.base);

  final _PayloadCodec<()> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, Next? value}) decode(List<Object?> buffer, int offset) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    return (ok: true, value: buffer[offset + base.slotCount] as Next);
  }

  @override
  void encode(Next value, List<Object?> out, int offset) {
    base.encode((), out, offset);
    out[offset + base.slotCount] = value;
  }

  @override
  bool operator ==(Object other) =>
      other is _AppendFromUnitCodec<Next> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode => Object.hash(_AppendFromUnitCodec, Next, base);
}

final class _PairPayloadCodec<Prev, Next> extends _PayloadCodec<(Prev, Next)> {
  const _PairPayloadCodec(this.base);

  final _PayloadCodec<Prev> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, (Prev, Next)? value}) decode(List<Object?> buffer, int offset) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    return (
      ok: true,
      value: (prev.value as Prev, buffer[offset + base.slotCount] as Next),
    );
  }

  @override
  void encode((Prev, Next) value, List<Object?> out, int offset) {
    base.encode(value.$1, out, offset);
    out[offset + base.slotCount] = value.$2;
  }

  @override
  bool operator ==(Object other) =>
      other is _PairPayloadCodec<Prev, Next> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode => Object.hash(_PairPayloadCodec, Prev, Next, base);
}

final class _Append3PayloadCodec<A, B, C> extends _PayloadCodec<(A, B, C)> {
  const _Append3PayloadCodec(this.base);

  final _PayloadCodec<(A, B)> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, (A, B, C)? value}) decode(List<Object?> buffer, int offset) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    final p = prev.value as (A, B);
    return (
      ok: true,
      value: (p.$1, p.$2, buffer[offset + base.slotCount] as C),
    );
  }

  @override
  void encode((A, B, C) value, List<Object?> out, int offset) {
    base.encode((value.$1, value.$2), out, offset);
    out[offset + base.slotCount] = value.$3;
  }

  @override
  bool operator ==(Object other) =>
      other is _Append3PayloadCodec<A, B, C> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode => Object.hash(_Append3PayloadCodec, A, B, C, base);
}

final class _Append4PayloadCodec<A, B, C, D>
    extends _PayloadCodec<(A, B, C, D)> {
  const _Append4PayloadCodec(this.base);

  final _PayloadCodec<(A, B, C)> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, (A, B, C, D)? value}) decode(List<Object?> buffer, int offset) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    final p = prev.value as (A, B, C);
    return (
      ok: true,
      value: (p.$1, p.$2, p.$3, buffer[offset + base.slotCount] as D),
    );
  }

  @override
  void encode((A, B, C, D) value, List<Object?> out, int offset) {
    base.encode((value.$1, value.$2, value.$3), out, offset);
    out[offset + base.slotCount] = value.$4;
  }

  @override
  bool operator ==(Object other) =>
      other is _Append4PayloadCodec<A, B, C, D> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode => Object.hash(_Append4PayloadCodec, A, B, C, D, base);
}

final class _Append5PayloadCodec<A, B, C, D, E>
    extends _PayloadCodec<(A, B, C, D, E)> {
  const _Append5PayloadCodec(this.base);

  final _PayloadCodec<(A, B, C, D)> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, (A, B, C, D, E)? value}) decode(List<Object?> buffer, int offset) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    final p = prev.value as (A, B, C, D);
    return (
      ok: true,
      value: (p.$1, p.$2, p.$3, p.$4, buffer[offset + base.slotCount] as E),
    );
  }

  @override
  void encode((A, B, C, D, E) value, List<Object?> out, int offset) {
    base.encode((value.$1, value.$2, value.$3, value.$4), out, offset);
    out[offset + base.slotCount] = value.$5;
  }

  @override
  bool operator ==(Object other) =>
      other is _Append5PayloadCodec<A, B, C, D, E> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode => Object.hash(_Append5PayloadCodec, A, B, C, D, E, base);
}

final class _Append6PayloadCodec<A, B, C, D, E, F>
    extends _PayloadCodec<(A, B, C, D, E, F)> {
  const _Append6PayloadCodec(this.base);

  final _PayloadCodec<(A, B, C, D, E)> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, (A, B, C, D, E, F)? value}) decode(
    List<Object?> buffer,
    int offset,
  ) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    final p = prev.value as (A, B, C, D, E);
    return (
      ok: true,
      value: (
        p.$1,
        p.$2,
        p.$3,
        p.$4,
        p.$5,
        buffer[offset + base.slotCount] as F,
      ),
    );
  }

  @override
  void encode((A, B, C, D, E, F) value, List<Object?> out, int offset) {
    base.encode(
      (value.$1, value.$2, value.$3, value.$4, value.$5),
      out,
      offset,
    );
    out[offset + base.slotCount] = value.$6;
  }

  @override
  bool operator ==(Object other) =>
      other is _Append6PayloadCodec<A, B, C, D, E, F> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode => Object.hash(_Append6PayloadCodec, A, B, C, D, E, F, base);
}

final class _Append7PayloadCodec<A, B, C, D, E, F, G>
    extends _PayloadCodec<(A, B, C, D, E, F, G)> {
  const _Append7PayloadCodec(this.base);

  final _PayloadCodec<(A, B, C, D, E, F)> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, (A, B, C, D, E, F, G)? value}) decode(
    List<Object?> buffer,
    int offset,
  ) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    final p = prev.value as (A, B, C, D, E, F);
    return (
      ok: true,
      value: (
        p.$1,
        p.$2,
        p.$3,
        p.$4,
        p.$5,
        p.$6,
        buffer[offset + base.slotCount] as G,
      ),
    );
  }

  @override
  void encode((A, B, C, D, E, F, G) value, List<Object?> out, int offset) {
    base.encode(
      (value.$1, value.$2, value.$3, value.$4, value.$5, value.$6),
      out,
      offset,
    );
    out[offset + base.slotCount] = value.$7;
  }

  @override
  bool operator ==(Object other) =>
      other is _Append7PayloadCodec<A, B, C, D, E, F, G> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode =>
      Object.hash(_Append7PayloadCodec, A, B, C, D, E, F, G, base);
}

final class _Append8PayloadCodec<A, B, C, D, E, F, G, H>
    extends _PayloadCodec<(A, B, C, D, E, F, G, H)> {
  const _Append8PayloadCodec(this.base);

  final _PayloadCodec<(A, B, C, D, E, F, G)> base;

  @override
  int get slotCount => base.slotCount + 1;

  @override
  ({bool ok, (A, B, C, D, E, F, G, H)? value}) decode(
    List<Object?> buffer,
    int offset,
  ) {
    final prev = base.decode(buffer, offset);
    if (!prev.ok) return (ok: false, value: null);
    final p = prev.value as (A, B, C, D, E, F, G);
    return (
      ok: true,
      value: (
        p.$1,
        p.$2,
        p.$3,
        p.$4,
        p.$5,
        p.$6,
        p.$7,
        buffer[offset + base.slotCount] as H,
      ),
    );
  }

  @override
  void encode((A, B, C, D, E, F, G, H) value, List<Object?> out, int offset) {
    base.encode(
      (value.$1, value.$2, value.$3, value.$4, value.$5, value.$6, value.$7),
      out,
      offset,
    );
    out[offset + base.slotCount] = value.$8;
  }

  @override
  bool operator ==(Object other) =>
      other is _Append8PayloadCodec<A, B, C, D, E, F, G, H> &&
      runtimeType == other.runtimeType &&
      base == other.base;

  @override
  int get hashCode =>
      Object.hash(_Append8PayloadCodec, A, B, C, D, E, F, G, H, base);
}

final class _MappedPayloadCodec<S, R> extends _PayloadCodec<R> {
  const _MappedPayloadCodec({
    required this.source,
    required R? Function(S value) decode,
    required S Function(R value) encode,
  }) : _decode = decode,
       _encode = encode;

  final _PayloadCodec<S> source;
  final R? Function(S value) _decode;
  final S Function(R value) _encode;

  @override
  int get slotCount => source.slotCount;

  @override
  ({bool ok, R? value}) decode(List<Object?> buffer, int offset) {
    final inner = source.decode(buffer, offset);
    if (!inner.ok) return (ok: false, value: null);
    final mapped = _decode(inner.value as S);
    return mapped == null
        ? (ok: false, value: null)
        : (ok: true, value: mapped);
  }

  @override
  void encode(R value, List<Object?> out, int offset) {
    source.encode(_encode(value), out, offset);
  }

  @override
  bool operator ==(Object other) =>
      other is _MappedPayloadCodec<S, R> &&
      runtimeType == other.runtimeType &&
      source == other.source &&
      _decode == other._decode &&
      _encode == other._encode;

  @override
  int get hashCode =>
      Object.hash(_MappedPayloadCodec, S, R, source, _decode, _encode);
}

/// Typed URL route schema carrying payload type [P].
final class PatternPath<P> extends RouteablePath<P> {
  PatternPath._(
    Iterable<PathSegment> segments,
    Iterable<QuerySlot<Object?>> querySlots,
    Iterable<_SlotEntry<Object?>> slots,
    this._codec,
    Iterable<PatternPath<P>> aliases,
  ) : segments = List.unmodifiable(segments),
      querySlots = List.unmodifiable(querySlots),
      _slots = List.unmodifiable(slots),
      aliases = List.unmodifiable(aliases);

  /// Empty root pattern `/`.
  static final PatternPath<()> root = PatternPath<()>._(
    const [],
    const [],
    const [],
    const _UnitPayloadCodec(),
    const [],
  );

  /// Ordered path segments of this pattern.
  final List<PathSegment> segments;

  /// Declared query parameter slots of this pattern.
  final List<QuerySlot<Object?>> querySlots;

  static const IdentityKey _patternNamespace =
      TypedIdentityKey<PatternPath<Object?>>();

  /// Structural schema [IdentityKey] combining a [PatternPath] namespace,
  /// [segments], and name-sorted [querySlots].
  ///
  /// Remains disjoint from [CanonicalPath.identityKey] (even at root `'/'`)
  /// and excludes [aliases] and `.imap` payload closures.
  @override
  late final IdentityKey identityKey = IdentityKey.fromSegments([
    _patternNamespace,
    for (final segment in segments) ValueIdentityKey<PathSegment>(segment),
    if (querySlots.isNotEmpty)
      for (final slot
          in (querySlots.toList()..sort((a, b) => a.name.compareTo(b.name))))
        ValueIdentityKey<QuerySlot<Object?>>(slot),
  ]);

  final List<_SlotEntry<Object?>> _slots;
  final _PayloadCodec<P> _codec;

  /// Alternative route patterns that map to this primary pattern.
  final List<PatternPath<P>> aliases;

  /// Appends a static [String] [value] segment to this pattern and its
  /// [aliases].
  PatternPath<P> literal(String value) {
    final nextSegment = LiteralSegment(_literal(value));
    return PatternPath<P>._(
      [...segments, nextSegment],
      querySlots,
      _slots,
      _codec,
      [for (final alias in aliases) alias.literal(value)],
    );
  }

  /// Appends a static [String] [literal] segment to this pattern.
  PatternPath<P> operator /(String literal) => this.literal(literal);

  List<PatternPath<P>> _flattenAliases(Iterable<PatternPath<P>> input) {
    final flattened = <PatternPath<P>>[];
    void collect(PatternPath<P> candidate) {
      flattened.add(
        PatternPath<P>._(
          candidate.segments,
          candidate.querySlots,
          candidate._slots,
          candidate._codec,
          const [],
        ),
      );
      for (final nested in candidate.aliases) {
        collect(nested);
      }
    }

    for (final alias in input) {
      collect(alias);
    }
    return flattened;
  }

  /// Returns a copy with [aliases] appended (recursively flattening nested
  /// aliases).
  PatternPath<P> withAliases(List<PatternPath<P>> aliases) => PatternPath<P>._(
    segments,
    querySlots,
    _slots,
    _codec,
    [...this.aliases, ..._flattenAliases(aliases)],
  );

  /// Projects this pattern's payload [P] into [R] via [decode] and [encode],
  /// propagating to [aliases].
  ///
  /// Passing anonymous closures limits [PatternPath.==] to closure identity;
  /// reuse `static final` patterns or pass top-level / `static` tear-offs when
  /// structural schema equality (such as `CanonicalPath.match`) is required.
  PatternPath<R> imap<R>({
    required R? Function(P value) decode,
    required P Function(R value) encode,
  }) => PatternPath<R>._(
    segments,
    querySlots,
    _slots,
    _MappedPayloadCodec<P, R>(source: _codec, decode: decode, encode: encode),
    [
      for (final alias in aliases)
        alias.imap<R>(decode: decode, encode: encode),
    ],
  );

  /// Parses [uri] against this pattern and its [aliases], returning a
  /// [CanonicalPath] bound to this primary pattern or `null`.
  CanonicalPath<P>? parseUri(Uri uri) {
    try {
      final uriSegments = uri.pathSegments.toList();
      // A trailing separator does not change a route template.
      if (uriSegments.isNotEmpty && uriSegments.last.isEmpty) {
        uriSegments.removeLast();
      }
      final candidates = [this, ...aliases]
        ..sort((a, b) => _compareTemplateSegments(a.segments, b.segments));
      for (final template in candidates) {
        final decoded = template._decodeTemplate(
          uriSegments,
          uri.queryParameters,
        );
        if (decoded.ok) return _toCanonical(decoded.value as P);
      }
    } catch (_) {
      // User codecs or malformed URIs return null instead of throwing.
      return null;
    }
    return null;
  }

  PatternPath<Next> _appendPathParam<T, Next>(
    PathParam<T> param,
    _PayloadCodec<Next> nextCodec,
    List<PatternPath<Next>> nextAliases,
  ) {
    if (param.name.isEmpty ||
        segments.whereType<ParamSegment<Object?>>().any(
          (s) => s.param.name == param.name,
        )) {
      throw ArgumentError.value(
        param.name,
        'name',
        'Path slot names must be nonempty and unique',
      );
    }
    return PatternPath<Next>._(
      [...segments, ParamSegment<T>(param)],
      querySlots,
      [..._slots, _PathSlotEntry<T>(param)],
      nextCodec,
      nextAliases,
    );
  }

  PatternPath<Next> _appendQuerySlot<T, Next>(
    QuerySlot<T> slot,
    _SlotEntry<T> entry,
    _PayloadCodec<Next> nextCodec,
    List<PatternPath<Next>> nextAliases,
  ) {
    if (slot.name.isEmpty || querySlots.any((s) => s.name == slot.name)) {
      throw ArgumentError.value(
        slot.name,
        'name',
        'Query slot names must be nonempty and unique',
      );
    }
    return PatternPath<Next>._(
      segments,
      [...querySlots, slot],
      [..._slots, entry],
      nextCodec,
      nextAliases,
    );
  }

  CanonicalPath<P> _toCanonical(P params) {
    final buffer = List<Object?>.filled(_slots.length, null);
    try {
      _codec.encode(params, buffer, 0);
    } catch (error) {
      throw StateError('Cannot encode payload for $this: $error');
    }
    final rawPath = <String, String>{};
    final rawQuery = <String, String>{};
    for (var i = 0; i < _slots.length; i++) {
      final entry = _slots[i];
      try {
        entry.encodeInto(buffer[i], rawPath, rawQuery);
      } catch (error) {
        throw StateError('Cannot encode slot ${entry.name}: $error');
      }
    }
    final values = <String>[];
    for (final segment in segments) {
      switch (segment) {
        case LiteralSegment(:final value):
          values.add(value);
        case ParamSegment<Object?>(:final param):
          final encoded = rawPath[param.name]!;
          if (encoded.isEmpty) {
            throw StateError(
              'Cannot encode empty path parameter ${param.name} for $this',
            );
          }
          values.add(encoded);
      }
    }
    return CanonicalPath<P>._(this, values, rawQuery, rawPath, params);
  }

  ({bool ok, P? value}) _decodeTemplate(
    List<String> uriSegments,
    Map<String, String> uriQuery,
  ) {
    if (uriSegments.length != segments.length) {
      return (ok: false, value: null);
    }
    final rawPath = <String, String>{};
    for (var i = 0; i < segments.length; i++) {
      switch (segments[i]) {
        case LiteralSegment(:final value):
          if (value != uriSegments[i]) return (ok: false, value: null);
        case ParamSegment<Object?>(:final param):
          if (uriSegments[i].isEmpty) return (ok: false, value: null);
          rawPath[param.name] = uriSegments[i];
      }
    }
    final buffer = List<Object?>.filled(_slots.length, null);
    for (var i = 0; i < _slots.length; i++) {
      final decoded = _slots[i].decodeFrom(rawPath, uriQuery);
      if (!decoded.ok) return (ok: false, value: null);
      buffer[i] = decoded.value;
    }
    return _codec.decode(buffer, 0);
  }

  List<_ParserEntry<P>> _toParserEntries() => [
    for (final template in [this, ...aliases])
      _ParserEntry<P>(primary: this, template: template),
  ];

  /// Deterministic unencoded path template without query slots (for example
  /// `'/'` or `'/clubs/:clubId'`).
  String get pathTemplate => segments.isEmpty
      ? '/'
      : '/${segments.map((s) => switch (s) {
          LiteralSegment(:final value) => value,
          ParamSegment<Object?>(:final param) => ':${param.name}',
        }).join('/')}';

  /// Renders the unencoded template including declared query slots
  /// (`'/clubs/:clubId?mode&page?'`).
  ///
  /// Use [pathTemplate] to omit query slots, or [CanonicalPath.toString] for a
  /// percent-encoded URL string.
  @override
  String toString() {
    final path = pathTemplate;
    if (querySlots.isEmpty) return path;
    final query = querySlots
        .map((slot) => slot.isRequired ? slot.name : '${slot.name}?')
        .join('&');
    return '$path?$query';
  }

  @override
  bool operator ==(Object other) =>
      other is PatternPath<P> &&
      runtimeType == other.runtimeType &&
      _listEquals(segments, other.segments) &&
      _listEquals(querySlots, other.querySlots) &&
      _listEquals(_slots, other._slots) &&
      _codec == other._codec &&
      _listEquals(aliases, other.aliases);

  @override
  int get hashCode => Object.hash(
    PatternPath,
    P,
    Object.hashAll(segments),
    Object.hashAll(querySlots),
    Object.hashAll(_slots),
    _codec,
    Object.hashAll(aliases),
  );
}

/// Zero-argument binding and URI conversion for parameter-free patterns.
extension EmptyPatternPath on PatternPath<()> {
  /// Instantiates a [CanonicalPath] for this static pattern.
  CanonicalPath<()> toCanonical([() params = ()]) => _toCanonical(params);

  /// Serializes this static pattern directly to a [Uri].
  Uri toUri() => _toCanonical(()).toUri();
}

/// Typed binding for parameterized [PatternPath] values.
extension BoundPatternPath<P> on PatternPath<P> {
  /// Instantiates a [CanonicalPath] with typed [params].
  CanonicalPath<P> toCanonical(P params) => _toCanonical(params);
}

/// Slot combinators starting from an empty [PatternPath].
extension PatternPath0 on PatternPath<()> {
  /// Appends a required [PathParam] segment.
  PatternPath<A> param<A>(PathParam<A> param) => _appendPathParam<A, A>(
    param,
    _codec is _UnitPayloadCodec
        ? _SinglePayloadCodec<A>()
        : _AppendFromUnitCodec<A>(_codec),
    [for (final alias in aliases) alias.param(param)],
  );

  /// Appends a required [QueryParam] slot.
  PatternPath<A> query<A>(QueryParam<A> slot) => _appendQuerySlot<A, A>(
    slot,
    _RequiredQuerySlotEntry<A>(slot),
    _codec is _UnitPayloadCodec
        ? _SinglePayloadCodec<A>()
        : _AppendFromUnitCodec<A>(_codec),
    [for (final alias in aliases) alias.query(slot)],
  );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<A?> optionalQuery<A>(OptionalQueryParam<A> slot) =>
      _appendQuerySlot<A, A?>(
        slot,
        _OptionalQuerySlotEntry<A>(slot),
        _codec is _UnitPayloadCodec
            ? _SinglePayloadCodec<A?>()
            : _AppendFromUnitCodec<A?>(_codec),
        [for (final alias in aliases) alias.optionalQuery(slot)],
      );
}

/// Slot combinators starting from a single-slot or nested [PatternPath].
extension PatternPath1<A> on PatternPath<A> {
  /// Appends a required [PathParam] segment.
  PatternPath<(A, B)> param<B>(PathParam<B> param) =>
      _appendPathParam<B, (A, B)>(
        param,
        _codec is _SinglePayloadCodec<A>
            ? _Tuple2PayloadCodec<A, B>()
            : _PairPayloadCodec<A, B>(_codec),
        [for (final alias in aliases) alias.param(param)],
      );

  /// Appends a required [QueryParam] slot.
  PatternPath<(A, B)> query<B>(QueryParam<B> slot) =>
      _appendQuerySlot<B, (A, B)>(
        slot,
        _RequiredQuerySlotEntry<B>(slot),
        _codec is _SinglePayloadCodec<A>
            ? _Tuple2PayloadCodec<A, B>()
            : _PairPayloadCodec<A, B>(_codec),
        [for (final alias in aliases) alias.query(slot)],
      );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<(A, B?)> optionalQuery<B>(OptionalQueryParam<B> slot) =>
      _appendQuerySlot<B, (A, B?)>(
        slot,
        _OptionalQuerySlotEntry<B>(slot),
        _codec is _SinglePayloadCodec<A>
            ? _Tuple2PayloadCodec<A, B?>()
            : _PairPayloadCodec<A, B?>(_codec),
        [for (final alias in aliases) alias.optionalQuery(slot)],
      );
}

/// Slot combinators flattening arity 2 into a 3-element Record.
extension PatternPath2<A, B> on PatternPath<(A, B)> {
  /// Appends a required [PathParam] segment.
  PatternPath<(A, B, C)> param<C>(PathParam<C> param) =>
      _appendPathParam<C, (A, B, C)>(
        param,
        _codec is _Tuple2PayloadCodec<A, B>
            ? _Tuple3PayloadCodec<A, B, C>()
            : _Append3PayloadCodec<A, B, C>(_codec),
        [for (final alias in aliases) alias.param(param)],
      );

  /// Appends a required [QueryParam] slot.
  PatternPath<(A, B, C)> query<C>(QueryParam<C> slot) =>
      _appendQuerySlot<C, (A, B, C)>(
        slot,
        _RequiredQuerySlotEntry<C>(slot),
        _codec is _Tuple2PayloadCodec<A, B>
            ? _Tuple3PayloadCodec<A, B, C>()
            : _Append3PayloadCodec<A, B, C>(_codec),
        [for (final alias in aliases) alias.query(slot)],
      );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<(A, B, C?)> optionalQuery<C>(OptionalQueryParam<C> slot) =>
      _appendQuerySlot<C, (A, B, C?)>(
        slot,
        _OptionalQuerySlotEntry<C>(slot),
        _codec is _Tuple2PayloadCodec<A, B>
            ? _Tuple3PayloadCodec<A, B, C?>()
            : _Append3PayloadCodec<A, B, C?>(_codec),
        [for (final alias in aliases) alias.optionalQuery(slot)],
      );
}

/// Slot combinators flattening arity 3 into a 4-element Record.
extension PatternPath3<A, B, C> on PatternPath<(A, B, C)> {
  /// Appends a required [PathParam] segment.
  PatternPath<(A, B, C, D)> param<D>(PathParam<D> param) =>
      _appendPathParam<D, (A, B, C, D)>(
        param,
        _codec is _Tuple3PayloadCodec<A, B, C>
            ? _Tuple4PayloadCodec<A, B, C, D>()
            : _Append4PayloadCodec<A, B, C, D>(_codec),
        [for (final alias in aliases) alias.param(param)],
      );

  /// Appends a required [QueryParam] slot.
  PatternPath<(A, B, C, D)> query<D>(QueryParam<D> slot) =>
      _appendQuerySlot<D, (A, B, C, D)>(
        slot,
        _RequiredQuerySlotEntry<D>(slot),
        _codec is _Tuple3PayloadCodec<A, B, C>
            ? _Tuple4PayloadCodec<A, B, C, D>()
            : _Append4PayloadCodec<A, B, C, D>(_codec),
        [for (final alias in aliases) alias.query(slot)],
      );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<(A, B, C, D?)> optionalQuery<D>(OptionalQueryParam<D> slot) =>
      _appendQuerySlot<D, (A, B, C, D?)>(
        slot,
        _OptionalQuerySlotEntry<D>(slot),
        _codec is _Tuple3PayloadCodec<A, B, C>
            ? _Tuple4PayloadCodec<A, B, C, D?>()
            : _Append4PayloadCodec<A, B, C, D?>(_codec),
        [for (final alias in aliases) alias.optionalQuery(slot)],
      );
}

/// Slot combinators flattening arity 4 into a 5-element Record.
extension PatternPath4<A, B, C, D> on PatternPath<(A, B, C, D)> {
  /// Appends a required [PathParam] segment.
  PatternPath<(A, B, C, D, E)> param<E>(PathParam<E> param) =>
      _appendPathParam<E, (A, B, C, D, E)>(
        param,
        _codec is _Tuple4PayloadCodec<A, B, C, D>
            ? _Tuple5PayloadCodec<A, B, C, D, E>()
            : _Append5PayloadCodec<A, B, C, D, E>(_codec),
        [for (final alias in aliases) alias.param(param)],
      );

  /// Appends a required [QueryParam] slot.
  PatternPath<(A, B, C, D, E)> query<E>(QueryParam<E> slot) =>
      _appendQuerySlot<E, (A, B, C, D, E)>(
        slot,
        _RequiredQuerySlotEntry<E>(slot),
        _codec is _Tuple4PayloadCodec<A, B, C, D>
            ? _Tuple5PayloadCodec<A, B, C, D, E>()
            : _Append5PayloadCodec<A, B, C, D, E>(_codec),
        [for (final alias in aliases) alias.query(slot)],
      );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<(A, B, C, D, E?)> optionalQuery<E>(OptionalQueryParam<E> slot) =>
      _appendQuerySlot<E, (A, B, C, D, E?)>(
        slot,
        _OptionalQuerySlotEntry<E>(slot),
        _codec is _Tuple4PayloadCodec<A, B, C, D>
            ? _Tuple5PayloadCodec<A, B, C, D, E?>()
            : _Append5PayloadCodec<A, B, C, D, E?>(_codec),
        [for (final alias in aliases) alias.optionalQuery(slot)],
      );
}

/// Slot combinators flattening arity 5 into a 6-element Record.
extension PatternPath5<A, B, C, D, E> on PatternPath<(A, B, C, D, E)> {
  /// Appends a required [PathParam] segment.
  PatternPath<(A, B, C, D, E, F)> param<F>(PathParam<F> param) =>
      _appendPathParam<F, (A, B, C, D, E, F)>(
        param,
        _codec is _Tuple5PayloadCodec<A, B, C, D, E>
            ? _Tuple6PayloadCodec<A, B, C, D, E, F>()
            : _Append6PayloadCodec<A, B, C, D, E, F>(_codec),
        [for (final alias in aliases) alias.param(param)],
      );

  /// Appends a required [QueryParam] slot.
  PatternPath<(A, B, C, D, E, F)> query<F>(QueryParam<F> slot) =>
      _appendQuerySlot<F, (A, B, C, D, E, F)>(
        slot,
        _RequiredQuerySlotEntry<F>(slot),
        _codec is _Tuple5PayloadCodec<A, B, C, D, E>
            ? _Tuple6PayloadCodec<A, B, C, D, E, F>()
            : _Append6PayloadCodec<A, B, C, D, E, F>(_codec),
        [for (final alias in aliases) alias.query(slot)],
      );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<(A, B, C, D, E, F?)> optionalQuery<F>(
    OptionalQueryParam<F> slot,
  ) => _appendQuerySlot<F, (A, B, C, D, E, F?)>(
    slot,
    _OptionalQuerySlotEntry<F>(slot),
    _codec is _Tuple5PayloadCodec<A, B, C, D, E>
        ? _Tuple6PayloadCodec<A, B, C, D, E, F?>()
        : _Append6PayloadCodec<A, B, C, D, E, F?>(_codec),
    [for (final alias in aliases) alias.optionalQuery(slot)],
  );
}

/// Slot combinators flattening arity 6 into a 7-element Record.
extension PatternPath6<A, B, C, D, E, F> on PatternPath<(A, B, C, D, E, F)> {
  /// Appends a required [PathParam] segment.
  PatternPath<(A, B, C, D, E, F, G)> param<G>(PathParam<G> param) =>
      _appendPathParam<G, (A, B, C, D, E, F, G)>(
        param,
        _codec is _Tuple6PayloadCodec<A, B, C, D, E, F>
            ? _Tuple7PayloadCodec<A, B, C, D, E, F, G>()
            : _Append7PayloadCodec<A, B, C, D, E, F, G>(_codec),
        [for (final alias in aliases) alias.param(param)],
      );

  /// Appends a required [QueryParam] slot.
  PatternPath<(A, B, C, D, E, F, G)> query<G>(QueryParam<G> slot) =>
      _appendQuerySlot<G, (A, B, C, D, E, F, G)>(
        slot,
        _RequiredQuerySlotEntry<G>(slot),
        _codec is _Tuple6PayloadCodec<A, B, C, D, E, F>
            ? _Tuple7PayloadCodec<A, B, C, D, E, F, G>()
            : _Append7PayloadCodec<A, B, C, D, E, F, G>(_codec),
        [for (final alias in aliases) alias.query(slot)],
      );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<(A, B, C, D, E, F, G?)> optionalQuery<G>(
    OptionalQueryParam<G> slot,
  ) => _appendQuerySlot<G, (A, B, C, D, E, F, G?)>(
    slot,
    _OptionalQuerySlotEntry<G>(slot),
    _codec is _Tuple6PayloadCodec<A, B, C, D, E, F>
        ? _Tuple7PayloadCodec<A, B, C, D, E, F, G?>()
        : _Append7PayloadCodec<A, B, C, D, E, F, G?>(_codec),
    [for (final alias in aliases) alias.optionalQuery(slot)],
  );
}

/// Slot combinators flattening arity 7 into an 8-element Record.
extension PatternPath7<A, B, C, D, E, F, G>
    on PatternPath<(A, B, C, D, E, F, G)> {
  /// Appends a required [PathParam] segment.
  PatternPath<(A, B, C, D, E, F, G, H)> param<H>(PathParam<H> param) =>
      _appendPathParam<H, (A, B, C, D, E, F, G, H)>(
        param,
        _codec is _Tuple7PayloadCodec<A, B, C, D, E, F, G>
            ? _Tuple8PayloadCodec<A, B, C, D, E, F, G, H>()
            : _Append8PayloadCodec<A, B, C, D, E, F, G, H>(_codec),
        [for (final alias in aliases) alias.param(param)],
      );

  /// Appends a required [QueryParam] slot.
  PatternPath<(A, B, C, D, E, F, G, H)> query<H>(QueryParam<H> slot) =>
      _appendQuerySlot<H, (A, B, C, D, E, F, G, H)>(
        slot,
        _RequiredQuerySlotEntry<H>(slot),
        _codec is _Tuple7PayloadCodec<A, B, C, D, E, F, G>
            ? _Tuple8PayloadCodec<A, B, C, D, E, F, G, H>()
            : _Append8PayloadCodec<A, B, C, D, E, F, G, H>(_codec),
        [for (final alias in aliases) alias.query(slot)],
      );

  /// Appends an optional [OptionalQueryParam] slot.
  PatternPath<(A, B, C, D, E, F, G, H?)> optionalQuery<H>(
    OptionalQueryParam<H> slot,
  ) => _appendQuerySlot<H, (A, B, C, D, E, F, G, H?)>(
    slot,
    _OptionalQuerySlotEntry<H>(slot),
    _codec is _Tuple7PayloadCodec<A, B, C, D, E, F, G>
        ? _Tuple8PayloadCodec<A, B, C, D, E, F, G, H?>()
        : _Append8PayloadCodec<A, B, C, D, E, F, G, H?>(_codec),
    [for (final alias in aliases) alias.optionalQuery(slot)],
  );
}

/// Concrete URL path with optional bound [PatternPath] and typed [params].
final class CanonicalPath<P> extends RouteablePath<P> {
  CanonicalPath._(
    this.boundPattern,
    Iterable<String> segments,
    Map<String, String> query,
    Map<String, String> rawPath,
    this.params,
  ) : segments = List.unmodifiable(segments),
      query = Map.unmodifiable(query),
      _rawPath = Map.unmodifiable(rawPath);

  /// Empty canonical root path `/`.
  static final CanonicalPath<()> root = CanonicalPath<()>._(
    null,
    const [],
    const {},
    const {},
    (),
  );

  /// Pattern this canonical path was bound from, if any.
  final PatternPath<P>? boundPattern;

  /// Unescaped segments; URI serialization applies percent encoding once.
  final List<String> segments;

  /// Unescaped query parameters keyed by parameter name.
  final Map<String, String> query;

  final Map<String, String> _rawPath;

  /// Strongly-typed bound payload for this canonical path.
  final P params;

  /// Structural URL [IdentityKey] built from unescaped [segments] and sorted
  /// [query] entries (returning [IdentityKey.root] at root `'/'`).
  ///
  /// Deliberately omits [boundPattern] so structurally equal URLs share the
  /// same boundary identity across navigation and cache lookups. Query entries
  /// are canonically sorted alphabetically, so adding query parameters via
  /// [withQuery] does not preserve `/` prefix monotonicity when `query` is
  /// non-empty.
  @override
  late final IdentityKey identityKey = IdentityKey.fromSegments([
    for (final segment in segments) ValueIdentityKey<String>(segment),
    if (query.isNotEmpty)
      for (final queryKey in (query.keys.toList()..sort()))
        ValueIdentityKey<(String, String)>((queryKey, query[queryKey]!)),
  ]);

  /// Whether this path carries named parameter bindings.
  bool get hasNamedParams => boundPattern != null || _rawPath.isNotEmpty;

  /// Returns [boundPattern] or builds a literal [PatternPath] from segments.
  PatternPath<P> toPattern() =>
      boundPattern ??
      (segments.fold<PatternPath<()>>(PatternPath.root, (p, s) => p / s)
          as PatternPath<P>);

  /// Narrows this canonical path to [CanonicalPath<R>] when [boundPattern]
  /// equals [pattern], or returns `null`.
  CanonicalPath<R>? match<R>(PatternPath<R> pattern) {
    if (boundPattern != pattern) return null;
    final Object self = this;
    return self is CanonicalPath<R> ? self : null;
  }

  /// Returns the raw encoded path value for parameter [name], or `null`.
  String? rawPathValue(String name) => _rawPath[name];

  /// Returns the raw encoded query value for parameter [name], or `null`.
  String? rawQueryValue(String name) => query[name];

  /// Serializes this canonical path to a [Uri].
  Uri toUri() {
    final keys = query.keys.toList()..sort();
    return Uri(
      pathSegments: segments.isEmpty ? ['', ''] : ['', ...segments],
      queryParameters: query.isEmpty
          ? null
          : {for (final key in keys) key: query[key]},
    );
  }

  @override
  String toString() => toUri().toString();

  @override
  bool operator ==(Object other) =>
      other is CanonicalPath<P> &&
      runtimeType == other.runtimeType &&
      boundPattern == other.boundPattern &&
      _listEquals(segments, other.segments) &&
      _mapEquals(query, other.query) &&
      _mapEquals(_rawPath, other._rawPath) &&
      params == other.params;

  @override
  int get hashCode => Object.hash(
    CanonicalPath,
    P,
    boundPattern,
    Object.hashAll(segments),
    Object.hashAllUnordered(
      query.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      _rawPath.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    params,
  );
}

/// Literal fixture helpers confined to unbound [CanonicalPath] values.
extension EmptyCanonicalPath on CanonicalPath<()> {
  /// Appends a [literal] segment to an unbound literal canonical path.
  CanonicalPath<()> operator /(String literal) => CanonicalPath<()>._(
    null,
    [...segments, _literal(literal)],
    query,
    _rawPath,
    (),
  );

  /// Returns an unbound copy with query parameter [name] set to [value].
  CanonicalPath<()> withQuery(String name, String value) => CanonicalPath<()>._(
    null,
    segments,
    {...query, name: value},
    _rawPath,
    (),
  );
}
