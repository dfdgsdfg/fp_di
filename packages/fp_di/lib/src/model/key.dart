import 'package:fp_key/contract.dart';

/// DI namespace predicates on [IdentityKey].
///
/// {@category Keys}
extension DiIdentityKey on IdentityKey {
  /// Whether this key lives under [prefix] in the DI namespace hierarchy.
  ///
  /// Reflexive (`k.isUnder(k)` is `true`). For [DiMapEntryKey], matches when
  /// `entry.mapKey == prefix` or `entry.mapKey.key.hasPrefix(prefix)`. For any
  /// other [TypedIdentityKey] (including [DiSetKey] and [DiMapKey]), checks
  /// `key.hasPrefix(prefix)`. For untyped [IdentityKey]s, delegates to
  /// [hasPrefix].
  bool isUnder(IdentityKey prefix) {
    if (this == prefix) return true;
    return switch (this) {
      final DiMapEntryKey<Object?> entry =>
        entry.mapKey == prefix || entry.mapKey.key.hasPrefix(prefix),
      final TypedIdentityKey<Object?> typed => typed.key.hasPrefix(prefix),
      final other => other.hasPrefix(prefix),
    };
  }
}

/// DI-specific validation checks on [TypedIdentityKey].
///
/// {@category Keys}
extension DiTypedIdentityKey<T> on TypedIdentityKey<T> {
  /// Whether this key has no qualifier ([IdentityKey.root]) and its type is a
  /// core value type, such as `int`, `String?`, or `RegExp`.
  ///
  /// Dart erases an extension type to its representation type at run time, so
  /// a key without a qualifier cannot tell `TypedIdentityKey<PoolSize>()` from
  /// `TypedIdentityKey<int>()`. The `Component` constructor rejects such a key
  /// unless it carries a non-root inner [key] (for example
  /// `const TypedIdentityKey<PoolSize>.named('PoolSize')`).
  bool get needsName =>
      key is RootIdentityKey && _coreValueTypes.contains(valueType);

  /// Whether this key names a type that no lookup can produce: `Future<X>`,
  /// `FutureOr<X>`, or a nullable form of them, from `dart:async`.
  ///
  /// Such a type arises from return-type inference at a `publish` call site,
  /// never from a deliberate binding. The check is a subtype test, so it
  /// does not depend on the name of the type: a class of the application
  /// that is also called `Future` stays reachable. A top type, such as
  /// `Object?`, or `FutureOr<Object?>`, which normalizes to it, stays
  /// reachable too.
  @pragma('vm:prefer-inline')
  bool get isUnreachable {
    final vt = valueType;
    if (vt == _objectType ||
        vt == _nullableObjectType ||
        vt == _dynamicType ||
        vt == _voidType) {
      return false;
    }
    if (vt == T) return const <Future<Never>>[] is List<T>;
    return _isUnreachableErased();
  }

  @pragma('vm:never-inline')
  bool _isUnreachableErased() =>
      mapType<bool>(<X>() => const <Future<Never>>[] is List<X>);

  static final Type _objectType = _typeOf<Object>();
  static final Type _nullableObjectType = _typeOf<Object?>();
  static final Type _dynamicType = _typeOf<dynamic>();
  static final Type _voidType = _typeOf<void>();
}

/// The key of one entry of a [DiMapKey], created by `DiMapKey.entryKey(id)`.
///
/// It is a [TypedIdentityKey], so a member publishes it with
/// `Component(key: ...)` and reads it with `Dependency.require(key: ...)`, like
/// a plain typed key. Its inner key is `mapKey / ValueIdentityKey<String>(id)`.
///
/// {@category Keys}
final class DiMapEntryKey<T> extends TypedIdentityKey<T> {
  DiMapEntryKey._(this.mapKey, this.id)
    : super(mapKey / ValueIdentityKey<String>(id));

  /// The map key that this entry belongs to.
  final DiMapKey<T> mapKey;

  /// The id of the entry in its [mapKey].
  final String id;

  /// Transforms [mapKey] with [qualifier] while keeping the entry [id], so
  /// `mapKey.entryKey(id).scoped(q) == mapKey.scoped(q).entryKey(id)`.
  @override
  DiMapEntryKey<T> scoped(IdentityKey qualifier) => qualifier is RootIdentityKey
      ? this
      : mapKey.scoped(qualifier).entryKey(id);

  /// Transforms [mapKey] with [prefix] while keeping the entry [id], so
  /// `mapKey.entryKey(id).under(p) == mapKey.under(p).entryKey(id)`.
  @override
  DiMapEntryKey<T> under(IdentityKey prefix) =>
      prefix is RootIdentityKey ? this : mapKey.under(prefix).entryKey(id);

  @override
  String toString() => '$mapKey[$id]';
}

/// A key that many members contribute to, read as one value.
///
/// [DiSetKey] collects anonymous contributions into a `Set<T>`. [DiMapKey]
/// collects entries, each published under `entryKey(id)`, into a
/// `Map<String, T>`. A reader sees the contributions of its scope and
/// its ancestors. The key is not a binding: a collection read expands to
/// plain reads of the keys of its contributions.
///
/// {@category Keys}
sealed class DiCollectionKey<T> extends TypedIdentityKey<DiCollectionKey<T>> {
  /// Creates a collection key of elements of type [T] named [name].
  const DiCollectionKey({required String name}) : super.named(name);

  /// Creates a collection key of elements of type [T] qualified by [key].
  const DiCollectionKey.key({required IdentityKey key}) : super(key);

  /// The string name when this collection key uses a single
  /// `ValueIdentityKey` holding a `String`, or `null` otherwise.
  String? get name => switch (key) {
    final ValueIdentityKey<Object?> v when v.value is String =>
      v.value as String,
    _ => null,
  };

  String get _displayKey => switch (key) {
    final ValueIdentityKey<Object?> v when v.value is String =>
      v.value as String,
    final other => '$other',
  };

  /// The element type.
  @pragma('vm:prefer-inline')
  Type get type => T;

  @override
  DiCollectionKey<T> withKey(IdentityKey inner);

  @override
  DiCollectionKey<T> scoped(IdentityKey qualifier);

  @override
  DiCollectionKey<T> under(IdentityKey prefix);
}

/// A collection of anonymous contributions, read as a `Set<T>`.
///
/// A member contributes with `Component.into(key: ..., dependency: ...)`. A
/// reader reads it with `Dependency.requireSet(key: ...)` or
/// `Dependency.maybeSet(key: ...)`.
/// Equal values of two contributors are one element.
///
/// {@category Keys}
final class DiSetKey<T> extends DiCollectionKey<T> {
  /// Creates the set key of the elements of type [T] with the [name].
  const DiSetKey({required super.name});

  /// Creates the set key of the elements of type [T] qualified by [key].
  const DiSetKey.key({required super.key}) : super.key();

  @override
  DiSetKey<T> withKey(IdentityKey inner) => DiSetKey<T>.key(key: inner);

  @override
  DiSetKey<T> scoped(IdentityKey qualifier) => qualifier is RootIdentityKey
      ? this
      : DiSetKey<T>.key(key: key / qualifier);

  @override
  DiSetKey<T> under(IdentityKey prefix) =>
      prefix is RootIdentityKey ? this : DiSetKey<T>.key(key: prefix / key);

  @override
  String toString() => 'DiSetKey<$T>($_displayKey)';
}

/// A collection of entries with a `String` id, read as a `Map<String, T>`.
///
/// A member publishes an entry with `Component(key: map.entryKey(id), ...)`.
/// Another member reads one entry with `Dependency.require(key:
/// map.entryKey(id))`, and a reader reads all of them with
/// `Dependency.requireMap(key: ...)` or `Dependency.maybeMap(key: ...)`. An
/// entry of a nearer scope shadows an entry of an ancestor with the same id.
///
/// To enforce typed entry ids at compile time without copying the map at run
/// time, keep the `DiMapKey<T>` private and wrap its entry key and lookup
/// helpers with an opaque `extension type` (or `enum` via `.name`). See
/// `doc/keys.md`.
///
/// {@category Keys}
final class DiMapKey<T> extends DiCollectionKey<T> {
  /// Creates the map key of the entries of type [T] with the [name].
  const DiMapKey({required super.name});

  /// Creates the map key of the entries of type [T] qualified by [key].
  const DiMapKey.key({required super.key}) : super.key();

  /// The key of the entry [id] of this map.
  DiMapEntryKey<T> entryKey(String id) => DiMapEntryKey<T>._(this, id);

  @override
  DiMapKey<T> withKey(IdentityKey inner) => DiMapKey<T>.key(key: inner);

  @override
  DiMapKey<T> scoped(IdentityKey qualifier) => qualifier is RootIdentityKey
      ? this
      : DiMapKey<T>.key(key: key / qualifier);

  @override
  DiMapKey<T> under(IdentityKey prefix) =>
      prefix is RootIdentityKey ? this : DiMapKey<T>.key(key: prefix / key);

  @override
  String toString() => 'DiMapKey<$T>($_displayKey)';
}

Type _typeOf<X>() => X;

/// The scalar value types that an extension type wraps most often. A key
/// without a qualifier of one of them is ambiguous, because the extension type
/// erases to it. The set holds no generic or collection type, such as
/// `List<String>`: a key of such a type MAY be unnamed, so the caller qualifies
/// the key of an extension type over it.
final Set<Type> _coreValueTypes = {
  _typeOf<bool>(),
  _typeOf<bool?>(),
  _typeOf<int>(),
  _typeOf<int?>(),
  _typeOf<double>(),
  _typeOf<double?>(),
  _typeOf<num>(),
  _typeOf<num?>(),
  _typeOf<String>(),
  _typeOf<String?>(),
  _typeOf<BigInt>(),
  _typeOf<BigInt?>(),
  _typeOf<DateTime>(),
  _typeOf<DateTime?>(),
  _typeOf<Duration>(),
  _typeOf<Duration?>(),
  _typeOf<Uri>(),
  _typeOf<Uri?>(),
  _typeOf<Symbol>(),
  _typeOf<Symbol?>(),
  _typeOf<RegExp>(),
  _typeOf<RegExp?>(),
  _typeOf<Object>(),
  _typeOf<Object?>(),
};
