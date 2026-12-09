---
type: requirement
title: "Value Generators and Stateless Property Testing — Requirements"
description: "Requirements for Rose-tree Gen<T> value generators, integrated shrinking, stateless forAll/forAllAsync property runners, and joint sequence-plus-value shrinking in temporal_prop."
tags: [temporal, pbt, generators, shrinking, property-testing]
id_prefix: "TP-GEN"
---

# Value Generators and Stateless Property Testing — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

`temporal_prop` supplies online ptLTL/LTLf monitoring, explicit-state `ModelChecker` exploration, and asynchronous stateful property-based testing with DDMin sequence shrinking, while lacking declarative value generators (`Gen<T>`), integrated value shrinking, and stateless `forAll` / `forAllAsync` runners. Consequently, workspace packages (`fp_di`, `fp_signal`, `fp_listenable`, `fp_path`) still rely on an external library (`kiri_check`) to verify algebraic laws, and stateful `PbtAction` payloads cannot shrink to minimal argument values.

Adding zero-dependency lazy Rose-tree value generators (`ShrinkTree<T>`, `Gen<T>`), stateless `forAll` / `forAllAsync` runners, and two-phase joint shrinking for stateful actions unifies input-space exploration and temporal-trace exploration in `temporal_prop`.

## Scope

- Pure-Dart, zero-dependency `ShrinkTree<T>` (lazy Rose tree) and `Gen<T>` generator algebra exported from `packages/temporal_prop/lib/gen.dart` and re-exported from `pbt.dart` and `temporal_prop.dart`.
- Built-in primitive generators (`constant`, `boolean`, `integer`, `doubleValue`, `string` producing well-formed UTF-16 scalar sequences by default, `bytes`, `enumValue`), collection/choice generators (`constantFrom`, `oneOf`, `frequency`, `nullable`, `list`, `set`, `mapOf`), recursive/sized builders (`sized`, `recursive`), and algebraic combinators (`map`, `flatMap`, `where`, `combine2` through `combine8` returning typed Dart 3 records).
- Integrated value shrinking preserving generator preconditions across `map`, `flatMap`, `where`, collections, and tuple combinations, with deterministic seeded replay and size/edge-case progression.
- Stateless property runners (`forAll`, `forAllAsync`, `forAllGuided`) executing inside standard `package:test` / `flutter_test` `test(...)` blocks with zero runtime dependency on `package:test`, sharing `classify`/`tag`/`requireClassified` vacuity guards and `StatelessPropertyFailure` diagnostics.
- Stateful integration via `PbtAction.withInput<VM, A>` enabling two-phase joint shrinking: Phase 1 DDMin + single-step sequence shrinking followed by Phase 2 Rose-tree payload shrinking while preserving the exact failing `propertyName`.

## Out of Scope

- Adding `package:test`, `kiri_check`, or Flutter runtime dependencies to `packages/temporal_prop/pubspec.yaml`.
- Migrating existing `kiri_check` test suites in `fp_di`, `fp_signal`, `fp_listenable`, and `fp_path` within this specification (tracked as a follow-up migration once `Gen<T>` and `forAll` ship).
- Code-generated arbitrary derivation via `build_runner` or `source_gen`.

## User Stories

- <a id="r-us-tp-gen-001"></a>**R-US-TP-GEN-001** — As a library author testing algebraic laws (such as path codecs, signals, or DI modules), I want composable `Gen<T>` generators (`map`, `flatMap`, `where`, `combine2`–`combine8`) with integrated value shrinking, so that failing inputs minimize automatically without violating generator invariants.
- <a id="r-us-tp-gen-002"></a>**R-US-TP-GEN-002** — As a Dart or Flutter developer, I want deterministic `forAll` and `forAllAsync` runners that execute inside standard `test(...)` blocks with seed replay, edge-case bias, and vacuity guards, so that I do not need a separate PBT dependency alongside `temporal_prop`.
- <a id="r-us-tp-gen-003"></a>**R-US-TP-GEN-003** — As an engineer running stateful `temporalPropertyTest` or `TemporalGenerator` suites, I want `PbtAction.withInput` to shrink both the action/async sequence and each surviving action's generated payload, so that counterexamples report minimal steps and minimal arguments together.
- <a id="r-us-tp-gen-004"></a>**R-US-TP-GEN-004** — As a workspace maintainer, I want `Gen<T>` and `forAll` to remain zero-dependency pure Dart inside `temporal_prop`, so that `temporal_prop` preserves its zero-dependency Dart VM boundary.

## Use Cases

- <a id="r-uc-tp-gen-001"></a>**R-UC-TP-GEN-001** — Generate deterministic, size-scaled values and lazy `ShrinkTree<T>` structures
  - Actor: stateless or stateful property test
  - Trigger: sampling a `Gen<T>` with a seed and size budget
  - Preconditions: valid bounds on primitive or collection generators
  - Main flow: `Gen<T>` **MUST** construct a deterministic `ShrinkTree<T>` for a given `Random` seed and size parameter, scaling complexity progressively across trials while biasing early trials toward domain edge cases (`0`, `min`, `max`, empty strings/collections). `Gen.string` **MUST** produce well-formed UTF-16 scalar sequences (excluding unpaired surrogates and leading BOM by default) unless raw code units are explicitly requested.
  - Alternative flows: Callers **MAY** compose custom generators via `sized`, `recursive`, `frequency`, `oneOf`, `constantFrom`, and `combine2`–`combine8`.
  - Postcondition: Identical seeds and size inputs yield identical `ShrinkTree<T>` roots and child sequences.

- <a id="r-uc-tp-gen-002"></a>**R-UC-TP-GEN-002** — Preserve preconditions during integrated Rose-tree shrinking
  - Actor: shrinking engine inside `forAll`, `forAllAsync`, or Phase 2 stateful shrinking
  - Trigger: a generated sample causes a property or temporal failure
  - Preconditions: failing `ShrinkTree<T>` root
  - Main flow: `ShrinkTree.map`, `ShrinkTree.flatMap`, and `ShrinkTree.where` **MUST** propagate shrinking lazily through transformed and dependent trees while filtering out shrunk candidates that violate `where` predicates or `flatMap` bounds. `Gen.where` **MUST** enforce a bounded filter retry limit (`maxFilterAttempts`) and fail with `GeneratorFilterExhaustedError` when exceeded.
  - Alternative flows: `integer` and `doubleValue` **MUST** shrink via binary-search steps toward `0` (or the nearest in-range boundary); `list`, `set`, `map`, and `string` **MUST** shrink both length (chunk + element removal) and surviving elements/entries.
  - Postcondition: Shrunk counterexamples satisfy every generator invariant by construction.

- <a id="r-uc-tp-gen-003"></a>**R-UC-TP-GEN-003** — Run stateless synchronous and asynchronous property tests (`forAll` / `forAllAsync`)
  - Actor: `dart test` or `flutter test` suite
  - Trigger: calling `forAll<T>(...)`, `forAllAsync<T>(...)`, or `forAllGuided<T>(...)`
  - Preconditions: a `Gen<T>` and property body `void Function(T)` / `Future<void> Function(T)`
  - Main flow: The runner **MUST** execute `runs` deterministic seeded trials, catch assertion or thrown failures, greedily shrink along failing `ShrinkTree<T>` children up to `maxShrinkSteps`, and throw `StatelessPropertyFailure<T>` carrying the `seed`, `runIndex`, `originalValue`, `shrunkValue`, `shrinkSteps`, and underlying cause. `forAllGuided` **MUST** collect `classify` / `tag` counts and throw `PropertyVacuityFailure` if any `requireClassified` label records zero hits across passing runs.
  - Alternative flows: Specifying `seed` replays the exact trial sequence; setting `shrink: false` reports the initial failing sample immediately.
  - Postcondition: Algebraic law failures produce minimal, seed-reproducible values inside standard `test(...)` blocks.

- <a id="r-uc-tp-gen-004"></a>**R-UC-TP-GEN-004** — Execute two-phase joint shrinking for `PbtAction.withInput`
  - Actor: `temporalPropertyTest` or `runTemporalGenerator`
  - Trigger: a trial containing `PbtAction.withInput<VM, A>` steps raises a `TemporalViolation`
  - Preconditions: generator includes at least one `PbtAction.withInput` step
  - Main flow: On failure, Phase 1 **MUST** minimize the step sequence via existing DDMin + single-step elimination while preserving the violated `propertyName`. Phase 2 **MUST** then descend `ShrinkTree<A>` children for each surviving `RecordedInputStep` (up to `maxValueShrinkSteps`) via deterministic replay while preserving the same violated `propertyName`, recording `shrinkPath` child indices so `TemporalCounterexampleRecord` serializes and replays deterministically for arbitrary payload types `A`.
  - Alternative flows: Runs with `shrink: false` skip both phases and emit raw steps; legacy generators without `PbtAction.withInput` skip Phase 2 with zero overhead.
  - Postcondition: Stateful counterexamples report both minimal step count and minimal payload values while staying JSON-replayable.

- <a id="r-uc-tp-gen-005"></a>**R-UC-TP-GEN-005** — Preserve pure-Dart zero-dependency package boundary
  - Actor: CI boundary and static-analysis suite
  - Trigger: adding `gen.dart`, `shrink_tree.dart`, and `for_all.dart` to `packages/temporal_prop`
  - Preconditions: `packages/temporal_prop/pubspec.yaml` declares zero runtime dependencies
  - Main flow: `lib/gen.dart`, `lib/src/pbt/shrink_tree.dart`, `lib/src/pbt/gen.dart`, and `lib/src/pbt/for_all.dart` **MUST NOT** import `package:test`, `package:matcher`, `package:flutter`, or any external runtime package.
  - Alternative flows: Unit tests in `packages/temporal_prop/test/` **MAY** depend on `package:test` as a `dev_dependency`.
  - Postcondition: `temporal_prop` stays zero-dependency on the Dart VM.

## Verification

- <a id="v-t-tp-gen-001"></a>**V-T-TP-GEN-001** `[test]` Given `Gen` primitives, collections, tuples (`combine2`–`combine8`), `recursive`, and `Gen.string`, when sampled with deterministic seeds and sizes, then identical seeds reproduce identical `ShrinkTree` structures, `Gen.string` emits well-formed UTF-16 without unpaired surrogates or leading BOM, and edge-case trials cover boundary values (`0`, `min`, `max`, empty collections). Covers: `R-US-TP-GEN-001`, `R-UC-TP-GEN-001`.
- <a id="v-t-tp-gen-002"></a>**V-T-TP-GEN-002** `[test]` Given `integer`, `doubleValue`, `string`, `list`, `set`, `mapOf`, `combine2`–`combine8`, `map`, `flatMap`, and `where` generators failing on synthetic predicates, when shrunk via `ShrinkTree` descent, then integers shrink toward `0`, lists shrink to the minimal failing elements, and every candidate emitted along `flatMap` and `where` shrink paths satisfies the generator's dependent invariants. Covers: `R-US-TP-GEN-001`, `R-UC-TP-GEN-002`.
- <a id="v-t-tp-gen-003"></a>**V-T-TP-GEN-003** `[test]` Given `forAll`, `forAllAsync`, and `forAllGuided` inside `dart test`, when executing valid synchronous/async laws, defective properties, exhausted `where` filters, and missing `requireClassified` labels, then valid laws pass, failing properties throw `StatelessPropertyFailure` with reproducible `seed` and minimal `shrunkValue`, exhausted filters throw `GeneratorFilterExhaustedError`, and vacuous runs throw `PropertyVacuityFailure`. Covers: `R-US-TP-GEN-002`, `R-UC-TP-GEN-003`.
- <a id="v-t-tp-gen-004"></a>**V-T-TP-GEN-004** `[test]` Given a stateful `TemporalGenerator` using `PbtAction.withInput<VM, A>` with an injected payload-dependent temporal defect, when `temporalPropertyTest` and `runTemporalGenerator` run and replay the shrunk `TemporalCounterexampleRecord`, then Phase 1 minimizes step count, Phase 2 shrinks the input payload via `shrinkPath`, the violated `propertyName` stays identical, and JSON corpus replay reproduces the exact violation. Covers: `R-US-TP-GEN-003`, `R-UC-TP-GEN-004`.
- <a id="v-l-tp-gen-001"></a>**V-L-TP-GEN-001** `[lint]` Given `packages/temporal_prop/` with `gen.dart` and stateless runners added, when `dart analyze --fatal-infos`, `validate_specs.dart --final`, `check_vocabulary.dart --prose`, and `pubspec.yaml` inspection run, then `packages/temporal_prop` has zero runtime dependencies, zero `package:test` or Flutter imports in `lib/`, and zero analyzer or spec warnings. Covers: `R-US-TP-GEN-004`, `R-UC-TP-GEN-005`.
