---
type: log
title: "Model Verification Controls and Scenario Matrix — Decision Log"
description: "Accepted architectural decisions for deadlock detection, constraints, views, symmetry canonicalization, witnesses, and Pass/Negative/Witness ModelScenario suites in temporal_prop."
tags: [temporal, model-checker, deadlock, symmetry, scenarios, log]
---

# Model Verification Controls and Scenario Matrix — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-09] decision | Provide first-class ModelWitness and battery-included ModelScenario matrix instead of inverted-invariant hacks

- Context: TLA+ model suites validate three distinct scenario kinds (clean conformance passes, negative controls expected to violate named properties or deadlock, and reachability witnesses often simulated in TLC by negating a goal invariant), which currently lacked a native test matrix in `temporal_prop`.
- Decision: Add `ModelWitness<S>` directly onto `TemporalModel<S>` (capturing shortest BFS traces on `ModelCheckResult.witnesses`) and provide declarative `ModelScenario` / `ModelExpectation` / `ModelSuiteReport` types plus `verifySuite` and `verifySuiteParallel`.
- Consequences: Witness verification runs in the same BFS pass without fake invariant violations, negative controls assert exact property names and closed lassos, and domain packages can express complete TLA+-style verification tables directly in pure Dart.

## [2026-12-09] decision | Restrict symmetry canonicalization to safety, witness, and deadlock verification

- Context: Quotienting states via `canonicalize` shrinks permutation-heavy state spaces dramatically, yet permuting state components under action-level `WF`/`SF` fairness constraints can synthesize spurious liveness cycles or hide fair escapes unless full automorphism symmetry reduction runs on edges.
- Decision: Allow `TemporalModel.canonicalize` for safety invariants, transition properties, path invariants, reachability witnesses, and deadlock checks, and throw `ArgumentError` if `canonicalize` is combined with non-empty `liveness` or `stateView`.
- Consequences: Safety state-space reductions stay fast and simple to reason about without sacrificing liveness soundness.

## [2026-12-09] decision | Separate deduplication key K from concrete trace state S inside ModelChecker._explore

- Context: Supporting `stateView(S)` (where distinct concrete states share an abstraction key) alongside past-time product automata (`PastStateKey`) and readable counterexample traces requires decoupling graph deduplication identity from trace output values.
- Decision: Parameterize `_explore<S, K>` over deduplication key `K` while storing concrete `S` values separately in `idToState` and keeping unexpanded constraint/truncation boundary nodes excluded from liveness stuttering checks.
- Consequences: Past-time invariants and `stateView` compose cleanly, traces always show concrete `S` values, and constrained explorations set `ModelCheckResult.constrained = true` so callers and scenario assertions distinguish bounded checks from exhaustive passes.
