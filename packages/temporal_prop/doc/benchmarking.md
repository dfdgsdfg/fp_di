# Benchmarking and Complexity Verification with `temporal_prop`

Wall-clock microbenchmarks fluctuate across CI runners and developer machines.
`temporal_prop` supports a two-track performance workflow that separates regression gates from throughput measurements.

See [benchmark_with_gen.dart](../example/benchmark_with_gen.dart) for a complete runnable script.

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
3. Pass `artifactDir: temporalArtifactPathFor(...)` to emit `manifest.json`, `report.json`, `report.md`, and `benchmarks.csv`, and compare before/after `report.json` runs with `BenchmarkDiff.compare` or `BenchmarkDiff.compareReports`.

## Pitfalls to Avoid

- Do not fail shared CI builds on raw wall-clock thresholds from `Stopwatch`.
- Do not call `Gen.generate(...)` inside the measured `Stopwatch` region unless you intend to benchmark the generator itself.
- Keep Track 1 operation counters lightweight (`int` counters), so debug checks remain fast.
