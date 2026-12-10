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

### 1. Define and compose `TemporalSpec` values for runtime monitors and model checking

```dart
import 'package:temporal_prop/temporal_prop.dart';

typedef JobState = ({bool busy, int completed});
typedef JobSpec = TemporalSpec<JobState, void, String, void, void>;

final jobSpec = TemporalSpec.all([
  JobSpec.invariant(
    'CompletedNonNegative',
    holds: (s) => s.state!.completed >= 0,
  ),
  JobSpec.transition(
    'MonotonicCompleted',
    (prev, next, _) => next.completed >= prev.completed,
  ),
  JobSpec.leadsTo(
    'BusyAlwaysSettles',
    trigger: (s) => s.state?.busy ?? false,
    target: (s) => !(s.state?.busy ?? true),
  ),
], debugLabel: 'JobSpec');

// Lift sub-specs onto parent states with contravariant projection, prefixes, and guards.
final appJobSpec = jobSpec
    .contramapState<({bool mounted, JobState job})>((app) => app.job)
    .prefixed('job.')
    .when((s) => s.state?.mounted ?? false, label: 'mounted');
```

### 2. Run stateless and stateful property tests

```dart
import 'package:temporal_prop/temporal_prop.dart';

void runStatelessLaws() {
  forAll(
    Gen.combine2(Gen.integer(min: -20, max: 20), Gen.integer(min: -20, max: 20)),
    (pair) {
      final (a, b) = pair;
      if (a + b != b + a) {
        throw StateError('Addition must commute.');
      }
    },
    runs: 200,
  );
}
```

See [example/example.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/example.dart)
for a complete runnable script covering stateless `forAll`, stateful
`temporalPropertyTest`, and `ModelChecker.verifyWithSpec`.

### 3. Run the `temporal_hunt` CLI

```sh
dart run temporal_prop:temporal_hunt run \
  --target path/to/hunt_target.dart \
  --coverage \
  --out run.json \
  --json
dart run temporal_prop:temporal_hunt diff before.json after.json
```

## Entry points

| Library | Exports |
|---|---|
| `package:temporal_prop/temporal_prop.dart` | Core spec, monitor, PBT, model checker, parallel, stdlib, and bridge APIs |
| `package:temporal_prop/gen.dart` | Rose-tree `ShrinkTree` and `Gen<T>` combinators (primitives, collections, and app-domain generators) |
| `package:temporal_prop/pbt.dart` | `forAll`, `forAllAsync`, `TemporalGenerator`, `temporalPropertyTest`, `TemporalPbtDiff` |
| `package:temporal_prop/model_checker.dart` | `TemporalModel`, `ModelChecker`, `ModelScenario`, `ModelSuiteReport` |
| `package:temporal_prop/bridge.dart` | `TemporalSpecBridge`, `TemporalRefinement`, `runRefinementCheck` |
| `package:temporal_prop/parallel.dart` | `verifySuiteParallel`, `forAllParallel`, `runTemporalGeneratorParallel` |
| `package:temporal_prop/stdlib.dart` | Tier 1 pure-Dart and Flutter abstract models plus `ComposedSystem` |
| `package:temporal_prop/packs.dart` | Tier 2 protocol packs (`NetworkCacheRetryModel`, `MediaPlaybackSessionModel`) |
| `package:temporal_prop/tooling.dart` | JSON and Mermaid spec inspection helpers |

## Examples

| File | Description |
|---|---|
| [example.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/example/example.dart) | Stateless laws, stateful `temporalPropertyTest`, and `verifyWithSpec` demo |

## Documentation

Read the
[temporal architecture spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/temporal/architecture/spec.md)
for contracts, module boundaries, and verification methodology.
