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
  di["fp_di / fp_di_flutter: DiKeyBase.identityKey & toLocalKey"]
  pth["fp_path: RouteablePath.identityKey"]
  sig["fp_signal / fp_listenable: Signal.identityKey & SignalShapeNode"]
  dsm["dangular_state_machine / router / overlay: CancelGroup, ExecutionLane, route keys"]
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

- `sealed class IdentityKey`: base interface exposing `static const root`, `segments`, `operator /`, `hasPrefix`, and `stripPrefix`.
- `final class RootIdentityKey`: canonical identity element (`segments == []`).
- `final class ValueIdentityKey<V>`: structural `==` key with `mapValue<R>(fn)` to retain reified `<V>` across projections.
- `final class ObjectIdentityKey`: reference `identical` key for mutable or arbitrary object handles.
- `base class UniqueIdentityKey`: non-`const` nominal token key extended by `CancelGroup` and `ExecutionLane` in `dangular_state_machine`.
- `final class ScopedIdentityKey`: canonical flattened list of two or more atomic `IdentityKey` segments formed by `/`.
- `final class TypedIdentityKey<T>`: phantom-typed key preserving exact `runtimeType` (`T`) over any inner `IdentityKey`.

### 2. Flutter `LocalKey` Bridge (`packages/fp_key_flutter/lib/src/local_key_bridge.dart`)

- `IdentityKeyLocalKeyBridge.toLocalKey()`:
  - `ValueIdentityKey<V>` → `ValueKey<V>` via `mapValue`
  - `ObjectIdentityKey` → unwrapped `LocalKey` when wrapping a `LocalKey`, else `ObjectKey`
  - `UniqueIdentityKey` → `ObjectKey`
  - `RootIdentityKey` / `ScopedIdentityKey` / `TypedIdentityKey` → `ValueKey<IdentityKey>`
- `ValueKeyIdentityBridge<T>.toIdentityKey()` and `LocalKeyIdentityBridge.toIdentityKey()`:
  - Inverts `toLocalKey()` without loss and leaves `GlobalKey` outside the type signature.

### 3. Foundational & Workspace Integration (`fp_di`, `fp_path`, `fp_signal`, `dangular_*`)

- `fp_di` & `fp_di_flutter`: `DiKeyBase.identityKey` projects `DiKey<T>`, `DiMapEntryKey<T>`, `DiSetKey<T>`, `DiMapKey<T>`, and internal contribution keys onto disjoint `TypedIdentityKey<T>` and `IdentityKey` values; `DiKeyLocalKeyBridge.toLocalKey()` bridges DI keys to Flutter `LocalKey`s, and `fp_di/contract.dart` re-exports `fp_key/contract.dart`.
- `fp_path`: `RouteablePath.identityKey` projects `PatternPath` segments/query slots and `CanonicalPath` segments/sorted query entries onto hierarchical `IdentityKey` monoids; `fp_path.dart` re-exports `fp_key/contract.dart`.
- `fp_signal` & `fp_listenable`: `SignalIdentityKeyBridge.identityKey` and `SignalShapeNode.identityKey` map every `Signal` backing identity (deduplicating `MutableSignal.readOnly` and `SignalBridge.sourceIdentity` views) onto opaque `UniqueIdentityKey` tokens; `fp_listenable` stores `UniqueIdentityKey` tokens in `_sourceIdentityCache` and re-exports `fp_key_flutter`.
- `dangular_state_machine`, `dangular_router`, & `dangular_overlay`: `CancelGroup` and `ExecutionLane` extend `UniqueIdentityKey`; `CancelTokenSignalBridge` uses `UniqueIdentityKey` for `sourceIdentity`; `AppRoute.identityKey` and `OverlayRoute.identityKey` project route IDs onto `ValueIdentityKey<String>`.

## Verification

- <a id="v-t-fp-key-001"></a>**V-T-FP-KEY-001** `[test]` Free monoid, prefix stripping, and disjoint equality semantics
  - **Covers:** `R-US-FP-KEY-001`, `R-UC-FP-KEY-001`, `R-UC-FP-KEY-002`
  - **Artifact:** `packages/fp_key/test/fp_key_test.dart`
  - **Assertion:** Confirms `(IdentityKey, /, root)` monoid laws, `hasPrefix`/`stripPrefix` inversion, pairwise disjoint species, nominal `UniqueIdentityKey`, and exact `TypedIdentityKey<T>` equality.
  - **Evidence:** present.
- <a id="v-t-fp-key-002"></a>**V-T-FP-KEY-002** `[test]` Flutter `LocalKey` round-trips and `StatefulWidget` preservation
  - **Covers:** `R-US-FP-KEY-002`, `R-UC-FP-KEY-003`
  - **Artifact:** `packages/fp_key_flutter/test/fp_key_flutter_test.dart`
  - **Assertion:** Verifies lossless round-trips for `ValueKey`, `ObjectKey`, `UniqueKey`, custom `LocalKey`, `UniqueIdentityKey`, `ScopedIdentityKey`, and `TypedIdentityKey`, plus widget state retention across rebuilds.
  - **Evidence:** present.
- <a id="v-t-fp-key-003"></a>**V-T-FP-KEY-003** `[test]` Foundational and workspace integration (`fp_di`, `fp_path`, `fp_signal`, `fp_listenable`, `dangular_state_machine`)
  - **Covers:** `R-US-FP-KEY-001`, `R-UC-FP-KEY-001`, `R-UC-FP-KEY-002`, `R-UC-FP-KEY-003`
  - **Artifact:** `packages/fp_di/test/key_identity_test.dart`, `packages/fp_di_flutter/test/key_bridge_test.dart`, `packages/fp_path/test/identity_key_test.dart`, `packages/fp_signal/test/identity_key_test.dart`, `packages/fp_listenable/test/identity_key_test.dart`, `packages/dangular_state_machine/test/coordination_test.dart`, `packages/dangular_state_machine/test/cancellation_test.dart`
  - **Assertion:** Confirms disjoint `DiKeyBase.identityKey` and `ScopeBuilder` key round-trips, `RouteablePath.identityKey` monoid laws, opaque `UniqueIdentityKey` signal/listenable dedup, and `CancelGroup`/`ExecutionLane` nominal isolation.
  - **Evidence:** present.
- <a id="v-l-fp-key-001"></a>**V-L-FP-KEY-001** `[lint]` Dependency boundaries, vocabulary, and static analysis
  - **Covers:** `R-US-FP-KEY-001`, `R-US-FP-KEY-002`
  - **Artifact:** `agents/scripts/check_boundaries.dart`, `agents/scripts/check_vocabulary.dart`
  - **Assertion:** Confirms zero runtime deps for `fp_key`, `flutter`+`fp_key` only for `fp_key_flutter`, clean ontology checks, and zero `dart analyze` errors.
  - **Evidence:** present.
