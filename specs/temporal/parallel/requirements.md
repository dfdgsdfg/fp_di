---
type: requirement
title: "Multi-Isolate Parallel Execution — Requirements"
description: "Requirements for pure-Dart multi-Isolate parallel execution across stateless PBT, stateful temporal PBT, portfolio model checking, and multi-isolate coverage collection in temporal_prop."
tags: [temporal, parallel, isolate, pbt, model-checker]
id_prefix: "TP-PAR"
---

# Multi-Isolate Parallel Execution — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Single-isolate execution leaves multi-core CPUs idle during large stateless `forAll` suites, high-run stateful `temporalPropertyTest` / `TemporalGenerator` campaigns, and multi-profile `ModelChecker` portfolios. Adding a zero-dependency pure-Dart multi-Isolate parallel layer (`dart:isolate` on Dart VM with sequential in-process fallback on Web) scales exploration linearly across CPU cores without introducing FFI toolchains, native assets, or per-step IPC overhead.

## Scope

- Public entry point `packages/temporal_prop/lib/parallel.dart` (re-exported by `pbt.dart` and `temporal_prop.dart`) using conditional imports (`dart.library.isolate` on Dart VM, sequential in-process fallback on Web and unsupported targets).
- Deterministic seed-partitioned sharding (`ParallelFailurePolicy.failFast` and `ParallelFailurePolicy.lowestRunIndex`) ensuring exact trial-seed equivalence with single-isolate runs (`workers: 1`).
- Stateless parallel runners (`forAllParallel`, `forAllGuidedParallel`) with sendable `buildGen` factories, global merged `classify`/`tag`/`requireClassified` vacuity checks, and main-isolate local failure replay and shrinking so non-sendable `T` or `cause` values never cross `SendPort`.
- Stateful temporal parallel runners (`runTemporalGeneratorParallel`, `temporalPropertyTestParallel`) with sendable `buildGenerator` factories, two-stage `failureDetected` sibling cancellation, pure-JSON `TemporalCounterexampleRecord` transfer (including Phase 1 + Phase 2 `shrinkPath`), and global merged `coverage`/`actionStats`/`requireTriggered` vacuity checks.
- Portfolio parallel model checking via `ModelCheckerParallelExtension` (`verifyAllParallel` preserving input order and `verifyUntilFailureParallel` with fail-fast cancellation) plus actionable `ParallelIsolateError` diagnostics for unsendable closures.
- Multi-isolate VM line coverage aggregation in `agents/scripts/temporal_hunt.dart` (`--coverage`).

## Out of Scope

- Rewriting the PBT runner or `ModelChecker` in Rust or another native language over `dart:ffi`.
- Shared-memory concurrent BFS within a single `ModelChecker.verify` graph across isolates.
- Parallelizing Flutter `testWidgets` widget tests bound to `TestWidgetsFlutterBinding` on a single isolate.
- Automatically serializing arbitrary non-sendable local Dart closures captured from test scopes.

## User Stories

- <a id="r-us-tp-par-001"></a>**R-US-TP-PAR-001** — As a library or app author running thousands of stateless `Gen<T>` trials, I want multi-core `forAllParallel` and `forAllGuidedParallel` runners with deterministic seeds, merged histograms, and typed failure shrinking even for non-sendable value types, so that heavy algebraic law suites run faster without losing seed reproducibility.
- <a id="r-us-tp-par-002"></a>**R-US-TP-PAR-002** — As an engineer running stateful `TemporalGenerator` campaigns, I want `runTemporalGeneratorParallel` and `temporalPropertyTestParallel` to parallelize trials across Dart VM isolates, cancel sibling workers promptly on failure, merge global vacuity and action statistics, and return replayable JSON counterexamples, so that defect hunting scales across cores.
- <a id="r-us-tp-par-003"></a>**R-US-TP-PAR-003** — As an engineer verifying multiple `TemporalModel` profiles or composed variants, I want `ModelChecker.verifyAllParallel` and `verifyUntilFailureParallel` to check models concurrently without modifying `ModelChecker` core exploration logic, so that portfolio model checking utilizes available CPU cores.
- <a id="r-us-tp-par-004"></a>**R-US-TP-PAR-004** — As an engineer running `temporal_hunt.dart --coverage` against parallel targets, I want Dart VM line coverage aggregated across all isolates in the target process, so that worker isolate hits count toward total coverage metrics and hotspots.
- <a id="r-us-tp-par-005"></a>**R-US-TP-PAR-005** — As a workspace maintainer, I want parallel execution to stay zero-dependency pure Dart, compile cleanly on Web targets via conditional stub fallback, and leave zero leaked isolates or `ReceivePort` handles on failure or cancellation, so that `temporal_prop` preserves its portability and test hygiene.

## Use Cases

- <a id="r-uc-tp-par-001"></a>**R-UC-TP-PAR-001** — Manage deterministic seed-partitioned sharding and worker lifecycles
  - Actor: `forAllParallel`, `forAllGuidedParallel`, `runTemporalGeneratorParallel`, or `temporalPropertyTestParallel`
  - Trigger: caller invokes a parallel runner with `runs`, optional `seed`, optional `workers`, and `failurePolicy`
  - Preconditions: `runs > 0`, and if `workers` is supplied, `workers > 0`
  - Main flow: The partitioner **MUST** clamp `effectiveWorkers` into `[1, runs]` and split `[0, runs)` into contiguous `[startRunIndex, endRunIndex)` shards. When `effectiveWorkers == 1` or the host lacks `dart:isolate`, execution **MUST** run sequentially in-process without spawning isolates. Each worker **MUST** advance `Random(effectiveSeed)` identically to sequential execution so trial index `i` receives the exact same `trialSeed` and `size` as `workers: 1`. When a closure fails isolate sendability validation, the runner **MUST** throw `ParallelIsolateError` identifying top-level or `static` builder requirements. All spawned isolates and `ReceivePort`s **MUST** terminate and close inside `finally`.
  - Alternative flows: Callers omit `workers` to select `defaultParallelWorkers` (`max(1, Platform.numberOfProcessors - 1)` on Dart VM, `1` on Web).
  - Postcondition: Seed assignments match sequential execution bit-for-bit and zero orphaned isolates remain.

- <a id="r-uc-tp-par-002"></a>**R-UC-TP-PAR-002** — Execute parallel stateless property tests (`forAllParallel` / `forAllGuidedParallel`)
  - Actor: `dart test` suite
  - Trigger: calling `forAllParallel<T>(...)` or `forAllGuidedParallel<T>(...)`
  - Preconditions: sendable `Gen<T> Function() buildGen` and `FutureOr<void> Function(T value, ForAllContext ctx) property`
  - Main flow: Each worker **MUST** run its assigned shard without checking `requireClassified`, collecting `classifications` and `tags` counters locally. Under `ParallelFailurePolicy.failFast`, the coordinator **MUST** cancel sibling isolates immediately upon the first failing report; under `ParallelFailurePolicy.lowestRunIndex`, the coordinator **MUST** wait for active shards (or select the failure with minimum `runIndex`) before cancelling remaining shards. Upon selecting a failing `{runIndex, trialSeed, size}`, the coordinator **MUST** construct `buildGen()` on the main isolate, replay that single trial locally, shrink via `ShrinkTree<T>`, and throw `StatelessPropertyFailure<T>` so non-sendable `T` or `cause` values never cross `SendPort`. After all shards pass, the coordinator **MUST** merge histograms and throw `PropertyVacuityFailure` if any `requireClassified` label recorded zero global hits.
  - Alternative flows: Setting `shrink: false` skips main-isolate shrinking on the replayed failure.
  - Postcondition: Passing parallel runs produce deterministic global histograms and failing runs surface typed `StatelessPropertyFailure<T>` errors.

- <a id="r-uc-tp-par-003"></a>**R-UC-TP-PAR-003** — Execute parallel stateful temporal PBT (`runTemporalGeneratorParallel` / `temporalPropertyTestParallel`)
  - Actor: stateful PBT suite or `temporal_hunt` target
  - Trigger: calling `runTemporalGeneratorParallel<VM>(...)` or `temporalPropertyTestParallel<VM>(...)`
  - Preconditions: sendable `TemporalGenerator<VM> Function() buildGenerator` factory
  - Main flow: Each worker **MUST** execute its shard with `requireTriggered: const []`, computing exact `i`-th trial seeds. Upon hitting a `TemporalViolation`, the worker **MUST** emit an early `failureDetected(runIndex)` control message to the coordinator before starting shrinking; under `ParallelFailurePolicy.failFast`, the coordinator **MUST** kill sibling workers immediately, whereas under `ParallelFailurePolicy.lowestRunIndex`, the coordinator waits or trims higher-index shards. The selected failing worker **MUST** execute Phase 1 DDMin + Phase 2 `ShrinkTree` payload shrinking (`shrinkPath`) locally and send the pure-JSON `TemporalCounterexampleRecord.toJson()` payload plus raw coverage/stats back. On pass, the coordinator **MUST** merge `totalSteps`, `coverage`, `actionStats`, `classifications`, and `tags` commutatively across shards and throw `TemporalVacuityFailure` when any `requireTriggered` label recorded zero global triggers.
  - Alternative flows: Callers **MAY** invoke `runTemporalGeneratorParallel` with `throwOnFailure: false` to inspect structured `TemporalGeneratorRunResult` JSON.
  - Postcondition: Failing campaigns cancel wasted sibling work before shrinking and return JSON-replayable `TemporalCounterexampleRecord`s.

- <a id="r-uc-tp-par-004"></a>**R-UC-TP-PAR-004** — Execute portfolio parallel model checking (`ModelCheckerParallelExtension`)
  - Actor: model-checking verification suite
  - Trigger: calling `checker.verifyAllParallel<S>(...)` or `checker.verifyUntilFailureParallel<S>(...)`
  - Preconditions: non-empty list of sendable `TemporalModel<S> Function() modelBuilders` where `ModelCheckResult<S>` is sendable when returned across isolates
  - Main flow: `verifyAllParallel<S>` **MUST** distribute model verification tasks across up to `effectiveWorkers` worker isolates and return `List<ModelCheckResult<S>>` in the exact index order of `modelBuilders`. `verifyUntilFailureParallel<S>` **MUST** return immediately with the first `ModelCheckResult<S>` where `passed == false` and cancel all remaining pending worker isolates.
  - Alternative flows: If all models pass, `verifyUntilFailureParallel<S>` **MUST** return `null`. If `modelBuilders` has length `1` or `workers == 1`, execution **MUST** run directly on the calling isolate.
  - Postcondition: Independent models or abstraction profiles verify concurrently without altering `ModelChecker.verify`.

- <a id="r-uc-tp-par-005"></a>**R-UC-TP-PAR-005** — Aggregate multi-isolate Dart VM line coverage in `temporal_hunt`
  - Actor: developer or coding agent running `dart run agents/scripts/temporal_hunt.dart run --coverage`
  - Trigger: target entrypoint spawns worker isolates via `dart:isolate`
  - Preconditions: VM Service HTTP URI captured from the target Dart VM process
  - Main flow: `_collectVmLineCoverage` in `agents/scripts/temporal_hunt.dart` **MUST** iterate every isolate returned by `getVM` (not only the first isolate), wait until all isolates reach exit pause (bounded by `--timeout`), invoke `getSourceReport` with `['Coverage']` per isolate matching `--scope`, and merge per-file hit and miss line sets using union semantics (lines hit in any isolate count as covered).
  - Alternative flows: Single-isolate targets behave identically, merging one isolate's coverage set.
  - Postcondition: Parallel worker line hits appear accurately in `codeCoverage.hitLines`, `lineHitRate`, and `uncoveredHotspots`.

- <a id="r-uc-tp-par-006"></a>**R-UC-TP-PAR-006** — Preserve pure-Dart zero-dependency and Web-safe package boundaries
  - Actor: CI boundary and static-analysis suite
  - Trigger: exporting `parallel.dart` from `packages/temporal_prop`
  - Preconditions: `packages/temporal_prop/pubspec.yaml` declares zero runtime dependencies
  - Main flow: `packages/temporal_prop/lib/parallel.dart` and `lib/src/parallel/*` **MUST NOT** add external runtime dependencies to `pubspec.yaml` and **MUST** isolate all `dart:isolate` and `dart:io` imports inside `isolate_pool_vm.dart` behind conditional `dart.library.isolate` imports so non-VM targets compile cleanly using `isolate_pool_stub.dart`.
  - Alternative flows: Web or stub builds execute single-worker sequential loops through the exact same public API.
  - Postcondition: `temporal_prop` preserves zero runtime dependencies and Web/Dart VM cross-compilation compatibility.

## Verification

- <a id="v-t-tp-par-001"></a>**V-T-TP-PAR-001** `[test]` Given `partitionRuns`, multi-worker `forAllParallel`, and `temporalPropertyTestParallel` seeded runs, when executed across `workers: 1` and `workers: 4`, then contiguous `[startRunIndex, endRunIndex)` shards assign bit-identical `trialSeed` and `size` values per `runIndex`, non-sendable local closures raise `ParallelIsolateError`, and error/cancellation paths leave zero leaked active ports. Covers: `R-US-TP-PAR-001`, `R-US-TP-PAR-002`, `R-UC-TP-PAR-001`.
- <a id="v-t-tp-par-002"></a>**V-T-TP-PAR-002** `[test]` Given `forAllParallel` and `forAllGuidedParallel` with non-sendable wrapper types `T`, synthetic failing laws, and `requireClassified` guards, when run across multiple workers under `failFast` and `lowestRunIndex`, then Coordinator local replay produces shrunk `StatelessPropertyFailure<T>`, `lowestRunIndex` matches sequential failing index, and `requireClassified` merges global hits cleanly across shards. Covers: `R-US-TP-PAR-001`, `R-UC-TP-PAR-002`.
- <a id="v-t-tp-par-003"></a>**V-T-TP-PAR-003** `[test]` Given `runTemporalGeneratorParallel` and `temporalPropertyTestParallel` with an injected defect using `PbtAction.withInput`, sibling sleep workloads, and global `requireTriggered` checks, when run across multiple workers, then `failureDetected` cancels siblings promptly, shrunk `TemporalCounterexampleRecord` (including `shrinkPath`) replays deterministically via `replayCounterexample`, and global vacuity checks pass only when aggregated coverage triggers required properties. Covers: `R-US-TP-PAR-002`, `R-US-TP-PAR-005`, `R-UC-TP-PAR-003`.
- <a id="v-t-tp-par-004"></a>**V-T-TP-PAR-004** `[test]` Given multiple `TemporalModel` builders including clean and buggy models, when checked with `ModelChecker.verifyAllParallel` and `verifyUntilFailureParallel`, then `verifyAllParallel` preserves builder index order and matches sequential `ModelChecker.verify`, while `verifyUntilFailureParallel` returns the first counterexample promptly and `null` when all pass. Covers: `R-US-TP-PAR-003`, `R-UC-TP-PAR-004`.
- <a id="v-t-tp-par-005"></a>**V-T-TP-PAR-005** `[test]` Given a target script spawning worker isolates under `dart run agents/scripts/temporal_hunt.dart run --coverage`, when worker isolates execute distinct branches in the scoped library, then `codeCoverage.hitLines` includes lines executed inside worker isolates alongside the main isolate. Covers: `R-US-TP-PAR-004`, `R-UC-TP-PAR-005`.
- <a id="v-l-tp-par-001"></a>**V-L-TP-PAR-001** `[lint]` Given `packages/temporal_prop/` with `parallel.dart` exported and conditional stub imports wired, when `dart analyze --fatal-infos`, `validate_specs.dart --final`, `check_boundaries.dart`, `dart compile js` (or `dart2js` / stub compilation check), and `pubspec.yaml` inspection run, then `packages/temporal_prop` preserves zero runtime dependencies and Web-safe compilation without analyzer or spec errors. Covers: `R-US-TP-PAR-005`, `R-UC-TP-PAR-006`.
