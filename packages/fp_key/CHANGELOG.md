# Changelog

All notable changes to this package will be documented in this file.

## 0.1.2

- Optimized `IdentityKey.hasPrefix` and `IdentityKey.stripPrefix` with single-segment and fast-path prefix checks.
- Upgraded `fp_key` property-based tests to `temporal_prop` `forAll` generators with shrinking, prefix oracle checks, and species disjointness verification.

## 0.1.1

- Added `IdentityKey.fromSegments(Iterable<IdentityKey>)` factory for single-allocation O(n) multi-segment canonical key construction (`RootIdentityKey` elision and `ScopedIdentityKey` flattening).
- Added type-preserving bimodule monoid actions: `IdentityKey.typed<T>()`, `TypedIdentityKey<T>.scoped(qualifier)`, and `TypedIdentityKey<T>.under(prefix)`.

## 0.1.0

- Initial release of the zero-dependency pure-Dart boundary `IdentityKey` ADT: `RootIdentityKey` (`IdentityKey.root`), `ValueIdentityKey<V>` (with `mapValue<R>`), `ObjectIdentityKey`, `UniqueIdentityKey`, `ScopedIdentityKey`, and `TypedIdentityKey<T>` (default and `.named(...)` `const` constructors, `mapType<R>`, and inline allocation-free `.named` equality).
- Added canonical free-monoid `/` scoping (`segments`, `hasPrefix`, `stripPrefix`) isolating boundary prefixes without string delimiter parsing.
- Exported pure contracts via `package:fp_key/contract.dart` alongside `package:fp_key/fp_key.dart`.
- Added runnable `example/basic.dart` demonstrating zero-cost `extension type` domain keys and bundled `fp-key-identity` Agent Skill.
