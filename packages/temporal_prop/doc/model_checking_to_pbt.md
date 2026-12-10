# From Model Checking to Live Stateful PBT

`temporal_prop` connects abstract TLA+-style state-space exploration and live async Dart fuzzing through one shared specification.
Read [spec_model_pbt_bridge.dart](../example/spec_model_pbt_bridge.dart) alongside this guide.

## Step 1: Write One `TemporalSpec`

Express safety invariants, transition laws, past-time rules, and liveness obligations in an immutable `TemporalSpec`:

- `TemporalSpec.invariant`: condition that holds at initialization and after every transition.
- `TemporalSpec.transition`: two-state relation over `(prev, next, snapshot)`.
- `TemporalSpec.always`: past-time LTL rules using `t.once(...)`, `t.historically(...)`, `t.previously(...)`, and `t.since(...)`.
- `TemporalSpec.leadsTo` / `TemporalSpec.eventually`: liveness obligations (`trigger ~> target`).

## Step 2: Model-Check with `ModelChecker.verifySuite`

Lift the spec onto a finite `TemporalModel<S>` via `.withSpec(spec, project: ...)` and run a Pass / Negative-control / Witness suite:

1. **Positive conformance (`ModelScenario.pass`)**: confirm all states and transitions satisfy the spec, and verify liveness under `WF` or `SF` fairness.
2. **Negative controls (`ModelScenario.negative`)**: intentionally remove one guard or reorder cleanup actions, and assert the checker finds the expected violation (`ModelExpectation.violatesInvariant(...)`).
3. **Reachability (`ModelScenario.witness`)**: confirm critical states are reachable (`ModelWitness`) and not blocked by over-strict guards.

Declare terminal completion states with `isTerminalState` so `checkDeadlock` flags only unintended stalls.
Keep abstract bounds small (`maxStates`, finite counters, or `stateConstraint`) so BFS completes in milliseconds.

## Step 3: Bridge to Live Dart Code

Bind the abstract `TemporalModel<M>` to the concrete implementation `[VM]` using `TemporalRefinement<VM, M>`:

1. Supply `abstractOf: (vm) => ...` as a pure projection from live state to model state `M`.
2. Map each `ModelAction` name to a concrete `PbtAction<VM>`.
3. Run `runRefinementCheck(refinement)` to assert every concrete transition stays within the abstract relation.
4. Generate a BFS-seeded test runner with `refinement.toGenerator(useBfsPrefixes: true, ...)` so trials start deep inside reachable protocol states.

## Step 4: Hunt and Promote Counterexamples

Run `temporal_hunt` against a `TemporalGenerator<VM>` target to maximize Dart VM line coverage and eliminate vacuous properties:

```sh
dart run temporal_prop:temporal_hunt run \
  --target path/to/hunt_target.dart \
  --coverage \
  --out run.json \
  --corpus corpus_dir \
  --json
dart run temporal_prop:temporal_hunt diff before.json after.json --json
```

When a failure produces a `TemporalCounterexampleRecord` JSON file, deserialize it with `TemporalCounterexampleRecord.fromJsonString(...)` and replay it inside a permanent `dart test` regression test via `replayCounterexample(generator, record)`.
