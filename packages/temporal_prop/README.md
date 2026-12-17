# temporal_prop — TLA+-style model checking, stateful PBT, and runtime monitoring in zero-dep Dart

`temporal_prop` unifies explicit-state model checking (BFS safety, Tarjan SCC
liveness under weak/strong fairness, differential-tested against TLC), stateful
property-based testing with 3-axis shrinking, and `assert`-guarded runtime
temporal monitoring in pure Dart with zero external dependencies. Its
`temporal_hunt` workflow keeps `TemporalSpec` locked as an immutable oracle so
developers or AI coding agents evolve generators from coverage and vacuity
telemetry without weakening assertions.

## What Is It?

### Temporal formal verification

Unit tests check one input at one point in time. Many hard Dart and Flutter bugs
depend on **order over time**: closing a `StreamController` before canceling its
`StreamSubscription`, applying a stale native callback after a newer request, or
calling `setState` after `dispose`.

Temporal formal verification lets you write those ordering rules once—such as
*"never emit after `close()`"* or *"every closed controller eventually
disposes"*—and exhaustively explore **every reachable state sequence** (like
TLA+, directly in Dart). It either proves the rule holds across all paths or
prints the shortest failing sequence.

### Property-based testing (PBT)

Instead of hand-writing a few fixed examples, property-based testing generates
hundreds of randomized inputs, initial states, and concurrent action sequences
against your live Dart code. When an invariant breaks, the engine automatically
**shrinks** the failure to the smallest reproducer (for example,
`6 -> 2 steps: Emit(a) -> Dispose`).

#### Agent-driven property testing

Random generators often stall on guards or miss deep branches. Inspired by
[Ephyra](https://github.com/datadog-labs/ephyra), **agent-driven PBT
(`temporal_hunt`)** keeps your `TemporalSpec` rules locked as an immutable
oracle while a developer or AI coding agent iteratively improves the generator
using Dart VM line coverage, vacuous-property diagnostics, and blocked-guard
stats—reaching deep edge cases systematically without weakening your tests.

## Features

- **TLA+-style model checking in native Dart (no JVM required).** Explore finite
  state graphs with BFS safety, deadlock detection, Tarjan SCC liveness under
  weak (`WF`) and strong (`SF`) fairness, state/action constraints, symmetry
  reduction, and `ModelScenario` pass/negative/witness matrices—differential-tested
  against TLC.
- **Property-based testing with hill-climbing optimization for AI agents.**
  Sample primitives, collections, and app-domain types (`DateTime`, `Duration`,
  `BigInt`, `Uri`, `UUID`, `email`, `slug`, `JSON`) with integrated Rose-tree
  shrinking. Minimize stateful failures jointly across initial state
  (`TemporalGenerator.withInitialState`), action sequences (DDMin), and payloads
  (`PbtAction.withInput`), then drive coverage- and vacuity-guided
  hill-climbing via the `temporal_hunt` CLI.
- **Batteries included: Dart & Flutter native temporal models.** Compose
  reusable abstract models for the Dart async event loop, streams, mediation
  channels, network cache/retry, media playback sessions, and Flutter widget
  lifecycles (`temporal_prop_flutter`).
- **One algebraic spec for runtime, PBT, and model checking.** Compose immutable
  `TemporalSpec` rules (`+`, `contramap`, `prefixed`, `when`, `overriddenBy`)
  that enforce invariants inside `assert` and
  lift onto `TemporalModel` via `withSpec` and `TemporalRefinement`.
- **Zero runtime dependencies & split runtime core (`temporal_prop_core`).**
  Use [`temporal_prop_core`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/temporal_prop_core)
  in library/app `dependencies:` for pure contracts (`contract.dart`) and
  `assert`-guarded monitoring without harnesses, then add `temporal_prop` in
  `dev_dependencies:` for deterministic JSON counterexample replay and
  multi-isolate runners (`verifySuiteParallel`, `forAllParallel`,
  `runTemporalGeneratorParallel`).

## Quickstart

Add `temporal_prop` to `dev_dependencies:`—production `lib/` code needs no
imports:

```yaml
dev_dependencies:
  temporal_prop: ^0.1.4
```

### 1. Define a temporal spec in `test/`

```dart
// test/stream_session_test.dart
import 'dart:async';
import 'package:temporal_prop/temporal_prop.dart';

typedef StreamSessionState = ({
  bool subscribed,
  bool controllerClosed,
  bool disposed,
});
typedef StreamSessionSpec =
    TemporalSpec<StreamSessionState, void, String, void, void>;

final streamSessionSpec = TemporalSpec.all([
  StreamSessionSpec.invariant(
    'CancelSubscriptionBeforeClose',
    holds: (s) => !s.state!.controllerClosed || !s.state!.subscribed,
  ),
  StreamSessionSpec.invariant(
    'NoLeakedSubscriptionOnDispose',
    holds: (s) =>
        !s.state!.disposed ||
        (!s.state!.subscribed && s.state!.controllerClosed),
  ),
  StreamSessionSpec.always(
    'NoEmitAfterClose',
    (t) => t
        .once((s) => s.state!.controllerClosed)
        .implies(t.prop((s) => s.event != 'Emit')),
  ),
  StreamSessionSpec.leadsTo(
    'CloseEventuallyDisposes',
    trigger: (s) => s.state!.controllerClosed,
    target: (s) => s.state!.disposed,
  ),
]);
```

### 2. Model-check in `test/` (custom spec + built-in `StreamResourceModel`)

```dart
final suite = const ModelChecker().verifySuite<StreamSessionState>(
  'StreamDisposeOrdering',
  [
    ModelScenario.pass(
      name: 'OrderedDispose',
      buildModel: () => buildStreamModel(allowCloseWhileSubscribed: false),
    ),
    ModelScenario.negative(
      name: 'CloseBeforeCancelBug',
      buildModel: () => buildStreamModel(allowCloseWhileSubscribed: true),
      expectation: ModelExpectation.violatesInvariant(
        'CancelSubscriptionBeforeClose',
      ),
    ),
  ],
)..assertAllMatched();

// Or verify directly against the built-in Tier 1 Dart Stream model:
final builtIn = ComposedSystem.compose(
  name: 'StreamLifecycle',
  modules: [StreamResourceModel(profile: StreamProfile.bufferedPause)],
);
final builtInResult = const ModelChecker().verify(builtIn);
assert(builtInResult.passed);
```

### 3. Fuzz live async code in `test/` and hill-climb with `temporal_hunt`

Wrap your plain Dart object inside `test/` with a monitor created from
`streamSessionSpec.createMonitor()..onCreate(initialState: ...)` and call
`monitor.onStateChange(...)` on transitions, then drive it with
`temporalPropertyTest`:

```dart
final report = await temporalPropertyTest<StreamSessionHarness>(
  create: (_, _) => StreamSessionHarness(streamSessionSpec),
  actions: [
    PbtAction.sync('Subscribe', (h) => h.subscribe()),
    PbtAction.withInput<StreamSessionHarness, String>(
      name: 'Emit',
      input: Gen.slug(),
      guard: (h) => !h.controllerClosed && !h.disposed,
      run: (h, payload, ctx) {
        unawaited(
          ctx.fuzz.schedule<void>('emit:$payload', () {}).then((_) {
            h.emit(payload);
          }),
        );
      },
    ),
    PbtAction.sync('CancelSubscription', (h) => h.cancelSubscription()),
    PbtAction.sync('Dispose', (h) => h.closeAndDispose()),
  ],
  dispose: (h) => h.dispose(),
  requireTriggered: const [
    'CancelSubscriptionBeforeClose',
    'NoLeakedSubscriptionOnDispose',
    'NoEmitAfterClose',
    'CloseEventuallyDisposes',
  ],
);
```

Run `temporal_hunt` to maximize line coverage, clear vacuous properties, and
emit standard gitignored artifact bundles under `build/temporal_prop/`
(`manifest.json`, `report.json`, `report.md`, `properties.csv` /
`scenarios.csv`, optional `counterexample.json`, or pass `--flutter` to drive
`flutter test --coverage` with LCOV parsing). Programmatic runners
(`temporalPropertyTest`, `temporalPropertyTestWithInitialState`,
`runTemporalGenerator`, `ModelChecker.verify`, `verifySuite`, and their
`*Parallel` variants) accept `artifactDir: temporalArtifactPathFor(...)` to
emit the same bundle directly from `dart test`:

```sh
dart run temporal_prop:temporal_hunt run \
  --target path/to/hunt_target.dart \
  --coverage \
  --json
dart run temporal_prop:temporal_hunt diff \
  build/temporal_prop/before/report.json \
  build/temporal_prop/after/report.json
```

See [example/stream_and_async_races.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/stream_and_async_races.dart)
for the complete runnable Stream dispose-ordering script covering pass/negative
model checking, built-in `DartAsyncModel` + `StreamResourceModel`, and shrunk async PBT failures.

### Sample output

Running `dart run packages/temporal_prop/example/stream_and_async_races.dart`
produces the shortest model-checker counterexample and shrunk live async PBT
race trace:

```text
[ModelSuite] StreamDisposeOrdering :: ALL MATCHED (2/2, states=7, transitions=10)
  [OK] OrderedDispose (expected pass(allowTruncated=false, allowConstrained=false)) -> [ModelCheck] PASSED :: StreamDisposeOrdered (states=4, transitions=5, maxDepth=2)
  [OK] CloseBeforeCancelBug (expected violates(CancelSubscriptionBeforeClose (Invariant))) -> [ModelCheck] VIOLATED :: StreamCloseBeforeCancelBug :: CancelSubscriptionBeforeClose (Invariant)
  Reason: Action "CloseController" reached a state that violates always(CancelSubscriptionBeforeClose)
  Explored: states=3, transitions=5, maxDepth=2
  Counterexample (3 states):
    # 0 [<Init>] (controllerClosed: false, disposed: false, subscribed: false)
    # 1 [Subscribe] (controllerClosed: false, disposed: false, subscribed: true)
    # 2 [CloseController] (controllerClosed: true, disposed: false, subscribed: true)
...
[TemporalPBT] PASSED: 40 runs, 106 total steps (seed=2026)
  Property Coverage:
    - NoEmitAfterClose (Always): evals=217, triggers=120, resolutions=0, violations=0
    - CloseEventuallyDisposes (LeadsTo): evals=217, triggers=120, resolutions=120, violations=0
  Action Stats:
    - Subscribe: executed=21, guardBlocked=62, attempts=123
    - CancelSubscription: executed=8, guardBlocked=98, attempts=123
Caught & shrank NoEmitAfterClose: 3 -> 2 steps
Minimized race trace: Emit(a) -> Dispose
```

Memory-retention hunting (`example/memory_benchmark_and_retention.dart`)
similarly shrinks leaking action sequences with DDMin:

```text
MemoryRetention(retainedEntries) failed: retainedEntries grew by 3entries over 3 cycle(s) (maxGrowth=0entries)
  baseline=1entries readings=[2, 3, 4]entries growth=3entries (1.00/cycle)
  seed=2026 run=#3 steps=11->2 (shrinkAttempts=9)
    1. open
    2. abortLeaking
```

### Optional: Library contracts and opt-in runtime monitoring (`temporal_prop_core`)

If you publish a library and want consumers to wire black-box tests without
writing a custom wrapper, depend only on `temporal_prop_core` in `lib/` and keep
`temporal_prop` in `dev_dependencies:`:

```yaml
dependencies:
  temporal_prop_core: ^0.1.2 # Pure contracts + assert-only runtime monitor

dev_dependencies:
  temporal_prop: ^0.1.4      # ModelChecker, PBT, leak tracker, temporal_hunt CLI
```

```dart
// lib/stream_session.dart
import 'package:temporal_prop_core/temporal_prop_core.dart';

final class StreamSessionHost
    with TemporalHostMixin<StreamSessionState, void, String, void, void> {
  StreamSessionHost() {
    initTemporalMonitor(initialState: state);
  }

  @override
  StreamSessionSpec get temporalSpec => streamSessionSpec;

  void emit(String payload) {
    recordTemporal((m) => m.onStateChange(state, event: 'Emit'));
  }

  void dispose() {
    disposeTemporalMonitor();
  }
}
```

Runtime monitoring via `TemporalRegistry` and `TemporalHostMixin` defaults to
`false` in debug apps, activates automatically inside `TemporalTestZone`,
`temporalPropertyTest`, and `widgetPropertyTest`, and compiles out of release
AOT builds. To enable runtime checks outside a test zone, set
`TemporalRegistry.enabled = true` or pass
`--dart-define=TEMPORAL_PROP_ENABLED=true`.

## Examples

| File | Description |
|---|---|
| [example.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/example.dart) | Basic quickstart: algebraic `TemporalSpec` composition, `assert`-only `TemporalRegistry`, and stateless `forAll` shrinking |
| [stream_and_async_races.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/stream_and_async_races.dart) | Stream dispose-ordering verification (`verifySuite`), composed `DartAsyncModel` + `StreamResourceModel`, and async stateful PBT with shrinking |
| [spec_model_pbt_bridge.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/spec_model_pbt_bridge.dart) | Unified `TemporalModel.withSpec`, `TemporalRefinement`, `extractShortestPrefixes`, and JSON counterexample replay |
| [pigeon_and_channel_boundary.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/pigeon_and_channel_boundary.dart) | Pigeon / `MethodChannel` stale generation and reordered callback verification with `MediationChannelModel` |
| [generators_and_initial_state.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/generators_and_initial_state.dart) | Built-in `Gen` factories (`enumValue`, `dateTime`, `duration`, `uuid`, `email`, `uri`, `jsonObject`) and 3-axis `withInitialState` shrinking |
| [benchmark_with_gen.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/benchmark_with_gen.dart) | Deterministic `forAll` complexity gate plus `Gen`-seeded `Stopwatch` microbenchmark |
| [memory_benchmark_and_retention.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/memory_benchmark_and_retention.dart) | `RssMemorySampler` / `VmServiceMemorySampler` benchmarks, DDMin retention shrinking, and `DisposalLeakTracker` (`notDisposed` / `notGced` + `RetainingPath`) |

## Documentation

- [When to Use `temporal_prop`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/when_to_use.md) — async races, cross-boundary channels, teardown order, and Flutter phase verification
- [Contracts, AOT Tree-Shaking, and Test Conventions](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/contracts_and_treeshaking.md) — embedding `temporal_prop_core` contracts in `lib/`, preserving zero-cost AOT stripping, and structuring `test/` specs
- [From Model Checking to Live Stateful PBT](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/model_checking_to_pbt.md) — bridging `TemporalSpec`, `ModelChecker`, `TemporalRefinement`, and `temporal_hunt`
- [Bug and Memory Leak Hunting Scenarios](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/bug_and_leak_hunting_scenarios.md) — end-to-end recipes for async race exploration, DDMin retention shrinking, and `DisposalLeakTracker` (`notDisposed` / `notGced` + `RetainingPath`)
- [Benchmarking and Complexity Verification](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/benchmarking.md) — flaky-free operation bounds, `BenchmarkCase.withInput` / `withSetup`, `BenchmarkRunner`, and `BenchmarkDiff` comparisons
- [Temporal Architecture Spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/temporal/architecture/spec.md) — formal contracts, module boundaries, and verification methodology

## Agent Skills

`temporal_prop` ships Agent Skills under `skills/` following the Dart
`package:skills` convention:

- [`temporal-prop-hunt`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/skills/temporal-prop-hunt/SKILL.md) — Ephyra-style `temporal_hunt` hill-climbing and corpus replay workflow
- [`temporal-prop-modeling`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/skills/temporal-prop-modeling/SKILL.md) — `TemporalSpec`, `ModelChecker` suites, composed stdlib models, and `TemporalRefinement`
- [`temporal-prop-contracts`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/skills/temporal-prop-contracts/SKILL.md) — `temporal_prop_core` embedding, release AOT tree-shaking rules, and test-side contract conventions

Install bundled skills into your workspace with:

```sh
dart run skills@ get
```

## Inspiration & Prior Art

`temporal_prop` combines ideas from established verification and testing tools
into one zero-dependency Dart/Flutter workflow:

- **[TLA+ / TLC](https://lamport.azurewebsites.net/tla/tla.html)** — explicit-state
  safety, deadlock, and fairness-constrained liveness semantics (`WF`/`SF`),
  used as the differential-testing reference for `ModelChecker`.
- **[QuickCheck](https://hackage.haskell.org/package/QuickCheck) &
  [Hypothesis](https://hypothesis.readthedocs.io/)** — property-based testing
  with integrated shrinking and stateful transition testing.
- **[Ephyra](https://github.com/datadog-labs/ephyra)** (*Ephyra: A
  Property-Based Testing Framework for the LLM Era*,
  [arXiv:2611.23282](https://arxiv.org/abs/2611.23282)) — inductive
  generator hill-climbing driven by coverage and observability feedback
  (`temporal_hunt`), paired here with an immutable `TemporalSpec` oracle.
- **[Stateright](https://github.com/stateright/stateright) &
  [Quint](https://github.com/informalsystems/quint)** — bringing model checking
  into everyday programming ecosystems rather than separate proof toolchains.
