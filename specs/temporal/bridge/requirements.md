---
type: requirement
title: "Spec-to-Model Bridge and Refinement Verification Requirements"
description: "Single-source TemporalSpec projection onto TemporalModel (including past-time product automata), refinement conformance, trace validation, counterexample replay, and model-guided PBT."
tags: [verification, bridge, refinement, trace-validation, pbt, model-checker]
id_prefix: "VR-BR"
---

# Spec-to-Model Bridge and Refinement Verification Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Currently, `TemporalSpec` (for runtime monitoring and PBT on concrete ViewModels)
and `TemporalModel` (for exhaustive `ModelChecker` exploration on abstract states)
remain separate artifacts. Developers must restate identical temporal properties
twice, and no automated mechanism checks whether a concrete ViewModel conforms
to its abstract `TemporalModel` or reproduces model-checker counterexamples.

This topic specifies a zero-dependency bridge inside `packages/temporal_prop`
that shares properties from `TemporalSpec` into `TemporalModel`, verifies
refinement conformance and recorded traces, replays model counterexamples onto
concrete ViewModels, and derives model-guided PBT generators with BFS-prefix
seeding.

## Scope

- Property projection (`TemporalModel.withSpec` / `TemporalSpecBridge`) that
  lifts `AlwaysProperty`, `TransitionProperty`, `LeadsToProperty`, and
  `EventuallyProperty` from a `TemporalSpec` onto a `TemporalModel<M>` via a
  pure snapshot projection function.
- Finite-state past-time product automaton support inside `ModelChecker` so
  `TemporalSpec` invariants using `once`, `historically`, `previously`, and
  `since` run exhaustively without rewriting formulas.
- Refinement mapping (`TemporalRefinement<VM, M>`) connecting a `TemporalModel<M>`
  to a concrete `VM` via an abstraction function `abstractOf(vm)` and action
  bindings.
- Online step-by-step refinement conformance PBT with DDMin shrinking and
  Quint-style offline trace validation (`validateTrace`) with optional
  stuttering tolerance.
- Automated replay of `ModelCheckResult<M>` counterexamples onto concrete VMs
  with structured outcome classification (`confirmed`, `diverged`,
  `notReproduced`).
- Model-guided `TemporalGenerator<VM>` derivation and BFS-prefix seeding for
  reaching guarded deep states before randomized async fuzzing.
- Pilot integration tests in `packages/temporal_prop/test/` and
  `examples/membership_episode_example/test/`.

## Out of Scope

- Automatic extraction of `TemporalModel` state transitions from arbitrary Dart
  ASTs or bytecode via `build_runner` or static symbolic execution.
- Runtime wall-clock `Duration` timeout verification inside untimed explicit-state
  `ModelChecker` BFS (owned by [Runtime monitor](../monitor/requirements.md)).
- External JVM TLC execution, owned by
  [Formal self-verification](../../verification/formal/requirements.md).

## User Stories

- <a id="r-us-vr-br-001"></a>**R-US-VR-BR-001** — As a developer, I want to declare temporal properties once in a `TemporalSpec` and check them in both runtime/PBT and `ModelChecker` (including past-time operators), so that properties never drift between specifications.
- <a id="r-us-vr-br-002"></a>**R-US-VR-BR-002** — As a state-machine architect, I want to bind a `TemporalModel` to a concrete ViewModel through a refinement mapping and validate both live PBT executions and recorded traces, so that model-to-code drift fails immediately.
- <a id="r-us-vr-br-003"></a>**R-US-VR-BR-003** — As a maintainer triaging a `ModelChecker` failure, I want to replay the abstract counterexample sequence automatically against the real ViewModel, so that I can distinguish real bugs from spurious model abstractions.
- <a id="r-us-vr-br-004"></a>**R-US-VR-BR-004** — As a PBT author, I want to derive a guarded `TemporalGenerator` and BFS deep-state prefixes directly from `TemporalRefinement`, so that async fuzzing reaches deep protocol states without manual generator boilerplate.

## Use Cases

- <a id="r-uc-vr-br-001"></a>**R-UC-VR-BR-001** — Project `TemporalSpec` properties onto `TemporalModel`
  - Actor: model author or automated test suite
  - Trigger: calling `model.withSpec(spec, project: ...)` and passing the result to `ModelChecker.verify`
  - Preconditions: Valid `TemporalSpec<S, N, E, ExtE, ExtN>`, `TemporalModel<M>`, and pure projection callback returning a `TemporalSnapshot`
  - Main flow: The bridge **MUST** lift state invariants, transitions, `LeadsTo`, and `Eventually` properties into the model while preserving property names and existing model properties. When any lifted invariant contains past-time operators (`once`, `historically`, `previously`, `since`), `ModelChecker` **MUST** evaluate a finite-state product automaton combining `M` with the deterministic boolean state of each past-time node so past-time semantics match `PastEvaluator` on every path.
  - Alternative flows: Duplicate property names between existing model properties and the lifted spec **MUST** throw `ArgumentError`. Runtime-only bounds (`within`, `withinSteps`) **MAY** be ignored by untimed `ModelChecker` liveness while keeping the underlying response or eventuality check intact.
  - Postcondition: One `TemporalSpec` serves as the single source of truth across runtime monitoring, PBT, and explicit-state model checking.

- <a id="r-uc-vr-br-002"></a>**R-UC-VR-BR-002** — Verify refinement conformance and validate recorded traces
  - Actor: developer or automated test suite
  - Trigger: calling `runRefinementCheck(refinement, ...)` or `validateTrace(model, trace, ...)`
  - Preconditions: `TemporalRefinement<VM, M>` with `abstractOf` and action bindings covering model actions, or a recorded list of `(actionName?, M)` trace steps
  - Main flow: `runRefinementCheck` **MUST** verify that the initial `abstractOf(vm)` is in `model.initialStates` and that each executed action transitions `prevM` to a state in `action.step(prevM)` (or `prevM` when stuttering is allowed) while also enforcing any attached `TemporalSpec` monitor. On mismatch, the runner **MUST** shrink the failing sequence via DDMin and report `prevM`, `actionName`, `actualNextM`, and `allowedNextStates`. `validateTrace` **MUST** check every step of a recorded trace against `model` and report either `valid: true` or the exact index and reason of the first illegal state or transition.
  - Alternative flows: When `checkGuards: true`, guard disagreement between `action.isEnabled(prevM)` and concrete action guard **MUST** fail as a refinement mismatch. In `assert`-enabled runtime sessions, a host **MAY** attach an optional refinement check inside `assert(...)` with zero release AOT cost.
  - Postcondition: Divergence between abstract `TemporalModel` transitions and concrete `VM` behavior is detected deterministically.

- <a id="r-uc-vr-br-003"></a>**R-UC-VR-BR-003** — Replay `ModelChecker` counterexamples on a concrete ViewModel
  - Actor: developer or CI triage job
  - Trigger: calling `replayModelCounterexample(refinement, modelCheckResult)`
  - Preconditions: A failing `ModelCheckResult<M>` with non-empty `counterexample` and a `TemporalRefinement<VM, M>` whose bindings cover the counterexample action names
  - Main flow: The replayer **MUST** create a fresh concrete `VM`, verify the initial abstract state, execute each step's `actionName` in order (optionally cycling the lasso loop a configurable `lassoUnrolls` count for liveness traces), and check both `abstractOf(vm)` state agreement and attached `TemporalMonitor` violations. The result **MUST** classify the replay as `confirmed` (concrete temporal violation or refinement failure triggered), `diverged` (concrete `abstractOf(vm)` differed from the model trace at step `k`), or `notReproduced` (concrete VM matched all model states with no violation).
  - Alternative flows: Passing a passing `ModelCheckResult` or an unbound action name **MUST** throw `ArgumentError`.
  - Postcondition: Abstract model failures map directly to actionable verdicts on production code.

- <a id="r-uc-vr-br-004"></a>**R-UC-VR-BR-004** — Derive model-guided `TemporalGenerator` and BFS prefixes
  - Actor: developer or `temporal-hunt` agent
  - Trigger: calling `refinement.toGenerator(...)` with optional `prefixStrategy`
  - Preconditions: `TemporalRefinement<VM, M>` bound to a finite `TemporalModel<M>`
  - Main flow: `toGenerator` **MUST** produce a `TemporalGenerator<VM>` whose action guards delegate to `modelAction.isEnabled(abstractOf(vm))` (combined with any user guard) and preserve Ephyra-style action stats, vacuity reporting, and DDMin shrinking. When BFS-prefix seeding is enabled, the generator **MUST** extract deterministic shortest action prefixes from `ModelChecker` to target abstract states, replay a selected prefix on the fresh `VM`, and then run randomized or adversarial async fuzzing from that deep state.
  - Alternative flows: Unreachable target predicates **MUST** report zero extracted prefixes without crashing and fall back cleanly to initial-state exploration.
  - Postcondition: PBT reaches guarded deep protocol states with less manual generator code and fewer wasted disabled action attempts.

## Verification

- <a id="v-t-vr-br-001"></a>**V-T-VR-BR-001** `[test]` Given a `TemporalSpec` containing safety invariants, transitions, `LeadsTo`, and past-time formulas (`once`, `historically`, `previously`, `since`), when projected onto a `TemporalModel` via `withSpec` and verified by `ModelChecker`, then conforming models pass and defective models fail with the exact property name matching `PastEvaluator` semantics. Covers: R-US-VR-BR-001, R-UC-VR-BR-001.
- <a id="v-t-vr-br-002"></a>**V-T-VR-BR-002** `[test]` Given a `TemporalRefinement` pairing a `TemporalModel` with conforming and deliberately defective concrete VMs, when `runRefinementCheck` runs, then the conforming VM passes and each defective VM fails with a DDMin-shrunk sequence reporting `prevM`, `actionName`, `actualNextM`, and `allowedNextStates`. Covers: R-US-VR-BR-002, R-UC-VR-BR-002.
- <a id="v-t-vr-br-003"></a>**V-T-VR-BR-003** `[test]` Given valid traces, stuttered traces, and traces with an illegal initial state or illegal transition, when `validateTrace` runs, then valid traces pass (respecting `allowStuttering`) and invalid traces report the exact first diverging step index. Covers: R-US-VR-BR-002, R-UC-VR-BR-002.
- <a id="v-t-vr-br-004"></a>**V-T-VR-BR-004** `[test]` Given failing `ModelCheckResult` traces (safety prefix and liveness lasso), when `replayModelCounterexample` runs against buggy, divergent, and fixed concrete VMs, then it classifies outcomes accurately as `confirmed`, `diverged`, and `notReproduced`. Covers: R-US-VR-BR-003, R-UC-VR-BR-003.
- <a id="v-t-vr-br-005"></a>**V-T-VR-BR-005** `[test]` Given a multi-stage guarded VM where random walks rarely reach the deep stage, when `refinement.toGenerator` runs with BFS-prefix seeding, then guarded actions stay enabled, deep-state properties trigger non-vacuously, and seeded defects in the deep state are discovered and shrunk. Covers: R-US-VR-BR-004, R-UC-VR-BR-004.
