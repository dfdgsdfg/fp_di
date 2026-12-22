---
name: fp-di-flutter-widgets
description: >-
  Integrate fp_di Scope lifecycles with Flutter widget trees using ScopeProvider,
  ScopeBuilder, ScopeBoundary, BuildContext di/watchDi lookups, and navigator
  dialogs or snack bars safely.
---

# `fp_di_flutter` Widget Integration Rules

Follow the scope ownership and lookup rules below when binding `fp_di` into
Flutter UI.

## Scope Ownership Contract (Critical)

- **`ScopeProvider.fixed` / `ScopeProvider.listenable`**: Publish caller-owned
  scopes only. They NEVER create, initialize, or dispose a scope.
- **Replacing a listenable scope (e.g. logout)**: ALWAYS switch
  `current.value = nextScope` **before** calling `await oldScope.dispose()`.
  Disposing first causes `DisposedScopeError` on ancestor reads; mount widgets
  reading session keys below listeners that remove them on that frame.
- **`ScopeBuilder`**: Owns the child scope created by `create(parent)` from
  mount to unmount (initializing and disposing it automatically):
  - Display protected children only when `snapshot.scope.isInitialized` is
    `true` (not merely `phase == initialized`, because ancestor holds can delay).
  - Surface `snapshot.error` when `initialize` fails (the scope rolls back to
    `declared`).
  - Give `ScopeBuilder` a new `LocalKey` when a rebuild must spin up a fresh
    scope (e.g. `domainKey.toLocalKey()` from `fp_key_flutter`, never `GlobalKey`
    for pure identity); rebuilding with a different `create` closure alone
    does not recreate it.
- **Keys**: Lookups take optional `TypedIdentityKey<T>` / `IdentityKey` keys
  from `fp_key` (`context.di<T>(key: ...)`).
- **`ScopeBoundary`**: Holds disposal of a caller-owned scope while mounted and
  owns no scope.

## Lookup Rules (`BuildContext`)

- **One-shot reads (callbacks / handlers)**: `context.di<T>()` and
  `context.maybeDi<T>()`.
- **Reactive reads (inside `build`)**: `context.watchDi<T>()`,
  `context.watchMaybeDi<T>()`, and `context.watchMaybeDiNode<T>()`.
  - These rebuild when the **publisher identity or node availability** changes;
    they do NOT track mutable fields inside `T` (use `fp_listenable` for that).
  - When rendering with `watchMaybeDiNode<T>()`, handle `NodePhase.active` and
    `NodePhase.activationFailed`, and treat all other phases (`activating`,
    `deactivating`, missing) as pending.
- Use `ScopeProvider.maybeOf(context)` for widgets that also work without an
  enclosing provider.

## Popups & Widget-Local Objects

- `showDialog` opens on the root `Navigator` by default and sits outside page
  scopes: pass `useRootNavigator: false` for nested navigators, or read
  `final scope = ScopeProvider.of(context)` beforehand and republish with
  `ScopeProvider.fixed(scope: scope, ...)` only when the dialog closes before
  scope disposal.
- Pass plain computed values (not `context.di` reads) into `SnackBar` and
  `MaterialBanner` content because messengers build on root `Scaffold`s.
- Keep widget-local objects (`AnimationController`, `FocusNode`,
  `TextEditingController`) in ordinary Flutter `State` lifecycles, not in `fp_di`.
