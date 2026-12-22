---
name: fp-key-flutter
description: >-
  Bridge pure-Dart fp_key IdentityKey contracts to and from Flutter LocalKey
  using toLocalKey() and toIdentityKey() without GlobalKey. Use when keying
  widgets, Navigator Pages, ScopeBuilder, Signal bridges, or overlay routes.
---

# `fp_key_flutter` LocalKey Integration

Convert cleanly between pure-Dart `IdentityKey` contracts and Flutter
`LocalKey` slots while preserving widget `Element` / `State` lifetimes.

## Lossless Bidirectional Projection

- **Domain to Flutter (`toLocalKey()`)**:
  - `ValueIdentityKey<V>` -> `ValueKey<V>` (via `.mapValue<LocalKey>`, keeping
    the runtime generic `<V>` intact).
  - `ObjectIdentityKey` -> unwraps an inner `LocalKey`, otherwise wraps in
    `ObjectKey`.
  - `UniqueIdentityKey` -> `ObjectKey(token)`.
  - `RootIdentityKey` / `ScopedIdentityKey` / `TypedIdentityKey` ->
    `ValueKey<IdentityKey>`.
- **Flutter to Domain (`toIdentityKey()`)**:
  - Defined ONLY on `LocalKey` and `ValueKey<T>`, NEVER on `GlobalKey`.
  - Unwraps `ObjectKey(UniqueIdentityKey)` back to the identical
    `UniqueIdentityKey` and `ValueKey<IdentityKey>` back to its exact
    `IdentityKey`.
  - Call `ValueKey<T>.toIdentityKey()` with static `<T>` preserved when
    capturing typed values.

## Widget & Navigation Usage

- Wrap `IdentityKey` or `TypedIdentityKey<T>` in zero-cost `extension type`s
  (e.g. `extension type const TabItemKey._(IdentityKey _raw) implements IdentityKey`)
  and pass `.toLocalKey()` into widget `key:` parameters, `Page.key`
  (`AppRoute.buildPage(pageKey)`), or `ScopeBuilder(key: ...)`.
- `fp_key_flutter` re-exports `package:fp_key/fp_key.dart`, and `fp_di_flutter`,
  `fp_listenable`, `dangular_router`, and `dangular_overlay` build on it
  directly so `.identityKey.toLocalKey()` works uniformly across signals, DI,
  pages, and overlays.
- Keep `GlobalKey` strictly for genuine cross-tree reparenting or imperative
  `NavigatorState` / `FormState` access, never as a boundary identity key.
