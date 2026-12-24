import 'package:flutter/widgets.dart';
import 'package:fp_key/fp_key.dart';

/// Private [LocalKey] carrier delegating equality and hashing directly to an
/// [IdentityKey] so `a == b <=> a.toLocalKey() == b.toLocalKey()` holds across
/// all six [IdentityKey] species regardless of generic variance.
final class _IdentityLocalKey extends LocalKey {
  const _IdentityLocalKey(this.identityKey);

  final IdentityKey identityKey;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _IdentityLocalKey && other.identityKey == identityKey);

  @override
  int get hashCode => Object.hash(_IdentityLocalKey, identityKey);

  @override
  String toString() => '[$identityKey]';
}

/// Projects pure-Dart [IdentityKey] values onto Flutter [LocalKey]s.
///
/// Only [LocalKey] is supported; [GlobalKey] owns mutable framework element and
/// state handles rather than pure boundary identity.
extension IdentityKeyLocalKeyBridge on IdentityKey {
  /// Projects this [IdentityKey] onto a Flutter [LocalKey] while preserving
  /// congruence (`a == b <=> a.toLocalKey() == b.toLocalKey()`) and exact
  /// unwrapping via [LocalKeyIdentityBridge.tryToIdentityKey].
  LocalKey toLocalKey() => _IdentityLocalKey(this);
}

/// Extracts an [IdentityKey] from a Flutter [LocalKey] created by
/// [IdentityKeyLocalKeyBridge.toLocalKey], excluding [GlobalKey] by static
/// type.
extension LocalKeyIdentityBridge on LocalKey {
  /// Returns the underlying [IdentityKey] when this [LocalKey] was created by
  /// [IdentityKeyLocalKeyBridge.toLocalKey], or `null` for external Flutter
  /// [LocalKey] instances.
  IdentityKey? tryToIdentityKey() => this is _IdentityLocalKey
      ? (this as _IdentityLocalKey).identityKey
      : null;
}
