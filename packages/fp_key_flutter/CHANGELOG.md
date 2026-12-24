# Changelog

All notable changes to this package will be documented in this file.

## 0.2.0

- **Breaking:** Replaced `ValueKey<V>` / `ObjectKey` direct projection with a private `_IdentityLocalKey` wrapper (`IdentityKey.toLocalKey()`) delegating `==` and `hashCode` directly to `IdentityKey`, guaranteeing universal congruence (`a == b <=> a.toLocalKey() == b.toLocalKey()`) across covariant `ValueIdentityKey<V>` types.
- **Breaking:** Replaced `ValueKeyIdentityBridge<T>` and non-null `LocalKeyIdentityBridge.toIdentityKey()` with nullable `LocalKey.tryToIdentityKey()`, unwrapping only keys created by `toLocalKey()` and returning `null` for external Flutter `LocalKey`s instead of lifting them into domain `IdentityKey`s.

## 0.1.1

- Updated `fp_key` dependency constraint to `^0.1.1`, re-exporting `IdentityKey.fromSegments`, `IdentityKey.typed<T>()`, `TypedIdentityKey.scoped`, and `TypedIdentityKey.under`.
- Expanded unit tests and added zero-dependency seeded property-based tests covering bidirectional `IdentityKey` ↔ `LocalKey` round-trips.

## 0.1.0

- Initial release bridging pure-Dart `fp_key` `IdentityKey` contracts bidirectionally to Flutter `LocalKey` while excluding `GlobalKey` by static type.
- Added `IdentityKeyLocalKeyBridge.toLocalKey()`, `ValueKeyIdentityBridge<T>.toIdentityKey()`, and `LocalKeyIdentityBridge.toIdentityKey()`, re-exporting `package:fp_key/fp_key.dart`.
- Added runnable `example/main.dart` demonstrating zero-cost `extension type` widget keys, widget round-trip tests, and bundled `fp-key-flutter` Agent Skill.
