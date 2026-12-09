---
type: log
title: "Multi-Isolate Parallel Execution — Decision Log"
description: "Accepted architectural decisions for pure-Dart multi-Isolate parallel execution across stateless PBT, stateful TemporalGenerator PBT, and portfolio ModelChecker in temporal_prop."
tags: [temporal, parallel, isolate, pbt, log]
---

# Multi-Isolate Parallel Execution — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-09] decision | Choose pure-Dart multi-Isolate parallelism over a Rust/FFI engine rewrite for callback-driven PBT and ModelChecker

- Context: Scaling `forAll`, `temporalPropertyTest`, and `ModelChecker` across CPU cores raised the choice between pure-Dart `dart:isolate` worker sharding and rewriting the exploration engine in Rust behind `dart:ffi`.
- Decision: Implement multi-Isolate sharding (`dart:isolate` with Web conditional fallback) in pure Dart inside `temporal_prop`, reserving Rust/FFI solely for a potential future separate package operating on self-contained finite-state IR or symbolic SAT/BDD backends.
- Consequences: Callback-driven Dart SUTs, `Gen<T>` generators, `Zone` schedulers, and `TemporalSpec<S>` predicates run inside each isolate without per-step FFI boundary crossings or native toolchain setup while scaling linearly across cores.

## [2026-12-09] decision | Use deterministic seed-partitioned sharding with failFast and lowestRunIndex failure policies

- Context: Naive round-robin work queues over `SendPort` add per-trial IPC overhead and destabilize seed-to-trial assignments across worker counts.
- Decision: Partition `runs` into contiguous `[startRunIndex, endRunIndex)` shards where each worker advances `Random(effectiveSeed)` identically to `workers: 1`, and support explicit `ParallelFailurePolicy.failFast` (default minimum latency) and `ParallelFailurePolicy.lowestRunIndex` (deterministic sequential failure index).
- Consequences: Per-trial IPC stays zero during passing runs and every trial index evaluates the exact same deterministic seed regardless of `workers`.

## [2026-12-09] decision | Avoid arbitrary object transfer across SendPort via main-isolate stateless replay and JSON stateful counterexample DTOs

- Context: User values `T`, thrown errors, and `StackTrace` instances in `forAll`, as well as arbitrary `PbtAction.withInput` payloads `A`, may contain non-sendable objects that cause `SendPort` failures across isolates.
- Decision: Require top-level or `static` sendable builder callbacks (`buildGen`, `buildGenerator`, `modelBuilders`), replay and shrink failing stateless trials locally on the main isolate from `{runIndex, trialSeed, size}`, emit an early `failureDetected` cancellation signal before shrinking stateful failures, and transmit stateful counterexamples exclusively as pure-JSON `TemporalCounterexampleRecord` maps carrying `shrinkPath` indices.
- Consequences: Non-sendable user types `T` and payloads `A` work cleanly across isolates without custom serializers, while unsendable captured closures fail fast with actionable `ParallelIsolateError` diagnostics.
