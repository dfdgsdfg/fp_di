---
type: requirement
title: "Model Checking, Composable Stdlib, and Stateful PBT Requirements"
description: "Pure Dart explicit-state BFS model checker with Tarjan SCC WF/SF fairness, built-in Dart/Flutter lifecycle modules, and stateful PBT with async fuzzing, DDMin shrinking, and vacuity guards."
tags: [verification, model-checker, stdlib, pbt, fairness]
id_prefix: "VR-MC"
---

# Model Checking, Composable Stdlib, and Stateful PBT Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Online runtime monitoring verifies only traces actually executed during runs.
Rare async interleavings, cooperative cancellation races, widget rebuild or
dispose windows, and starvation cycles require both systematic state-space
exploration and randomized stateful fuzzing. Furthermore, re-encoding Dart's
microtask queue, Flutter's widget rendering phases, and mediation reordering in
every standalone model creates high authoring cost and modeling drift.

`temporal_prop` provides a pure Dart explicit-state model checker, built-in
composable runtime environment modules with tunable abstraction profiles, and a
stateful property-based test runner that reuses attached runtime monitors as
the test oracle.

## Scope

- Pure Dart explicit-state `ModelChecker` supporting Quint-style non-determinism
  (`ModelAction.nondet` / `oneOf`), shortest-counterexample BFS for safety and
  transitions, and TLA+ stuttering plus Tarjan SCC `WF`/`SF` fairness pruning
  with Lasso counterexample extraction for liveness.
- Built-in composable `stdlib` modules (`ComposedSystem`, `DartAsyncModel`,
  `FlutterWidgetModel`, `MediationChannelModel`) with abstraction profiles to
  bound state-space size.
- Stateful PBT (`temporalPropertyTest`) with `AsyncFuzzController` out-of-order
  completion interleaving, deterministic seeded replay, DDMin + single-step
  shrinking, and `requireTriggered` vacuity checks.
- Ephyra-inspired paired exploration (`TemporalSpec` oracle paired with
  `TemporalGenerator<VM>`), per-action guard/execution statistics
  (`PbtActionStats`), distribution tags (`PbtContext.classify` / `tag`),
  JSON observability reports, run-to-run hill-climbing diffs
  (`TemporalPbtDiff`), counterexample corpus serialization/replay, and a pure
  Dart agent CLI (`agents/scripts/temporal_hunt.dart`) with Dart VM line
  coverage integration.
- End-to-end pilot verification on `examples/membership_episode_example`.

## Out of Scope

- Parsing raw TLA+ SANY text files or replacing JVM TLC for multi-million-state
  parallel checks.
- Online runtime monitor implementation details, owned by
  [Runtime monitor](../monitor/requirements.md).
- Package layout and Flutter widget-tree adapters, owned by
  [Project architecture](../architecture/requirements.md).

## User Stories

- <a id="r-us-vr-mc-001"></a>**R-US-VR-MC-001** — As a state-machine author, I want to run bounded explicit-state safety and liveness model checks directly inside `dart test` without a JVM or separate spec language, so that design defects fail with shortest safety traces or fair Lasso cycles.
- <a id="r-us-vr-mc-002"></a>**R-US-VR-MC-002** — As a Flutter architect, I want built-in composable models of Dart's async event loop, Flutter's widget rendering lifecycle, and mediation channels, so that custom VM models inherit accurate platform semantics and built-in invariants automatically.
- <a id="r-us-vr-mc-003"></a>**R-US-VR-MC-003** — As a developer testing a real async ViewModel, I want seeded stateful PBT with out-of-order Future fuzzing, automatic sequence shrinking, and vacuity checks, so that concurrency bugs shrink to minimal reproducers without writing duplicate test assertions.
- <a id="r-us-vr-mc-004"></a>**R-US-VR-MC-004** — As a developer or coding agent, I want an immutable `TemporalSpec` oracle paired with an evolvable `TemporalGenerator` and structured coverage, action-guard, and tag-distribution telemetry, so that generator rewrites can hill-climb into deeper unreached paths without weakening the specification.

## Use Cases

- <a id="r-uc-vr-mc-001"></a>**R-UC-VR-MC-001** — Verify safety and liveness with explicit fairness
  - Actor: model author or automated test suite
  - Trigger: calling `ModelChecker.verify(model)`
  - Preconditions: `TemporalModel<S>` with value equality (`==`/`hashCode`) on `S` and finite bounds (`maxStates`, `maxDepth`)
  - Main flow: BFS **MUST** check `invariants` on every discovered state and `transitions` on every edge, returning the shortest safety counterexample on failure. For each `LeadsToProperty` or `EventuallyProperty`, the checker **MUST** detect both stuttering states (deadlocks or states with no enabled fair action) and fair cycles (non-trivial Tarjan SCCs surviving Emerson-Lei `WF` and `SF` pruning) inside the `¬target` subgraph, returning an explicit Lasso counterexample with `lassoLoopStartIndex`.
  - Alternative flows: Reaching `maxStates` or `maxDepth` **MUST** mark `result.truncated = true` so callers do not confuse bounded exploration with an unbounded proof.
  - Postcondition: Weak fairness (`WF`) and strong fairness (`SF`) produce distinct, mathematically accurate liveness outcomes.

- <a id="r-uc-vr-mc-002"></a>**R-UC-VR-MC-002** — Compose custom VM models with built-in runtime modules
  - Actor: model author
  - Trigger: calling `ComposedSystem.compose(...)` with `DartAsyncModel`, `FlutterWidgetModel`, `MediationChannelModel`, and custom `TemporalModule`s
  - Preconditions: Modules using value-equal immutable states and selected abstraction profiles (`AsyncProfile`, `WidgetProfile`, `MediationProfile`)
  - Main flow: `ComposedSystem` **MUST** form the Cartesian product of initial states, lift local actions, fairness, invariants, and liveness while preserving each module's reified state type, allow suppressing local actions replaced by synchronized cross-module `syncActions`, and enforce built-in invariants (`boundedMicrotaskQueue`, `microtaskQueueDrains`, `noSyncEmitDuringBuild`, `noUpdateAfterDispose`). `DartAsyncModel(eventLoop)` **MUST** drain `microtaskQueue` completely before firing `eventQueue` items.
  - Alternative flows: Coarse profiles (`AsyncProfile.awaitOnly`, `WidgetProfile.mountDispose`, `MediationProfile.fifo`) reduce state space when fine-grained frame or microtask interleaving is unnecessary.
  - Postcondition: Cross-boundary races (stale in-place hop after cooperative cancellation, synchronous emit during `build`, update after `dispose`, stuck `busy`) fail exhaustively during model checking.

- <a id="r-uc-vr-mc-003"></a>**R-UC-VR-MC-003** — Run stateful PBT with async fuzzing, shrinking, and vacuity checks
  - Actor: ViewModel test suite
  - Trigger: calling `temporalPropertyTest<VM>(...)`
  - Preconditions: Real VM attached to a `TemporalMonitor` and fake async boundaries wired to `AsyncFuzzController`
  - Main flow: The runner **MUST** execute `runs` seeded trials of up to `maxSteps`, interleaving weighted guarded `PbtAction`s with out-of-order `AsyncFuzzController` completions and error injections. On any `TemporalViolation`, the runner **MUST** deterministically replay and shrink the recorded step sequence via DDMin and single-step elimination while preserving the exact failing `propertyName`, then throw `TemporalPropertyFailure` with the seed and minimal steps. After all trials pass, the runner **MUST** verify every property in `requireTriggered` triggered at least once and throw `TemporalVacuityFailure` otherwise.
  - Alternative flows: `shrink: false` skips minimization and reports the original failing sequence immediately.
  - Postcondition: Failing async ViewModel bugs yield compact, seed-reproducible counterexamples, and untested properties cannot pass vacuously.

- <a id="r-uc-vr-mc-004"></a>**R-UC-VR-MC-004** — Run inductive generator hill-climbing paired with an immutable oracle
  - Actor: developer or coding agent
  - Trigger: running a `TemporalGenerator<VM>` via `runTemporalGenerator` or `agents/scripts/temporal_hunt.dart` (`run`, `diff`, `replay`)
  - Preconditions: Fixed `TemporalSpec` oracle attached to the target VM and an evolvable `TemporalGenerator<VM>`
  - Main flow: Execution **MUST** collect per-action statistics (`attempts`, `guardBlocked`, `executed`), `classify`/`tag` distribution histograms, and per-property vacuity status (`triggers == 0`) into a JSON-serializable report. Comparing two reports via `TemporalPbtDiff` **MUST** compute deltas for property triggers, resolved vacuous properties, action executions, and classification tags. Any failure **MUST** serialize into a deterministic `TemporalCounterexampleRecord` JSON artifact replayable by `replayCounterexample`. The CLI `run --coverage --json` **MUST** combine Dart VM line coverage (uncovered line ranges per file) with temporal/action telemetry in pure Dart without external toolchains.
  - Alternative flows: An autonomous agent loop **MUST NOT** modify the `TemporalSpec` oracle or production VM while rewriting the generator; detected violations are triaged and promoted to fixed regression tests.
  - Postcondition: Generator rewrites are guided by quantitative coverage and temporal-vacuity feedback, and discovered failures remain deterministically reproducible from corpus JSON files.

## Verification

- <a id="v-t-vr-mc-001"></a>**V-T-VR-MC-001** `[test]` Given a state machine with multiple paths to an invariant violation, when `ModelChecker.verify` runs, then it returns the shortest BFS counterexample. Covers: R-US-VR-MC-001, R-UC-VR-MC-001.
- <a id="v-t-vr-mc-002"></a>**V-T-VR-MC-002** `[test]` Given liveness models without fairness, with `WF`, and with `SF` on an oscillating action, when `ModelChecker.verify` runs, then stuttering fails without fairness, `WF` passes continuously enabled progress while failing intermittent enablement, and `SF` passes intermittent enablement. Covers: R-US-VR-MC-001, R-UC-VR-MC-001.
- <a id="v-t-vr-mc-003"></a>**V-T-VR-MC-003** `[test]` Given `ComposedSystem` combining `DartAsyncModel`, `FlutterWidgetModel`, and `MediationChannelModel`, when microtask/event priority, synchronous emit during `build`, and post-dispose update are checked, then valid compositions pass and defective negative controls fail the matching built-in invariant. Covers: R-US-VR-MC-002, R-UC-VR-MC-002.
- <a id="v-t-vr-mc-004"></a>**V-T-VR-MC-004** `[test]` Given `temporalPropertyTest` with `AsyncFuzzController`, when a buggy VM leaves `status` stuck in `busy` on error, then DDMin shrinking reduces the counterexample to minimal steps; when fixed, trials pass with coverage; when a required property never triggers, `TemporalVacuityFailure` is thrown. Covers: R-US-VR-MC-003, R-UC-VR-MC-003.
- <a id="v-t-vr-mc-005"></a>**V-T-VR-MC-005** `[test]` Given `examples/membership_episode_example`, when runtime `assert`, 150-run PBT with negative controls, and `Widget ⊗ DartAsync ⊗ Mediation ⊗ EpisodeVM` composed model checking run, then fixed implementations pass with non-vacuous coverage and each deliberate defect (missing `try/finally`, skipped generation guard, play without access) is detected and shrunk. Covers: R-US-VR-MC-001, R-US-VR-MC-002, R-US-VR-MC-003, R-UC-VR-MC-001, R-UC-VR-MC-002, R-UC-VR-MC-003.
- <a id="v-t-vr-mc-006"></a>**V-T-VR-MC-006** `[test]` Given a shallow `TemporalGenerator` and an improved `TemporalGenerator` paired with the same `TemporalSpec`, when reports are collected and compared with `TemporalPbtDiff`, then the shallow report exposes vacuous properties and guard-blocked actions, the diff reports positive trigger/tag deltas, and a failing counterexample round-trips through JSON corpus serialization and `replayCounterexample`. Covers: R-US-VR-MC-004, R-UC-VR-MC-004.
- <a id="v-t-vr-mc-007"></a>**V-T-VR-MC-007** `[test]` Given the pure Dart `agents/scripts/temporal_hunt.dart` CLI, when invoked with `run --coverage --json` and `diff` against the pilot target, then it emits structured JSON containing Dart VM line coverage, uncovered line ranges, temporal vacuity stats, action guard counts, and hill-climbing deltas. Covers: R-US-VR-MC-004, R-UC-VR-MC-004.
