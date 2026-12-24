---
name: fp-key-flutter
description: >-
  Bridge pure-Dart fp_key IdentityKey contracts onto Flutter LocalKey using
  toLocalKey() and tryToIdentityKey() without GlobalKey. Use when keying
  widgets, Navigator Pages, ScopeBuilder, Signal bridges, or overlay routes.
---

# `fp_key_flutter` LocalKey Integration

Convert cleanly between pure-Dart `IdentityKey` contracts and Flutter
`LocalKey` slots while preserving widget `Element` / `State` lifetimes.

## Congruent Projection & Safe Unwrapping

- **Domain to Flutter (`toLocalKey()`)**:
  - Wraps any `IdentityKey` (`Root`, `Value`, `Object`, `Unique`, `Scoped`,
    `Typed`) in a private `LocalKey` carrier delegating `==` and `hashCode`
    directly to `IdentityKey`, preserving universal congruence
    (`a == b <=> a.toLocalKey() == b.toLocalKey()`).
- **Flutter to Domain (`tryToIdentityKey()`)**:
  - Defined ONLY on `LocalKey`, NEVER on `GlobalKey`.
  - Unwraps `fp_key_flutter`-created `LocalKey` carriers back to their exact
    original `IdentityKey` (`k.toLocalKey().tryToIdentityKey() == k`), and
    returns `null` for external Flutter `LocalKey`s (`ValueKey`, `ObjectKey`,
    `UniqueKey`).

## Widget & Navigation Usage

- Wrap `IdentityKey` or `TypedIdentityKey<T>` in zero-cost `extension type`s
  (e.g. `extension type const TabItemKey._(IdentityKey _raw) implements IdentityKey`)
  and pass `.toLocalKey()` into widget `key:` parameters, `Page.key`
  (`NavigationRoute.buildPage(pageKey)`), or `ScopeBuilder(key: ...)`.
- `fp_key_flutter` re-exports `package:fp_key/fp_key.dart`, and `fp_di_flutter`,
  `fp_listenable`, `dangular_router`, and `dangular_overlay` build on it
  directly so `.identityKey.toLocalKey()` works uniformly across signals, DI,
  pages, and overlays.
- Keep `GlobalKey` strictly for genuine cross-tree reparenting or imperative
  `NavigatorState` / `FormState` access, never as a boundary identity key.
