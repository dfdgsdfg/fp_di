---
type: spec
title: "Model Checking, Composable Stdlib, and Stateful PBT Spec"
description: "Design of ModelChecker (BFS + Tarjan SCC WF/SF fairness), ComposedSystem stdlib environment modules, and stateful PBT with AsyncFuzzController and DDMin shrinking."
tags: [verification, model-checker, stdlib, pbt, fairness]
---

# Model Checking, Composable Stdlib, and Stateful PBT Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The verification checker complements online runtime monitoring
([Runtime monitor](../monitor/spec.md)) with two systematic
exploration engines built on the same Quint-style formula AST: a pure Dart
explicit-state `ModelChecker` with composable Dart/Flutter environment modules
(`stdlib`), and a seeded stateful PBT runner (`temporalPropertyTest`) that
interleaves real ViewModel actions with out-of-order `AsyncFuzzController`
completions and minimizes counterexamples via DDMin shrinking.

## Building Blocks

- Explicit-state model specification and checker:
  [`packages/temporal_prop/lib/src/model_checker/model_spec.dart`](../../../packages/temporal_prop/lib/src/model_checker/model_spec.dart),
  [`packages/temporal_prop/lib/src/model_checker/model_checker.dart`](../../../packages/temporal_prop/lib/src/model_checker/model_checker.dart)
- Built-in composable environment modules:
  [`packages/temporal_prop/lib/src/stdlib/composed_system.dart`](../../../packages/temporal_prop/lib/src/stdlib/composed_system.dart),
  [`packages/temporal_prop/lib/src/stdlib/dart_async_model.dart`](../../../packages/temporal_prop/lib/src/stdlib/dart_async_model.dart),
  [`packages/temporal_prop/lib/src/stdlib/flutter_widget_model.dart`](../../../packages/temporal_prop/lib/src/stdlib/flutter_widget_model.dart),
  [`packages/temporal_prop/lib/src/stdlib/mediation_channel_model.dart`](../../../packages/temporal_prop/lib/src/stdlib/mediation_channel_model.dart)
- Stateful PBT, async fuzzing, inductive generator observability, and shrinking:
  [`packages/temporal_prop/lib/src/pbt/async_fuzz_controller.dart`](../../../packages/temporal_prop/lib/src/pbt/async_fuzz_controller.dart),
  [`packages/temporal_prop/lib/src/pbt/property_runner.dart`](../../../packages/temporal_prop/lib/src/pbt/property_runner.dart),
  [`packages/temporal_prop/lib/src/pbt/temporal_generator.dart`](../../../packages/temporal_prop/lib/src/pbt/temporal_generator.dart)
- Agentic hill-climbing CLI and skill:
  [`agents/scripts/temporal_hunt.dart`](../../../agents/scripts/temporal_hunt.dart),
  [`agents/skills/temporal-hunt/SKILL.md`](../../../agents/skills/temporal-hunt/SKILL.md)
- Pilot end-to-end verification example:
  [`examples/membership_episode_example/lib/membership_episode_vm.dart`](../../../examples/membership_episode_example/lib/membership_episode_vm.dart),
  [`examples/membership_episode_example/lib/membership_episode_composed_model.dart`](../../../examples/membership_episode_example/lib/membership_episode_composed_model.dart),
  [`examples/membership_episode_example/lib/membership_episode_generator.dart`](../../../examples/membership_episode_example/lib/membership_episode_generator.dart)

## Runtime Behavior

### Explicit-State Verification Pipeline (`ModelChecker.verify`)

```mermaid
flowchart TD
    Init[Seed initial states & check invariants] --> BFS[BFS state-space exploration up to maxStates / maxDepth]
    BFS --> TransCheck{Transition or Invariant violated?}
    TransCheck -- yes --> SafetyCE[Return shortest BFS safety counterexample]
    TransCheck -- no --> GraphDone[Full explored graph ready]
    GraphDone --> Subgraph[For each LeadsTo / Eventually: build reachable !target subgraph from trigger]
    Subgraph --> Stutter{Any !target node deadlocked or lacking enabled fair action?}
    Stutter -- yes --> StutterCE[Return stuttering Lasso counterexample]
    Stutter -- no --> Tarjan[Compute non-trivial Tarjan SCCs in !target subgraph]
    Tarjan --> Prune{Emerson-Lei WF / SF check on SCC}
    Prune -- WF violated everywhere --> Discard[Discard SCC]
    Prune -- SF violated on subset --> RemoveSF[Remove SF-enabled nodes & re-run Tarjan]
    RemoveSF --> Prune
    Prune -- All fairness satisfied --> FairLasso[Extract explicit Lasso counterexample]
    Discard --> NextSCC{More SCCs?}
    NextSCC -- yes --> Prune
    NextSCC -- no --> Pass[Return passed result with explored metrics]
```

### Composable Stdlib Abstraction Profiles

`TemporalModule<S>.liftInto(...)` lifts actions, fairness, invariants, and
liveness using double-dispatch so each module retains its reified state type
`S` inside `ComposedState` without runtime `dynamic` variance casts.

| Module | Coarse Profile | Detailed Profile | Key Built-in Semantics |
|---|---|---|---|
| `DartAsyncModel` | `AsyncProfile.awaitOnly` | `AsyncProfile.eventLoop` | Cooperative cancellation (canceling a token leaves in-flight `pendingTasks` running); strict FIFO microtask drain before event queue in `eventLoop` |
| `FlutterWidgetModel` | `WidgetProfile.mountDispose` | `WidgetProfile.frameAndApp` | `building -> postFrame -> idle`, `didUpdateWidget(paramKey)`, `AppLifecycleState`, `RouteLifecyclePhase`; built-in `noSyncEmitDuringBuild` and `noUpdateAfterDispose` |
| `MediationChannelModel` | `MediationProfile.fifo` | `MediationProfile.reorderedAndStale` | Delayed/reordered replies, stale-generation activation callbacks, and `authRequired` interruptions |

### Stateful PBT & DDMin Shrinking Flow

```mermaid
sequenceDiagram
    participant Runner as temporalPropertyTest
    participant Zone as TemporalTestZone
    participant VM as Real ViewModel
    participant Fuzz as AsyncFuzzController

    loop Trial 0 .. runs - 1
        Runner->>Zone: runManaged(throwOnViolation=false)
        Runner->>VM: create(Random(createSeed), fuzz)
        loop Up to maxSteps
            alt Complete pending Future
                Runner->>Fuzz: completeAt(index, asError)
                Fuzz-->>VM: resume await continuation & flush microtasks
            else Execute weighted enabled PbtAction
                Runner->>VM: action.run(vm, Random(stepSeed), fuzz)
                VM->>Fuzz: schedule(label, onSuccess, onError)
            end
        end
        Runner->>Fuzz: drainAll()
        Runner->>Zone: checkAllQuiescence()
        Runner->>VM: dispose()
        alt Violation recorded
            Runner->>Runner: DDMin chunk removal + single-step shrinking
            Runner-->>Runner: throw TemporalPropertyFailure (seed + minimal steps)
        end
    end
    Runner->>Runner: Check requireTriggered coverage (throw TemporalVacuityFailure if 0)
```

## Verification

### <a id="v-t-vr-mc-001"></a>V-T-VR-MC-001 — `[test]` Shortest BFS safety counterexample

- **Layer:** unit
- **Target:** `ModelChecker.verify` BFS safety exploration
- **Files:** [`packages/temporal_prop/test/model_checker_and_stdlib_test.dart`](../../../packages/temporal_prop/test/model_checker_and_stdlib_test.dart)
- **Fixtures:** `BoundedCounter` with `inc` and shortcut `jump` (`1 -> 4`)
- **Pass:** Violating `lessThan4` returns shortest 3-state trace `[0, 1, 4]` rather than `[0, 1, 2, 3, 4]`.
- **Evidence:** present

### <a id="v-t-vr-mc-002"></a>V-T-VR-MC-002 — `[test]` TLA+ stuttering, `WF`, and `SF` liveness distinction

- **Layer:** unit
- **Target:** `ModelChecker._checkLivenessProperty`, `_findFairScc`, `FairnessConstraint`
- **Files:** [`packages/temporal_prop/test/model_checker_and_stdlib_test.dart`](../../../packages/temporal_prop/test/model_checker_and_stdlib_test.dart)
- **Fixtures:** `RequestLifecycle` (`idle <-> busy`) and `StrongVsWeakFairness` oscillator (`ready <-> paused`, `complete` enabled only in `ready`)
- **Pass:** `RequestLifecycle` fails without fairness and passes with `WF(finish)`; `StrongVsWeakFairness` fails with `WF(complete)` (returning a Lasso) and passes with `SF(complete)`.
- **Evidence:** present

### <a id="v-t-vr-mc-003"></a>V-T-VR-MC-003 — `[test]` Composed `DartAsyncModel` and `FlutterWidgetModel` stdlib checks

- **Layer:** unit
- **Target:** `ComposedSystem`, `DartAsyncModel`, `FlutterWidgetModel`
- **Files:** [`packages/temporal_prop/test/model_checker_and_stdlib_test.dart`](../../../packages/temporal_prop/test/model_checker_and_stdlib_test.dart)
- **Fixtures:** `EventLoopCheck`, `SyncEmitInBuildBug`, `DisposeRace` (buggy and fixed variants)
- **Pass:** `EventLoopCheck` enforces `drainEvent => microtaskQueue.isEmpty`; `SyncEmitInBuildBug` fails `widget.noSyncEmitDuringBuild`; `DisposeRace` fails `widget.noUpdateAfterDispose` without a mounted check and passes with one.
- **Evidence:** present

### <a id="v-t-vr-mc-004"></a>V-T-VR-MC-004 — `[test]` Stateful PBT shrinking, async error fuzzing, and vacuity guard

- **Layer:** unit
- **Target:** `temporalPropertyTest`, `AsyncFuzzController`, DDMin shrinker, `TemporalVacuityFailure`
- **Files:** [`packages/temporal_prop/test/pbt_shrinking_test.dart`](../../../packages/temporal_prop/test/pbt_shrinking_test.dart)
- **Fixtures:** `_BuggyQueueVM` (buggy and fixed variants)
- **Pass:** Stuck-busy defect shrinks to <= 2 steps (`runAsyncJob`, error completion); fixed VM passes 50 runs with non-zero triggers and resolutions; unexercised `busyResolves` throws `TemporalVacuityFailure`.
- **Evidence:** present

### <a id="v-t-vr-mc-005"></a>V-T-VR-MC-005 — `[test]` End-to-end `MembershipEpisode` runtime, PBT, and composed model pilot

- **Layer:** integration (Dart VM)
- **Target:** `MembershipEpisodeVM`, `membershipEpisodeSpec`, `buildComposedMembershipEpisodeSystem`
- **Files:** [`examples/membership_episode_example/test/membership_episode_verification_test.dart`](../../../examples/membership_episode_example/test/membership_episode_verification_test.dart)
- **Fixtures:** `MembershipEpisodeVM` with deliberate defect toggles and `ComposedSystem` (`maxStates: 20000`, `maxGenerations: 2`, `maxTasks: 3`)
- **Pass:** All pilot tests pass: runtime `assert` catches play-without-access, 150-run PBT passes fixed VM with vacuity coverage, PBT shrinks purchase `busy`-stuck and stale in-place hop bugs, composed model checking passes fixed system while catching both negative controls, and paired generator / bridge tests pass.
- **Evidence:** present

### <a id="v-t-vr-mc-006"></a>V-T-VR-MC-006 — `[test]` Paired `TemporalGenerator`, observability stats, diff, and corpus replay

- **Layer:** unit + integration (Dart VM)
- **Target:** `TemporalGenerator`, `PbtContext`, `PbtActionStats`, `TemporalPbtDiff`, `TemporalCounterexampleRecord`, `replayCounterexample`
- **Files:** [`packages/temporal_prop/test/pbt_shrinking_test.dart`](../../../packages/temporal_prop/test/pbt_shrinking_test.dart), [`examples/membership_episode_example/test/membership_episode_verification_test.dart`](../../../examples/membership_episode_example/test/membership_episode_verification_test.dart)
- **Fixtures:** shallow vs. improved `MembershipEpisodeVM` generators and JSON counterexample records
- **Pass:** Shallow generator report flags vacuous properties and guard-blocked actions; `TemporalPbtDiff.compare` shows positive trigger/vacuity/tag improvements; serialized counterexample JSON replays deterministically to reproduce the exact `TemporalViolation`.
- **Evidence:** present

### <a id="v-t-vr-mc-007"></a>V-T-VR-MC-007 — `[test]` Pure Dart `temporal_hunt.dart` CLI with VM line coverage and diff

- **Layer:** integration (CLI on Dart VM)
- **Target:** `agents/scripts/temporal_hunt.dart` (`run --coverage --json`, `diff`)
- **Files:** [`agents/scripts/temporal_hunt.dart`](../../../agents/scripts/temporal_hunt.dart), [`examples/membership_episode_example/bin/hunt_episode.dart`](../../../examples/membership_episode_example/bin/hunt_episode.dart)
- **Fixtures:** shallow and improved `hunt_episode.dart` profiles
- **Pass:** `dart run agents/scripts/temporal_hunt.dart run --target examples/membership_episode_example/bin/hunt_episode.dart --coverage --json` emits valid JSON with Dart VM line hit rate, uncovered line ranges, temporal property coverage, and action guard counts; `diff` outputs coverage and vacuity deltas between two saved run JSONs.
- **Evidence:** present
