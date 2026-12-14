---
name: temporal-prop-hunt
description: >-
  Run Ephyra-style inductive property-based testing and memory leak hunting
  with temporal_prop. Use when tuning TemporalGenerator strategies, clearing
  vacuous properties, improving Dart VM or Flutter LCOV line coverage with
  temporal_hunt, hunting notGced memory retention leaks, or replaying shrunk
  JSON counterexamples.
---

# Temporal Hunt (`temporal_prop`)

Use this workflow to uncover async races, lifecycle ordering bugs, and edge
cases in a Dart ViewModel, state machine, or Flutter widget tree guarded by a
`TemporalSpec`.

## Guardrails

- **Never weaken the oracle**: Do not edit `TemporalSpec` rules, delete
  properties, or hide real bugs in production code during a hunt loop.
- **Evolve only the generator**: Modify `TemporalGenerator<VM>` or
  `WidgetPbtAction` weights, actions, initial-state `Gen` factories
  (`TemporalGenerator.withInitialState`), or interleaving settings between runs.
- **Replay before triaging**: When a violation occurs, replay the saved JSON
  corpus (`replayCounterexample`) to confirm determinism before classifying it
  as a production bug versus a generator precondition issue.

## Generator & Type Idioms

- **Lift `Gen` values into domain `extension type`s and `enum`s**: Map raw
  primitives directly into strong wrappers
  (`Gen.integer(min: 1, max: 5).map(RequestId.new)`) so generated inputs stay
  valid by construction instead of tripping action guards.
- **Shrink jointly across 3 axes**: Pair `TemporalGenerator.withInitialState`
  (Rose-tree initial state) with `PbtAction.withInput` (payload `Gen`) and DDMin
  step elimination to produce minimal failing examples.
- **Seed deep state transitions**: Supply BFS reachability prefixes from
  `ModelChecker.extractShortestPrefixes` or
  `TemporalRefinement.toGenerator(useBfsPrefixes: true)` when random walks
  rarely pass early setup gates.

## CLI Workflow

Run a pure-Dart target printing `TemporalGeneratorRunResult.toJsonString()`, or
add `--flutter` for a `flutter_test` suite printing
`WidgetPropertyRunResult.formatHuntOutput()`. By default, `temporal_hunt run`
writes an initial `status: running` `manifest.json` first, finalizes
`manifest.json` as `incomplete` or `failed` on timeout or crash, accepts
optional `--source-hash <path=hash>` / `--source-hashes-file <path.json>`, and
emits `report.json`, `report.md`, CSVs, and optional `counterexample.json` /
`screenshots/*.png` under gitignored `build/temporal_prop/<target>` unless
`--out-dir` or `--no-artifacts` is set:

```sh
dart run temporal_prop:temporal_hunt run \
  --target test/hunt/target_hunt.dart \
  --scope lib/src/my_vm.dart \
  --coverage \
  --out-dir build/temporal_prop/baseline \
  --corpus build/hunt_corpus \
  --json -- --seed 2026

# Flutter widget test mode (parses LCOV coverage automatically):
dart run temporal_prop:temporal_hunt run --flutter --coverage \
  --target test/widget_hunt_test.dart \
  --out-dir build/temporal_prop/flutter_baseline --json
```

Compare baseline and candidate JSON reports to decide **keep** (`improved: true`)
versus **revert**:

```sh
dart run temporal_prop:temporal_hunt diff \
  build/temporal_prop/baseline/report.json \
  build/temporal_prop/candidate/report.json \
  --json
```

## Hill-Climbing Loop

1. **Inspect target and oracle**: Read the `TemporalSpec` invariants, past-time
   rules, and liveness triggers along with the host's branches.
2. **Capture baseline**: Record `codeCoverage`, `vacuousProperties`,
   `actionStats`, `classifications`, and `tags`.
3. **Form one hypothesis from telemetry**:
   - High `guardBlocked` -> add or weight prerequisite actions, or seed deeper
     states via `ModelChecker.extractShortestPrefixes` /
     `TemporalRefinement.toGenerator(useBfsPrefixes: true)`.
   - Listed in `vacuousProperties` -> add `PbtAction.withInput` payloads (`Gen`)
     or external callbacks that satisfy the property antecedent or trigger.
   - `uncoveredHotspots` -> adjust `AsyncInterleavingMode` (`concurrent` /
     `mixed`), `asyncErrorProbability`, or error-path generators.
4. **Update the generator** and re-run with the same seed and step budget.
5. **Diff and decide**: Keep changes when `temporal_hunt diff` improves line
   coverage or resolves vacuous properties; otherwise revert.
6. **Promote regressions**: Convert confirmed JSON counterexamples
   (`savedCounterexamplePath`) into `dart test` cases using
   `TemporalCounterexampleRecord.fromJsonString` and `replayCounterexample`.
7. **Hunt retained memory & `notGced` leaks**: Pair behavioral
   `TemporalSpec` checks with heap-reachability checks using
   `memoryRetentionPropertyTest` and `DisposalLeakTracker` (see below).

## Memory Leak & Retention Hunting

`TemporalSpec` checks **behavioral disposal** (`dispose()` called, timers
canceled, no post-dispose events), while `DisposalLeakTracker` (`notGced` +
VM Service `RetainingPath`) and `memoryRetentionPropertyTest` (`maxGrowth: 0`)
catch **heap-reachability retention** that passes all protocol assertions.

### 7 Canonical `notGced` Probe Patterns

1. **Long-lived parent + repeated child create/dispose**: Create and dispose
   many children under one active parent (`TemporalZoneSession`, `Scope`,
   `StateEmitter`, `Observer`), checking `notGced == 0` and `maxGrowth: 0`.
   Archive lightweight summaries or use `Expando` caches instead of strong
   collections.
2. **Held post-disposal handle or summary**: Retain only the session, hold,
   observer, or lazy wrapper after `dispose()`/`close()`/`release()` and
   assert `notGced == 0` for the owning `Zone`, host, factory closures, staged
   state, and trace buffers.
3. **Overwrite and inactive branch switching**: Overwrite a binding or
   `attachSpec` on the same host, or switch branches (`Selective`), and assert
   the replaced monitor and inactive branch snapshots are GC'd.
4. **Exception and partial-detach teardown**: Inject a throw inside a multi-edge
   cleanup step (multi-parent signal detach, `disposeAllMonitors`,
   `allowDispose: false`, `bindContext` listener) and verify remaining cleanups
   still run and release references.
5. **Out-of-order multi-attach / detach**: Attach `A`, attach `B`, and detach
   `A` before `B` (non-LIFO) to catch closure-chaining retention; store taps in
   removable collections rather than chained wrapper closures.
6. **Late attach during or after disposal**: Attempt to attach taps, observers,
   or periodic timers while closing, disposed, or cancelled and verify zero
   dangling timers or subscriptions remain.
7. **Steady-state ring-buffer / cache eviction**: Pump steps beyond
   `maxTraceHistory` or cache capacity on a long-lived instance and assert
   evicted payloads across all channels are GC'd.

### 3 Dart VM `notGced` Testing Pitfalls

- **Async frame retention (`_SuspendState`)**: Never allocate, dispose, or
  inspect `weakRef.target` directly inside the `async` body awaiting
  `collectLeaks()` or `forceGc()`. Put allocation, disposal, and
  `bool isAlive(WeakReference<Object> r) => r.target != null` in separate
  synchronous helpers so compiler temporaries do not pin targets across `await`.
- **VM Service `ObjectIdRing` pinning**: `resolveRetainingPaths: true` calls
  `developer.Service.getObjectId`, which can keep inspected objects in the VM's
  `ObjectIdRing` across a subsequent `forceGc`. Use `resolveRetainingPaths: true`
  for diagnosis, and `resolveRetainingPaths: false` when asserting GC after a
  later cleanup step.
- **Concurrent `dart test` VM Service shutdown**: `VmServiceMemorySampler.close()`
  disables the shared VM Service web server if it enabled it, breaking sibling
  test isolates running in parallel. Default permanent CI leak regression
  suites to `autoConnectVmService: false` (`reachabilityBarrier` fallback) and
  reserve `VmServiceMemorySampler` for focused diagnosis or isolated suites.

## Pitfalls & Caveats

- **No `async` in `*.sync` actions**: `PbtAction.sync` and
  `WidgetPbtAction.sync` accept `void Function(H)` and drop returned `Future`s;
  use `PbtAction` or `WidgetPbtAction` for async callbacks or `tester.*` calls.
- **No shared state across trials**: Construct a fresh host or harness inside
  `create` / `setup` with zero shared mutable singletons so DDMin shrinking
  replays identically.
- **Enforce `requireTriggered`**: Always pass `requireTriggered` so guard bugs
  cannot produce misleading vacuous passes.
- **Scope opt-in monitoring cleanly**: `TemporalRegistry` activates automatically
  inside `temporalPropertyTest`, `widgetPropertyTest`, and `TemporalTestZone`,
  while defaulting to off outside them.
- **Isolate safety in `*Parallel` runners**: Keep generator factories top-level
  or `static` without capturing unsendable handles across `Isolate` boundaries.
