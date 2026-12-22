# Changelog

All notable changes to this package will be documented in this file.

## 0.1.1

- Updated `fp_key` dependency constraint to `^0.1.1`, re-exporting `IdentityKey.fromSegments`, `IdentityKey.typed<T>()`, `TypedIdentityKey.scoped`, and `TypedIdentityKey.under`.
- Expanded unit tests and added zero-dependency seeded property-based tests covering bidirectional `IdentityKey` ↔ `LocalKey` round-trips.

## 0.1.0

- Initial release bridging pure-Dart `fp_key` `IdentityKey` contracts bidirectionally to Flutter `LocalKey` while excluding `GlobalKey` by static type.
- Added `IdentityKeyLocalKeyBridge.toLocalKey()`, `ValueKeyIdentityBridge<T>.toIdentityKey()`, and `LocalKeyIdentityBridge.toIdentityKey()`, re-exporting `package:fp_key/fp_key.dart`.
- Added runnable `example/main.dart` demonstrating zero-cost `extension type` widget keys, widget round-trip tests, and bundled `fp-key-flutter` Agent Skill.
