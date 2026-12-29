---
type: log
title: "Formal Verification Decision Log"
description: "Accepted verification approach and evidence boundaries."
tags: [verification, formal, decisions]
---

# Formal Verification Decision Log

## [2026-09-08] decision | Check lifecycle transitions with TLA+ before optional algebra proofs

- Context: The observed defects concern ownership and dependency-state histories. The paper also has algebraic hypotheses that arbitrary Dart callbacks do not satisfy automatically.
- Decision: Define a bounded TLA+/TLC model of the selected serialized runtime as the primary formal verification target, with negative controls and explicit code/test correspondence. Keep Lean optional for separately stated algebraic theorems.
- Consequences: Transition counterexamples have a concrete regression path, while model bounds and callback assumptions remain visible. A model pass supplies neither a Dart refinement proof nor full paper conformance. Model/runner implementation is still absent.
- References: [Model design](spec.md), [paper mapping](../../di/lifecycle/researches/spatiotemporal-composability.researches.md).

## [2026-11-02] decision | Start executable verification with the memoized-resource model

- Context: `lazy` added acquisition outside the activation transaction, with single-flight, failure retry, and release that awaits in-flight work. Those interleavings are small enough to check exhaustively and are hard to cover with selected Dart schedules.
- Decision: Add `Lazy.tla` with one `Fault` constant selecting deliberate defects, pin TLC 1.7.4 by SHA-256 (the latest stable release; 1.8.0 is a prerelease), and implement `verification/check.dart` to classify pass, named violation, or incomplete against `scenarios.json`.
- Consequences: Memoized-resource properties have executable bounded evidence and eight matching negative controls. The whole-lifecycle model, evidence-harness tests, and refinement to Dart remain open in G-VR-FORM-001.
- References: [spec](spec.md#artifact-and-runner-contract), G-VR-FORM-001 (closed; its `gap.md` is removed), [model](../../../verification/test/tla_port_di_core_models_test.dart).

## [2026-11-09] decision | Close G-VR-FORM-001 and add an integration model for cross-model histories

- Context: A review found three limits. `ClosedActivation` and a stale-node rebuild combined with a rollback had no model (G-VR-FORM-001). Histories that cross the cancellation, disposal, and reporting models, such as a late release failure after a disposal request with several dispose callers, were never checked as one history. A collection membership that shrinks by disposal was outside the fixed reads of `Reconcile.tla`.
- Decision: `Initialize.tla` gains episodes per node, a rebuild of a stale descendant node in the closing reconcile and after a rollback, and escaped activation contexts whose requests the runtime must reject; `ClosedActivation` becomes an invariant. Stale members are not rebuilt there, because their feedback belongs to `Reconcile.tla`. `Reconcile.tla` computes collection membership from the current state, and adds `VisibleBinding`. A new `Integration.tla` composes the cancellation, disposal, and reporting abstractions for two histories and checks the issue routing that the code implements: a late release issue reaches the caller of the canceled activation, not the dispose callers. Each focused model keeps its scope; the integration model checks only histories that cross them.
- Consequences: G-VR-FORM-001 is closed and the topic has no `gap.md`. The run has 131 scenarios. Modeling `ClosedActivation` showed that the runtime guard `_activating` accepted a request from a committed or failed activation while its node stayed registered; the guard now also requires the open episode (`identical(node.inFlight, this)`). No public API reaches that path, so the property has no Dart bridge. Two Dart tests in `cancellation_test.dart` bridge the integration histories.
- References: [spec](spec.md#bounds-and-scenario-matrix), [Initialize model](../../../verification/test/tla_port_initialize_test.dart), [Reconcile model](../../../verification/test/fp_di_large_models_pilot_test.dart), [Integration model](../../../verification/test/fp_di_large_models_pilot_test.dart), [runtime_state.dart](../../../packages/fp_di/lib/src/runtime/runtime_state.dart), [cancellation_test.dart](../../../packages/fp_di/test/unit/runtime/cancellation_test.dart).

## [2026-11-11] decision | Name the dispose failure in the models

- Context: The public type `DisposeIssue` became `DisposeFailure`. The models and the specs named the same thing an issue: one release that ran and failed.
- Decision: The models and the specs use the term dispose failure. The property `NoLostIssue` is `NoLostDisposeFailure`, and `NoCycleIssuePair` is `NoCycleDisposeFailurePair`. The constant `MaxIssues` is `MaxDisposeFailures`. The defect `IssueReplacesCause` is `DisposeFailureReplacesCause`. The scenarios `ReportingNegIssueReplacesCause` and `TeardownWitnessCycleIssues` are `ReportingNegDisposeFailureReplacesCause` and `TeardownWitnessCycleDisposeFailures`. The check of the random histories has the prefix `NoLostDisposeFailure:`.
- Consequences: No state, action, or property changes its meaning. The word failure alone keeps its meaning in the models: a failed creation or a failed activation, as in `MaxFailures`. Each scenario has the same expected result as before. Each scenario of the four changed models that explores its whole state space has the same state counts as before.
- References: [formal specification](spec.md), [lifecycle log](../../di/lifecycle/log.md), [test specification](../test/spec.md#traceability-chain).

## [2026-11-15] decision | Model the wait for holds outside the queue

- Context: A held disposal waits outside the mutation queue, so setups, withdrawals, and reconciliations of other scopes run between its request and its mutation. `Cancellation.tla` and `Reconcile.tla` queued a disposal at its request, and `Lazy.tla` closed a holder only at its release.
- Decision: `Cancellation.tla` gets held targets whose disposal takes its transaction id when the holds close, with the ids of waiting requests reserved. `Lazy.tla` gets the request of the owner, after which no acquisition starts. `Reconcile.tla` gets a held request of a child scope during which a publisher of its parent leaves and returns. Each model gets a safety scenario, a progress scenario, and one negative control.
- Consequences: The existing scenarios keep their state counts, because the new behavior is off in their configurations. `Reconcile.tla` takes a request only between transactions and has no request of the root during a hold of the child; `Cancellation.tla` and `Disposal.tla` own those cases.
- References: [scenario matrix](spec.md#bounds-and-scenario-matrix), [R-UC-RT-LC-034](../../di/lifecycle/requirements.md#r-uc-rt-lc-034).

## [2026-12-05] decision | Reuse fp_di's pinned-TLC runner and focused TLA+ model architecture for fp_temporal self-verification

- Context: `fp_temporal` (formerly `dart_temporal`) itself contains subtle stateful lifecycles (liveness obligation timers, Flutter observer/zone teardown) and an explicit-state `ModelChecker` whose fairness semantics must match TLA+.
- Decision: Adopt `fp_di`'s pinned TLC 1.7.4 lockfile, strict evidence classifier (`verification/evidence.dart`), and focused TLA+ models (`Obligation.tla`, `AdapterLifecycle.tla`, `Differential.tla`) rather than one monolithic runtime model.
- Consequences: Each model stays small enough for fast exhaustive checking with explicit negative controls, and `Differential.tla` provides an independent TLC oracle for `fp_temporal`'s pure-Dart `ModelChecker`.

## [2026-12-07] decision | Consolidate fp_di, fp_signal/fp_listenable, and fp_temporal TLA+ verification under specs/verification/formal

- Context: Importing `fp_temporal` and `fp_temporal_flutter` into `fp_di_workspace` united the DI, signal (`Listenable.tla`), and temporal (`Obligation.tla`, `AdapterLifecycle.tla`, `Differential.tla`) TLA+ suites under one shared `verification/` runner.
- Decision: Elevate `specs/verification/formal` to the workspace meta formal-verification specification, retain `VR-FM` via `legacy_id_prefixes: [VR-FM]`, and upgrade `verification/check.dart`, `verification/evidence.dart`, and `verification/test/evidence_test.dart` to the hardened superset.
- Consequences: One TLC runner, lockfile, and evidence rule set verify all domain TLA+ models across the workspace without duplicating formal-harness specifications.

## [2026-12-07] decision | Integrate dangular TLA+ models under specs/verification/formal with VR-DFM identifiers

- Context: Importing the `dangular` suite added four TLA+ models (`StateMachine.tla`, `Router.tla`, `Overlay.tla`, `FpDiSession.tla`) whose upstream verification spec used `VR-FM` identifiers already assigned to `fp_temporal` self-verification.
- Decision: Add `VR-DFM` to `legacy_id_prefixes` in `specs/verification/formal/requirements.md` and register the four `dangular` TLA+ models and 16 scenarios under `V-T-VR-DFM-001..004`.
- Consequences: All 17 TLA+ models (199 scenarios) across DI, signal, temporal, and dangular share one formal verification registry with zero ID collisions.

## [2026-12-10] decision | Verify temporal_prop via 3-layer hybrid strategy (TLC differential oracle, reference meta-PBT, and self-dogfooding protocol suites)

- Context: Domain models migrated cleanly from TLA+ into pure-Dart `temporal_prop`, raising the question of whether `temporal_prop` itself should rely solely on self-verification or retain TLC differential checks. Pure self-checking risks circular blind spots if Tarjan SCC, fairness, or past-time bit-packing has a flaw.
- Decision: Keep a compact external TLC differential anchor (`verification/tla/differential/Differential.tla` and `tlc_differential_test.dart`) for engine semantics (Layer 1), pair it with independent denotational/algebraic meta-PBT (`meta_laws_test.dart`, Layer 2), and add self-dogfooding `ModelScenario` suites (Pass/Negative/Witness) plus `TemporalSpecBridge` offline ptLTL checks (`self_verification_protocols_test.dart`, Layer 3).
- Consequences: Domain packages avoid TLA+ duplication while the verification engine itself stays cross-checked by an independent solver and deliberate negative controls.
- References: [`tlc_differential_test.dart`](../../../verification/test/tlc_differential_test.dart), [`meta_laws_test.dart`](https://github.com/dfdgsdfg/temporal_prop/blob/main/packages/temporal_prop/test/meta_laws_test.dart), [`self_verification_protocols_test.dart`](https://github.com/dfdgsdfg/temporal_prop/blob/main/packages/temporal_prop/test/self_verification_protocols_test.dart), [Engine Self-Verification](spec.md#engine-self-verification-3-layer-strategy).

## [2026-12-14] decision | Establish pinned zero-dependency Lean 4 verification harness under verification/lean

- Context: Finite model checking in `temporal_prop` cannot prove unbounded inductive properties such as arbitrary-trace ptLTL soundness, arbitrary-depth `CancelToken` normalization, `CommandCoordination` partial join-semilattice associativity, or `CommandPlan` interaction-tree laws.
- Decision: Create a zero-dependency Lean 4 project (`leanprover/lean4:v4.36.0`) under `verification/lean/` pinned in `verification/toolchain.lock.json`, pair it with a pure Dart evidence classifier (`verification/lean_evidence.dart`) and runner (`verification/check_lean.dart`) enforcing `Verification/Audit.lean` (`#print axioms` with zero `sorryAx` and allowed axioms `{propext, Classical.choice, Quot.sound}`), and wire it into CI alongside `formal`.
- Consequences: Algebraic and verifier-soundness theorems gain machine-checked kernel evidence reproducible across checkouts without adding Mathlib download weight or conflating finite model checking with unbounded proofs.
- References: [Lean Boundary](spec.md#lean-boundary), [Lean 4 mechanization catalog](../../algebra/spec.md#lean-4-mechanization-catalog), [`check_lean.dart`](../../../verification/check_lean.dart).
