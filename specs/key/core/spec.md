---
type: spec
title: "Boundary Identity Key Kernel — Spec"
description: "Architecture and algebraic contracts for fp_key (pure-Dart IdentityKey free monoid and equality species) and fp_key_flutter (bidirectional LocalKey adapter excluding GlobalKey)."
tags: [key, identity, boundary, flutter, fp_key]
---

# Boundary Identity Key Kernel — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`fp_key` provides a zero-dependency pure-Dart `IdentityKey` hierarchy separating
structural value equality, reference identity, nominal allocation identity,
canonical hierarchical scoping, and phantom type tagging. `fp_key_flutter` maps
every `IdentityKey` bidirectionally to Flutter `LocalKey` while excluding
`GlobalKey` by type.

This design fulfills [the key requirements](requirements.md) and records accepted
decisions in [the decision log](log.md).

## Context & Boundaries

C4 component view within a pure-Dart isolate (`packages/fp_key/`) and its Flutter
adapter (`packages/fp_key_flutter/`).

```mermaid
flowchart LR
  fpk["fp_key (Zero-Dep Pure Dart): IdentityKey ADT"]
  fpkf["fp_key_flutter (Flutter): LocalKey Bridge"]
  di["fp_di / fp_di_flutter: TypedIdentityKey & DiCollectionKey"]
  pth["fp_path: RouteablePath.identityKey"]
  sig["fp_signal / fp_listenable: UniqueIdentityKey SignalBridge & SignalShapeNode"]
  dsm["dangular_state_machine / router / overlay: CancelGroup, ExecutionLane, NavigationRoute.key, OverlayRoute.key"]
  flt["Flutter LocalKey (ValueKey, ObjectKey, UniqueKey)"]

  fpkf --> fpk
  fpkf --> flt
  di --> fpk
  di --> fpkf
  pth --> fpk
  sig --> fpk
  sig --> fpkf
  dsm --> fpk
  dsm --> fpkf
```

## Building Blocks

### 1. Pure-Dart `IdentityKey` Algebra (`packages/fp_key/lib/src/key.dart`)

- `sealed class IdentityKey`: base interface exposing `static const root`, `factory IdentityKey.fromSegments(Iterable<IdentityKey>)`, `segments`, `operator /`, `hasPrefix`, `stripPrefix`, and `typed<T>()`.
- `final class RootIdentityKey`: canonical identity element (`segments == []`).
- `final class ValueIdentityKey<V>`: structural `==` key with `mapValue<R>(fn)` to retain reified `<V>` across projections.
- `final class ObjectIdentityKey`: reference `identical` key for mutable or arbitrary object handles.
- `base class UniqueIdentityKey`: non-`const` nominal token key extended by `CancelGroup` and `ExecutionLane` in `dangular_state_machine`.
- `final class ScopedIdentityKey`: canonical flattened list of two or more atomic `IdentityKey` segments formed by `/`.
- `base class TypedIdentityKey<T>`: phantom-typed key preserving exact `runtimeType` (`T`), with `const TypedIdentityKey([key])`, `const TypedIdentityKey.named(name)`, `mapType<R>(fn)`, monoid actions `scoped(qualifier)` / `under(prefix)`, and inline allocation-free equality for `.named(...)` keys.
- Domain wrappers MAY define `extension type const` handles implementing `IdentityKey` or exposing static `TypedIdentityKey<T>.named(...)` tokens for zero-cost type safety; erased scalar and collection extension types MUST supply a non-root qualifier.

### 2. Flutter `LocalKey` Bridge (`packages/fp_key_flutter/lib/src/local_key_bridge.dart`)

- `IdentityKeyLocalKeyBridge.toLocalKey()`:
  - Wraps any `IdentityKey` (`RootIdentityKey`, `ValueIdentityKey`, `ObjectIdentityKey`, `UniqueIdentityKey`, `ScopedIdentityKey`, `TypedIdentityKey`) in a private `LocalKey` carrier whose `==` and `hashCode` delegate directly to `IdentityKey`.
- `LocalKeyIdentityBridge.tryToIdentityKey()`:
  - Unwraps the private carrier back to its exact `IdentityKey`, and returns `null` for external Flutter `LocalKey` instances (`ValueKey<T>`, `ObjectKey`, `UniqueKey`, custom `LocalKey`).
  - Preserves unwrap identity (`k.toLocalKey().tryToIdentityKey() == k`) and exact equivalence (`a == b <=> a.toLocalKey() == b.toLocalKey()`) across all `ValueIdentityKey<V>` type arguments, while leaving `GlobalKey` outside the contract.

### 3. Direct Unification Across Foundational & Workspace Packages

- `fp_di` & `fp_di_flutter`: Dropped `DiKeyBase`, `DiKey<T>`, and `DiKeyLocalKeyBridge`. `IdentityKey` and `TypedIdentityKey<T>` are the native dependency keys; `DiSetKey<T>`, `DiMapKey<T>`, and `DiMapEntryKey<T>` subclass `TypedIdentityKey`, and internal set contributions extend `UniqueIdentityKey`.
- `fp_path`: `RouteablePath.identityKey` projects `PatternPath` segments/query slots and `CanonicalPath` segments/sorted query entries onto hierarchical `IdentityKey` monoids; `fp_path.dart` re-exports `fp_key/contract.dart`.
- `fp_signal` & `fp_listenable`: `SignalBridge.sourceIdentity` directly returns `UniqueIdentityKey`; `SignalIdentityKeyBridge.identityKey` and `SignalShapeNode.identityKey` expose opaque `UniqueIdentityKey` tokens across `MutableSignal`, `ReadOnlySignal`, and bridged `ValueListenable`s.
- `dangular_state_machine`, `dangular_router`, & `dangular_overlay`: `CancelGroup` and `ExecutionLane` extend `UniqueIdentityKey`; `NavigationRoute.key`, `RouterState.pageIdentityAt`, `PopRouterEvent.forPage`, `OverlayRoute.key`, `OverlayNavigator.pop`, `PopOverlayEvent`, `PageOverlayTarget.popPageOverlay`, and `PopPageOverlayEvent` directly use `IdentityKey` (`hasPrefix`/`stripPrefix`/`toLocalKey`), dropping all legacy `String` key translations and `'s$gen#'` string prefixing.

## Verification

- <a id="v-t-fp-key-001"></a>**V-T-FP-KEY-001** `[test]` Free monoid, prefix stripping, and disjoint equality semantics
  - **Covers:** `R-US-FP-KEY-001`, `R-UC-FP-KEY-001`, `R-UC-FP-KEY-002`
  - **Artifact:** `packages/fp_key/test/fp_key_test.dart`, `packages/fp_key/test/fp_key_pbt_test.dart`
  - **Assertion:** Confirms `(IdentityKey, /, root)` monoid laws, `hasPrefix`/`stripPrefix` inversion, pairwise disjoint species, nominal `UniqueIdentityKey`, and exact `TypedIdentityKey<T>` equality.
  - **Evidence:** present.
- <a id="v-t-fp-key-002"></a>**V-T-FP-KEY-002** `[test]` Flutter `LocalKey` round-trips and `StatefulWidget` preservation
  - **Covers:** `R-US-FP-KEY-002`, `R-UC-FP-KEY-003`
  - **Artifact:** `packages/fp_key_flutter/test/fp_key_flutter_test.dart`, `packages/fp_key_flutter/test/fp_key_flutter_pbt_test.dart`, `packages/fp_key_flutter/test/example_test.dart`
  - **Assertion:** Verifies universal equivalence under `toLocalKey()`, lossless `tryToIdentityKey()` unwrapping across all six `IdentityKey` species, `null` results for external Flutter `LocalKey`s, and widget state retention across rebuilds.
  - **Evidence:** present.
- <a id="v-t-fp-key-003"></a>**V-T-FP-KEY-003** `[test]` Foundational and workspace integration (`fp_di`, `fp_path`, `fp_signal`, `fp_listenable`, `dangular_state_machine`)
  - **Covers:** `R-US-FP-KEY-001`, `R-UC-FP-KEY-001`, `R-UC-FP-KEY-002`, `R-UC-FP-KEY-003`
  - **Artifact:** `packages/fp_di/test/unit/model/key_identity_test.dart`, `packages/fp_di_flutter/test/unit/key_bridge_test.dart`, `packages/fp_path/test/identity_key_test.dart`, `packages/fp_signal/test/unit/identity_key_test.dart`, `packages/fp_listenable/test/unit/identity_key_test.dart`, `packages/dangular_state_machine/test/unit/coordination_test.dart`, `packages/dangular_state_machine/test/unit/cancellation_test.dart`
  - **Assertion:** Confirms direct `TypedIdentityKey<T>` / `DiCollectionKey` / `DiMapEntryKey` disjointness and `ScopeBuilder` key round-trips, `RouteablePath.identityKey` monoid laws, `UniqueIdentityKey` `SignalBridge` / `ValueShapeGraph` dedup, `IdentityKey` router/overlay scoping, and `CancelGroup`/`ExecutionLane` nominal isolation.
  - **Evidence:** present.
- <a id="v-l-fp-key-001"></a>**V-L-FP-KEY-001** `[lint]` Dependency boundaries, vocabulary, and static analysis
  - **Covers:** `R-US-FP-KEY-001`, `R-US-FP-KEY-002`
  - **Artifact:** `agents/scripts/check_boundaries.dart`, `agents/scripts/check_vocabulary.dart`
  - **Assertion:** Confirms zero runtime deps for `fp_key`, `flutter`+`fp_key` only for `fp_key_flutter`, clean ontology checks, and zero `dart analyze` errors.
  - **Evidence:** present.
