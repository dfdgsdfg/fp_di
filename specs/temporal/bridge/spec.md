---
type: spec
title: "Spec-to-Model Bridge and Refinement Verification Specification"
description: "Design of TemporalSpec-to-TemporalModel property projection with past-time product automata, TemporalRefinement conformance, trace validation, counterexample replay, and BFS-prefix model-guided PBT."
tags: [verification, bridge, refinement, trace-validation, pbt, model-checker]
---

# Spec-to-Model Bridge and Refinement Verification Specification

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The Spec-to-Model Bridge eliminates duplication and drift between runtime
specifications (`TemporalSpec`), abstract exhaustive models (`TemporalModel`),
and stateful PBT generators (`TemporalGenerator`). All bridge components live in
pure Dart inside `packages/temporal_prop/` with zero external runtime
dependencies and zero `build_runner` code generation.

## Building Blocks

| Path | Responsibility |
|---|---|
| `packages/temporal_prop_core/lib/src/runtime/past_evaluator.dart` | Adds immutable state snapshot/restore (`PastState` bit-vector / tuple value equality) so `ModelChecker` can embed `PastEvaluator` into finite product states |
| `packages/temporal_prop/lib/src/bridge/spec_model_bridge.dart` | `TemporalModel.withSpec` projection of `TemporalSpec` properties (safety, transition, liveness, and past-time product wrapper) onto `TemporalModel<M>` |
| `packages/temporal_prop/lib/src/bridge/temporal_refinement.dart` | `TemporalRefinement<VM, M>`, `RefinementCheckResult`, `runRefinementCheck` with DDMin shrinking, `validateTrace`, `replayModelCounterexample`, and `toGenerator` with BFS-prefix seeding |
| `packages/temporal_prop/lib/src/model_checker/model_spec.dart` | Adds `ModelPathContext<S>`, `TemporalModel.pathInvariants`, `propertyNames`, and `copyWith` |
| `packages/temporal_prop/lib/src/model_checker/model_checker.dart` | Explores `(M, PastStateKey)` product states when past-time or path invariants exist and exposes `extractShortestPrefixes<S>(TemporalModel<S>, ...)` |
| `packages/temporal_prop/lib/src/pbt/property_runner.dart` & `temporal_generator.dart` | Supports optional shrinkable `initialPrefixes` for BFS-seeded trials without altering default RNG draws |
| `packages/temporal_prop/lib/bridge.dart` & `lib/temporal_prop.dart` | Public barrel exports for all bridge APIs |
| `packages/temporal_prop/test/spec_model_bridge_test.dart` | Unit and integration tests covering `V-T-VR-BR-001` through `V-T-VR-BR-005` |

## Runtime Behavior

### Unified Spec-to-Model Bridge Data Flow

```mermaid
flowchart TD
    Spec["TemporalSpec (Single Source of Properties)"] --> Runtime["Runtime Monitor (assert / widget_test)"]
    Spec --> Lift["withSpec + Past-Bit Product Automaton"]
    Model["TemporalModel (Transitions & Fairness)"] --> Lift
    Lift --> MC["ModelChecker (BFS + Tarjan SCC + WF/SF)"]
    MC --> Replay["replayModelCounterexample (confirmed / diverged / notReproduced)"]
    MC --> Prefix["extractShortestPrefixes (BFS Deep-State Prefixes)"]
    Model --> Ref["TemporalRefinement (abstractOf + Action Bindings)"]
    Ref --> Conf["runRefinementCheck (Step Conformance + DDMin)"]
    Ref --> Trace["validateTrace (Quint-Style Trace Validation)"]
    Ref --> Replay
    Ref --> Gen["toGenerator (Model-Guided TemporalGenerator)"]
    Prefix --> Gen
    Gen --> PBT["runTemporalGenerator / temporal_hunt"]
```

### 1. Property Projection and Past-Time Product Automaton

- `TemporalModel<M>.withSpec<S, N, E, ExtE, ExtN>(TemporalSpec<S, N, E, ExtE, ExtN> spec, {required SnapshotProjector<M, S, N, E, ExtE, ExtN> project})`
  always returns a `TemporalModel<M>` carrying all original properties plus the
  lifted properties from `spec`:
  - Every `AlwaysProperty` (propositional or past-time) lifts to
    `TemporalModel.pathInvariants` (`AlwaysProperty<ModelPathContext<M>>`)
    evaluated on `project(ctx.state, prevState: ctx.prevState, actionName: ctx.actionName)`
    at initial states and on every explored edge, so invariants referencing
    transient channels (`event`, `notification`, `externalNotification`,
    `failure`, `kind`) are checked on every edge.
  - `TransitionProperty` lifts to `TransitionProperty<ModelStepContext<M>>`
    evaluating `expr` on `project(ctx.state, prevState: ctx.prevState, actionName: ctx.actionName)`.
  - `LeadsToProperty` and `EventuallyProperty` lift to `ModelChecker` liveness
    properties using `project(state)`.
- Inside `ModelChecker.verify`, when any invariant uses past-time operators or
  `pathInvariants` is non-empty, BFS explores internal product nodes
  `(M, PastStateKey)` pairing the model state `M` with the deterministic
  bit-vector of compiled `PastEvaluator` state bits:
  - Initial product states evaluate each compiled `PastEvaluator` on
    `project(init)` and store the resulting post-step `PastStateKey`.
  - Each edge `u --action--> v` restores the `PastEvaluator` from `u.key`,
    evaluates verdicts on `project(v, prevState: u.state, actionName: action)`
    before node deduplication (catching converging-edge `previously` defects),
    and produces `(v, nextKey)`.
  - Counterexample traces always emit plain `M` states.
  - When no lifted invariant uses past-time operators, `PastStateKey` holds
    zero bits so the explored state count equals `M` with zero state-space
    growth.

### 2. Refinement Mapping, Step Conformance, and Trace Validation

- `TemporalRefinement<VM, M>` holds:
  - `TemporalModel<M> model`
  - `VM Function(Random rng, AsyncFuzzController fuzz) create`
  - `M Function(VM vm) abstractOf`
  - `Map<String, PbtAction<VM>> actions` (keys match `ModelAction.name`)
  - `FutureOr<void> Function(VM vm)? dispose`
- `runRefinementCheck(refinement, {runs, maxSteps, seed, allowStuttering, checkGuards, shrink})`:
  - Verifies `model.initialStates.contains(abstractOf(vm))` on creation.
  - After each executed action `a`, computes `nextM = abstractOf(vm)` and checks
    whether `modelAction.step(prevM).contains(nextM)` (or `allowStuttering && nextM == prevM`).
  - Also enforces any `TemporalMonitor` attached via `TemporalRegistry` on `vm`.
  - On mismatch, runs DDMin shrinking over the concrete step sequence while
    preserving the refinement failure kind, returning `RefinementFailure` with
    `prevM`, `actionName`, `actualNextM`, `allowedNextStates`, and `minimalSteps`.
- `validateTrace<M>(TemporalModel<M> model, List<ModelTraceStep<M>> trace, {bool allowStuttering = false})`:
  - Checks `trace.first.state ∈ model.initialStates`.
  - For each step `i >= 1`, verifies that `trace[i].actionName` names a model
    action enabled at `trace[i - 1].state` whose `step(...)` contains
    `trace[i].state` (or `allowStuttering && trace[i].state == trace[i - 1].state`).
  - Returns `TraceValidationResult<M>` with `isValid`, `firstInvalidIndex`,
    `reason`, and `allowedNextStates`.

### 3. Counterexample Replay

- `replayModelCounterexample<VM, M>(TemporalRefinement<VM, M> refinement, ModelCheckResult<M> modelResult, {int lassoUnrolls = 2, int seed = 0})`:
  - Unrolls `counterexample` (prefix once, plus `lassoUnrolls` repetitions of the
    cycle `[lassoLoopStartIndex + 1 .. end]` when `lassoLoopStartIndex != null`).
  - Executes each step's `actionName` on a fresh `VM` inside `TemporalTestZone`.
  - Returns `CounterexampleReplayResult<M>` with `ReplayOutcome`:
    - `confirmed`: a `TemporalViolation` occurred on the concrete VM (or
      concrete state reached the safety violation).
    - `diverged`: `abstractOf(vm)` differed from `step.state` at `divergedStepIndex`.
    - `notReproduced`: all concrete states matched the model trace without a
      concrete violation.

### 4. Model-Guided Generator and BFS-Prefix Seeding

- `ModelChecker.extractShortestPrefixes<S>(TemporalModel<S> model, {bool Function(S state)? target, int maxPrefixes = 32})`
  runs bounded BFS and returns deterministic shortest `List<String>` action-name
  prefixes reaching distinct discovered states matching `target`.
- `refinement.toGenerator({bool useBfsPrefixes = false, bool Function(M state)? prefixTarget, int maxPrefixes = 32, ...})`:
  - Wraps each bound `PbtAction<VM>` so its effective guard requires
    `modelAction.isEnabled(abstractOf(vm)) && (userGuard?.call(vm) ?? true)`.
  - When `useBfsPrefixes: true`, precomputes BFS prefixes once and replays a
    seeded prefix at the start of each trial before randomized/adversarial steps.

## Soundness and Semantic Bounds

- **Product-automaton bisimulation (`TemporalModel.withSpec`):** Because `(M, PastStateKey)` captures the exact bit-vector of every compiled `PastEvaluator`, evaluating propositional and ptLTL `AlwaysProperty` rules across `(M, PastStateKey)` edges preserves the exact finite-trace semantics of `TemporalMonitor` over projected snapshots (provided `project` is pure and deterministic).
- **Liveness abstraction bound:** Lifting bounded `LeadsToProperty` / `EventuallyProperty` (`withinSteps`, `within`) onto `ModelChecker` abstracts real-time and step-count bounds into unbounded fairness liveness (`WF`/`SF` over `ModelChecker` SCCs). `TransitionProperty`, `LeadsToProperty`, and `EventuallyProperty` reject past-time expressions during bridge projection.
- **Stuttering simulation (`TemporalRefinement`):** When `runRefinementCheck` passes across all reachable concrete traces under `abstractOf`, every concrete run is a stuttering simulation of `TemporalModel<M>` (Abadi-Lamport style), preserving safety properties that are invariant under stuttering and `abstractOf` projection.

## Verification

### <a id="v-t-vr-br-001"></a>V-T-VR-BR-001 — `[test]` `TemporalSpec` projection and past-time product automaton

- **Layer:** unit (Dart VM)
- **Target:** `TemporalModel.withSpec`, `PastEvaluator` state snapshot, `ModelChecker`
- **Files:** `packages/temporal_prop/test/spec_model_bridge_test.dart`
- **Fixtures:** finite models with safety, transition, `LeadsTo`, and `once`/`historically`/`previously`/`since` properties from `TemporalSpec`
- **Pass:** Conforming projected models pass; defective models fail with the exact `TemporalSpec` property name and counterexamples matching `PastEvaluator` on the trace.
- **Evidence:** present

### <a id="v-t-vr-br-002"></a>V-T-VR-BR-002 — `[test]` Step-by-step `TemporalRefinement` conformance PBT and DDMin shrinking

- **Layer:** integration (Dart VM)
- **Target:** `TemporalRefinement`, `runRefinementCheck`
- **Files:** `packages/temporal_prop/test/spec_model_bridge_test.dart`
- **Fixtures:** conforming VM and defective VMs violating initial state, transition target, and guard agreement
- **Pass:** Conforming VM passes; defective VMs fail with shrunk minimal sequences naming `prevM`, `actionName`, `actualNextM`, and `allowedNextStates`.
- **Evidence:** present

### <a id="v-t-vr-br-003"></a>V-T-VR-BR-003 — `[test]` Quint-style offline trace validation

- **Layer:** unit (Dart VM)
- **Target:** `validateTrace`
- **Files:** `packages/temporal_prop/test/spec_model_bridge_test.dart`
- **Fixtures:** valid traces, stuttered traces, invalid initial state, unknown action, and illegal successor traces
- **Pass:** Valid traces return `isValid == true`; stuttering passes only when `allowStuttering: true`; invalid traces pinpoint exact `firstInvalidIndex`.
- **Evidence:** present

### <a id="v-t-vr-br-004"></a>V-T-VR-BR-004 — `[test]` Model counterexample replay classification

- **Layer:** integration (Dart VM)
- **Target:** `replayModelCounterexample`
- **Files:** `packages/temporal_prop/test/spec_model_bridge_test.dart`
- **Fixtures:** failing safety and liveness `ModelCheckResult` traces paired with buggy, divergent, and fixed concrete VMs
- **Pass:** Replayer classifies each fixture as `confirmed`, `diverged` (with exact `divergedStepIndex`), or `notReproduced`.
- **Evidence:** present

### <a id="v-t-vr-br-005"></a>V-T-VR-BR-005 — `[test]` Model-guided `TemporalGenerator` with BFS-prefix seeding

- **Layer:** integration (Dart VM)
- **Target:** `TemporalRefinement.toGenerator`, `ModelChecker.extractShortestPrefixes`
- **Files:** `packages/temporal_prop/test/spec_model_bridge_test.dart`, `examples/membership_episode_example/test/membership_episode_verification_test.dart`
- **Fixtures:** multi-stage guarded VM where a deep-stage bug requires an exact 5-step unlock sequence
- **Pass:** BFS-prefix seeded `toGenerator` triggers deep-state properties non-vacuously and discovers/shrinks the deep-stage bug deterministically.
- **Evidence:** present
