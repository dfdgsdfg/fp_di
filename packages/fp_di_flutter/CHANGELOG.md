## 0.8.1

- Requires `fp_di` `^0.8.1`.
- Fixed `ScopeBuilder` and `ScopeProvider` lifecycle edge cases (including
  mounting under held `disposeRequested` parents and lookup/watch boundaries).
- Added pure temporal contract and testing entrypoints
  (`package:fp_di_flutter/temporal.dart`, `package:fp_di_flutter/testing.dart`),
  organized `lib/src/` into unidirectional `runtime/` and `widget/` layers, and
  added widget PBT coverage under `test/support/`.

## 0.8.0

- Breaking: requires `fp_di` `^0.8.0` and adopts `fp_key_flutter` `^0.2.0`.
- Updated lookup and watch APIs (`di`, `maybeDi`, `watchDi`, `watchMaybeDi`,
  `watchMaybeDiNode`, `debugWatchedKeys`) to take and expose
  `TypedIdentityKey<T>` directly instead of `DiKey<T>`.
- Updated `example/watch.dart` and `doc/from_riverpod.md` for
  `TypedIdentityKey`.
- Added fail-fast `ArgumentError` guards rejecting `DiCollectionKey` in
  `ScopeProvider.of`/`maybeOf` and `BuildContext` lookup/watch helpers without
  mutating `debugWatchedKeys`.

## 0.7.1

- Requires `fp_di` `^0.7.1` (post-disposal hold/lazy retention fixes and lookup
  hot-path optimizations).
- Updated dev dependency `temporal_prop_flutter: ^0.1.3`.

## 0.7.0

- Requires `fp_di` `^0.7.0`.
- Verified `TemporalScope` (`package:fp_di/testing.dart`) interoperability with
  `ScopeProvider`, `ScopeBoundary`, and `temporal_prop_flutter`
  `widgetPropertyTest`.

## 0.6.0

- Requires `fp_di` `^0.6.0`.
- Verified `ScopeProvider` and `ScopeBoundary` interoperability with
  `ScopeBase` decorators and standalone `package:fp_di/contract.dart`
  `Scope` implementations.

## 0.5.0

- Requires `fp_di` `^0.5.0`.

## 0.4.0

- Requires `fp_di` `^0.4.0`.
- Bundled Dart `package:skills` Agent Skill (`skills/fp-di-flutter-widgets`).

## 0.3.0

- Requires `fp_di` `^0.3.0`.
- `ScopeProvider` stops to compare a key when no widget watches the key. A
  watcher that unmounts releases its keys. A watcher that rebuilds with other
  keys of the provider releases the old keys, and a change of an old key no
  longer rebuilds it.
- `ScopeProvider.debugWatchedKeys` now returns an unmodifiable
  `Set<DiKey<Object?>>`.

## 0.2.0

- Added `ScopeBoundary(scope:, builder:, child:, debugLabel:)`. It holds the
  disposal of a caller-owned scope while it is mounted, publishes the scope,
  and builds from a `ScopeSnapshot`, so an exiting route reads live values
  until it leaves. It requires `fp_di` 0.2.0.
- Breaking: `ScopeBuilder.value` is removed; use `ScopeBoundary`.
- Breaking: `ScopeBuilder` runs its builder in `disposeRequested`, where the
  lookups answer, and keeps no widget below it once the disposal starts.
- `ScopeProvider` listens to and compares the watched keys until the disposal
  mutation of the published scope starts, also while a hold keeps it waiting.

## 0.1.1

- Added `ScopeBuilder`. Its unnamed constructor creates a child of the scope
  of the closest `ScopeProvider`, calls `initialize`, publishes the child,
  builds from a `ScopeSnapshot`, and disposes the child when it is
  unmounted. `ScopeBuilder.value` builds from the state of a caller-owned
  scope.
- Documentation: a guide for readers who know flutter_riverpod,
  `doc/from_riverpod.md`, shown as the API category Coming from Riverpod.
- Documentation: the examples `page_scope.dart`, `navigator_scope.dart`, and
  `popup_scope.dart` use `ScopeBuilder`.

## 0.1.0

- Initial release.
