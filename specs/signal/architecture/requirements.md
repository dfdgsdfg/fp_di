---
type: requirement
title: "Signal Architecture Requirements"
description: "Package separation, engine inheritance, API conventions, and static tooling boundaries for fp_signal and fp_listenable."
tags: [architecture, signal, listenable, dart, flutter]
id_prefix: "AR-SG"
---

# Signal Architecture Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

The synchronous time-axis packages need one architecture explaining why the
pure-Dart signal core and the Flutter listenable adapter live in separate
packages, how `fp_listenable` reuses the `fp_signal` engine without scheduler
duplication, and how both packages follow workspace API conventions without
depending on `fp_di`. Detailed scheduler, batching, and widget-selector semantics
remain in the signal core and listenable topics.

## Scope

- Package boundary and dependency direction among `fp_signal`, `fp_listenable`,
  the Dart SDK, and the Flutter SDK.
- Independence from `fp_di`, `fp_di_flutter`, `temporal_prop`, and
  `temporal_prop_flutter`, alongside contract-only `temporal_prop_core`
  boundaries.
- Structural signature alignment between `Signal<T>` and `ValueListenable<T>`,
  plus `base class` inheritance points for zero-duplication adapter reuse.
- Shared workspace API boundaries: algebraic chaining versus named-argument
  constructors, and non-executing static graph tooling (`tooling.dart`).
- Contract ownership across the signal architecture, signal core, listenable
  adapter, and workspace meta verification topics.

## Out of Scope

- Two-phase push-pull scheduling, batching, memoization, and cost-bound
  algorithms (owned by [Signal core](../core/requirements.md)).
- `ValueListenable` bridge caching, `ValueNotifier` adaptation, and
  `ValueListenableSelector` behavior (owned by
  [ValueListenable adapter](../listenable/requirements.md)).
- Dependency injection scope lifecycles and temporal verification contracts.

## User Stories

- <a id="r-us-ar-sg-001"></a>**R-US-AR-SG-001** — As a Dart application author,
  I want `fp_signal` to remain independent of Flutter and `fp_di`, so that
  domain state composition runs on the Dart VM without UI dependencies.
- <a id="r-us-ar-sg-002"></a>**R-US-AR-SG-002** — As a Flutter adapter
  maintainer, I want `fp_listenable` to inherit the `fp_signal` engine through
  `base` classes and `Signal<T>` signature alignment, so that push-pull
  scheduling and reference counting exist in one place only.
- <a id="r-us-ar-sg-003"></a>**R-US-AR-SG-003** — As a workspace maintainer,
  I want `fp_signal` and `fp_listenable` to follow shared namespace, argument,
  and non-executing `tooling.dart` conventions, so that host code mixes packages
  predictably.

## Use Cases

- <a id="r-uc-ar-sg-001"></a>**R-UC-AR-SG-001** — Enforce acyclic package boundaries
  - Actor: host application or package maintainer
  - Trigger: adding imports or package dependencies in `fp_signal` or `fp_listenable`
  - Preconditions: workspace checkout
  - Main flow: `packages/fp_signal/` **MUST** depend only on the Dart SDK,
    `fp_key`, and optionally `temporal_prop_core` (isolating
    `package:temporal_prop_core/contract.dart` strictly behind
    `package:fp_signal/temporal.dart` and `package:temporal_prop_core/runtime.dart`
    strictly behind `package:fp_signal/testing.dart`, with zero `temporal_prop_core`
    imports in `fp_signal.dart`, `contract.dart`, or `tooling.dart`), and
    **MUST NOT** import or depend on Flutter, `fp_key_flutter`, `fp_di`,
    `fp_di_flutter`, `fp_listenable`, `temporal_prop`, or
    `temporal_prop_flutter`.
    `packages/fp_listenable/` **MUST** depend only on `fp_signal`, `fp_key`,
    `fp_key_flutter`, and the Flutter SDK, isolating its temporal contract
    re-exports behind `package:fp_listenable/temporal.dart` and runtime
    observation behind `package:fp_listenable/testing.dart`, and **MUST NOT**
    depend on `fp_di`, `fp_di_flutter`, `temporal_prop`, or
    `temporal_prop_flutter`.
  - Alternative flows: a host application **MAY** compose `fp_signal`,
    `fp_listenable`, and `fp_di` packages together at the composition root.
  - Postcondition: package dependencies stay acyclic and platform-clean.

- <a id="r-uc-ar-sg-002"></a>**R-UC-AR-SG-002** — Inherit one engine without scheduler duplication
  - Actor: `fp_listenable` adapter author
  - Trigger: implementing `*ValueListenable` combinators or `BatchValueNotifier`
  - Preconditions: `Signal<T>`, `MutableSignal<T>`, and `base` combinator classes
    exported from `package:fp_signal/fp_signal.dart`
  - Main flow: `fp_signal` **MUST** expose library-controlled `base` classes
    (`MutableSignal`, `MapSignal`, `DistinctSignal`, `CombiningSignal2` through
    `CombiningSignal8`) and a structural `Signal<T>` interface matching
    `ValueListenable<T>` (`value`, `addListener`, `removeListener`).
    `fp_listenable` **MUST** extend those `base` classes and delegate
    `ListenableBatch` to `SignalBatch` instead of duplicating the rank-ordered
    scheduler, memoization, or reference-counting engine.
  - Alternative flows: external `ValueListenable<T>` and `Signal<T>` values
    bridge at runtime through `asSignal()` and `asValueListenable()` using
    `SignalBridge`.
  - Postcondition: one scheduler implementation serves both pure-Dart and
    Flutter callers.

- <a id="r-uc-ar-sg-003"></a>**R-UC-AR-SG-003** — Align public API and tooling boundaries
  - Actor: library maintainer
  - Trigger: adding or reviewing a public symbol in `fp_signal` or `fp_listenable`
  - Preconditions: workspace naming and tooling conventions
  - Main flow: public libraries **MUST** export types and extensions only, with
    no top-level functions or variables. Algebraic combinators (`map`,
    `distinct`, `zip`, `mapN`, `asSignal`, `asValueListenable`) **MUST** use
    chaining extensions; type-first constructors (`MapSignal`,
    `CombiningSignal2..8`, `MutableSignal`, `BatchValueNotifier`,
    `ValueListenableSelector`) **MUST** use named configuration arguments.
    Static DAG inspection (`SignalShapeGraph`, `ValueShapeGraph`) **MUST** live
    in `tooling.dart` and inspect declarations without activating upstream
    listeners or evaluating transforms.
  - Alternative flows: none.
  - Postcondition: public entry points match workspace conventions and isolate
    diagnostic tooling from runtime libraries.

## Verification

- <a id="v-l-ar-sg-001"></a>**V-L-AR-SG-001** `[lint]` Given package manifests
  and production imports under `packages/fp_signal` and
  `packages/fp_listenable`, when static analysis and boundary checks run, then
  `fp_signal` depends only on the Dart SDK, `fp_key`, and optionally
  `temporal_prop_core` (strictly behind `temporal.dart` and `testing.dart`, with
  zero `temporal_prop_core` imports in `fp_signal.dart`/`contract.dart`/`tooling.dart`),
  `fp_listenable` depends only on `fp_signal`, `fp_key`, `fp_key_flutter`, and
  Flutter (isolating temporal symbols behind `temporal.dart` and `testing.dart`),
  and no top-level functions or variables are exported. Covers: R-US-AR-SG-001,
  R-US-AR-SG-003, R-UC-AR-SG-001, R-UC-AR-SG-003.
- <a id="v-t-ar-sg-001"></a>**V-T-AR-SG-001** `[test]` Given the pure-Dart suite
  in `packages/fp_signal/test`, when executed on the Dart VM without Flutter,
  then all signal unit, law, batch, and tooling tests pass. Covers:
  R-US-AR-SG-001, R-UC-AR-SG-001, R-UC-AR-SG-003.
- <a id="v-t-ar-sg-002"></a>**V-T-AR-SG-002** `[test]` Given the Flutter adapter
  suite in `packages/fp_listenable/test`, when executed against `fp_signal`
  `base` types and shared `SignalBatch` coordination, then all listenable,
  bridge, selector, and `ValueShapeGraph` tests pass without scheduler
  duplication. Covers: R-US-AR-SG-002, R-US-AR-SG-003, R-UC-AR-SG-002,
  R-UC-AR-SG-003.
