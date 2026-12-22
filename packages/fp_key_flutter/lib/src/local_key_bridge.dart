import 'package:flutter/widgets.dart';
import 'package:fp_key/fp_key.dart';

/// Bidirectional projection between pure-Dart [IdentityKey] and Flutter
/// [LocalKey].
///
/// Only [LocalKey] is supported; [GlobalKey] owns mutable framework element and
/// state handles rather than pure boundary identity.
extension IdentityKeyLocalKeyBridge on IdentityKey {
  /// Projects this [IdentityKey] onto a Flutter [LocalKey].
  LocalKey toLocalKey() => switch (this) {
    final ValueIdentityKey<Object?> k => k.mapValue<LocalKey>(
      <T>(T v) => ValueKey<T>(v),
    ),
    final ObjectIdentityKey k =>
      k.value is LocalKey ? k.value! as LocalKey : ObjectKey(k.value),
    final UniqueIdentityKey k => ObjectKey(k),
    final RootIdentityKey k => ValueKey<IdentityKey>(k),
    final ScopedIdentityKey k => ValueKey<IdentityKey>(k),
    final TypedIdentityKey<Object?> k => ValueKey<IdentityKey>(k),
  };
}

/// Preserves exact generic parameter [T] when converting Flutter [ValueKey]s
/// into [IdentityKey]s.
extension ValueKeyIdentityBridge<T> on ValueKey<T> {
  /// Converts this Flutter [ValueKey] into an equivalent [IdentityKey].
  IdentityKey toIdentityKey() {
    if (this is ValueKey<IdentityKey>) {
      return (this as ValueKey<IdentityKey>).value;
    }
    return ValueIdentityKey<T>(value);
  }
}

/// Converts Flutter [LocalKey] instances into pure-Dart [IdentityKey]s while
/// excluding [GlobalKey] by static type.
extension LocalKeyIdentityBridge on LocalKey {
  /// Converts this Flutter [LocalKey] into an equivalent [IdentityKey].
  IdentityKey toIdentityKey() => switch (this) {
    final ValueKey<IdentityKey> k => k.value,
    final ValueKey<Object?> k => ValueIdentityKey<Object?>(k.value),
    final ObjectKey k =>
      k.value is UniqueIdentityKey
          ? k.value! as UniqueIdentityKey
          : ObjectIdentityKey(k.value),
    final UniqueKey k => ObjectIdentityKey(k),
    final other => ValueIdentityKey<LocalKey>(other),
  };
}
