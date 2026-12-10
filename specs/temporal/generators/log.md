---
type: log
title: "Value Generators and Stateless Property Testing — Decision Log"
description: "Accepted architectural decisions for Rose-tree Gen<T>, stateless forAll runners, and two-phase joint shrinking in temporal_prop."
tags: [temporal, pbt, generators, shrinking, log]
---

# Value Generators and Stateless Property Testing — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-09] decision | Adopt lazy Rose-tree integrated shrinking (ShrinkTree and Gen) with zero-dependency forAll runners in temporal_prop

- Context: `temporal_prop` provided stateful action-sequence PBT with DDMin shrinking while workspace algebraic law suites (`fp_di`, `fp_signal`, `fp_listenable`, `fp_path`) still depended on `kiri_check` for data generation, value shrinking, and stateless `forAll` execution.
- Decision: Add zero-dependency lazy Rose-tree generators (`ShrinkTree<T>`, `Gen<T>`) and stateless runners (`forAll`, `forAllAsync`, `forAllGuided`) under `packages/temporal_prop/lib/gen.dart` (re-exported by `pbt.dart` and `temporal_prop.dart`) throwing `StatelessPropertyFailure` directly so tests require no runtime dependency on `package:test`.
- Consequences: `Gen.map`, `Gen.flatMap`, and `Gen.where` preserve generator preconditions automatically during shrinking without user-written shrinkers, and `temporal_prop` covers both stateless algebraic PBT and temporal stateful verification in one pure-Dart engine.

## [2026-12-09] decision | Use two-phase joint shrinking and deterministic shrinkPath indices for PbtAction.withInput

- Context: Adding generated payloads to stateful `PbtAction` steps introduces combinatorial search across step deletions and value shrinks, while `TemporalCounterexampleRecord` JSON corpus files must serialize and replay arbitrary Dart payload types `A` without requiring JSON codecs.
- Decision: Pair `PbtAction.withInput<VM, A>` with `RecordedInputStep` storing deterministic `shrinkPath` indices into the reconstructed `ShrinkTree<A>`, and run two-phase shrinking (Phase 1 DDMin sequence shrinking followed by Phase 2 bounded Rose-tree payload descent) while preserving the violated `propertyName`.
- Consequences: Joint shrinking terminates quickly without combinatorial blowup and any arbitrary Dart payload type `A` round-trips through deterministic JSON corpus replay, assuming `Gen<A>` produces identical trees for a given `stepSeed` and size.

## [2026-12-10] decision | Add pure-Dart app-domain Gen factories and type-erased InitialStateSpec for joint initial-state shrinking

- Context: Application and state-machine PBT suites need ready-made generators for real Dart/web/JSON data types (`DateTime`, `Duration`, `BigInt`, `Uri`, UUIDs, identifiers, slugs, emails, JSON trees) and need stateful `TemporalGenerator` runs to fuzz and shrink initial VM state alongside action steps and inputs without breaking the single-generic `TemporalGenerator<VM>` API.
- Decision: Implement the 10 app-domain generators directly in `Gen<T>` using `BigInt`-backed uniform range sampling (avoiding 32-bit `nextInt` window truncation on wide timestamps/durations/`BigInt`), and add `TemporalGenerator.withInitialState<VM, Init>` plus `temporalPropertyTestWithInitialState<VM, Init>` backed by package-internal type-erased `InitialStateSpec<VM>` with split `createSeed` streams, fixpoint Rose-tree shrinking (`initialShrinkPath`), and optional backward-compatible JSON corpus fields.
- Consequences: Wide app-domain values shrink toward canonical defaults while preserving format/domain validity on every shrink step, existing `TemporalGenerator<VM>` callers and legacy JSON corpus files remain 100% compatible, and initial states shrink jointly with actions and payloads across single- and multi-isolate execution.
