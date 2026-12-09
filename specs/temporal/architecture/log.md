---
type: log
title: "Project Architecture — Decision Log"
description: "Accepted architectural decisions for fp_temporal package boundaries, value-oriented specs, and release zero-cost isolation."
tags: [architecture, log]
---

# Project Architecture — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-03] decision | Separate zero-dependency Dart core from Flutter adapter

- Context: Core state-machine monitoring, stateful PBT, and explicit-state model checking do not require Flutter widgets, while host apps need Flutter render-phase and `FakeAsync` widget integration.
- Decision: Keep `packages/fp_temporal` pure Dart with zero runtime dependencies and place all Flutter bindings in `packages/fp_temporal_flutter`.
- Consequences: Core tests and AOT compilation checks run directly on the Dart VM without the Flutter engine, while Flutter screens opt into `TemporalWidgetScope` and `TemporalAsyncZone` without bloating pure-Dart consumers.

## [2026-12-03] decision | Use build_runner-free algebraic TemporalSpec values instead of annotation code generation

- Context: String-based `@TemporalSpec` annotations with `build_runner` add codegen build latency, `.g.dart` file churn, and `analyzer` version constraints across large monorepos, and prevent algebraic composition of shared contracts across screen ViewModels.
- Decision: Model temporal specifications as first-class immutable `TemporalSpec` values composed with `+`, `without`, `overriddenBy`, and `where` (following `fp_di`'s `Module` design), and remove `fp_temporal_annotation` and `fp_temporal_generator`.
- Consequences: Contracts gain native Dart static typing, IDE rename refactoring, instant hot reload, and reusable composition (`busyLifecycleSpec + mediaMediationSpec + episodeScreenSpec`), at the cost of writing Dart lambdas instead of a custom string DSL.

## [2026-12-03] decision | Isolate runtime monitors behind assert and Expando for release AOT zero-cost

- Context: Storing a `TemporalMonitor?` field directly on ViewModel instances retains instance memory and type metadata in release builds even when assertions are disabled.
- Decision: Attach monitors exclusively through `TemporalRegistry`'s `static final Expando` referenced only inside `assert(...)` blocks, and verify complete removal with an automated `dart compile exe` binary-byte test.
- Consequences: Release AOT builds contain zero monitor objects, zero extra VM fields, and zero spec string literals, at the cost of one `Expando` lookup per monitored transition in debug and test builds.

## [2026-12-09] decision | Rename fp_temporal and fp_temporal_flutter to temporal_prop and temporal_prop_flutter

- Context: `fp_temporal` and `fp_temporal_flutter` combine temporal logic monitoring, explicit-state model checking, and stateful property-based testing without depending on `fp_di` or `fp_signal`, while the `fp_` prefix implied functional-programming library coupling and `temporal` alone sounded like a date-time API.
- Decision: Rename `fp_temporal` to `temporal_prop` and `fp_temporal_flutter` to `temporal_prop_flutter` across package directories, entry libraries, workspace manifests, CI, TLA+ bindings, ontology nodes, and active specifications.
- Consequences: Package names communicate property-based testing and temporal property verification directly and remove `fp_` coupling, while historical `log.md` entries keep their original names as immutable records.

## [2026-12-09] decision | Promote atomic constructors and contravariant combinators as first-class TemporalSpec algebra

- Context: Authoring specs solely inside `TemporalSpec.build` callbacks tied reusable sub-specs to fixed 5-channel type signatures and required boilerplate callbacks for single-rule values.
- Decision: Add first-class atomic factories (`TemporalSpec.invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`, `property`) alongside contravariant functor combinators (`contramap`, `contramapState`, `contramapEvent`, `contramapNotification`, `contramapSnapshot`), `prefixed`, and `when`/`whenExpr` across `TemporalExpr`, `TemporalProperty`, `TemporalSnapshot`, and `TemporalSpec`, and remove `TemporalSpec.build` and `TemporalSpecBuilder` in favor of atomic factories and `TemporalSpec.all` / `+`.
- Consequences: Leaf rules compose directly as immutable Dart values via `+` and lift safely across parent state hierarchies, with `TemporalSpecBridge.mapExpr` delegating directly to `TemporalExpr.contramap`.
