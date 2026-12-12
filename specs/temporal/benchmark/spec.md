---
type: spec
title: "Benchmarks and Memory Verification — Spec"
description: "Design of BenchmarkRunner, zero-dependency RSS and Dart VM Service memory samplers, latency/memory regression BenchmarkDiff, and DDMin-shrinkable memory retention PBT in temporal_prop."
tags: [temporal, benchmark, memory, pbt, shrinking]
---

# Benchmarks and Memory Verification — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`packages/temporal_prop` integrates deterministic `Gen`-seeded benchmarking (`BenchmarkRunner`), pluggable OS RSS and Dart VM Service memory profiling (`MemorySampler`, `RssMemorySampler`, `VmServiceMemorySampler`), latency and memory regression diffing (`BenchmarkDiff`), and DDMin-shrinkable stateful memory retention PBT (`memoryRetentionPropertyTest`) inside `package:temporal_prop/benchmark.dart` (re-exported by `temporal_prop.dart`) with zero runtime dependencies (`dependencies: {}`).

This design fulfills [the benchmark and memory requirements](requirements.md), records durable choices in [the decision log](log.md), and integrates with [Project architecture](../architecture/spec.md) and [Value generators](../generators/spec.md).

## Context & Boundaries

C4 component view inside pure-Dart **`packages/temporal_prop/`** (`dependencies: {}`, Web-safe via conditional exports):

```mermaid
flowchart LR
  subgraph Core["packages/temporal_prop (Zero Runtime Deps)"]
    Runner["BenchmarkRunner & BenchmarkCase"]
    Sampler["MemorySampler SPI"]
    Rss["RssMemorySampler (dart:io / stub)"]
    Vms["VmServiceMemorySampler (JSON-RPC WS / stub)"]
    Report["BenchmarkCaseResult & BenchmarkMemoryStats"]
    Diff["BenchmarkDiff (Latency + Memory)"]
    Ret["memoryRetentionPropertyTest (DDMin)"]
    Bundle["TemporalArtifactBundle (CSV / JSON / MD)"]
    Gen["Gen / TemporalGenerator"]

    Runner --> Sampler
    Rss --> Sampler
    Vms --> Sampler
    Runner --> Gen
    Runner --> Report
    Report --> Bundle
    Report --> Diff
    Ret --> Gen
    Ret --> Sampler
    Ret --> Bundle
  end
  Suites["Dart Benchmark & Retention Suites"] --> Runner
  Suites --> Ret
  Suites --> Diff
```

## Constraints & Solution Strategy

1. **Zero Runtime Dependencies with Conditional Web Stubs**:
   - `packages/temporal_prop` **MUST NOT** depend on `package:vm_service` or `package:flutter`.
   - `memory_sampler.dart` defines `MemorySnapshot`, `MemorySample`, and `MemorySampler`, and conditionally exports `RssMemorySampler` and `VmServiceMemorySampler` from `memory_sampler_stub.dart` (default) or `memory_sampler_io.dart` (`if (dart.library.io)`).
   - `VmServiceMemorySampler` communicates directly with the Dart VM Service Protocol over `dart:io` `WebSocket` and `dart:developer` `Service`.
2. **Timer-Isolated Memory Sampling**:
   - `Stopwatch` in `BenchmarkCase` measures only workload execution (`body`).
   - `MemorySampler.captureBefore()` runs strictly before `Stopwatch.start()`, and `MemorySampler.captureAfter()` runs strictly after `Stopwatch.stop()`, preventing GC, ProcessInfo syscalls, or VM Service JSON-RPC round-trips from distorting latency timings.
   - `BenchmarkCase.sync` keeps its zero-`Future` synchronous loop whenever `memorySampler == null`, and uses an inline `FutureOr` fast-path when a sampler is attached so `RssMemorySampler` stays synchronous while `VmServiceMemorySampler` awaits cleanly.
3. **Signed Memory Deltas vs Non-Negative Counters**:
   - GC collection during a benchmark sample can leave live heap or RSS lower after the sample than before (`heapDeltaBytes < 0` or `rssDeltaBytes < 0`).
   - `BenchmarkSampleStats.fromSamples` adds `bool allowNegative = false`, keeping latency stats strictly non-negative while allowing signed memory deltas.
4. **Strict Backward Compatibility for Latency-Only Artifacts**:
   - When no `BenchmarkCaseResult` carries `memory`, `BenchmarkSuiteReport.formatTable()`, `benchmarks.csv`, `report.md`, and `BenchmarkDiff.toJson()` preserve exact legacy column sets and JSON keys.
   - Memory budgets (`maxRssDeltaBytes`, `maxHeapDeltaBytes`, `maxAllocatedBytes`) fail explicitly when violated OR when the corresponding metric was not captured (`null`), preventing silent budget passes on misconfigured suites.
5. **Cycle-Based DDMin Shrinking for Memory Retention**:
   - Memory leaks in stateful Dart components often require repeated warmup and execution cycles to distinguish transient caching from unbounded growth.
   - `runMemoryRetentionCheck` generates candidate `TemporalGenerator` action sequences once per trial, replays the sequence across `warmupCycles` + `measureCycles` (optionally creating a fresh VM per cycle with `freshVmPerCycle: true` to catch static/global leaks), and uses DDMin chunk deletion plus single-step pruning to shrink leaky sequences down to the minimal reproducer.

## Building Blocks

### 1. Memory Sampler SPI & Implementations (`memory_sampler*.dart`)

| File | Public Types / Responsibilities |
|---|---|
| `packages/temporal_prop/lib/src/benchmark/memory_sampler.dart` | `MemorySnapshot` (`merge`), `MemorySample` (`MemorySample.between`), `MemorySampler` (`captureBefore`, `captureAfter`, `close`), `CompositeMemorySampler`, `RetainingPath`, `RetainingPathNode`, conditional export of `RssMemorySampler` and `VmServiceMemorySampler`. |
| `packages/temporal_prop/lib/src/benchmark/memory_sampler_io.dart` | `RssMemorySampler` (`ProcessInfo.currentRss`/`maxRss`) and `VmServiceMemorySampler` (`connect`, `tryConnect`, `isolateId`, `getVM`/`getAllocationProfile`, `forceGc`, `getRetainingPath`, `getRetainingPathForWeakRef`, `classFilter`, `topClasses`). |
| `packages/temporal_prop/lib/src/benchmark/memory_sampler_stub.dart` | Web-safe stubs (`isSupported == false`, `tryConnect` returns `null`, `connect` throws `UnsupportedError`, `getRetainingPath*` returns `null`). |
| `packages/temporal_prop/lib/src/benchmark/disposal_leak_tracker.dart` | Pure-Dart `DisposalLeakTracker`, `DisposalLeak`, `DisposalLeakReport`, and `DisposalLeakKind` (`notDisposed`, `notGced` via `WeakReference` + `Finalizer` + `forceGc` (`VmServiceMemorySampler.forceGc` or `reachabilityBarrier` fallback) + `RetainingPath`). |

- `VmServiceMemorySampler` guards `class['library']` checks (`lib is Map && lib['type'] == '@Library'`) because VM internal classes return a `@Instance` Null object for `library`.
- When `classFilter` is provided, `VmServiceMemorySampler` applies it before accumulating `allocatedBytes` and `allocatedInstances` so benchmark metrics exclude VM Service transport allocations.

### 2. Benchmark Statistics, Diff, and Artifacts (`benchmark_report.dart`, `benchmark_runner.dart`, `benchmark_diff.dart`, `artifact_bundle.dart`)

- `BenchmarkMemoryStats`: aggregates per-sample `rssDeltaBytes`, `heapDeltaBytes`, `externalDeltaBytes` (`allowNegative: true`), `peakRssBytes`, `liveHeapBytes`, `allocatedBytes`, `allocatedInstances` (`allowNegative: false`), and `topAllocatedClassesBytes`.
- `BenchmarkCaseResult`: adds `memory`, `maxRssDeltaBytes`, `maxHeapDeltaBytes`, `maxAllocatedBytes`, `metricBudgets`, and `withBudgets(...)`.
- `BenchmarkRunner` & `BenchmarkCase`: accept optional `memorySampler` (case overrides runner), memory budgets, and `metricBudgets` across `sync`, `async`, `withSetup`, `withInput`, and `custom`.
- `BenchmarkDiff` & `BenchmarkCaseDiff`: compare `rssDeltaBytes`, `heapDeltaBytes`, and `allocatedBytes` medians using `memoryRegressionThreshold` (default `0.10`), `memoryImprovementThreshold` (default `0.10`), and `minMemoryBaselineBytes` (default `4096`), exposing `hasMemoryRegressions`, `memoryRegressions`, and `memoryImprovements`.
- `TemporalArtifactBundle`: appends memory columns to `benchmarks.csv` and Markdown benchmark tables whenever any case includes `'memory'`.

### 3. Shrinkable Memory Retention PBT (`memory_retention.dart`)

- `RetentionMetricKind`: `custom`, `liveHeapBytes`, `rssBytes`, `allocatedBytes`, `allocatedInstances`.
- `runMemoryRetentionCheck<VM>`, `memoryRetentionPropertyTest<VM>`, & `replayMemoryRetentionCounterexample<VM>`:
  - Accept a `TemporalGenerator<VM>` and `measure`, `memorySampler`, and/or `disposalTracker` (validated upfront).
  - Support `warmupCycles`, `measureCycles`, `freshVmPerCycle`, `onCycleEnd`, `onTrialComplete`, `onShrinkStep`, `checkNotGced`, `resolveRetainingPaths`, `gcCycles`, `retainingPathLimit`, `maxGrowth`, `maxGrowthPerCycle`, `maxRetained`, `requireMonotonicGrowth`, `shrink`, `maxShrinkAttempts`, and `artifactDir`.
  - Support JSON counterexample serialization (`MemoryRetentionCounterexample.fromJson` / `fromJsonString`, including `disposalLeaks` + `RetainingPath`) and deterministic fixed-or-reproducing replay (`MemoryRetentionReplayResult`), plus `TemporalArtifactBundle` (`manifest.json`, `report.json`, `report.md`, `counterexample.json`).
  - `temporal_prop_flutter` integrates the same `notGced` + `RetainingPath` resolution into `TemporalAllocationTracker.stopAndCheckLeaks` and `checkNoLeaksAsync`.

## Runtime Behavior

```mermaid
sequenceDiagram
  participant User as Benchmark / Test Caller
  participant Runner as BenchmarkRunner
  participant Sampler as MemorySampler (RSS / VM Service)
  participant Ret as memoryRetentionPropertyTest
  participant VM as Target VM + TemporalGenerator

  rect rgb(245, 248, 255)
    Note over User,Sampler: Track 2 — Gen-Seeded Latency + Memory Benchmark
    User->>Runner: runSuite(cases, memorySampler)
    Runner->>Sampler: captureBefore() [outside Stopwatch]
    Runner->>VM: execute body() inside Stopwatch
    Runner->>Sampler: captureAfter() [outside Stopwatch]
    Runner-->>User: BenchmarkSuiteReport + BenchmarkDiff + CSV/JSON/MD
  end

  rect rgb(248, 255, 245)
    Note over User,VM: Track 3 — Shrinkable Memory Retention PBT
    User->>Ret: memoryRetentionPropertyTest(generator, measure/sampler)
    Ret->>VM: run warmupCycles then baseline sample
    loop measureCycles
      Ret->>VM: replay candidate steps + drain async + measure()
    end
    alt Growth or retained budget exceeded
      Ret->>VM: DDMin chunk + single-step shrink preserving leak
      Ret-->>User: throw MemoryRetentionFailure(minimalSteps, cycleReadings)
    else Within budget
      Ret-->>User: MemoryRetentionReport (passed=true)
    end
  end
```

## Trade-offs

- **OS RSS (`RssMemorySampler`) vs VM Service (`VmServiceMemorySampler`)**: RSS needs zero setup and runs synchronously, but changes in coarse OS pages and reflects VM-wide memory. VM Service JSON-RPC triggers optional GCs and inspects exact isolate live heap and `ClassHeapStats`, at the cost of async RPC setup outside `Stopwatch`.
- **Inline WebSocket JSON-RPC vs `package:vm_service`**: Implementing the 2-method JSON-RPC subset (`getAllocationProfile` + message correlation) over `dart:io` `WebSocket` keeps `packages/temporal_prop` at zero runtime dependencies while delivering exact VM heap and class-filtered allocation data.
- **Logical `measure` callback vs native heap retention checks**: Custom `int Function(VM)` counters run deterministically without GC noise in fast unit tests; combining them with `VmServiceMemorySampler` and `freshVmPerCycle` catches real native buffer leaks and static/cache retention as well.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

### <a id="v-t-tp-bm-001"></a>V-T-TP-BM-001 — `[test]` Deterministic `BenchmarkRunner`, budgets, and artifacts

- **Layer:** unit (Dart VM)
- **Target:** `BenchmarkRunner`, `BenchmarkCase`, `BenchmarkSuiteReport`, `BenchmarkSuiteFailure`, `TemporalArtifactBundle`
- **Files:** [`packages/temporal_prop/test/benchmark_test.dart`](../../../packages/temporal_prop/test/benchmark_test.dart)
- **Fixtures:** deterministic `Gen` inputs and temporary artifact directories
- **Pass:** `sync`, `async`, `withSetup`, `withInput`, and `custom` workloads, quick scaling, latency budgets, crash manifest finalization, and 11-column CSV emission pass.
- **Evidence:** present — `packages/temporal_prop/test/benchmark_test.dart`.

### <a id="v-t-tp-bm-002"></a>V-T-TP-BM-002 — `[test]` `RssMemorySampler`, signed stats, memory budgets, and `BenchmarkDiff`

- **Layer:** unit (Dart VM)
- **Target:** `BenchmarkSampleStats(allowNegative: true)`, `RssMemorySampler`, `BenchmarkMemoryStats`, `BenchmarkDiff`, `TemporalArtifactBundle`
- **Files:** [`packages/temporal_prop/test/memory_benchmark_and_retention_test.dart`](../../../packages/temporal_prop/test/memory_benchmark_and_retention_test.dart), [`packages/temporal_prop/test/benchmark_test.dart`](../../../packages/temporal_prop/test/benchmark_test.dart)
- **Fixtures:** real `RssMemorySampler` and deterministic mock `MemorySampler` producing controlled snapshots
- **Pass:** signed negative deltas validate, `captureBefore`/`captureAfter` bracket timed execution outside `Stopwatch`, memory budgets reject exceeded or unmeasured cases, CSV/Markdown include memory columns only when present, and `BenchmarkDiff` detects memory regressions and improvements cleanly.
- **Evidence:** present — `packages/temporal_prop/test/memory_benchmark_and_retention_test.dart`.

### <a id="v-t-tp-bm-003"></a>V-T-TP-BM-003 — `[test]` Zero-dependency `VmServiceMemorySampler` integration

- **Layer:** integration (Dart VM)
- **Target:** `VmServiceMemorySampler.connect`, `tryConnect`, `getAllocationProfile`, `forceGc`, `getRetainingPath`, `getRetainingPathForWeakRef`, `classFilter`, `close`
- **Files:** [`packages/temporal_prop/test/memory_benchmark_and_retention_test.dart`](../../../packages/temporal_prop/test/memory_benchmark_and_retention_test.dart)
- **Fixtures:** test-local retained object and marker class allocated inside `BenchmarkCase.withSetup`
- **Pass:** `VmServiceMemorySampler` connects cleanly, reports positive `heapUsageBytes`, `heapCapacityBytes`, and filtered `allocatedBytes` / `classAllocatedBytes` matching the marker class, sweeps unreachable weak references via `forceGc`, resolves non-null `RetainingPath` chains with GC roots, and closes without leaving timers or sockets open.
- **Evidence:** present — `packages/temporal_prop/test/memory_benchmark_and_retention_test.dart`.

### <a id="v-t-tp-bm-004"></a>V-T-TP-BM-004 — `[test]` Shrinkable memory retention PBT and artifact bundles

- **Layer:** integration (Dart VM)
- **Target:** `runMemoryRetentionCheck`, `memoryRetentionPropertyTest`, `MemoryRetentionFailure`, `MemoryRetentionCounterexample`
- **Files:** [`packages/temporal_prop/test/memory_benchmark_and_retention_test.dart`](../../../packages/temporal_prop/test/memory_benchmark_and_retention_test.dart)
- **Fixtures:** leaking/clean stateful VMs, `freshVmPerCycle: true` static-leak VM, and `VmServiceMemorySampler`-backed `Uint8List` retainer VM
- **Pass:** non-leaking VMs pass; leaky VMs fail with `MemoryRetentionFailure`, shrink via DDMin to minimal reproducer sequences, and emit `manifest.json`, `report.json`, `report.md`, and `counterexample.json`.
- **Evidence:** present — `packages/temporal_prop/test/memory_benchmark_and_retention_test.dart`.

### <a id="v-t-tp-bm-005"></a>V-T-TP-BM-005 — `[test]` Runnable benchmark and memory retention examples

- **Layer:** integration (Dart VM)
- **Target:** `example/benchmark_with_gen.dart`, `example/memory_benchmark_and_retention.dart`
- **Files:** [`packages/temporal_prop/example/benchmark_with_gen.dart`](../../../packages/temporal_prop/example/benchmark_with_gen.dart), [`packages/temporal_prop/example/memory_benchmark_and_retention.dart`](../../../packages/temporal_prop/example/memory_benchmark_and_retention.dart)
- **Fixtures:** none (self-contained scripts)
- **Pass:** `dart run --enable-asserts` exits 0 for both examples.
- **Evidence:** present — `packages/temporal_prop/example/`.

### <a id="v-l-tp-bm-001"></a>V-L-TP-BM-001 — `[lint]` Zero-dependency boundary, ontology, and spec validation

- **Layer:** static-analysis
- **Target:** `packages/temporal_prop/pubspec.yaml`, `packages/temporal_prop/lib/benchmark.dart`, `specs/temporal/benchmark/`, `ontology/temporal.yml`
- **Files:** [`packages/temporal_prop/pubspec.yaml`](../../../packages/temporal_prop/pubspec.yaml), [`agents/scripts/validate_specs.dart`](../../../agents/scripts/validate_specs.dart), [`agents/scripts/check_boundaries.dart`](../../../agents/scripts/check_boundaries.dart), [`agents/scripts/check_vocabulary.dart`](../../../agents/scripts/check_vocabulary.dart)
- **Fixtures:** repository workspace
- **Pass:** `dart analyze`, `check_boundaries.dart`, `validate_specs.dart --final`, and `check_vocabulary.dart --prose` exit 0 with zero errors or warnings.
- **Evidence:** present — verified across workspace tooling.
