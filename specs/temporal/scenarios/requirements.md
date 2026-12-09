---
type: requirement
title: "Model Verification Controls and Scenario Matrix — Requirements"
description: "Requirements for deadlock detection, exploration constraints, state views, symmetry canonicalization, reachability witnesses, and battery-included Pass/Negative/Witness scenario suites in temporal_prop."
tags: [temporal, model-checker, deadlock, symmetry, scenarios]
id_prefix: "TP-SCN"
---

# Model Verification Controls and Scenario Matrix — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

`ModelChecker` verifies safety invariants, past-time invariants, and `WF`/`SF` liveness over explicit state graphs, while lacking TLA+/TLC exploration controls (`CHECK_DEADLOCK`, `CONSTRAINT`, `ACTION_CONSTRAINT`, `VIEW`, and `SYMMETRY` canonicalization), first-class reachability witnesses, and a built-in scenario matrix runner verifying Pass, Negative control, and Witness expectations together. Closing this gap gives workspace verification suites battery-included parity with TLA+ scenario tables in pure Dart.

## Scope

- Deadlock detection via `TemporalModel.checkDeadlock` and optional `isTerminalState`, emitting structured `Deadlock` violations with shortest BFS counterexamples while never fabricating deadlocks at truncated or constraint-pruned frontiers.
- Exploration constraints and state-space reductions via `stateConstraint`, `actionConstraint`, `stateView`, and symmetry `canonicalize`, with `ModelCheckResult.constrained` flagging partial explorations and explicit validation rejecting unsound `canonicalize` + `liveness` or ambiguous `canonicalize` + `stateView` configurations.
- First-class reachability witnesses (`ModelWitness<S>`) recorded during the standard BFS pass as shortest traces in `ModelCheckResult.witnesses`.
- Battery-included scenario verification matrix (`ModelScenario`, `ModelExpectation`, `ModelScenarioOutcome`, `ModelSuiteReport`, `ModelSuiteFailure`) runnable sequentially via `ModelChecker.verifySuite` and concurrently via `ModelCheckerParallelExtension.verifySuiteParallel`, rejecting truncated passes by default and emitting JSON evidence reports.
- Preservation of zero external runtime dependencies and Web-safe compatibility in `packages/temporal_prop`.

## Out of Scope

- General nested Büchi LTL formulas (`<>[]P`, `[]<>P`) beyond `LeadsTo` and `Eventually`.
- Out-of-core disk-backed fingerprint tables or single-graph shared-memory parallel BFS.
- Migrating existing TLA+ models in `verification/tla/` within this specification.

## User Stories

- <a id="r-us-tp-scn-001"></a>**R-US-TP-SCN-001** — As a model author porting TLA+ safety and liveness specifications, I want `checkDeadlock` with optional `isTerminalState`, so that unintended stuck states fail automatically without hand-written deadlock invariants.
- <a id="r-us-tp-scn-002"></a>**R-US-TP-SCN-002** — As an engineer verifying parameterized or symmetric models, I want `stateConstraint`, `actionConstraint`, `stateView`, and `canonicalize`, so that I can bound exploration depth/domains and collapse symmetric states cleanly while receiving explicit errors when symmetry conflicts with liveness.
- <a id="r-us-tp-scn-003"></a>**R-US-TP-SCN-003** — As a specification author verifying intended reachable paths, I want declarative `ModelWitness<S>` targets alongside `invariants`, so that I obtain shortest witness traces without inverting invariants to induce artificial failures.
- <a id="r-us-tp-scn-004"></a>**R-US-TP-SCN-004** — As a workspace maintainer running Pass, Negative control, and Witness verification matrices, I want `ModelScenario`, `ModelExpectation`, `verifySuite`, and `verifySuiteParallel`, so that one structured assertion verifies every positive model, expected defect, deadlock, and witness with JSON evidence output.

## Use Cases

- <a id="r-uc-tp-scn-001"></a>**R-UC-TP-SCN-001** — Detect unintended deadlocks during `ModelChecker.verify`
  - Actor: `ModelChecker.verify`
  - Trigger: `model.checkDeadlock == true`
  - Preconditions: a fully expanded non-truncated, unconstrained frontier state `u`
  - Main flow: When `u` produces zero enabled action successors and `isTerminalState?.call(u)` is not `true`, `ModelChecker.verify` **MUST** stop with `passed: false`, `violationKind: 'Deadlock'`, `violatedProperty: 'Deadlock'`, and the shortest BFS counterexample trace reaching `u`.
  - Alternative flows: If `u` stops expanding because `maxDepth`, `maxStates`, `stateConstraint`, or `actionConstraint` pruned outgoing transitions, `ModelChecker` **MUST NOT** classify `u` as a deadlock.
  - Postcondition: Genuine stuck states fail immediately with exact shortest traces while legitimate terminal states and constrained frontiers stay clean.

- <a id="r-uc-tp-scn-002"></a>**R-UC-TP-SCN-002** — Enforce exploration constraints, state views, and symmetry canonicalization
  - Actor: model author configuring `TemporalModel<S>`
  - Trigger: calling `ModelChecker.verify` or `extractShortestPrefixes`
  - Preconditions: valid `TemporalModel<S>` configuration
  - Main flow: `ModelChecker` **MUST** reject configurations specifying both `canonicalize` and `stateView`, or specifying `canonicalize` alongside non-empty `liveness`, by throwing `ArgumentError`. When `stateConstraint` or `actionConstraint` rejects an initial state or transition, exploration **MUST** prune that branch and set `ModelCheckResult.constrained = true` plus mark source nodes incomplete for stuttering checks. When `stateView` is supplied, BFS deduplication **MUST** key on `stateView(state)` (combined with history bits when past-time invariants exist) while traces retain concrete `S` states.
  - Alternative flows: Callers omit `canonicalize` when checking `WF`/`SF` liveness properties.
  - Postcondition: Safety state-space reductions preserve soundness and liveness checks reject unsound symmetry configurations up front.

- <a id="r-uc-tp-scn-003"></a>**R-UC-TP-SCN-003** — Record shortest reachability witness traces
  - Actor: `ModelChecker.verify`
  - Trigger: discovering an admissible initial or successor state matching a `ModelWitness<S>` predicate
  - Preconditions: non-empty `model.witnesses`
  - Main flow: During the standard BFS pass, the first time each `ModelWitness` predicate evaluates to `true` on an admissible state `v`, `ModelChecker` **MUST** store `v`'s shortest BFS trace in `ModelCheckResult.witnesses[witness.name]` and include the trace map on all returned `ModelCheckResult` values (both passing and failing).
  - Alternative flows: Unreachable witnesses remain absent from `ModelCheckResult.witnesses`.
  - Postcondition: Reachability witnesses incur zero extra BFS passes and return shortest path traces directly.

- <a id="r-uc-tp-scn-004"></a>**R-UC-TP-SCN-004** — Execute Pass, Negative-control, and Witness scenario matrices
  - Actor: verification test suite calling `checker.verifySuite` or `checker.verifySuiteParallel`
  - Trigger: passing a list of `ModelScenario<S>` items paired with `ModelExpectation` contracts
  - Preconditions: valid sendable `buildModel` builders when running `verifySuiteParallel`
  - Main flow: Each scenario **MUST** be checked using `maxStates: scenario.maxStates ?? checker.maxStates` and `maxDepth: scenario.maxDepth ?? checker.maxDepth`. `ExpectPass` **MUST** verify `passed == true`, `!truncated` (unless `allowTruncated`), `!constrained` (unless `allowConstrained`), and presence of all `requireWitnesses`. `ExpectViolation` **MUST** verify `!passed`, exact `violatedProperty` and optional `violationKind`, non-empty counterexample, and non-null `lassoLoopStartIndex` when `requireLasso` is `true`. `ExpectDeadlock` **MUST** verify `violationKind == 'Deadlock'`. `ExpectWitness` **MUST** verify non-empty witness trace in `result.witnesses` and safety/non-truncation when `requireSafetyPass` is `true`. `verifySuiteParallel` **MUST** preserve exact input scenario order. `ModelSuiteReport.assertAllMatched()` **MUST** throw `ModelSuiteFailure` naming every mismatched scenario.
  - Alternative flows: Passing `workers: 1` or Web execution runs sequentially via `verifySuite`.
  - Postcondition: Scenario matrices assert positive, negative, deadlock, and witness outcomes in one declarative suite report with JSON export.

- <a id="r-uc-tp-scn-005"></a>**R-UC-TP-SCN-005** — Preserve pure-Dart zero-dependency package boundary
  - Actor: CI boundary and static-analysis suite
  - Trigger: exporting new checker controls and scenario types from `model_checker.dart`, `parallel.dart`, and `temporal_prop.dart`
  - Preconditions: `packages/temporal_prop/pubspec.yaml` declares zero runtime dependencies
  - Main flow: New model checker and scenario source files **MUST NOT** add external runtime dependencies or direct `dart:isolate` / `dart:io` imports inside `src/model_checker/` or `parallel_model_checker.dart`.
  - Alternative flows: None.
  - Postcondition: `temporal_prop` preserves zero dependencies and Web compatibility.

## Verification

- <a id="v-t-tp-scn-001"></a>**V-T-TP-SCN-001** `[test]` Given `TemporalModel` fixtures with stuck non-terminal states, declared `isTerminalState` endpoints, and constrained frontiers, when `ModelChecker.verify` runs with `checkDeadlock: true`, then stuck states fail with `violationKind == 'Deadlock'` and shortest BFS traces, terminal states pass, and constraint-pruned boundary nodes never trigger false deadlocks. Covers: `R-US-TP-SCN-001`, `R-UC-TP-SCN-001`.
- <a id="v-t-tp-scn-002"></a>**V-T-TP-SCN-002** `[test]` Given models configuring `stateConstraint`, `actionConstraint`, `stateView`, and `canonicalize`, when verified via `ModelChecker.verify`, then constraints prune exploration cleanly and set `constrained == true`, `stateView` deduplicates auxiliary state differences even with past-time invariants, `canonicalize` reduces permutation state counts for safety checks, and `canonicalize` + `liveness` or `canonicalize` + `stateView` throws `ArgumentError`. Covers: `R-US-TP-SCN-002`, `R-UC-TP-SCN-002`.
- <a id="v-t-tp-scn-003"></a>**V-T-TP-SCN-003** `[test]` Given models with initial-state, multi-hop shortcut, and unreachable `ModelWitness` entries (with and without past-time `pathInvariants`), when verified via `ModelChecker.verify`, then `result.witnesses` records the shortest BFS path for reachable witnesses and omits unreachable ones. Covers: `R-US-TP-SCN-003`, `R-UC-TP-SCN-003`.
- <a id="v-t-tp-scn-004"></a>**V-T-TP-SCN-004** `[test]` Given a `ModelScenario` list containing `pass`, `violatesInvariant`, `violatesTransition`, `violatesLiveness` (lasso), `violatesDeadlock`, `reachesWitness`, truncated, and mismatch scenarios, when checked with `verifySuite` and `verifySuiteParallel`, then matching scenarios report `matched: true`, mismatched/truncated scenarios fail `assertAllMatched()` with `ModelSuiteFailure`, `toJsonString()` emits valid structured evidence, and sequential vs. parallel results match identically. Covers: `R-US-TP-SCN-004`, `R-UC-TP-SCN-004`.
- <a id="v-l-tp-scn-001"></a>**V-L-TP-SCN-001** `[lint]` Given `packages/temporal_prop` with `TP-SCN` implemented and exported, when `dart analyze --fatal-infos`, `validate_specs.dart --final`, `check_boundaries.dart`, and `check_vocabulary.dart --prose` run, then zero analyzer, boundary, or spec issues appear and `pubspec.yaml` retains zero runtime dependencies. Covers: `R-US-TP-SCN-004`, `R-UC-TP-SCN-005`.
