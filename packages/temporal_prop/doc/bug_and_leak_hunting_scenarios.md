# Bug Hunting and Memory Leak Hunting Scenarios

Use this playbook when tracking down hard async ordering bugs or retained-memory leaks in pure Dart with `temporal_prop`.
See [model_checking_to_pbt.md](model_checking_to_pbt.md) and [benchmarking.md](benchmarking.md) for the underlying primitives.

## Scenario Selector

| Symptom | Primary API / CLI | Key Artifact |
|---|---|---|
| Stale callback, dispose-order race, or deadlock | `ModelChecker` + `temporalPropertyTest` + `temporal_hunt` | Shrunk trace & `counterexample.json` |
| Unbounded heap/cache growth over repeated cycles | `memoryRetentionPropertyTest` + `VmServiceMemorySampler` | `MemoryRetentionCounterexample` |
| Missing `dispose()` or zombie post-dispose reference (`notGced`) | `DisposalLeakTracker` (`notDisposed` / `notGced`) + `RetainingPath` | Minimized step sequence + GC-root chain |

## Scenario 1: State-Space Bug Hunting (Stale Async Response Race)

Suppose a search client cancels request `#1` cleanly, yet an in-flight callback from `#1` still overwrites state after `#2` or after `dispose()`.
Unit tests miss this race because callbacks interleave across `Future` gaps.

### 1. Lock the Temporal Oracle

Write immutable temporal rules first so candidate generators never weaken what correctness means:

```dart
final spec = TemporalSpec.all([
  SearchSpec.invariant(
    'NoResultWhenDisposed',
    holds: (s) => !s.state!.disposed || s.state!.appliedVersion == 0,
  ),
  SearchSpec.always(
    'NoStaleVersionOverwrite',
    (t) => t
        .once((s) => s.state!.latestIssued >= 2)
        .implies(t.prop((s) => s.event != 'Apply(v=1)')),
  ),
  SearchSpec.leadsTo(
    'CloseEventuallyCompletes',
    trigger: (s) => s.state!.closing,
    target: (s) => s.state!.disposed,
  ),
]);
```

### 2. Explore the Abstract State Graph & Extract Seeds

Model the protocol abstractly, attach `spec` with `.withSpec(...)`, and run pass/negative controls:

```dart
const ModelChecker().verifySuite<SearchModelState>('SearchRaces', [
  ModelScenario.pass(name: 'RejectStaleGeneration', buildModel: buildSafeModel),
  ModelScenario.negative(
    name: 'AllowStaleGeneration',
    buildModel: buildBuggyModel,
    expectation: ModelExpectation.violatesInvariant('NoStaleVersionOverwrite'),
  ),
])..assertAllMatched();

// Extract shortest BFS prefixes to seed deep live tests immediately.
final prefixes = ModelChecker.extractShortestPrefixes(buildSafeModel());
```

### 3. Fuzz Live Async Interleavings and Hill-Climb Coverage

Drive the live Dart host with `temporalPropertyTest`, `AsyncFuzzController`, and `PbtAction.withInput`, then hunt untouched branches with `temporal_hunt`:

```dart
final report = await temporalPropertyTest<SearchHost>(
  create: (_, _) => SearchHost(spec),
  actions: [
    PbtAction.withInput<SearchHost, String>(
      name: 'Query',
      input: Gen.slug(),
      run: (h, q, ctx) {
        final req = h.startRequest(q);
        unawaited(
          ctx.fuzz
              .schedule<void>('resp:${req.version}', () {})
              .then((_) => h.completeRequest(req)),
        );
      },
    ),
    PbtAction.sync('Dispose', (h) => h.dispose()),
  ],
  dispose: (h) => h.dispose(),
  artifactDir: temporalArtifactPathFor('search_race_hunt'),
);
```

Run `temporal_hunt` to surface unhit lines and vacuous properties, then compare generator iterations:

```sh
dart run temporal_prop:temporal_hunt run \
  --target test/search_hunt_test.dart \
  --coverage \
  --json

dart run temporal_prop:temporal_hunt diff \
  build/temporal_prop/before/report.json \
  build/temporal_prop/after/report.json --json
```

### 4. Promote the Shrunk Counterexample

When `temporalPropertyTest` finds a race (for example shrinking `11 -> 3 steps`), save `counterexample.json` from `build/temporal_prop/` and lock it in `dart test`:

```dart
final record = TemporalCounterexampleRecord.fromJsonString(savedJson);
await replayCounterexample<SearchHost>(generator, record);
```

See [stream_and_async_races.dart](../example/stream_and_async_races.dart) and [spec_model_pbt_bridge.dart](../example/spec_model_pbt_bridge.dart) for full runnable code.

## Scenario 2: Memory Leak Hunting (Retained Growth & `notGced` Zombie Objects)

Memory leaks take two forms: collections that grow over repeated cycles, and disposed objects kept alive by forgotten listeners, closures, or global maps.

### 1. Shrink Unbounded Retained Growth

Use `memoryRetentionPropertyTest` with a deterministic counter or live `VmServiceMemorySampler` (`RetentionMetricKind.liveHeapBytes`):

```dart
final sampler = await VmServiceMemorySampler.tryConnect(
  collectClassAllocations: false,
);

await memoryRetentionPropertyTest<SessionCacheHost>(
  generator: sessionGenerator,
  memorySampler: sampler,
  samplerMetric: RetentionMetricKind.liveHeapBytes,
  warmupCycles: 1,
  measureCycles: 3,
  freshVmPerCycle: true, // Catches static/global leaks across dispose().
  maxGrowth: 0,
  runs: 25,
  maxSteps: 10,
  seed: 2026,
);
```

DDMin shrinks failing multi-cycle sequences to the smallest reproducer (such as `11 -> 2 steps: open -> abortLeaking`).

### 2. Catch `notDisposed` and `notGced` Zombies with `RetainingPath`

Attach `DisposalLeakTracker` to track `trackCreated` and `trackDisposed` across generated steps:

```dart
final tracker = DisposalLeakTracker();

try {
  await memoryRetentionPropertyTest<ResourceVm>(
    generator: resourceGenerator, // Calls tracker.trackCreated / trackDisposed.
    disposalTracker: tracker,
    checkNotGced: true,
    resolveRetainingPaths: true,
    runs: 25,
    maxSteps: 10,
    warmupCycles: 0,
    measureCycles: 1,
    seed: 2026,
  );
} on MemoryRetentionFailure catch (failure) {
  for (final leak in failure.counterexample.disposalLeaks) {
    print('${leak.kind.name}: ${leak.runtimeTypeName}');
    print(leak.retainingPath?.formatChain() ?? 'no VM Service path');
  }
}
```

How `DisposalLeakTracker` isolates the root cause:

1. **`DisposalLeakKind.notDisposed`**: Objects passed to `trackCreated` without a matching `trackDisposed` before teardown.
2. **`DisposalLeakKind.notGced`**: Disposed objects watched via `WeakReference` and `Finalizer` that stay alive after `DisposalLeakTracker.forceGc`.
3. **GC-root `RetainingPath`**: When Dart VM Service is active, `RetainingPath.formatChain()` prints the exact field, list index, map key, or closure holding the zombie object. When VM Service is off, `DisposalLeakTracker.forceGc` falls back to `reachabilityBarrier` allocation pressure so `notGced` detection still triggers.

### 3. Verify the Fix by Counterexample Replay

Persist the failing `MemoryRetentionCounterexample` JSON and assert the patched implementation no longer reproduces it:

```dart
final saved = failure.counterexample.toJsonString();
final result = await replayMemoryRetentionCounterexample<ResourceVm>(
  generator: fixedGenerator,
  counterexample: MemoryRetentionCounterexample.fromJsonString(saved),
  disposalTracker: DisposalLeakTracker(),
);
expect(result.reproduced, isFalse);
```

See [memory_benchmark_and_retention.dart](../example/memory_benchmark_and_retention.dart) and [memory_benchmark_and_retention_test.dart](../test/memory_benchmark_and_retention_test.dart) for full runnable code.
