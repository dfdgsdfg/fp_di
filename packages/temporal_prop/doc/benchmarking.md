# Benchmarking and Complexity Verification with `temporal_prop`

Wall-clock microbenchmarks fluctuate across CI runners and developer machines.
`temporal_prop` supports a two-track performance workflow that separates regression gates from throughput measurements.

See [benchmark_with_gen.dart](../example/benchmark_with_gen.dart) and [memory_benchmark_and_retention.dart](../example/memory_benchmark_and_retention.dart) for complete runnable scripts.

## Track 1: Deterministic Complexity PBT (CI Gate)

Count exact work units (comparisons, allocations, or queue steps) inside a pure operation instead of timing milliseconds on shared CI.
Sample inputs across a range of sizes with `Gen` and assert an analytical bound inside `forAll`.

```dart
final report = forAll<(List<int>, int)>(
  Gen.combine2(
    Gen.list(Gen.integer(min: -1000, max: 1000), minLength: 1, maxLength: 64),
    Gen.integer(min: -1000, max: 1000),
  ),
  (input) {
    final (rawList, target) = input;
    final sorted = List<int>.of(rawList)..sort();
    final result = binarySearchCount(sorted, target);
    final maxAllowed = (log(sorted.length) / ln2).ceil() + 1;
    if (result.comparisons > maxAllowed) {
      throw StateError('Exceeded comparison budget.');
    }
  },
  runs: 200,
  seed: 2026,
);
```

Track 1 runs deterministically and shrinks oversized inputs toward the minimal counterexample if a refactor introduces quadratic behavior.

## Track 2: `Gen`-Seeded `BenchmarkRunner` Microbenchmarks

Measure real CPU throughput or latency locally or on dedicated hardware with a fixed seed corpus and `BenchmarkRunner`:

1. Use `BenchmarkCase.withInput<I>` so structured inputs (`Gen.slug()`, `Gen.jsonObject()`, `Gen.list(...)`) are generated deterministically from `runSuite`'s `seed` outside `Stopwatch`, or `BenchmarkCase.withSetup<S>` for explicit per-case resource setup and `teardown`.
2. Supply a `warmup` callback or `defaultWarmupSamples` so the Dart JIT stabilizes before `Stopwatch` timing begins.
3. Attach `RssMemorySampler()` for zero-overhead OS RSS deltas, or `await VmServiceMemorySampler.tryConnect(classFilter: ...)` for GC-normalized VM heap usage and filtered per-class allocations (sampled strictly outside `Stopwatch`).
4. Enforce memory limits with `maxRssDeltaBytes`, `maxHeapDeltaBytes`, or `maxAllocatedBytes`, emit `benchmarks.csv` / `report.json` / `report.md` via `artifactDir`, and compare runs with `BenchmarkDiff.compareReports`.

## Track 3: Shrinkable Memory Retention PBT (`memoryRetentionPropertyTest`)

Find stateful retention bugs and minimize the leaky sequence automatically via `TemporalGenerator`:

1. Provide a deterministic `measure: (vm) => vm.retainedCount` counter or a `MemorySampler` (`VmServiceMemorySampler` / `RssMemorySampler`).
2. Configure `warmupCycles` (stabilize initial caches) and `measureCycles` (observe steady-state growth or retained highs). Set `freshVmPerCycle: true` to catch static/global leaks across `dispose` boundaries.
3. Pass `maxGrowth`, `maxGrowthPerCycle`, or `maxRetained`: any violating candidate sequence is shrunk via DDMin into a minimal `MemoryRetentionCounterexample` (or throws `MemoryRetentionFailure`).

## Extending with Custom Harnesses

- Implement `MemorySampler` (`captureBefore`, `captureAfter`, `close`) for custom allocators or FFI heaps, or combine multiple samplers via `CompositeMemorySampler`.
- Target an external VM isolate with `VmServiceMemorySampler.connect(serviceWebSocketUri: ..., isolateId: ...)`, or resolve the first active isolate automatically when `isolateId` is omitted.
- Enforce domain bounds with `BenchmarkCase(..., metricBudgets: {'retainedObjects': 0})`.
- Stream trial/shrink telemetry with `onTrialComplete` / `onShrinkStep` and turn saved JSON failures into regression tests via `MemoryRetentionCounterexample.fromJsonString` + `replayMemoryRetentionCounterexample`.
- Pass `DisposalLeakTracker` to `runMemoryRetentionCheck` / `memoryRetentionPropertyTest` (or call `TemporalAllocationTracker.stopAndCheckLeaks()` inside `tester.runAsync` in Flutter tests) to detect both `notDisposed` and `notGced` leaks (`WeakReference` + `Finalizer` + `DisposalLeakTracker.forceGc`, falling back to `reachabilityBarrier` when VM Service is off and resolving `RetainingPath` when VM Service is enabled, e.g., `flutter test --enable-vmservice`).

## Pitfalls to Avoid

- Do not fail shared CI builds on raw wall-clock thresholds from `Stopwatch`.
- Do not call `Gen.generate(...)` inside the measured `Stopwatch` region unless you intend to benchmark the generator itself.
- Keep Track 1 operation counters lightweight (`int` counters), so debug checks remain fast.
