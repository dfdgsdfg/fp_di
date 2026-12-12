---
type: log
title: "Benchmarks and Memory Verification — Decision Log"
description: "Accepted architectural decisions for zero-dependency memory profiling, additive benchmark diff metrics, and shrinkable memory retention PBT in temporal_prop."
tags: [temporal, benchmark, memory, pbt, log]
---

# Benchmarks and Memory Verification — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-12] decision | Implement VmServiceMemorySampler over raw dart:io WebSocket JSON-RPC with conditional stub fallback

- Context: `packages/temporal_prop` enforces a zero runtime dependencies (`dependencies: {}`) boundary and supports Web-safe imports, yet accurate GC-normalized heap usage and class-level allocation counts on the Dart VM require querying the Dart VM Service `getAllocationProfile` RPC.
- Decision: Implement `VmServiceMemorySampler` using `dart:developer` `Service` and a minimal JSON-RPC 2.0 client over `dart:io` `WebSocket`, exported conditionally via `memory_sampler_stub.dart` / `memory_sampler_io.dart` alongside `RssMemorySampler`.
- Consequences: `temporal_prop` stays dependency-free and compiles cleanly on Web (returning `null` from `tryConnect` and empty snapshots from `RssMemorySampler`), while pure-Dart VM suites gain GC-normalized heap and `classFilter`-scoped allocation measurements without depending on `package:vm_service`.

## [2026-12-12] decision | Support signed sample stats and additive memory metrics while keeping latency-only contracts backward-compatible

- Context: Garbage collection during a benchmark sample can produce negative RSS or live heap deltas (`heapDeltaBytes < 0`), while existing latency-only benchmark callers expect unchanged 11-column `benchmarks.csv` files, unchanged `formatTable()` layouts, and latency-only JSON keys when no memory sampler runs.
- Decision: Add opt-in `allowNegative` to `BenchmarkSampleStats.fromSamples` (default `false`), emit memory stats, CSV columns, Markdown table columns, and `BenchmarkDiff` memory fields only when memory measurements exist, and fail memory budgets explicitly when exceeded or unmeasured (`null`).
- Consequences: Existing latency benchmarks and diff consumers experience zero breaking changes, negative GC deltas are recorded accurately without throwing, and memory budget misconfigurations cannot silently pass.

## [2026-12-12] decision | Use cycle-based DDMin shrinking over TemporalGenerator for memory retention PBT

- Context: Stateful retention leaks are often masked by warmup caches or one-shot buffer allocations, whereas unguided random fuzzing produces long noisy action traces that obscure which transition leaked memory.
- Decision: Implement `runMemoryRetentionCheck` and `memoryRetentionPropertyTest` over `TemporalGenerator` by replaying each candidate step sequence across configurable `warmupCycles` and `measureCycles` (with optional `freshVmPerCycle` teardown checks and deterministic `measure` or `MemorySampler` probes) and shrinking failing sequences via DDMin chunk deletion plus single-step pruning.
- Consequences: Warmup allocations stabilize before baseline measurement, global/static leaks across `dispose` boundaries are detectable via `freshVmPerCycle`, and leaked step sequences shrink to minimal reproducible counterexamples with standard `TemporalArtifactBundle` output.
