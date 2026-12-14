---
type: requirement
title: "Formal Verification Requirements"
description: "Model scope, reproducibility, and evidence obligations for lifecycle verification."
tags: [verification, formal, lifecycle, temporal, signal, dangular]
id_prefix: "VR-FORM"
legacy_id_prefixes: [VR-FM, VR-DFM]
---

# Formal Verification Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Examples and unit tests exercise selected histories. Ownership and reconciliation
also depend on histories that are difficult to anticipate: delayed acquisition,
publisher withdrawal, optional absence, rollback, and scope disposal. A useful
formal model exposes those histories without confusing abstract correctness with
correctness of unrestricted Dart callbacks.

## Scope

- Bounded transition checking of the serialized Dart lifecycle profile.
- Safety properties, conditional liveness, negative controls, and model-to-code mapping.
- Reproducible evidence and translation of counterexamples into regression fixtures.
- Conditions for optional algebraic proofs.
- Bounded TLA+ differential validation (`Differential.tla`) comparing `temporal_prop`'s pure-Dart `ModelChecker` against TLC on safety, stuttering, `WF`, and `SF` liveness.
- Pure-Dart `temporal_prop` `ModelScenario` suites covering `temporal_prop` (`Obligation`, `AdapterLifecycle`), `fp_signal`/`fp_listenable` (`Listenable`), `fp_di` (nine lifecycle models), and `dangular` (`StateMachine`, `Router`, `Overlay`, `FpDiSession`) with conforming, progress, and fault-injected negative controls.

## Out of Scope

- Proving arbitrary resource adapters, OS behavior, Flutter rendering, or external I/O reversible.
- Full paper mechanization, Cordis compatibility, per-node inertia, and arbitrary cyclic optional feedback.
- Claiming Dart refinement from a bounded model pass.
- Installing tools or implementing the model as part of authoring these documents.

## User Stories

- <a id="r-us-vr-form-001"></a>**R-US-VR-FORM-001** — As a runtime maintainer, I want lifecycle counterexamples tied to code boundaries, so that model findings can detect implementation defects.
- <a id="r-us-vr-fm-001"></a>**R-US-VR-FM-001** — As a maintainer of `temporal_prop`, I want bounded pure-Dart models with negative controls for obligation and Flutter adapter lifecycles, so that timer leaks, double-reports, and listener leaks are caught before release.
- <a id="r-us-vr-fm-002"></a>**R-US-VR-FM-002** — As a user of the pure-Dart `ModelChecker`, I want a differential check against TLC on shared safety and `WF`/`SF` liveness models, so that Tarjan SCC fairness pruning matches standard TLA+ semantics.
- <a id="r-us-vr-dfm-001"></a>**R-US-VR-DFM-001** — As a maintainer of `dangular`, I want bounded pure-Dart model verification with fault-injected negative controls for state-machine cancellation, FIFO router stacks, priority overlay scheduling, and `fp_di` session teardown, so that subtle race conditions are caught before release.

## Use Cases

- <a id="r-uc-vr-form-001"></a>**R-UC-VR-FORM-001** — Check a lifecycle model
  - Actor: verification runner
  - Trigger: a change to ownership, ordering, eligibility, or reconciliation
  - Preconditions: explicit model bounds and assumptions
  - Main flow: the runner MUST check specified safety properties and a separately configured conditional liveness obligation.
  - Alternative flows: timeout, evaluation error, missing tools, or incomplete search MUST produce an incomplete/failed result.
  - Postcondition: evidence identifies the exact checked model and properties, not the whole package.

- <a id="r-uc-vr-form-002"></a>**R-UC-VR-FORM-002** — Establish a meaningful oracle
  - Actor: model author
  - Trigger: a new property or changed transition
  - Preconditions: executable model
  - Main flow: a deliberate defect MUST yield the expected named counterexample; the conforming configuration MUST pass the same property.
  - Alternative flows: a parser/tool error MUST NOT count as successful defect detection.
  - Postcondition: corresponding concrete fixtures and source mappings identify the affected contract.

- <a id="r-uc-vr-form-003"></a>**R-UC-VR-FORM-003** — Reproduce and qualify evidence
  - Actor: maintainer
  - Trigger: publishing a verification result
  - Preconditions: captured run output
  - Main flow: results MUST include tool identity, model/config hashes, bounds, assumptions, enabled properties, completion status, and source correspondence.
  - Alternative flows: a Lean proof MAY support algebraic claims only with explicit hypotheses and an audited axiom set; unproved placeholders MUST NOT close a claim.
  - Postcondition: another checkout can reproduce the stated result and its limits.

- <a id="r-uc-vr-form-004"></a>**R-UC-VR-FORM-004** — Run pinned Lean 4 kernel proofs and axiom audit
  - Actor: verification runner or CI job
  - Trigger: running `dart run verification/check_lean.dart`
  - Preconditions: pinned toolchain in `verification/toolchain.lock.json` (`lean`) and `verification/lean/lean-toolchain`
  - Main flow: The runner **MUST** verify the installed `lean` version matches `verification/toolchain.lock.json`, execute `lake build` and `lake env lean Verification/Audit.lean`, extract every `#print axioms` obligation, reject any `sorryAx` or non-standard axiom outside `{propext, Classical.choice, Quot.sound}`, and emit `output/verification/lean-<runId>/report.json`.
  - Alternative flows: A missing or mismatched Lean toolchain **MUST** exit with code 2. Build failures, `sorry` warnings, missing audited theorems, or disallowed axioms **MUST** exit with code 1.
  - Postcondition: All kernel-checked theorems pass with explicit source hashes and audited axiom reports.

- <a id="r-uc-vr-fm-001"></a>**R-UC-VR-FM-001** — Run pinned TLC differential smoke scenarios with complete evidence validation
  - Actor: maintainer or CI runner
  - Trigger: running `dart run verification/check.dart` (with optional `--fetch` and `--scenario NAME`)
  - Preconditions: Java 11+ on `PATH`, `verification/toolchain.lock.json`, and `verification/tla/differential/`
  - Main flow: The runner **MUST** verify the TLC jar SHA-256 against `verification/toolchain.lock.json`, execute each selected conforming, violation, and witness differential scenario, classify TLC logs strictly (`pass`, `invariant`, `temporal`, `incomplete`), reject tool/parse errors or truncated traces as `incomplete`, verify report completeness via `verification/evidence.dart`, and emit `output/verification/<runId>/report.json`.
  - Alternative flows: A missing or mismatched jar or unknown `--scenario` **MUST** exit with code 2. Any incomplete or unexpected outcome **MUST** exit with code 1.
  - Postcondition: Passing runs produce reproducible, checksum-verified differential evidence manifests.

- <a id="r-uc-vr-fm-002"></a>**R-UC-VR-FM-002** — Verify `TemporalMonitor` obligation lifecycle in the `Obligation` model
  - Actor: pure-Dart `ModelChecker`
  - Trigger: running `Obligation*` scenarios in `verification/test/tla_port_small_models_test.dart`
  - Preconditions: `Obligation` `ModelScenario` suite in `verification/test/tla_port_small_models_test.dart`
  - Main flow: Conforming configurations **MUST** prove `TypeOK`, `NoDanglingTimerAfterResolveOrDispose`, `AtMostOneActiveTimer`, `NoFalsePositiveOnWeakDispose`, and `StrongDisposeDetectsOpenObligation`, plus liveness `ObligationEventuallySettles` under weak fairness. Negative controls (deliberate fault switches such as forgetting to cancel the timer on resolve/dispose or ignoring `allowDispose`) **MUST** fail with their exact expected invariant or temporal violation.
  - Alternative flows: Bounds remain finite and explicit in the scenario suite.
  - Postcondition: Core obligation and timer state transitions are exhaustively checked within bounds.

- <a id="r-uc-vr-fm-003"></a>**R-UC-VR-FM-003** — Verify Flutter adapter lifecycle in the `AdapterLifecycle` model
  - Actor: pure-Dart `ModelChecker`
  - Trigger: running `Adapter*` scenarios in `verification/test/tla_port_small_models_test.dart`
  - Preconditions: `AdapterLifecycle` `ModelScenario` suite in `verification/test/tla_port_small_models_test.dart`
  - Main flow: Conforming configurations **MUST** prove `TypeOK`, `NoObserverLeakAfterDetach`, `NoPostFrameUpdateAfterDispose`, and `TimerCountNonNegativeAndAccurate` across `attach`, `buildStart`/`postFrame`/`idle`, `didUpdateWidget`, `timerCreate`/`fire`/`cancel`, and `detach`. Negative controls (for example omitting the post-frame `_attached`/disposed guard or double-decrementing a canceled timer) **MUST** violate the matching invariant.
  - Alternative flows: Flutter engine scheduling stays abstracted to explicit `build`/`postFrame`/`detach` transitions.
  - Postcondition: Flutter observer and async-zone lifecycle invariants are formally checked.

- <a id="r-uc-vr-fm-004"></a>**R-UC-VR-FM-004** — Differentially validate Dart `ModelChecker` against TLC
  - Actor: verification test suite
  - Trigger: running the differential checker script or test
  - Preconditions: Shared finite protocol models (`Oscillator` for `WF` vs `SF` fairness, `BoundedCounter` for safety, `RequestLifecycle` for stuttering) defined in both `verification/tla/differential/Differential.tla` and Dart `TemporalModel`
  - Main flow: For every shared scenario (conforming, stuttering without fairness, `WF` vs `SF` contrast, self-loop `<<A>>_s` fairness, and safety violation), `temporal_prop`'s `ModelChecker` **MUST** produce the exact same verdict (`pass`, `invariant`, or `temporal`) as TLC's scenario specification.
  - Alternative flows: When TLC is available locally, the check runs both TLC and Dart `ModelChecker` live and compares outcomes directly.
  - Postcondition: Semantic agreement between `ModelChecker` and TLC is verified automatically.

- <a id="r-uc-vr-dfm-001"></a>**R-UC-VR-DFM-001** — Model-check `dangular` concurrency, routing, overlay, and `fp_di` session protocols
  - Actor: pure-Dart `ModelChecker`
  - Trigger: checking `StateMachine`, `Router`, `Overlay`, and `FpDiSession` suites in `verification/test/tla_port_small_models_test.dart`
  - Preconditions: finite state bounds declared in each scenario builder
  - Main flow: Every positive `Conforming` and `Progress` scenario **MUST** pass with zero invariant or temporal violations. Every negative `Neg*` scenario **MUST** fail with its exact named invariant or single-property temporal violation and a complete counterexample trace.
  - Alternative flows: If a negative control passes unexpectedly or triggers a different violation than expected, `assertAllMatched()` **MUST** fail the run.
  - Postcondition: Safety invariants and liveness obligations are verified within stated finite bounds and proven sensitive to real faults.

## Verification

- <a id="v-t-vr-form-001"></a>**V-T-VR-FORM-001** `[test]` Given the finite conforming configurations, when model checking completes, then all enabled safety properties and the conditional liveness check pass within the declared bounds. Covers: R-UC-VR-FORM-001.
- <a id="v-t-vr-form-002"></a>**V-T-VR-FORM-002** `[test]` Given deliberately defective configurations, when each runs, then the expected property is violated with a usable trace; paired conforming runs pass and tool errors fail the harness. Covers: R-US-VR-FORM-001, R-UC-VR-FORM-002.
- <a id="v-t-vr-form-003"></a>**V-T-VR-FORM-003** `[test]` Given retained counterexample scenarios, when corresponding Dart regressions execute, then their observable assertions match the mapped lifecycle criteria. Covers: R-US-VR-FORM-001, R-UC-VR-FORM-002.
- <a id="v-t-vr-form-004"></a>**V-T-VR-FORM-004** `[test]` Given a verification report, when the evidence harness checks it, then required metadata is present and absent/partial runs cannot be classified as passed. Covers: R-UC-VR-FORM-003.
- <a id="v-t-vr-form-005"></a>**V-T-VR-FORM-005** `[test]` Given `verification/lean_evidence.dart` fixtures and the `verification/lean/` proof project, when `dart run agents/scripts/test_core.dart verification/test/lean_evidence_test.dart` and `dart run verification/check_lean.dart` execute, then the evidence classifier rejects `sorryAx`, non-standard axioms, and missing fields while the pinned Lean 4 build and axiom audit exit 0 with zero `sorryAx`. Covers: R-UC-VR-FORM-003, R-UC-VR-FORM-004.
- <a id="v-t-vr-fm-001"></a>**V-T-VR-FM-001** `[test]` Given `verification/evidence.dart` and its fixture suite, when `dart run agents/scripts/test_core.dart verification/test` executes, then complete, missing-field, tool-error, cut-trace, and unexpected-negative evidence fixtures classify accurately. Covers: R-US-VR-FM-001, R-UC-VR-FM-001.
- <a id="v-t-vr-fm-002"></a>**V-T-VR-FM-002** `[test]` Given `Obligation` conforming, progress, and negative scenarios in `verification/test/tla_port_small_models_test.dart`, when `ModelChecker.verifySuiteParallel` runs, then conforming and progress scenarios pass and every negative control triggers its exact expected violation with a complete trace. Covers: R-US-VR-FM-001, R-UC-VR-FM-002.
- <a id="v-t-vr-fm-003"></a>**V-T-VR-FM-003** `[test]` Given `AdapterLifecycle` conforming, progress, and negative scenarios in `verification/test/tla_port_small_models_test.dart`, when `ModelChecker.verifySuiteParallel` runs, then conforming and progress scenarios pass and every negative control triggers its exact expected violation. Covers: R-US-VR-FM-001, R-UC-VR-FM-003.
- <a id="v-t-vr-fm-004"></a>**V-T-VR-FM-004** `[test]` Given shared finite safety, stuttering, `WF`, and `SF` scenarios, when both TLC (`verification/check.dart` over `verification/tla/differential/Differential.tla`) and `temporal_prop`'s `ModelChecker` run via the differential test, then every scenario yields identical pass/violation verdicts. Covers: R-US-VR-FM-002, R-UC-VR-FM-001, R-UC-VR-FM-004.
- <a id="v-t-vr-dfm-001"></a>**V-T-VR-DFM-001** `[test]` Given `StateMachine` scenarios (`StateMachineConforming`, `StateMachineProgress`, `StateMachineNegStaleEmit`, `StateMachineNegDropHangsCompleter`) in `verification/test/tla_port_small_models_test.dart`, when checked by `ModelChecker`, then positive scenarios pass and negative fault switches trigger their exact expected invariant and temporal violations. Covers: R-US-VR-DFM-001, R-UC-VR-DFM-001.
- <a id="v-t-vr-dfm-002"></a>**V-T-VR-DFM-002** `[test]` Given `Router` scenarios (`RouterConforming`, `RouterProgress`, `RouterNegEmptyPop`, `RouterNegDetachedMutates`) in `verification/test/tla_port_small_models_test.dart`, when checked by `ModelChecker`, then stack non-emptiness, detached-proxy isolation, and FIFO queue settlement pass and fault switches trigger their exact expected violations. Covers: R-US-VR-DFM-001, R-UC-VR-DFM-001.
- <a id="v-t-vr-dfm-003"></a>**V-T-VR-DFM-003** `[test]` Given `Overlay` scenarios (`OverlayConforming`, `OverlayProgress`, `OverlayNegPersistentConsumesBack`, `OverlayNegDeadTargetStalls`) in `verification/test/tla_port_small_models_test.dart`, when checked by `ModelChecker`, then single-active scheduling, back-button precedence, and dead-target drain liveness pass and fault switches trigger their exact expected violations. Covers: R-US-VR-DFM-001, R-UC-VR-DFM-001.
- <a id="v-t-vr-dfm-004"></a>**V-T-VR-DFM-004** `[test]` Given `FpDiSession` scenarios (`FpDiSessionConforming`, `FpDiSessionProgress`, `FpDiSessionNegDisposeBeforeSwitch`, `FpDiSessionNegNoDetach`) in `verification/test/tla_port_small_models_test.dart`, when checked by `ModelChecker`, then teardown ordering invariants pass and fault switches trigger `WidgetNeverReadsDisposingScope` and `NoRouterMutationAfterSessionClose`. Covers: R-US-VR-DFM-001, R-UC-VR-DFM-001.
