---
name: temporal-prop-hunt
description: >-
  Run Ephyra-style inductive property-based testing with the temporal_prop
  package. Use when tuning TemporalGenerator strategies, clearing vacuous
  properties, improving Dart VM line coverage with temporal_hunt, or replaying
  shrunk JSON counterexamples.
---

# Temporal Hunt (`temporal_prop`)

Use this workflow to uncover async races, lifecycle ordering bugs, and edge
cases in a Dart ViewModel or state machine guarded by a `TemporalSpec`.

## Guardrails

- **Never weaken the oracle**: Do not edit `TemporalSpec` rules, delete
  properties, or hide real bugs in production VM code during a hunt loop.
- **Evolve only the generator**: Modify `TemporalGenerator<VM>` weights,
  actions, initial-state generators (`TemporalGenerator.withInitialState`), or
  interleaving settings between runs.
- **Replay before triaging**: When a violation occurs, replay the saved JSON
  corpus (`replayCounterexample`) to confirm determinism before classifying it
  as a production bug vs. a generator precondition issue.

## CLI Workflow

Run a pure-Dart target printing `TemporalGeneratorRunResult.toJsonString()`, or
add `--flutter` for a `flutter_test` suite printing
`WidgetPropertyRunResult.formatHuntOutput()` (by default, `temporal_hunt run`
writes an initial `status: running` `manifest.json` first, finalizes
`manifest.json` as `incomplete` or `failed` on timeout/crash, accepts optional
`--source-hash <path=hash>` / `--source-hashes-file <path.json>`, and emits
`report.json`, `report.md`, CSVs, and optional `counterexample.json` /
`screenshots/*.png` under gitignored `build/temporal_prop/<target>` unless
`--out-dir` or `--no-artifacts` is set):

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
     or external callbacks that satisfy the property antecedent/trigger.
   - `uncoveredHotspots` -> adjust `AsyncInterleavingMode` (`concurrent` /
     `mixed`), `asyncErrorProbability`, or error-path generators.
4. **Update the generator** and re-run with the same seed and step budget.
5. **Diff and decide**: Keep changes when `temporal_hunt diff` improves line
   coverage or resolves vacuous properties; otherwise revert.
6. **Promote regressions**: Convert confirmed JSON counterexamples
   (`savedCounterexamplePath`) into `dart test` cases using
   `TemporalCounterexampleRecord.fromJsonString` and `replayCounterexample`.
