---
name: temporal-hunt
description: >-
  Run Ephyra-style pure-Dart inductive property-based testing paired with an
  immutable TemporalSpec oracle. Iteratively rewrite TemporalGenerator strategies
  using Dart VM line coverage, vacuous property diagnostics, and action guard
  statistics to uncover deep temporal bugs.
---

# Temporal Hunt (Inductive PBT Loop)

Use this workflow when hunting concurrency, lifecycle, or temporal-logic bugs
in a ViewModel or state machine guarded by a `TemporalSpec`.

## Hard Guardrails

- **Never weaken the oracle**: You **MUST NOT** edit `TemporalSpec`, remove
  properties, or alter production VM logic during a hunt iteration.
- **Only evolve the generator**: Limit edits during hill-climbing strictly to
  the paired `TemporalGenerator<VM>` file.
- **Triage every violation**: When a `TemporalPropertyFailure` fires, replay
  the saved JSON corpus file to confirm determinism before classifying it as a
  real VM bug versus a generator precondition error.

## Commands

Run a baseline or candidate generator with Dart VM line coverage:

```sh
dart run agents/scripts/temporal_hunt.dart run \
  --target examples/membership_episode_example/bin/hunt_episode.dart \
  --scope membership_episode_vm.dart \
  --coverage \
  --out agents/scratchpads/run_baseline.json \
  --corpus agents/scratchpads/corpus \
  --json -- --profile shallow --seed 42
```

Compare two runs to decide **keep** versus **revert**:

```sh
dart run agents/scripts/temporal_hunt.dart diff \
  agents/scratchpads/run_baseline.json \
  agents/scratchpads/run_candidate.json \
  --json
```

## Hill-Climbing Loop

1. **Read the oracle and SUT**: Inspect the VM's `TemporalSpec` and source
   branches to understand all safety, transition, past-time, and liveness rules.
2. **Run baseline**: Capture `codeCoverage`, `temporalCoverage`,
   `vacuousProperties`, `actionStats`, `classifications`, and `tags`.
3. **Form one concrete hypothesis** from the JSON telemetry:
   - High `guardBlocked` on an action -> adjust earlier actions or weights so
     the precondition becomes reachable.
   - Property listed in `vacuousProperties` -> synthesize inputs or external
     events that satisfy the property's antecedent/trigger.
   - `uncoveredHotspots` in `codeCoverage` -> target the unreached branch
     (e.g. increase `asyncErrorProbability` or interleave concurrent events).
4. **Rewrite the generator** (`TemporalGenerator<VM>`) and re-run with the same
   seed budget.
5. **Evaluate with `diff`**:
   - If `improved == true`: keep the generator change and update baseline.
   - If `improved == false`: revert the generator change and pick a new
     hypothesis.
6. **Handle violations**:
   - Inspect the saved corpus JSON (`savedCounterexamplePath`).
   - Replay via `replayCounterexample(generator, record)`.
   - Promote confirmed bugs into a permanent `dart test` regression test.

## Memory Leak & Retention Hunting

`TemporalSpec` verifies behavioral disposal (`notDisposed`, timers canceled),
whereas `DisposalLeakTracker` (`notGced` + `RetainingPath`) and
`memoryRetentionPropertyTest` (`maxGrowth: 0`) verify post-disposal heap
reachability.

- **7 probe patterns**: (1) long-lived parent + repeated child create/dispose,
  (2) held post-disposal handle (`Zone`/host/factory closures), (3) key
  overwrite & inactive branch switching, (4) exception/partial-detach teardown,
  (5) out-of-order non-LIFO detach, (6) late attach during/after disposal,
  (7) steady-state ring-buffer/cache eviction.
- **3 Dart VM test pitfalls**: keep allocate/dispose/`weakRef.target` checks
  in synchronous helpers outside `await` frames, avoid `resolveRetainingPaths: true`
  before a second `forceGc` (`ObjectIdRing` pinning), and use
  `autoConnectVmService: false` in concurrent `dart test` suites so sibling
  isolates do not race on VM Service web server shutdown.

For CLI flags (`temporal_hunt`) and full leak-hunting examples, see
[temporal-prop-hunt](../../packages/temporal_prop/skills/temporal-prop-hunt/SKILL.md).
