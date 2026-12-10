---
name: temporal-prop-modeling
description: >-
  Design TemporalSpec rules, native Dart TLA+-style ModelChecker suites,
  composed built-in models, and TemporalRefinement PBT bridges with
  temporal_prop. Use when verifying async races, dispose ordering, or
  cross-boundary protocols like Pigeon or MethodChannel.
---

# Temporal Modeling & Verification (`temporal_prop`)

Follow this workflow to turn informal lifecycle or concurrency requirements
into checked specs, finite models, and live property tests.

## 1. Author One Algebraic `TemporalSpec`

Combine focused properties with `+` or `TemporalSpec.all`:

- **Safety invariants**: `TemporalSpec.invariant('Name', holds: ...)` and
  `TemporalSpec.never('Name', ...)`.
- **Two-state transitions**: `TemporalSpec.transition('Name', (prev, next, s) => ...)`.
- **Past-time LTL rules**: `TemporalSpec.always('Name', (t) => t.once(...).implies(...))`
  for ordering checks (for example, no `Emit` after `close()` or `dispose()`).
- **Liveness**: `TemporalSpec.leadsTo('Name', trigger: ..., target: ...)` and
  `TemporalSpec.eventually(...)`.
- Attach runtime monitors inside Dart `assert` blocks (`TemporalRegistry.attachSpec`
  or `spec.createMonitor`) so release AOT builds strip all monitor overhead.

## 2. Model-Check with `ModelChecker.verifySuite`

Lift the spec onto a small finite `TemporalModel<S>` via `.withSpec(spec, project: ...)`:

- Declare legitimate completion states with `isTerminalState` so `checkDeadlock`
  flags only unintended deadlocks.
- Attach `FairnessConstraint.weakFair` / `strongFair` for liveness properties.
- Verify a Pass / Negative-control / Witness matrix with `ModelChecker.verifySuite`:
  - `ModelScenario.pass` for the compliant design.
  - `ModelScenario.negative` (`ModelExpectation.violatesInvariant(...)`,
    `violatesTransition(...)`, `violatesLiveness(...)`) to confirm guards or
    cleanup ordering actually matter.
  - `ModelScenario.witness` (`ModelWitness`) to prove critical states are
    reachable.

## 3. Compose Batteries-Included Stdlib Models

Compose standard modules via `ComposedSystem.compose` when verifying common
runtime boundaries:

- **Stream teardown & buffering**: `StreamResourceModel`
- **Event loop / microtask vs event queue**: `DartAsyncModel`
- **Out-of-order / stale boundary replies (Pigeon, MethodChannel, Isolate)**:
  `MediationChannelModel(profile: MediationProfile.reorderedAndStale)`
- **Domain packs**: `NetworkCacheRetryModel`, `MediaPlaybackSessionModel`

## 4. Bridge to Live Dart Code

- Connect abstract `TemporalModel<M>` to live `[VM]` with `TemporalRefinement`,
  verify step conformance via `runRefinementCheck`, and derive BFS-seeded tests
  with `toGenerator(useBfsPrefixes: true)`.
- For concurrent callback races, schedule async work with `AsyncFuzzController`
  under `AsyncInterleavingMode.concurrent` or `mixed` and shrink inputs via
  `PbtAction.withInput` and `TemporalGenerator.withInitialState`.
- Enforce non-vacuity on passing PBT suites using `requireTriggered`.
