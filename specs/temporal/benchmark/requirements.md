---
type: requirement
title: "Benchmarks and Memory Verification — Requirements"
description: "Requirements for Gen-seeded benchmarks, RSS and Dart VM Service memory sampling, latency and memory regression diffs, and shrinkable memory retention PBT in temporal_prop."
tags: [temporal, benchmark, memory, pbt, shrinking]
id_prefix: "TP-BM"
---

# Benchmarks and Memory Verification — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Latency-only microbenchmarks miss heap growth, excessive transient allocations, and stateful object retention bugs.
Meanwhile, existing memory profilers require external packages or manual DevTools inspection rather than deterministic property-based fuzzing and automated regression checks.

`temporal_prop` unifies latency benchmarking, pluggable OS RSS and zero-dependency Dart VM Service memory profiling, before/after diffing, and DDMin-shrinkable memory retention property tests in one pure-Dart module.

## Scope

- Deterministic `Gen`-seeded and resource-scoped benchmark execution via `BenchmarkRunner` and `BenchmarkCase` (`sync`, `async`, `withSetup`, `withInput`, `custom`).
- Pluggable `MemorySampler` SPI with built-in zero-dependency `RssMemorySampler` and `VmServiceMemorySampler` (`dart:io` conditional exports with Web-safe stubs).
- Aggregated latency and memory statistics (`BenchmarkSampleStats`, `BenchmarkMemoryStats`, `BenchmarkCaseResult`, `BenchmarkSuiteReport`, `BenchmarkDiff`) and `TemporalArtifactBundle` (`benchmarks.csv`, `report.json`, `report.md`).
- DDMin-shrinkable stateful memory retention property tests (`runMemoryRetentionCheck`, `memoryRetentionPropertyTest`) over `TemporalGenerator`.

## Out of Scope

- Flutter `FlutterMemoryAllocations` tracking for `ChangeNotifier` disposal (`temporal_prop_flutter`), owned by [Runtime monitor](../monitor/requirements.md).
- Stateless value generators (`Gen<T>`) and two-phase joint shrinking for temporal invariants, owned by [Value generators](../generators/requirements.md).
- TLA+ model checking and multi-isolate execution, owned by [Verification checker](../checker/requirements.md) and [Parallel execution](../parallel/requirements.md).

## User Stories

- <a id="r-us-tp-bm-001"></a>**R-US-TP-BM-001** — As a library author, I want deterministic `Gen`-seeded and resource-scoped microbenchmarks with warmup, median/p95 statistics, latency budgets, and standard artifact bundles, so that throughput and latency stay repeatable across runs.
- <a id="r-us-tp-bm-002"></a>**R-US-TP-BM-002** — As a runtime engineer, I want optional RSS and pluggable memory sampling integrated into `BenchmarkRunner`, budget checks, `benchmarks.csv`, and `BenchmarkDiff`, so that both latency and memory regressions surface together without external dependencies.
- <a id="r-us-tp-bm-003"></a>**R-US-TP-BM-003** — As a Dart VM performance engineer, I want zero-dependency Dart VM Service heap and filtered allocation profiling (`VmServiceMemorySampler`), so that I can measure GC-normalized live heap and per-class allocations in pure Dart.
- <a id="r-us-tp-bm-004"></a>**R-US-TP-BM-004** — As an engineer verifying stateful components, I want a property-based retention harness over `TemporalGenerator` that detects unbounded growth across repeated cycles and shrinks failures to the minimal leaky step sequence, so that retention leaks become small reproducible tests.

## Use Cases

- <a id="r-uc-tp-bm-001"></a>**R-UC-TP-BM-001** — Execute deterministic latency benchmarks with budgets and artifacts
  - Actor: developer or CI script
  - Trigger: calling `BenchmarkRunner.runSuite` with `BenchmarkCase` instances (`sync`, `async`, `withSetup`, `withInput`, `custom`)
  - Preconditions: `defaultSamples >= 1`, `defaultWarmupSamples >= 0`, unique case names
  - Main flow: The runner **MUST** execute warmup iterations outside timed measurement, sample each workload deterministically outside `Stopwatch` for `withInput` and `withSetup`, enforce any configured `maxMedianMs` via `assertAllPassed()`, and emit `manifest.json`, `report.json`, `report.md`, and `benchmarks.csv` when an artifact directory is active.
  - Alternative flows: When `quick` is `true`, non-custom cases run zero warmups and one sample. When execution throws, the runner finalizes `manifest.json` with status `'failed'` before rethrowing.
  - Postcondition: Reports preserve raw samples, summary statistics (`median`, `min`, `max`, `mean`, `p95`, `usPerOp`, `opsPerSec`), and latency-only CSV columns when no memory sampler ran.

- <a id="r-uc-tp-bm-002"></a>**R-UC-TP-BM-002** — Measure, budget, and compare memory metrics in `BenchmarkRunner` and `BenchmarkDiff`
  - Actor: developer or automated benchmark suite
  - Trigger: supplying a `MemorySampler` (`RssMemorySampler` or custom implementation) on `BenchmarkRunner` or `BenchmarkCase`, or comparing two reports via `BenchmarkDiff`
  - Preconditions: non-negative configured memory budgets (`maxRssDeltaBytes`, `maxHeapDeltaBytes`, `maxAllocatedBytes`) when supplied
  - Main flow: `BenchmarkRunner` **MUST** invoke `captureBefore()` strictly before `Stopwatch.start()` and `captureAfter()` strictly after `Stopwatch.stop()`. `CompositeMemorySampler` **MUST** merge ordered child `MemorySnapshot` readings (`MemorySnapshot.merge`) and close all child samplers. `BenchmarkCaseResult` **MUST** compute signed delta statistics (`allowNegative: true`) and fail its budget whenever a configured memory or custom `metricBudgets` limit is exceeded or left unmeasured. `BenchmarkDiff` **MUST** preserve full backward compatibility on latency-only reports and flag `memoryRegressed` / `memoryImproved` when comparable memory medians cross configured thresholds.
  - Alternative flows: On non-`dart:io` platforms, `RssMemorySampler` compiles via conditional stub with `isSupported == false` and returns empty `MemorySnapshot` values without failing to compile.
  - Postcondition: Latency and memory results coexist in `BenchmarkCaseResult`, `formatTable()`, `benchmarks.csv`, `report.md`, and `BenchmarkDiff`.

- <a id="r-uc-tp-bm-003"></a>**R-UC-TP-BM-003** — Profile GC-normalized heap and filtered class allocations over Dart VM Service
  - Actor: pure-Dart benchmark or test process
  - Trigger: calling `VmServiceMemorySampler.connect` or `tryConnect`
  - Preconditions: Dart VM runtime supporting `dart:developer` and `dart:io` `WebSocket`
  - Main flow: `VmServiceMemorySampler` **MUST** reuse an existing VM Service WebSocket URI or enable the VM Service web server when `autoEnableVmService` is `true`, resolve either the supplied `isolateId`, the current isolate, or the first active isolate from remote `getVM`, call `getAllocationProfile` with `reset: true` on `captureBefore()` and without `reset` on `captureAfter()`, parse `memoryUsage` (`heapUsage`, `heapCapacity`, `externalUsage`) alongside RSS, filter `ClassHeapStats` by `classFilter` when supplied before totaling `allocatedBytes` and `allocatedInstances`, support `forceGc` and `getRetainingPath` / `getRetainingPathForWeakRef`, and clean up the socket and self-enabled server on `close()`.
  - Alternative flows: When `tryConnect` runs without VM Service availability (or on non-`dart:io` targets), it **MUST** return `null` cleanly instead of throwing.
  - Postcondition: `packages/temporal_prop` remains zero-dependency while reporting accurate heap and class allocation stats on the Dart VM.

- <a id="r-uc-tp-bm-004"></a>**R-UC-TP-BM-004** — Detect and shrink stateful memory retention leaks via `TemporalGenerator`
  - Actor: verification engineer or agent
  - Trigger: calling `runMemoryRetentionCheck` or `memoryRetentionPropertyTest` with a `TemporalGenerator<VM>` and either a deterministic `measure` callback or a `MemorySampler`
  - Preconditions: `warmupCycles >= 0`, `measureCycles >= 1`, `runs >= 1`, `maxSteps >= 1`, and at least one retention threshold (`maxGrowth`, `maxGrowthPerCycle`, or `maxRetained`)
  - Main flow: For each generated candidate action sequence, the harness **MUST** run `warmupCycles` warmup cycles before taking the baseline reading, run `measureCycles` measured cycles while executing `generator.actions`, pending `AsyncFuzzController` completions, and optional `onCycleEnd`, compute total growth and growth per cycle, and (when violated and `shrink` is `true`) run DDMin chunk deletion plus single-step pruning up to `maxShrinkAttempts` to emit the minimal non-empty leaky step sequence.
  - Alternative flows: When `freshVmPerCycle` is `true`, each cycle constructs, runs, and disposes a fresh `VM` before measuring so global or static leaks are caught. When `requireMonotonicGrowth` is `true` with `measureCycles >= 2`, growth checks ignore non-monotonic GC noise.
  - Postcondition: Failing suites produce a JSON-round-trippable `MemoryRetentionCounterexample` (or throw `MemoryRetentionFailure` extending `AssertionError`) including optional `notDisposed` / `notGced` `disposalLeaks` with `RetainingPath` chains, emit optional `onTrialComplete`/`onShrinkStep` hooks, replay deterministically via `replayMemoryRetentionCounterexample`, and write standard `TemporalArtifactBundle` outputs (`manifest.json`, `report.json`, `report.md`, `counterexample.json`) when an artifact directory is active.

## Verification

- <a id="v-t-tp-bm-001"></a>**V-T-TP-BM-001** `[test]` Given `BenchmarkRunner`, `BenchmarkCase` (`sync`, `async`, `withSetup`, `withInput`, `custom`), and latency budgets, when suites execute in normal, quick, and crash scenarios, then warmup/sampling, statistics, `BenchmarkSuiteFailure`, and `TemporalArtifactBundle` outputs (`manifest.json`, `report.json`, `report.md`, `benchmarks.csv`) satisfy expectations. Covers: `R-US-TP-BM-001`, `R-UC-TP-BM-001`.
- <a id="v-t-tp-bm-002"></a>**V-T-TP-BM-002** `[test]` Given signed `BenchmarkSampleStats(allowNegative: true)`, `RssMemorySampler`, and deterministic mock `MemorySampler` values, when `BenchmarkRunner` runs with memory budgets and `BenchmarkDiff` compares reports, then `captureBefore`/`captureAfter` bracket timed execution cleanly, unmeasured or exceeded memory budgets fail `assertAllPassed()`, CSV/Markdown/JSON preserve backward compatibility on latency-only runs, and `BenchmarkDiff` reports memory regressions and improvements accurately. Covers: `R-US-TP-BM-002`, `R-UC-TP-BM-002`.
- <a id="v-t-tp-bm-003"></a>**V-T-TP-BM-003** `[test]` Given a Dart VM process connecting `VmServiceMemorySampler.connect`, when workloads allocate tracked test classes, live heap buffers, and retained weak targets, then `captureBefore`/`captureAfter` report non-null `heapUsageBytes`, `heapCapacityBytes`, `allocatedBytes`, and `classFilter`-scoped allocations, `forceGc` sweeps unretained objects, `getRetainingPath` / `getRetainingPathForWeakRef` resolve the retaining reference chain, and `close()` detaches cleanly. Covers: `R-US-TP-BM-003`, `R-UC-TP-BM-003`.
- <a id="v-t-tp-bm-004"></a>**V-T-TP-BM-004** `[test]` Given leaking and non-leaking `TemporalGenerator` VMs under deterministic `measure` counters (including `freshVmPerCycle: true`), `VmServiceMemorySampler`, and `DisposalLeakTracker` (`notDisposed` and `notGced` with `RetainingPath`), when `runMemoryRetentionCheck` / `memoryRetentionPropertyTest` executes, then clean generators pass, leaky sequences trigger `MemoryRetentionFailure`, DDMin minimizes the step sequence, and `TemporalArtifactBundle` writes `counterexample.json` and `report.md`. Covers: `R-US-TP-BM-004`, `R-UC-TP-BM-004`.
- <a id="v-t-tp-bm-005"></a>**V-T-TP-BM-005** `[test]` Given `example/memory_benchmark_and_retention.dart` and `example/benchmark_with_gen.dart`, when executed with `dart run --enable-asserts`, then both scripts exit 0. Covers: `R-US-TP-BM-001`, `R-US-TP-BM-002`, `R-US-TP-BM-003`, `R-US-TP-BM-004`.
- <a id="v-l-tp-bm-001"></a>**V-L-TP-BM-001** `[lint]` Given `packages/temporal_prop/` and `specs/temporal/benchmark/`, when `dart analyze`, `check_boundaries.dart`, `validate_specs.dart --final`, and `check_vocabulary.dart --prose` execute, then `packages/temporal_prop/pubspec.yaml` retains zero runtime dependencies and all static checks pass with 0 warnings/errors. Covers: `R-UC-TP-BM-001`, `R-UC-TP-BM-002`, `R-UC-TP-BM-003`, `R-UC-TP-BM-004`.
