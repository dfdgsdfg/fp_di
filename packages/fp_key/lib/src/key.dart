/// Pure-Dart boundary identity keys with explicit equality semantics and
/// free-monoid hierarchical scoping.
sealed class IdentityKey {
  /// Base constructor for [IdentityKey] variants.
  const IdentityKey();

  /// Composes [segments] into a single canonical [IdentityKey] in linear time.
  ///
  /// Drops [RootIdentityKey] segments, flattens nested [ScopedIdentityKey]s,
  /// and avoids repeated intermediate list allocations when chaining `/`.
  factory IdentityKey.fromSegments(Iterable<IdentityKey> segments) {
    final flat = <IdentityKey>[];
    for (final segment in segments) {
      if (segment is RootIdentityKey) continue;
      if (segment is ScopedIdentityKey) {
        flat.addAll(segment.segments);
      } else {
        flat.add(segment);
      }
    }
    if (flat.isEmpty) return root;
    if (flat.length == 1) return flat.first;
    return ScopedIdentityKey._(List<IdentityKey>.unmodifiable(flat));
  }

  /// Identity element (`root / k == k` and `k / root == k`).
  static const IdentityKey root = RootIdentityKey._();

  /// Canonical flat list of non-root atomic segments represented by this key.
  List<IdentityKey> get segments;

  /// Concatenates [this] and [child] under hierarchical `/` scoping.
  ///
  /// [IdentityKey.root] acts as the two-sided identity, and nested compositions
  /// flatten canonically into [ScopedIdentityKey] so `(a / b) / c == a / (b / c)`.
  IdentityKey operator /(IdentityKey child) {
    if (this is RootIdentityKey) return child;
    if (child is RootIdentityKey) return this;
    final combined = <IdentityKey>[...segments, ...child.segments];
    if (combined.isEmpty) return root;
    if (combined.length == 1) return combined.first;
    return ScopedIdentityKey._(List<IdentityKey>.unmodifiable(combined));
  }

  /// Whether [segments] starts with all segments of [prefix].
  bool hasPrefix(IdentityKey prefix) {
    if (prefix is RootIdentityKey) return true;
    if (this is RootIdentityKey) return false;
    if (prefix is! ScopedIdentityKey && this is! ScopedIdentityKey) {
      return this == prefix;
    }
    final prefixSegments = prefix.segments;
    final selfSegments = segments;
    if (prefixSegments.length > selfSegments.length) return false;
    for (var i = 0; i < prefixSegments.length; i++) {
      if (selfSegments[i] != prefixSegments[i]) return false;
    }
    return true;
  }

  /// Removes leading [prefix] from [segments], returning `null` if absent.
  ///
  /// Returns [IdentityKey.root] when [prefix] matches all segments, the single
  /// remaining segment when length becomes 1, or a flattened
  /// [ScopedIdentityKey] otherwise.
  IdentityKey? stripPrefix(IdentityKey prefix) {
    if (prefix is RootIdentityKey) return this;
    if (this is RootIdentityKey) return null;
    if (prefix is! ScopedIdentityKey && this is! ScopedIdentityKey) {
      return this == prefix ? root : null;
    }
    final prefixSegments = prefix.segments;
    final selfSegments = segments;
    if (prefixSegments.length > selfSegments.length) return null;
    for (var i = 0; i < prefixSegments.length; i++) {
      if (selfSegments[i] != prefixSegments[i]) return null;
    }
    final restLength = selfSegments.length - prefixSegments.length;
    if (restLength == 0) return root;
    if (restLength == 1) return selfSegments[prefixSegments.length];
    return ScopedIdentityKey._(
      List<IdentityKey>.unmodifiable(
        selfSegments.sublist(prefixSegments.length),
      ),
    );
  }

  /// Tags this [IdentityKey] with phantom Dart type [T] as a
  /// [TypedIdentityKey<T>].
  ///
  /// Satisfies `(a / b).typed<T>() == a.typed<T>().scoped(b)` and
  /// `IdentityKey.root.typed<T>() == const TypedIdentityKey<T>()`.
  TypedIdentityKey<T> typed<T>() => TypedIdentityKey<T>(this);
}

/// Canonical identity element of the `/` scoping monoid on [IdentityKey].
final class RootIdentityKey extends IdentityKey {
  const RootIdentityKey._();

  @override
  List<IdentityKey> get segments => const <IdentityKey>[];

  @override
  @pragma('vm:prefer-inline')
  bool operator ==(Object other) => other is RootIdentityKey;

  @override
  @pragma('vm:prefer-inline')
  int get hashCode => (RootIdentityKey).hashCode;

  @override
  String toString() => 'IdentityKey.root';
}

/// Value-equality [IdentityKey] comparing wrapped [value]s with `==`.
final class ValueIdentityKey<V> extends IdentityKey {
  /// Creates a value-based [IdentityKey] wrapping [value].
  const ValueIdentityKey(this.value);

  /// Underlying value compared by `==`.
  final V value;

  /// Invokes [fn] with this key's reified type parameter [V] and [value].
  R mapValue<R>(R Function<T>(T value) fn) => fn<V>(value);

  @override
  List<IdentityKey> get segments =>
      List<IdentityKey>.unmodifiable(<IdentityKey>[this]);

  @override
  @pragma('vm:prefer-inline')
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ValueIdentityKey && value == other.value);

  @override
  @pragma('vm:prefer-inline')
  int get hashCode => Object.hash(ValueIdentityKey, value);

  @override
  String toString() => 'ValueIdentityKey($value)';
}

/// Reference-identity [IdentityKey] comparing wrapped [value] via `identical`.
final class ObjectIdentityKey extends IdentityKey {
  /// Creates an identity key comparing [value] by object reference.
  const ObjectIdentityKey(this.value);

  /// Object instance compared with `identical`.
  final Object? value;

  @override
  List<IdentityKey> get segments =>
      List<IdentityKey>.unmodifiable(<IdentityKey>[this]);

  @override
  @pragma('vm:prefer-inline')
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ObjectIdentityKey && identical(other.value, value));

  @override
  @pragma('vm:prefer-inline')
  int get hashCode => Object.hash(ObjectIdentityKey, identityHashCode(value));

  @override
  String toString() => 'ObjectIdentityKey(#${identityHashCode(value)})';
}

/// Nominal identity token guaranteed unique per allocated instance.
///
/// Uses a non-`const` constructor so distinct allocations never canonicalize
/// together even when sharing an identical [debugLabel].
base class UniqueIdentityKey extends IdentityKey {
  /// Creates a fresh nominal [UniqueIdentityKey] with optional [debugLabel].
  UniqueIdentityKey([this.debugLabel]);

  /// Optional label shown in diagnostics and string representations.
  final String? debugLabel;

  @override
  List<IdentityKey> get segments =>
      List<IdentityKey>.unmodifiable(<IdentityKey>[this]);

  @override
  String toString() => debugLabel == null
      ? 'UniqueIdentityKey#${identityHashCode(this)}'
      : 'UniqueIdentityKey($debugLabel)';
}

/// Canonical flattened sequence of two or more [IdentityKey] segments.
final class ScopedIdentityKey extends IdentityKey {
  const ScopedIdentityKey._(this.segments);

  @override
  final List<IdentityKey> segments;

  @override
  @pragma('vm:prefer-inline')
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ScopedIdentityKey && _listEquals(segments, other.segments));

  @override
  @pragma('vm:prefer-inline')
  int get hashCode => Object.hashAll(segments);

  @override
  String toString() => segments.join(' / ');
}

/// Phantom-typed [IdentityKey] tagging [key] with exact Dart type [T].
base class TypedIdentityKey<T> extends IdentityKey {
  /// Creates a phantom-typed [IdentityKey] wrapping [key] for type [T].
  const TypedIdentityKey([IdentityKey key = IdentityKey.root])
    : _key = key,
      _name = null;

  /// Creates a phantom-typed [IdentityKey] wrapping a [ValueIdentityKey] of
  /// [name] for type [T].
  const TypedIdentityKey.named(String name) : _key = null, _name = name;

  final IdentityKey? _key;
  final String? _name;

  /// Underlying boundary key scoped under [T].
  IdentityKey get key => _key ?? ValueIdentityKey<String>(_name!);

  /// Reified Dart type [T] carried by this key.
  @pragma('vm:prefer-inline')
  Type get valueType => T;

  /// Invokes [fn] with this key's reified type parameter [T].
  R mapType<R>(R Function<X>() fn) => fn<T>();

  /// Appends [qualifier] to this key's inner [key] under `/` while preserving
  /// phantom type [T] (right monoid action).
  ///
  /// Satisfies `k.scoped(IdentityKey.root) == k` and
  /// `k.scoped(a).scoped(b) == k.scoped(a / b)`. Subclasses that keep a
  /// distinct [runtimeType] MUST override [scoped] and [under] so monoid
  /// actions preserve subclass identity and return type.
  TypedIdentityKey<T> scoped(IdentityKey qualifier) =>
      qualifier is RootIdentityKey
      ? this
      : TypedIdentityKey<T>(key / qualifier);

  /// Prepends [prefix] before this key's inner [key] under `/` while preserving
  /// phantom type [T] (left monoid action).
  ///
  /// Satisfies `k.under(IdentityKey.root) == k` and
  /// `k.under(a).under(b) == k.under(b / a)`. Subclasses that keep a
  /// distinct [runtimeType] MUST override [scoped] and [under] so monoid
  /// actions preserve subclass identity and return type.
  TypedIdentityKey<T> under(IdentityKey prefix) =>
      prefix is RootIdentityKey ? this : TypedIdentityKey<T>(prefix / key);

  @override
  List<IdentityKey> get segments =>
      List<IdentityKey>.unmodifiable(<IdentityKey>[this]);

  @override
  @pragma('vm:prefer-inline')
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other.runtimeType == runtimeType &&
          other is TypedIdentityKey<T> &&
          (_key == null
              ? (other._key == null
                    ? _name == other._name
                    : other._key is ValueIdentityKey &&
                          other._key.value == _name)
              : (other._key == null
                    ? _key is ValueIdentityKey && _key.value == other._name
                    : other._key == _key)));

  @override
  @pragma('vm:prefer-inline')
  int get hashCode => Object.hash(
    runtimeType,
    _key != null ? _key.hashCode : Object.hash(ValueIdentityKey, _name),
  );

  @override
  String toString() => switch (key) {
    RootIdentityKey() => 'TypedIdentityKey<$T>',
    final ValueIdentityKey<Object?> v => 'TypedIdentityKey<$T>(${v.value})',
    final resolved => 'TypedIdentityKey<$T>($resolved)',
  };
}

bool _listEquals(List<IdentityKey> a, List<IdentityKey> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
