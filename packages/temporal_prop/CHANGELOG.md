# Changelog

## 0.1.4

- Fixed a regression in `0.1.3` where `executeRecordedPbtStep` skipped awaiting `AsyncFuzzController.completeAt` on `RecordedCompletePendingStep` and omitted the per-step microtask turn needed by detached `unawaited(...)` PBT actions before `drainAll()`.

## 0.1.3

- Updated `temporal_prop_core` dependency constraint to `^0.1.2` (picking up post-disposal `TemporalZoneSession` / `TemporalMonitor` retention and late-attach fixes).
- Expanded bundled `temporal-prop-hunt` Agent Skill with 7 canonical `notGced` memory leak hunting probe patterns and 3 Dart VM GC testing pitfalls (`_SuspendState` async frame pinning, VM Service `ObjectIdRing` retention, and concurrent `dart test` web server shutdown).
- Added end-to-end `temporal_prop_core` `DisposalLeakTracker` and `memoryRetentionPropertyTest` regression coverage (`test/temporal_prop_core_leak_hunt_test.dart`).
- Added `@pragma('vm:prefer-inline')` / `@pragma('vm:never-inline')` hot/cold splits and zero-allocation synchronous fast paths in `ModelChecker._explore` and `executeRecordedPbtStep`.

## 0.1.2

- Extracted zero-dependency `temporal_prop_core` (`^0.1.0`) for pure contracts (`contract.dart`) and `assert`-guarded monitoring (`temporal_prop` re-exports `contract.dart`, `formula.dart`, `trace.dart`, `runtime.dart` with full backward compatibility).
- Added RSS (`RssMemorySampler`), Dart VM Service (`VmServiceMemorySampler`), and composite (`CompositeMemorySampler`) memory profiling, `BenchmarkCase.metricBudgets`, `BenchmarkDiff` memory regression thresholds, and shrinkable retention PBT (`runMemoryRetentionCheck`, `memoryRetentionPropertyTest`, `replayMemoryRetentionCounterexample`).
- Added `DisposalLeakTracker` (`notDisposed` / `notGced` via `WeakReference` + `Finalizer` + `forceGc` with `reachabilityBarrier` fallback) and VM Service `RetainingPath` resolution (`getRetainingPath`, `getRetainingPathForWeakRef`).
- Added state-space bug and memory leak hunting scenario guide (`doc/bug_and_leak_hunting_scenarios.md`) and `example/memory_benchmark_and_retention.dart`.

## 0.1.1

- Added `BenchmarkRunner`, `BenchmarkCase` (`sync`, `async`, `withSetup`, `withInput`, `custom` with pure-sync and fast-path `FutureOr` timing loops), `BenchmarkCaseResult`, `BenchmarkSampleStats`, `BenchmarkSuiteReport`, `BenchmarkSuiteFailure` (`AssertionError`), `BenchmarkDiff`, and `benchmarks.csv` / `report.md` artifact bundle support.

## 0.1.0

- Initial public release of `temporal_prop`.
- Added zero-dependency `TemporalSpec` algebra (atomic constructors `invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`, `property`, composition `+`/`all`/`without`/`where`/`overriddenBy`, and contravariant/scoping combinators `contramap*`, `prefixed`, `when`, `whenExpr`) and past-time LTL runtime monitor (`TemporalMonitor`, `TemporalTestZone`, `assert`-guarded `TemporalRegistry`).
- Added Rose-tree `Gen<T>` generators (including built-in app-domain `dateTime`, `duration`, `bigInt`, `identifier`, `slug`, `uuid`, `email`, `uri`, `jsonValue`, and `jsonObject` factories), `forAll` / `forAllAsync` stateless property testing, and `TemporalGenerator` (with `withInitialState` / `temporalPropertyTestWithInitialState`), DDMin + Rose-tree joint shrinking, and JSON counterexample replay.
- Added explicit-state BFS and Tarjan-SCC `ModelChecker` (`WF`/`SF`, `CONSTRAINT`, `VIEW`, `SYMMETRY`, `DEADLOCK`), `ModelScenario` suites, and `verifySuiteParallel` / `forAllParallel` multi-isolate execution.
- Added `TemporalSpecBridge` (`withSpec`, `verifyWithSpec`) and `TemporalRefinement` (`runRefinementCheck`, `toGenerator`), plus Tier 1/Tier 2 pure-Dart reference models and `temporal_hunt` CLI.
- Added runnable examples (`example/`), practical usage/benchmarking guides (`doc/`), and Dart `package:skills` Agent Skills (`skills/temporal-prop-hunt`, `skills/temporal-prop-modeling`).
- Extended `RouteLifecyclePhase` (`popping`, `isExiting`), `WidgetLifecycleSnapshot` (`activeModalCount`, `pendingPostFrameCallbacks`, `postFrameFiredAfterDispose`), and `AsyncFuzzController(flush: ...)` for `FakeAsync` Flutter widget PBT integration.
- Added `--flutter` mode with pure-Dart LCOV parsing to `temporal_hunt` and standardized `TemporalArtifactBundle` outputs (`manifest.json` schema v1 with `running`-first recording, `incomplete`/`failed` finalization, toolchain provenance, and optional `sourceHashes` / `--source-hash` / `--source-hashes-file`, `report.json`, `report.md`, `properties.csv` / `scenarios.csv`, `transitions.csv`, `counterexample.json`, and `screenshots/*.png`) across `temporal_hunt`, `temporalPropertyTest`, `temporalPropertyTestWithInitialState`, `ModelChecker.verify` / `verifySuite`, and parallel runners, defaulting under gitignored `build/temporal_prop/`.
- Added `TemporalRegistry.enabled` (defaulting to `false` outside `TemporalTestZone` / PBT runners, configurable via `TemporalRegistry.enabled = true` or `--dart-define=TEMPORAL_PROP_ENABLED=true`) for explicit opt-in monitoring in debug apps.
