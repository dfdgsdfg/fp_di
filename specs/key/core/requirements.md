---
type: requirement
title: "Boundary Identity Key Kernel — Requirements"
description: "Requirements for zero-dependency pure-Dart IdentityKey contracts (fp_key) and bidirectional Flutter LocalKey adapters (fp_key_flutter)."
tags: [key, identity, boundary, flutter, fp_key]
id_prefix: "FP-KEY"
---

# Boundary Identity Key Kernel — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Subsystems across `fp_di` and `dangular_*` rely on boundary keys to decide preservation, replacement, or teardown without inspecting opaque payload internals. Separate layers previously duplicated nominal tokens (`CancelGroup`, `ExecutionLane`), structural value keys (`AppRoute.key`, `OverlayRoute.id`), and phantom-typed slots (`DiKey<T>`), without a shared pure-Dart algebra or Flutter `LocalKey` interop.

## Scope

- Zero-dependency pure-Dart `IdentityKey` ADT (`RootIdentityKey`, `ValueIdentityKey<V>`, `ObjectIdentityKey`, `UniqueIdentityKey`, `ScopedIdentityKey`, `TypedIdentityKey<T>`) in `packages/fp_key/`.
- Free-monoid `/` hierarchical scoping operator with two-sided identity `IdentityKey.root`, `hasPrefix`, and `stripPrefix`.
- Bidirectional Flutter `LocalKey` adapter (`toLocalKey()`, `toIdentityKey()`) in `packages/fp_key_flutter/`, excluding `GlobalKey` by type.
- Direct adoption across `fp_di` (`TypedIdentityKey<T>` and collection keys), `fp_di_flutter`, `fp_path` (`RouteablePath.identityKey`), `fp_signal` / `fp_listenable` (`UniqueIdentityKey`), `dangular_state_machine` (`CancelGroup`, `ExecutionLane`), `dangular_router` (`AppRoute.key`), `dangular_overlay` (`OverlayRoute.key`), and zero-cost `extension type` domain keys.

## Out of Scope

- Bridging `GlobalKey` (which owns mutable framework `Element` and `State` handles).

## User Stories

- <a id="r-us-fp-key-001"></a>**R-US-FP-KEY-001** — As a framework author, I want explicit value, reference, nominal, scoped, and phantom-typed keys in pure Dart, so that subsystems never conflate nominal tokens with structural value keys.
- <a id="r-us-fp-key-002"></a>**R-US-FP-KEY-002** — As a Flutter developer, I want bidirectional `LocalKey` conversion with `IdentityKey`, so that pure-Dart domain keys preserve widget and page state cleanly without touching `GlobalKey`.

## Use Cases

- <a id="r-uc-fp-key-001"></a>**R-UC-FP-KEY-001** — Enforce disjoint identity semantics across `IdentityKey` variants
  - Actor: library author or runtime scheduler
  - Trigger: comparing keys with `==` and inserting them into hash maps or sets
  - Preconditions: none
  - Main flow: `ValueIdentityKey<V>` **MUST** compare wrapped values using `==` independently of static generic variance. `ObjectIdentityKey` **MUST** compare wrapped values using `identical`. `UniqueIdentityKey` **MUST** use non-`const` allocation identity (`identical`) even when subclasses or instances share a label. `TypedIdentityKey<T>` **MUST** compare exact `runtimeType` (`T`) alongside the wrapped `key`. All five non-root variants **MUST** remain pairwise disjoint under `==`.
  - Alternative flows: none
  - Postcondition: No nominal token collides across modules, and hash codes stay consistent with `==`.

- <a id="r-uc-fp-key-002"></a>**R-UC-FP-KEY-002** — Compose hierarchical scopes with free-monoid laws
  - Actor: router, overlay, supervisor, or DI consumer
  - Trigger: combining keys with `/`, `hasPrefix`, and `stripPrefix`
  - Preconditions: valid `IdentityKey` inputs
  - Main flow: `(IdentityKey, /, IdentityKey.root)` **MUST** satisfy left identity, right identity, and canonical flattening associativity (`(a / b) / c == a / (b / c)`). `hasPrefix` and `stripPrefix` **MUST** invert prefix composition cleanly (`(p / q).stripPrefix(p) == q`) and return `null` when absent.
  - Alternative flows: If `prefix == key`, `stripPrefix` **MUST** return `IdentityKey.root`.
  - Postcondition: Scoped boundary keys compose canonically regardless of grouping order.

- <a id="r-uc-fp-key-003"></a>**R-UC-FP-KEY-003** — Project `IdentityKey` to and from Flutter `LocalKey`
  - Actor: Flutter widget, page, or view-model layer
  - Trigger: calling `toLocalKey()` on an `IdentityKey` or `toIdentityKey()` on a `LocalKey` / `ValueKey<T>`
  - Preconditions: Flutter `LocalKey` (never `GlobalKey`)
  - Main flow: `toLocalKey()` **MUST** map `ValueIdentityKey<V>` to `ValueKey<V>`, `ObjectIdentityKey` wrapping a `LocalKey` back to that `LocalKey` and otherwise to `ObjectKey`, `UniqueIdentityKey` to `ObjectKey`, and `RootIdentityKey`/`ScopedIdentityKey`/`TypedIdentityKey` to `ValueKey<IdentityKey>`. `toIdentityKey()` on `LocalKey` **MUST** invert each mapping losslessly and **MUST NOT** accept `GlobalKey`.
  - Alternative flows: Calling `ValueKey<T>.toIdentityKey()` **MUST** preserve the static type argument `T`.
  - Postcondition: Boundary keys preserve widget `Element`/`State` across rebuilds and bridge `TypedIdentityKey`, `CancelGroup`, and `ExecutionLane` directly to Flutter `Key` slots.

## Verification

- <a id="v-t-fp-key-001"></a>**V-T-FP-KEY-001** `[test]` Given `IdentityKey` variants, `/` composition, `hasPrefix`, and `stripPrefix`, when compared and nested, then free-monoid laws, prefix stripping, disjointness, and nominal uniqueness hold. Covers: R-US-FP-KEY-001, R-UC-FP-KEY-001, R-UC-FP-KEY-002.
- <a id="v-t-fp-key-002"></a>**V-T-FP-KEY-002** `[test]` Given Flutter `LocalKey`s (`ValueKey`, `ObjectKey`, `UniqueKey`), `IdentityKey` instances, and stateful widgets, when converted via `toLocalKey()` and `toIdentityKey()`, then round-trips preserve equality/identity and widget state follows key identity. Covers: R-US-FP-KEY-002, R-UC-FP-KEY-003.
- <a id="v-t-fp-key-003"></a>**V-T-FP-KEY-003** `[test]` Given `TypedIdentityKey`, `DiMapEntryKey`, `CancelGroup`, and `ExecutionLane`, when compared or inspected as `IdentityKey`, then typed and nominal identities hold cleanly across package boundaries. Covers: R-US-FP-KEY-001, R-UC-FP-KEY-001.
- <a id="v-l-fp-key-001"></a>**V-L-FP-KEY-001** `[lint]` Given `packages/fp_key` and `packages/fp_key_flutter`, when `check_boundaries.dart`, `check_vocabulary.dart`, and `dart analyze` run, then `fp_key` has zero dependencies, `fp_key_flutter` depends only on `flutter` and `fp_key`, and analysis passes cleanly. Covers: R-US-FP-KEY-001, R-US-FP-KEY-002.
