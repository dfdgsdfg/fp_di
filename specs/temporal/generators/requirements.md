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
- Built-in pure-Dart app-domain generators (`dateTime`, `duration`, `bigInt`, `identifier`, `slug`, `uuid`, `email`, `uri`, `jsonValue`, `jsonObject`) built from lazy `ShrinkTree` shrinking and arbitrary-width uniform range sampling.
- Stateless property runners (`forAll`, `forAllAsync`, `forAllGuided`) executing inside standard `package:test` / `flutter_test` `test(...)` blocks with zero runtime dependency on `package:test`, sharing `classify`/`tag`/`requireClassified` vacuity guards and `StatelessPropertyFailure` diagnostics.
- Stateful integration via `PbtAction.withInput<VM, A>` and `TemporalGenerator.withInitialState<VM, Init>` enabling bounded fixpoint shrinking across DDMin step elimination, initial-state Rose-tree descent, and surviving action payload shrinking while preserving the exact failing `propertyName`.

## Out of Scope

- Adding `package:test`, `kiri_check`, or Flutter runtime dependencies to `packages/temporal_prop/pubspec.yaml`.
- Migrating existing `kiri_check` test suites in `fp_di`, `fp_signal`, `fp_listenable`, and `fp_path` within this specification (tracked as a follow-up migration once `Gen<T>` and `forAll` ship).
- Code-generated arbitrary derivation via `build_runner` or `source_gen`.

## User Stories

- <a id="r-us-tp-gen-001"></a>**R-US-TP-GEN-001** — As a library author testing algebraic laws (such as path codecs, signals, or DI modules), I want composable `Gen<T>` generators (`map`, `flatMap`, `where`, `combine2`–`combine8`) with integrated value shrinking, so that failing inputs minimize automatically without violating generator invariants.
- <a id="r-us-tp-gen-002"></a>**R-US-TP-GEN-002** — As a Dart or Flutter developer, I want deterministic `forAll` and `forAllAsync` runners that execute inside standard `test(...)` blocks with seed replay, edge-case bias, and vacuity guards, so that I do not need a separate PBT dependency alongside `temporal_prop`.
- <a id="r-us-tp-gen-003"></a>**R-US-TP-GEN-003** — As an engineer running stateful `temporalPropertyTest` or `TemporalGenerator` suites, I want `PbtAction.withInput` to shrink both the action/async sequence and each surviving action's generated payload, so that counterexamples report minimal steps and minimal arguments together.
- <a id="r-us-tp-gen-004"></a>**R-US-TP-GEN-004** — As a workspace maintainer, I want `Gen<T>` and `forAll` to remain zero-dependency pure Dart inside `temporal_prop`, so that `temporal_prop` preserves its zero-dependency Dart VM boundary.
- <a id="r-us-tp-gen-005"></a>**R-US-TP-GEN-005** — As a Dart application developer, I want built-in generators for `DateTime`, `Duration`, `BigInt`, `Uri`, identifiers, slugs, UUIDs, emails, and JSON values, so that I can fuzz application state without custom parsers or shrinkers.
- <a id="r-us-tp-gen-006"></a>**R-US-TP-GEN-006** — As a stateful PBT author, I want `TemporalGenerator` to accept a first-class `Gen<Init>` initial-state generator and shrink the initial state jointly with action sequences and payloads, so that counterexamples report minimal starting states and steps.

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

- <a id="r-uc-tp-gen-006"></a>**R-UC-TP-GEN-006** — Generate and shrink app-domain standard-library and structured values
  - Actor: stateless or stateful property test author
  - Trigger: calling `Gen.dateTime`, `Gen.duration`, `Gen.bigInt`, `Gen.identifier`, `Gen.slug`, `Gen.uuid`, `Gen.email`, `Gen.uri`, `Gen.jsonValue`, or `Gen.jsonObject`
  - Preconditions: valid numeric bounds, positive length bounds (`minLength >= 1`), non-negative depth bounds, and valid non-empty URI scheme names
  - Main flow: Each app-domain generator **MUST** validate arguments, produce deterministic values for `(seed, size)`, handle `size <= 0` safely inside bounds, and sample wide spans (`dateTime`, `duration`, `bigInt`) uniformly without 32-bit window truncation. Every shrink candidate emitted by `ShrinkTree` **MUST** preserve domain validity (in-range timestamps/durations/BigInts, identifier/slug syntax, RFC-4122 v4 UUID structure, valid `Uri` and email formatting, and JSON-encodable trees).
  - Alternative flows: Callers **MAY** customize bounds, `utc`, URI `schemes`, `includeQuery`, `includeFragment`, `maxDepth`, and collection limits.
  - Postcondition: Shrunk app-domain values minimize toward epoch/zero/shortest valid forms without breaking domain invariants.

- <a id="r-uc-tp-gen-007"></a>**R-UC-TP-GEN-007** — Generate, jointly shrink, and replay stateful `Gen<Init>` initial states
  - Actor: `temporalPropertyTestWithInitialState`, `runTemporalGenerator`, `runTemporalGeneratorParallel`, or `replayCounterexample`
  - Trigger: running or replaying a stateful PBT suite configured with `Gen<Init>` (`TemporalGenerator.withInitialState<VM, Init>`)
  - Preconditions: non-negative `initialStateSize` and deterministic `Gen<Init>`
  - Main flow: Each trial **MUST** split `createSeed` into independent `initialSeed` and `vmRngSeed` streams, instantiate `VM` from the sampled initial value, and execute actions. On a `TemporalViolation`, the fixpoint shrinker **MUST** preserve the exact failing `propertyName` and minimize both the step sequence (DDMin plus single-step removal) and the Rose trees for both the initial state (`initialShrinkPath`) and `RecordedInputStep` payloads (`shrinkPath`). `TemporalPropertyFailure` and `TemporalCounterexampleRecord` **MUST** serialize `initialShrinkPath`, `initialStateSize`, and `initialStateDescription` optionally so legacy JSON corpus files remain valid and `replayCounterexample` replays deterministically in single-isolate and multi-isolate runs.
  - Alternative flows: Generators without `Gen<Init>` omit initial-state fields and run unchanged. Replaying a corpus with a non-empty `initialShrinkPath` against a generator without `Gen<Init>` **MUST** throw `StateError`.
  - Postcondition: Failed stateful runs report minimal starting states, minimal steps, and JSON-replayable counterexamples.

## Verification

- <a id="v-t-tp-gen-001"></a>**V-T-TP-GEN-001** `[test]` Given `Gen` primitives, collections, tuples (`combine2`–`combine8`), `recursive`, and `Gen.string`, when sampled with deterministic seeds and sizes, then identical seeds reproduce identical `ShrinkTree` structures, `Gen.string` emits well-formed UTF-16 without unpaired surrogates or leading BOM, and edge-case trials cover boundary values (`0`, `min`, `max`, empty collections). Covers: `R-US-TP-GEN-001`, `R-UC-TP-GEN-001`.
- <a id="v-t-tp-gen-002"></a>**V-T-TP-GEN-002** `[test]` Given `integer`, `doubleValue`, `string`, `list`, `set`, `mapOf`, `combine2`–`combine8`, `map`, `flatMap`, and `where` generators failing on synthetic predicates, when shrunk via `ShrinkTree` descent, then integers shrink toward `0`, lists shrink to the minimal failing elements, and every candidate emitted along `flatMap` and `where` shrink paths satisfies the generator's dependent invariants. Covers: `R-US-TP-GEN-001`, `R-UC-TP-GEN-002`.
- <a id="v-t-tp-gen-003"></a>**V-T-TP-GEN-003** `[test]` Given `forAll`, `forAllAsync`, and `forAllGuided` inside `dart test`, when executing valid synchronous/async laws, defective properties, exhausted `where` filters, and missing `requireClassified` labels, then valid laws pass, failing properties throw `StatelessPropertyFailure` with reproducible `seed` and minimal `shrunkValue`, exhausted filters throw `GeneratorFilterExhaustedError`, and vacuous runs throw `PropertyVacuityFailure`. Covers: `R-US-TP-GEN-002`, `R-UC-TP-GEN-003`.
- <a id="v-t-tp-gen-004"></a>**V-T-TP-GEN-004** `[test]` Given a stateful `TemporalGenerator` using `PbtAction.withInput<VM, A>` with an injected payload-dependent temporal defect, when `temporalPropertyTest` and `runTemporalGenerator` run and replay the shrunk `TemporalCounterexampleRecord`, then Phase 1 minimizes step count, Phase 2 shrinks the input payload via `shrinkPath`, the violated `propertyName` stays identical, and JSON corpus replay reproduces the exact violation. Covers: `R-US-TP-GEN-003`, `R-UC-TP-GEN-004`.
- <a id="v-l-tp-gen-001"></a>**V-L-TP-GEN-001** `[lint]` Given `packages/temporal_prop/` with `gen.dart` and stateless runners added, when `dart analyze --fatal-infos`, `validate_specs.dart --final`, `check_vocabulary.dart --prose`, and `pubspec.yaml` inspection run, then `packages/temporal_prop` has zero runtime dependencies, zero `package:test` or Flutter imports in `lib/`, and zero analyzer or spec warnings. Covers: `R-US-TP-GEN-004`, `R-UC-TP-GEN-005`.
- <a id="v-t-tp-gen-005"></a>**V-T-TP-GEN-005** `[test]` Given `dateTime`, `duration`, `bigInt`, `identifier`, `slug`, `uuid`, `email`, `uri`, `jsonValue`, and `jsonObject`, when sampled across wide spans, edge sizes (`0`), and invalid bounds and when shrunk through `forAll`, then invalid bounds raise `ArgumentError`, wide numeric spans exceed 32 bits, `forAll` shrinks failing values toward domain defaults, and every generated or shrunk candidate preserves valid domain syntax. Covers: `R-US-TP-GEN-005`, `R-UC-TP-GEN-006`.
- <a id="v-t-tp-gen-006"></a>**V-T-TP-GEN-006** `[test]` Given `TemporalGenerator.withInitialState<VM, Init>` and `temporalPropertyTestWithInitialState` with zero-step defects, coupled initial-state-plus-input defects, and isolate workers, when failures occur, shrink, round-trip through JSON, and call `replayCounterexample`, then the fixpoint shrinker minimizes steps, `initialShrinkPath`, and `RecordedInputStep` payloads jointly while preserving `propertyName` and deterministic replay across isolates. Covers: `R-US-TP-GEN-006`, `R-UC-TP-GEN-007`.
