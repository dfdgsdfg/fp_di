# temporal_prop — Temporal specs, PBT, and model checking for Dart

`temporal_prop` unifies runtime temporal logic monitoring, property-based testing
with shrinking, and explicit-state model checking in pure Dart with zero
external dependencies. Debug monitors attach inside `assert` blocks, so release
AOT builds remove monitor overhead.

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
  that enforce invariants inside `assert` (zero-cost in release AOT builds) and
  lift onto `TemporalModel` via `withSpec` and `TemporalRefinement`.
- **Zero runtime dependencies & multi-isolate parallelism.** Pure Dart
  (`dependencies: {}`) with deterministic JSON counterexample replay and
  multi-isolate runners (`verifySuiteParallel`, `forAllParallel`,
  `runTemporalGeneratorParallel`).

## Quickstart

### 1. Specify stream dispose ordering

```dart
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

### 2. Model-check in native Dart (custom spec + built-in `StreamResourceModel`)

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

### 3. Fuzz live async streams and hill-climb with `temporal_hunt`

```dart
final report = await temporalPropertyTest<StreamSessionHost>(
  create: (_, _) => StreamSessionHost(streamSessionSpec),
  actions: [
    PbtAction.sync('Subscribe', (h) => h.subscribe()),
    PbtAction.withInput<StreamSessionHost, String>(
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

Run `temporal_hunt` to maximize line coverage and clear vacuous properties:

```sh
dart run temporal_prop:temporal_hunt run \
  --target path/to/hunt_target.dart \
  --coverage \
  --out run.json \
  --json
dart run temporal_prop:temporal_hunt diff before.json after.json
```

See [example/example.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/example.dart)
for the complete runnable Stream dispose-ordering script covering pass/negative
model checking, built-in `StreamResourceModel`, and shrunk async PBT failures.

## Examples

| File | Description |
|---|---|
| [example.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/example.dart) | Stream dispose-ordering verification (`TemporalSpec`, `ModelChecker` pass/negative suite + `StreamResourceModel`, and async stateful PBT with shrinking) |
| [basic_temporal_and_pbt.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/basic_temporal_and_pbt.dart) | Algebraic `TemporalSpec` composition, `assert`-only `TemporalRegistry`, and stateless `forAll` shrinking |
| [stream_and_async_races.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/stream_and_async_races.dart) | Composed `DartAsyncModel` + `StreamResourceModel` check and concurrent async race detection |
| [spec_model_pbt_bridge.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/spec_model_pbt_bridge.dart) | Unified `TemporalModel.withSpec`, `TemporalRefinement`, `extractShortestPrefixes`, and JSON counterexample replay |
| [pigeon_and_channel_boundary.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/pigeon_and_channel_boundary.dart) | Pigeon / `MethodChannel` stale generation and reordered callback verification with `MediationChannelModel` |
| [generators_and_initial_state.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/generators_and_initial_state.dart) | Built-in `Gen` factories (`enumValue`, `dateTime`, `duration`, `uuid`, `email`, `uri`, `jsonObject`) and 3-axis `withInitialState` shrinking |
| [benchmark_with_gen.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/benchmark_with_gen.dart) | Deterministic `forAll` complexity gate plus `Gen`-seeded `Stopwatch` microbenchmark |

## Documentation

- [When to Use `temporal_prop`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/when_to_use.md) — async races, cross-boundary channels, teardown order, and Flutter phase verification
- [From Model Checking to Live Stateful PBT](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/model_checking_to_pbt.md) — bridging `TemporalSpec`, `ModelChecker`, `TemporalRefinement`, and `temporal_hunt`
- [Benchmarking and Complexity Verification](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/benchmarking.md) — flaky-free operation bounds and seeded `Stopwatch` benchmarks
- [Temporal Architecture Spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/temporal/architecture/spec.md) — formal contracts, module boundaries, and verification methodology

## Agent Skills

`temporal_prop` ships Agent Skills under `skills/` following the Dart
`package:skills` convention:

- [`temporal-prop-hunt`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/skills/temporal-prop-hunt/SKILL.md) — Ephyra-style `temporal_hunt` hill-climbing and corpus replay workflow
- [`temporal-prop-modeling`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/skills/temporal-prop-modeling/SKILL.md) — `TemporalSpec`, `ModelChecker` suites, composed stdlib models, and `TemporalRefinement`

Install bundled skills into your workspace with:

```sh
dart run skills@ get
```
