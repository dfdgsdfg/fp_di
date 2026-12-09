---
type: spec
title: "Multi-Isolate Parallel Execution — Spec"
description: "Design of pure-Dart multi-Isolate parallel runners for stateless forAll, stateful TemporalGenerator PBT, portfolio ModelChecker execution, and multi-isolate VM coverage in temporal_prop."
tags: [temporal, parallel, isolate, pbt, model-checker]
---

# Multi-Isolate Parallel Execution — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`temporal_prop` adds a zero-dependency multi-Isolate execution layer (`dart:isolate` on Dart VM with sequential in-process fallback on Web) across stateless property testing (`forAllParallel`, `forAllGuidedParallel`), stateful temporal PBT (`runTemporalGeneratorParallel`, `temporalPropertyTestParallel`), portfolio model checking (`ModelCheckerParallelExtension`), and multi-isolate VM line coverage collection (`agents/scripts/temporal_hunt.dart`).

This design fulfills [the parallel execution requirements](requirements.md), records durable choices in [the decision log](log.md), and composes with [Project architecture](../architecture/spec.md), [Verification checker](../checker/spec.md), and [Value generators](../generators/spec.md).

## Context & Boundaries

C4 component view spanning pure-Dart **`packages/temporal_prop/`** and **`agents/scripts/temporal_hunt.dart`**:

```mermaid
flowchart LR
  subgraph TemporalProp["packages/temporal_prop (Zero Runtime Deps)"]
    ParallelBarrel["lib/parallel.dart"]
    Config["parallel_config.dart (Sharding, Policy, Errors)"]
    PoolIF["isolate_pool.dart (Conditional Import)"]
    PoolVM["isolate_pool_vm.dart (dart:isolate + Platform)"]
    PoolStub["isolate_pool_stub.dart (Web / Sequential)"]
    ParStateless["parallel_for_all.dart"]
    ParStateful["parallel_stateful.dart"]
    ParMC["parallel_model_checker.dart"]
    ParallelBarrel --> Config
    ParallelBarrel --> ParStateless
    ParallelBarrel --> ParStateful
    ParallelBarrel --> ParMC
    ParStateless --> PoolIF
    ParStateful --> PoolIF
    ParMC --> PoolIF
    PoolIF -. dart.library.isolate .-> PoolVM
    PoolIF -. Web fallback .-> PoolStub
  end
  Hunt["agents/scripts/temporal_hunt.dart"] -->|"VM Service getVM + union Coverage"| PoolVM
```

## Constraints & Solution Strategy

1. **Zero-IPC Seed-Partitioned Sharding**:
   - Splitting `runs` into contiguous ranges `[startRunIndex, endRunIndex)` lets each worker advance `Random(effectiveSeed)` `startRunIndex` times locally in microseconds and then run its entire trial range with zero per-step IPC.
   - Because each worker produces the exact `i`-th `trialSeed` and `_trialSize(i, runs, maxSize)` as sequential execution, runs with `workers: 1` and `workers: N` test the exact same input distribution.
2. **Sendable Builder Boundary & Actionable Diagnostics**:
   - Arbitrary Dart instances (`TemporalGenerator<VM>`, `Gen<T>`, `TemporalModel<S>`, `VM`, stateful closures) cannot cross isolate boundaries safely when captured in local state.
   - Instead, parallel APIs accept top-level or `static` factory functions (`buildGen`, `buildGenerator`, `modelBuilders`) constructed fresh inside each worker isolate; if `Isolate.spawn` rejects an unsendable captured closure with `ArgumentError`, the pool catches it and rethrows a clear `ParallelIsolateError`.
3. **Main-Isolate Local Replay for Stateless Failures**:
   - Rather than serializing arbitrary user values `T`, thrown errors `Object cause`, and `StackTrace` objects across `SendPort`, a failing stateless worker sends only `{runIndex, trialSeed, size}`.
   - The coordinator calls `buildGen()` once on the main isolate, reconstructs that single `ShrinkTree<T>`, runs greedy Rose-tree shrinking locally, and throws the exact typed `StatelessPropertyFailure<T>`.
4. **Two-Stage Stateful Cancellation & Pure-JSON Counterexamples**:
   - Stateful DDMin + Phase 2 `ShrinkTree` shrinking can take tens or hundreds of milliseconds; if sibling workers kept running blind until the first worker finished shrinking, failing campaigns would waste cores.
   - Therefore, failing stateful workers emit an immediate `failureDetected(runIndex)` control signal to the coordinator before starting Phase 1 + Phase 2 shrinking, allowing `ParallelFailurePolicy.failFast` to kill siblings immediately while the selected worker transmits pure-JSON `TemporalCounterexampleRecord.toJson()` (preserving `shrinkPath` without custom codecs).
5. **Global Post-Merge Vacuity Checks**:
   - Individual shards can easily miss a rare `requireClassified` or `requireTriggered` event that passes globally when all shards combine.
   - Workers therefore run with empty vacuity requirements locally and return raw histograms/coverage maps; the coordinator merges all shards commutatively before evaluating vacuity.
6. **Web-Safe Conditional Import**:
   - All `dart:isolate` and `dart:io` imports live exclusively inside `isolate_pool_vm.dart`, selected by `dart.library.isolate`; Web and other non-isolate targets resolve `isolate_pool_stub.dart` with `defaultParallelWorkers == 1` and zero-spawn sequential execution.

## Building Blocks

### 1. Sharding & Error Contracts (`packages/temporal_prop/lib/src/parallel/parallel_config.dart`)

- `enum ParallelFailurePolicy { failFast, lowestRunIndex }`
  - `failFast` (default): stops active sibling isolates as soon as the first failure signal arrives (`lowest wall-clock latency`).
  - `lowestRunIndex`: when multiple shards fail concurrently, selects the failure with the smallest `runIndex` (cancelling shards whose `startRunIndex > bestFailingRunIndex`) to match sequential failure determinism.
- `final class ParallelIsolateError extends StateError`: wraps isolate spawn, sendability (`ArgumentError` on captured unsendable objects), or uncaught worker exit errors with remediation guidance (use top-level or `static` builders).
- `final class ParallelShardRange`: immutable `{int workerIndex, int startRunIndex, int endRunIndex}` where `length = endRunIndex - startRunIndex`.
- `List<ParallelShardRange> partitionRuns(int runs, int workers)`: clamps `effectiveWorkers = workers.clamp(1, runs)` and distributes remainders evenly across the leading shards (`[0, runs)` covered contiguously).

### 2. Conditional Isolate Pool (`isolate_pool.dart`, `isolate_pool_vm.dart`, `isolate_pool_stub.dart`)

- Exposes `int get defaultParallelWorkers`:
  - VM (`isolate_pool_vm.dart`): `max(1, Platform.numberOfProcessors - 1)`.
  - Stub (`isolate_pool_stub.dart`): `1`.
- Supervisor responsibilities (`isolate_pool_vm.dart`):
  - Spawns worker isolates only when `effectiveWorkers > 1` and item count `> 1`.
  - Attaches per-worker `ReceivePort`, `errorsAreFatal: true`, `onError`, and `onExit` listeners so worker crashes fail fast instead of hanging `Future.wait`.
  - Supports cooperative cancellation by killing pending isolates (`Isolate.kill(priority: Isolate.immediate)`) on fail-fast triggers.
  - Guarantees `Isolate.kill` and `ReceivePort.close()` cleanup for every worker inside `try/finally`.

### 3. Stateless Parallel Runners (`packages/temporal_prop/lib/src/parallel/parallel_for_all.dart`)

- `Future<PropertyCheckReport> forAllParallel<T>({required Gen<T> Function() buildGen, required FutureOr<void> Function(T value) property, int runs = 100, int? seed, int maxSize = 64, bool shrink = true, int maxShrinkSteps = 200, int? workers, ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast})`
- `Future<PropertyCheckReport> forAllGuidedParallel<T>({required Gen<T> Function() buildGen, required FutureOr<void> Function(T value, ForAllContext ctx) property, int runs = 100, int? seed, int maxSize = 64, bool shrink = true, int maxShrinkSteps = 200, List<String> requireClassified = const [], int? workers, ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast})`
- Single-trial local replay helper reconstructs `buildGen().generate(Random(trialSeed), size: size)` and applies greedy Rose-tree shrinking on the coordinator isolate when a worker reports `{runIndex, trialSeed, size}`.

### 4. Stateful Parallel Runners (`packages/temporal_prop/lib/src/parallel/parallel_stateful.dart`)

- `Future<TemporalGeneratorRunResult> runTemporalGeneratorParallel<VM>({required TemporalGenerator<VM> Function() buildGenerator, int? runs, int? maxSteps, int? seed, bool shrink = true, bool throwOnFailure = false, int? workers, ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast})`
- `Future<TemporalPropertyTestReport> temporalPropertyTestParallel<VM>({required TemporalGenerator<VM> Function() buildGenerator, int? runs, int? maxSteps, int? seed, bool shrink = true, int? workers, ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast})`
- Coordinator merges passing shard payloads commutatively:
  - `totalSteps`: integer sum across all shards.
  - `coverage`: per-monitor-property key sums (`totalEvaluations`, `triggerCount`, `obligationCount`, `satisfactionCount`, `violationCount`, bounded minimum `minDistanceToViolation`).
  - `actionStats`: merges via existing `PbtActionStats.mergeFrom`.
  - `classifications` & `tags`: integer bucket sums across shards.
  - Evaluates `requireTriggered` globally after merge and throws `TemporalVacuityFailure` if any required property has zero total triggers.

### 5. Portfolio Parallel Model Checker (`packages/temporal_prop/lib/src/parallel/parallel_model_checker.dart`)

- `extension ModelCheckerParallelExtension on ModelChecker`:
  - `Future<List<ModelCheckResult<S>>> verifyAllParallel<S>(List<TemporalModel<S> Function()> modelBuilders, {int? workers})`: verifies independent models/profiles in parallel using `this` checker's `maxStates`/`maxDepth`, returning results ordered identically to `modelBuilders`.
  - `Future<ModelCheckResult<S>?> verifyUntilFailureParallel<S>(List<TemporalModel<S> Function()> modelBuilders, {int? workers})`: cancels pending worker isolates as soon as any model returns `passed == false`, returning that `ModelCheckResult<S>` (or `null` when all pass).

### 6. Public Barrel & Coverage CLI

- `packages/temporal_prop/lib/parallel.dart`: exports `parallel_config.dart`, `parallel_for_all.dart`, `parallel_stateful.dart`, `parallel_model_checker.dart`, and `defaultParallelWorkers`.
- `packages/temporal_prop/lib/pbt.dart` & `temporal_prop.dart`: re-export `parallel.dart`.
- `agents/scripts/temporal_hunt.dart`: updates `_collectVmLineCoverage` to iterate all isolates returned by `getVM`, collect `getSourceReport(..., ['Coverage'])` per isolate, and union covered/missed line sets by workspace file path.

## Runtime Behavior

### Stateful Parallel Two-Stage Failure Cancellation

```mermaid
sequenceDiagram
  participant Coord as Coordinator Isolate
  participant W1 as Worker Shard 1
  participant W2 as Worker Shard 2

  Coord->>W1: spawn(effectiveSeed, shard [0,500), policy=failFast)
  Coord->>W2: spawn(effectiveSeed, shard [500,1000), policy=failFast)
  W1->>W1: advance Random to step 0; execute runs
  W2->>W2: advance Random to step 500; execute runs
  W1-->>Coord: failureDetected(runIndex: 42)
  Coord->>W2: Isolate.kill(immediate)
  W1->>W1: Phase 1 DDMin + Phase 2 ShrinkTree(shrinkPath)
  W1-->>Coord: failureResult(counterexampleJson, stats)
  Coord-->>Coord: deserialize TemporalCounterexampleRecord & cleanup ports
```

### Stateless `forAllParallel` Sharding & Local Replay

```mermaid
flowchart TD
  Start["forAllGuidedParallel(runs, seed, workers)"] --> Part["partitionRuns(runs, effectiveWorkers)"]
  Part --> Single{"effectiveWorkers == 1?"}
  Single -- yes --> Seq["Run sequential in-process forAllGuided"]
  Single -- no --> Spawn["Spawn N isolates with sendable buildGen + property"]
  Spawn --> Collect["Collect shard outcomes & failure messages"]
  Collect --> AnyFail{"Failure detected?"}
  AnyFail -- yes --> Pick["Select first failure (failFast) or min runIndex (lowestRunIndex)"]
  Pick --> Kill["Kill pending siblings & close ReceivePorts"]
  Kill --> Replay["Coordinator replays single trial (trialSeed, size) locally + shrinks T"]
  Replay --> ThrowFail["Throw StatelessPropertyFailure<T>"]
  AnyFail -- no --> Merge["Merge classifications & tags across all N shards"]
  Merge --> Vac{"All requireClassified hit >= 1?"}
  Vac -- yes --> Done["Return merged PropertyCheckReport"]
  Vac -- no --> ThrowVac["Throw PropertyVacuityFailure"]
```

## Trade-offs & Risks

- **Pure-Dart Multi-Isolate vs Rust/FFI Rewrite**: Dart PBT and explicit-state `ModelChecker` call arbitrary user Dart SUTs, `Zone` async callbacks, `Gen<T>` closures, and `TemporalSpec<S>` predicates per step. Routing per-step callbacks across `dart:ffi` incurs serialization and `NativeCallable` overhead that outweighs tight-loop speedups. Multi-Isolate sharding keeps zero per-step IPC and linear multi-core scaling while preserving pure-Dart portability. An optional Rust package remains viable later solely for self-contained finite-state IR or symbolic (SAT/BDD) backends.
- **`failFast` vs `lowestRunIndex`**: `failFast` stops wasted work first and cuts latency when multiple seeds trigger bugs quickly, whereas `lowestRunIndex` guarantees the exact lowest failing `runIndex` matching single-isolate runs at the cost of waiting for lower-index shards.
- **Isolate Startup Cost for Small Runs**: Spawning isolates carries fixed millisecond startup overhead; workloads with tiny `runs` or sub-millisecond total time should keep `workers: 1` or call sequential `forAll`/`ModelChecker.verify`.
- **Closure Sendability**: Captured non-sendable local state fails isolate spawn cleanly with `ParallelIsolateError`, requiring callers to pass top-level or `static` builder functions; likewise, `verifyAllParallel<S>` requires state `S` in `ModelCheckResult<S>` to be sendable across isolates.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-tp-par-001"></a>V-T-TP-PAR-001 — `[test]` Seed-partitioned sharding equivalence and isolate lifecycle hygiene

- **Layer:** unit (Dart VM)
- **Target:** `partitionRuns`, `defaultParallelWorkers`, `ParallelIsolateError`, isolate pool lifecycle
- **Files:** `packages/temporal_prop/test/parallel_pbt_test.dart`
- **Fakes / Fixtures:** multi-worker seeded `forAllParallel` runs, unsendable local closure fixture capturing non-sendable handle, erroring worker fixture
- **Pass:** `workers: 4` generates the exact `trialSeed` and `size` sequence per `runIndex` as `workers: 1`, `partitionRuns` covers `[0, runs)` contiguously, unsendable closures raise `ParallelIsolateError`, and error paths close all ports without hanging.
- **Evidence:** present — `packages/temporal_prop/test/parallel_pbt_test.dart`.

#### <a id="v-t-tp-par-002"></a>V-T-TP-PAR-002 — `[test]` Stateless parallel runners, failure policies, and local replay

- **Layer:** integration (Dart VM)
- **Target:** `forAllParallel`, `forAllGuidedParallel`, `ParallelFailurePolicy`
- **Files:** `packages/temporal_prop/test/parallel_pbt_test.dart`
- **Fakes / Fixtures:** top-level generator builders including non-sendable wrapper `T` (`ReceivePort`/custom box), multi-failure predicates, rare branch `requireClassified` counters
- **Pass:** failing non-sendable `T` shrinks locally on coordinator without `SendPort` errors, `lowestRunIndex` matches sequential failing index, `failFast` cancels siblings, and `requireClassified` passes when hits occur across distinct shards.
- **Evidence:** present — `packages/temporal_prop/test/parallel_pbt_test.dart`.

#### <a id="v-t-tp-par-003"></a>V-T-TP-PAR-003 — `[test]` Stateful parallel runners, two-stage cancellation, and vacuity merging

- **Layer:** integration (Dart VM)
- **Target:** `runTemporalGeneratorParallel`, `temporalPropertyTestParallel`, `TemporalPropertyTestReport` merge
- **Files:** `packages/temporal_prop/test/parallel_stateful_test.dart`
- **Fakes / Fixtures:** top-level `TemporalGenerator<VM>` builders with `PbtAction.withInput`, injected temporal defect, slow sibling run, cross-shard `requireTriggered` label
- **Pass:** failing worker cancels siblings before shrinking finishes, returned `TemporalCounterexampleRecord` carries shrunk `steps` and `shrinkPath` and replays identically with `replayCounterexample`, and merged `actionStats` + `requireTriggered` reflect all shards accurately.
- **Evidence:** present — `packages/temporal_prop/test/parallel_stateful_test.dart`.

#### <a id="v-t-tp-par-004"></a>V-T-TP-PAR-004 — `[test]` Portfolio parallel model checking

- **Layer:** integration (Dart VM)
- **Target:** `ModelCheckerParallelExtension.verifyAllParallel`, `verifyUntilFailureParallel`
- **Files:** `packages/temporal_prop/test/parallel_model_checker_test.dart`
- **Fakes / Fixtures:** top-level clean and defective `TemporalModel<int>` builders with varied exploration depths
- **Pass:** `verifyAllParallel` returns results matching input index order and sequential `ModelChecker.verify`; `verifyUntilFailureParallel` returns the failing `ModelCheckResult` promptly when one model fails and `null` when all pass.
- **Evidence:** present — `packages/temporal_prop/test/parallel_model_checker_test.dart`.

#### <a id="v-t-tp-par-005"></a>V-T-TP-PAR-005 — `[test]` Multi-isolate VM line coverage aggregation in `temporal_hunt`

- **Layer:** integration (Dart VM process)
- **Target:** `agents/scripts/temporal_hunt.dart` (`_collectVmLineCoverage`)
- **Files:** `packages/temporal_prop/test/parallel_coverage_cli_test.dart`
- **Fakes / Fixtures:** temporary target script running `runTemporalGeneratorParallel` with worker-only branches under `temporal_hunt.dart run --coverage`
- **Pass:** reported `codeCoverage.hitLines` and per-file coverage include lines executed solely inside spawned worker isolates.
- **Evidence:** present — `packages/temporal_prop/test/parallel_coverage_cli_test.dart`.

#### <a id="v-l-tp-par-001"></a>V-L-TP-PAR-001 — `[lint]` Pure-Dart zero-dependency and Web-safe conditional import boundary

- **Layer:** static-analysis
- **Target:** `packages/temporal_prop/lib/parallel.dart`, `packages/temporal_prop/lib/src/parallel/`, `packages/temporal_prop/pubspec.yaml`
- **Files:** `packages/temporal_prop/pubspec.yaml`, `agents/scripts/validate_specs.dart`, `agents/scripts/check_boundaries.dart`, `agents/scripts/check_vocabulary.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart analyze --fatal-infos`, `validate_specs.dart --final`, and `check_boundaries.dart` pass with zero errors, `pubspec.yaml` retains `dependencies: {}`, and no `dart:isolate` or `dart:io` import leaks outside `isolate_pool_vm.dart`.
- **Evidence:** present — `dart analyze --fatal-infos`, `agents/scripts/validate_specs.dart`, and `agents/scripts/check_boundaries.dart`.
