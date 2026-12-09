---
type: spec
title: "Model Verification Controls and Scenario Matrix — Spec"
description: "Design of TLA+-parity ModelChecker controls (deadlock, constraints, views, symmetry canonicalization), reachability witnesses, and Pass/Negative/Witness ModelScenario suites in temporal_prop."
tags: [temporal, model-checker, deadlock, symmetry, scenarios]
---

# Model Verification Controls and Scenario Matrix — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`TP-SCN` equips `temporal_prop`'s explicit-state `ModelChecker` with battery-included TLA+/TLC exploration controls (`checkDeadlock`, `isTerminalState`, `stateConstraint`, `actionConstraint`, `stateView`, `canonicalize`), first-class reachability witnesses (`ModelWitness<S>`), and a structured scenario matrix engine (`ModelScenario<S>`, `ModelExpectation`, `ModelSuiteReport<S>`, `verifySuite`, `verifySuiteParallel`) capable of driving Pass, Negative-control, Deadlock, and Witness verification tables directly in pure Dart.

This design fulfills [the scenario matrix requirements](requirements.md), records accepted choices in [the decision log](log.md), and builds on [Verification checker](../checker/spec.md) and [Parallel isolate execution](../parallel/spec.md).

## Context & Boundaries

```mermaid
flowchart LR
  subgraph ModelCheckerPkg["packages/temporal_prop (lib/model_checker.dart + lib/parallel.dart)"]
    ModelSpec["model_spec.dart: TemporalModel + ModelWitness + Controls"]
    Checker["model_checker.dart: BFS + Deadlock + Witnesses + Tarjan SCC"]
    Scenarios["model_scenarios.dart: ModelScenario + ModelExpectation + SuiteReport"]
    ParChecker["parallel_model_checker.dart: verifySuiteParallel"]
    ModelSpec --> Checker
    Scenarios --> Checker
    Scenarios --> ParChecker
    Checker --> ParChecker
  end
  Tests["Domain Model Suites (fp_di, router, state_machine)"] --> Scenarios
  Tests --> ParChecker
```

## Constraints & Solution Strategy

1. **Separated Deduplication Key (`K`) vs. Concrete Trace State (`S`)**:
   - `_explore<S, K>` stores deduplication key `K` in `stateToId` while retaining concrete `S` in `idToState`.
   - Without `PastStateKey` history bits, `K` is `stateView?.call(canon) ?? canon`; with past-time invariants or `pathInvariants`, `K` pairs the view key with `PastStateKey` so counterexample and witness traces always emit concrete `S` states.
2. **Soundness Guard for Symmetry Reduction (`canonicalize`)**:
   - Collapsing symmetric states (`canonicalize`) is sound for safety invariants, transition assertions, reachability witnesses, and deadlock detection when properties are symmetry-invariant, yet can introduce spurious unfair cycles if mixed with `WF`/`SF` liveness action matching.
   - `ModelChecker.verify` rejects `canonicalize != null && model.liveness.isNotEmpty` and `canonicalize != null && model.stateView != null` up front with `ArgumentError`.
3. **Frontier-Safe Deadlock and Constraint Handling**:
   - `stateConstraint` and `actionConstraint` prune initial states or outgoing transitions, set `ModelCheckResult.constrained = true`, and mark the originating node `complete = false` (omitted from `expanded`).
   - Unexpanded nodes never trigger stuttering fairness counterexamples, and deadlock detection fires ONLY when enabled actions produce zero raw successors (`!hasRawSuccessor`) rather than constraint-pruned edges, preventing false deadlocks at bounded frontiers.
4. **Single-Pass Witness Recording**:
   - Whenever BFS registers an initial state or newly discovered successor `v`, any unresolved `ModelWitness<S>` whose `predicate` holds records `reconstructPath(v)`, guaranteeing shortest BFS traces with zero extra graph traversals.
5. **Non-Truncated Matrix Evidence & Parallel Reuse**:
   - `evaluateModelExpectation` rejects `truncated == true` passes (and `constrained == true` passes unless explicitly allowed) so insufficient `maxStates`/`maxDepth` bounds never masquerade as full verification.
   - `verifySuiteParallel` reuses `partitionRuns` and `runParallelIsolates` to check independent scenarios across VM isolates and evaluate `ModelExpectation` contracts in exact input order on the coordinator.

## Building Blocks

### 1. Model Declaration Controls (`packages/temporal_prop/lib/src/model_checker/model_spec.dart`)

- `final class ModelWitness<S>`:
  - `final String name;`
  - `final bool Function(S state) predicate;`
  - `final String? description;`
- New optional fields on `TemporalModel<S>` (preserving existing call sites and `copyWith`):
  - `final bool checkDeadlock;` (default `false`)
  - `final bool Function(S state)? isTerminalState;`
  - `final bool Function(S state)? stateConstraint;`
  - `final bool Function(ModelStepContext<S> step)? actionConstraint;`
  - `final Object Function(S state)? stateView;`
  - `final S Function(S state)? canonicalize;`
  - `final List<ModelWitness<S>> witnesses;` (default `const []`)

### 2. Exploration & Result Additions (`packages/temporal_prop/lib/src/model_checker/model_checker.dart`)

- `ModelCheckResult<S>` gains:
  - `final bool constrained;` (default `false`; printed as `CONSTRAINED` in `formatReport()` when `true`)
  - `final Map<String, List<ModelTraceStep<S>>> witnesses;` (default `const {}`)
- `ModelChecker` adds:
  - `ModelSuiteReport<S> verifySuite<S>(String suiteName, List<ModelScenario<S>> scenarios)`
  - Deadlock detection, constraint/view/canonicalize pruning in `verify<S>` and `extractShortestPrefixes<S>`, and witness capture inside `_explore<S, K>`.

### 3. Scenario Matrix & Expectations (`packages/temporal_prop/lib/src/model_checker/model_scenarios.dart`)

- `sealed class ModelExpectation`:
  - `ExpectPass({bool allowTruncated = false, bool allowConstrained = false, List<String> requireWitnesses = const []})` via `ModelExpectation.pass(...)`
  - `ExpectViolation({required String propertyName, String? violationKind, bool requireLasso = false})` via `violatesInvariant`, `violatesTransition`, `violatesLiveness`
  - `ExpectDeadlock()` via `ModelExpectation.violatesDeadlock()`
  - `ExpectWitness({required String witnessName, bool requireSafetyPass = true, bool allowTruncated = false})` via `ModelExpectation.reachesWitness(...)`
- `final class ModelScenario<S>`:
  - Fields: `name`, `buildModel`, `expectation`, `maxStates`, `maxDepth`, `description`
  - Convenience factories: `ModelScenario.pass`, `ModelScenario.negative`, `ModelScenario.witness`
- `final class ModelScenarioOutcome<S>` & `final class ModelSuiteReport<S>`:
  - Aggregated pass/mismatch summary, total states/transitions, `assertAllMatched()` throwing `ModelSuiteFailure`, `toJson()`, `toJsonString()`, and `formatSummary()`.

### 4. Parallel Suite Runner (`packages/temporal_prop/lib/src/parallel/parallel_model_checker.dart`)

- `ModelCheckerParallelExtension.verifySuiteParallel<S>(String suiteName, List<ModelScenario<S>> scenarios, {int? workers})`: runs `verifySuite` directly on single worker / Web, or dispatches scenarios across VM isolates respecting per-scenario `maxStates`/`maxDepth` overrides and ordering outcomes identically to `scenarios`.

## Runtime Behavior

```mermaid
flowchart TD
  Init["Verify config: canonicalize vs liveness / stateView"] --> Seed["Canonicalize initial states & apply stateConstraint"]
  Seed --> RegInit["Deduplicate by stateView key; check invariants & depth-0 witnesses"]
  RegInit --> Pop["Pop frontier state u"]
  Pop --> DepthCheck{"depth >= maxDepth?"}
  DepthCheck -- yes --> Trunc["truncated = true"]
  DepthCheck -- no --> Actions["Expand enabled actions -> canonicalize next"]
  Actions --> Constraints{"actionConstraint & stateConstraint pass?"}
  Constraints -- no --> Prune["constrained = true; complete = false"]
  Constraints -- yes --> Checks["Check transitions, path invariants, stateless invariants, witnesses"]
  Checks --> Deadlock{"checkDeadlock && !hasRawSuccessor && !isTerminal?"}
  Deadlock -- yes --> ReturnDead["Return Deadlock ModelCheckResult"]
  Deadlock -- no --> NextNode{"More BFS nodes?"}
  NextNode -- yes --> Pop
  NextNode -- no --> Liveness["Run Tarjan SCC liveness on expanded subgraph"]
```

## Trade-offs & Risks

- **Explicit safety-only symmetry check vs. silent unsoundness**: Rejecting `canonicalize` + `liveness` prevents subtle symmetry-induced fairness false positives or missed counterexamples, at the cost of requiring callers to keep concrete IDs when verifying `WF`/`SF` progress.
- **Concrete trace storage with `stateView`**: Storing concrete `S` in `idToState` alongside mapped `K` keys preserves readable traces, assuming users supply value-typed `stateView` keys implementing sound `==`/`hashCode`.
- **Single-graph vs. portfolio parallelization**: `verifySuiteParallel` scales horizontally across multiple scenarios cleanly without lock contention, while single massive models still run BFS in one isolate.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-tp-scn-001"></a>V-T-TP-SCN-001 — `[test]` Deadlock detection, terminal exemptions, and frontier safety

- **Layer:** unit (Dart VM)
- **Target:** `ModelChecker.verify` deadlock checking (`checkDeadlock`, `isTerminalState`)
- **Files:** `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`
- **Fakes / Fixtures:** state machine fixtures with non-terminal deadlocks, declared `isTerminalState` stops, and `stateConstraint`-bounded graphs
- **Pass:** non-terminal zero-successor states fail with `violationKind == 'Deadlock'` and shortest BFS traces; terminal states pass; constraint-pruned boundary nodes never emit false deadlocks.
- **Evidence:** present — `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`.

#### <a id="v-t-tp-scn-002"></a>V-T-TP-SCN-002 — `[test]` Exploration constraints, `stateView`, and `canonicalize` symmetry reduction

- **Layer:** unit (Dart VM)
- **Target:** `stateConstraint`, `actionConstraint`, `stateView`, `canonicalize`
- **Files:** `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`
- **Fakes / Fixtures:** permutation symmetry model (`3!`), auxiliary-counter view model with past-time invariants, bounded counter with action/state constraints
- **Pass:** constraints prune states/edges cleanly and flag `constrained == true`; `stateView` deduplicates auxiliary fields while keeping concrete traces; `canonicalize` collapses symmetric states on safety models and throws `ArgumentError` when paired with `liveness` or `stateView`.
- **Evidence:** present — `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`.

#### <a id="v-t-tp-scn-003"></a>V-T-TP-SCN-003 — `[test]` First-class `ModelWitness` reachability traces

- **Layer:** unit (Dart VM)
- **Target:** `ModelWitness`, `ModelCheckResult.witnesses`
- **Files:** `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`
- **Fakes / Fixtures:** branching graph with depth-0, shortcut, and unreachable witnesses plus past-time `pathInvariants`
- **Pass:** reachable witnesses capture shortest BFS path traces in `result.witnesses` while unreachable witnesses remain absent.
- **Evidence:** present — `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`.

#### <a id="v-t-tp-scn-004"></a>V-T-TP-SCN-004 — `[test]` Sequential and parallel Pass / Negative / Witness `ModelScenario` suites

- **Layer:** integration (Dart VM)
- **Target:** `ModelScenario`, `ModelExpectation`, `ModelSuiteReport`, `ModelChecker.verifySuite`, `ModelCheckerParallelExtension.verifySuiteParallel`
- **Files:** `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`
- **Fakes / Fixtures:** top-level scenario suite covering pass, invariant/transition/liveness/deadlock negative controls, witness, truncated pass rejection, and mismatch cases
- **Pass:** matching expectations pass `assertAllMatched()`; mismatches and truncated passes throw `ModelSuiteFailure`; JSON serialization succeeds; `verifySuiteParallel` matches sequential `verifySuite`.
- **Evidence:** present — `packages/temporal_prop/test/model_scenarios_and_controls_test.dart`.

#### <a id="v-l-tp-scn-001"></a>V-L-TP-SCN-001 — `[lint]` Pure-Dart zero-dependency and spec hygiene

- **Layer:** static-analysis
- **Target:** `packages/temporal_prop/lib/model_checker.dart`, `packages/temporal_prop/lib/parallel.dart`, `packages/temporal_prop/pubspec.yaml`
- **Files:** `packages/temporal_prop/pubspec.yaml`, `agents/scripts/validate_specs.dart`, `agents/scripts/check_vocabulary.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart analyze --fatal-infos`, `validate_specs.dart --final`, `check_boundaries.dart`, and vocabulary checks pass cleanly with zero runtime dependencies.
- **Evidence:** present — `dart analyze --fatal-infos`, `agents/scripts/validate_specs.dart`, and `agents/scripts/check_boundaries.dart`.
