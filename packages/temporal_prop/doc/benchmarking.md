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

1. Construct representative structured inputs (`Gen.slug()`, `Gen.jsonObject()`, `Gen.list(...)`) using a fixed `Random(seed)`.
2. Pre-generate the entire input corpus outside `BenchmarkCase.sync` / `BenchmarkCase.async` so RNG sampling does not skew results.
3. Supply a `warmup` callback or `defaultWarmupSamples` so the Dart JIT stabilizes before `Stopwatch` timing begins.
4. Keep the same `seed`, `size`, and corpus length when comparing before/after commits, and optionally pass `artifactDir: temporalArtifactPathFor(...)` to emit `manifest.json`, `report.json`, `report.md`, and `benchmarks.csv`.

## Pitfalls to Avoid

- Do not fail shared CI builds on raw wall-clock thresholds from `Stopwatch`.
- Do not call `Gen.generate(...)` inside the measured `Stopwatch` region unless you intend to benchmark the generator itself.
- Keep Track 1 operation counters lightweight (`int` counters), so debug checks remain fast.
