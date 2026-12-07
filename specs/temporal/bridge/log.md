---
type: log
title: "Spec-to-Model Bridge and Refinement Verification — Decision Log"
description: "Accepted architectural decisions for projecting TemporalSpec onto TemporalModel, finite past-bit product automata, refinement conformance, and BFS-prefix PBT."
tags: [verification, bridge, refinement, log]
---

# Spec-to-Model Bridge and Refinement Verification — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-05] decision | Support past-time `TemporalSpec` invariants in `ModelChecker` via finite boolean product states

- Context: `TemporalSpec` encourages Quint-style past-time combinators (`once`, `historically`, `previously`, `since`), whereas `ModelChecker` originally accepted only stateless invariants over `M`.
- Decision: Expose immutable state snapshots on `PastEvaluator` and lift past-time `TemporalSpec` invariants into a finite product state `(M, PastStateKey)` only when at least one lifted invariant contains past-time operators.
- Consequences: Stateless specs pay zero extra state-space cost, while past-time specs remain reusable as a single source of truth across runtime monitoring, PBT, and explicit-state model checking.

## [2026-12-05] decision | Bridge abstract models and concrete ViewModels through explicit `TemporalRefinement` and Quint-style trace validation

- Context: Static Dart AST extraction cannot faithfully recover abstract state machines from arbitrary async ViewModels without fragile code generation (`build_runner`).
- Decision: Require an explicit pure `abstractOf(vm)` projection and action map in `TemporalRefinement<VM, M>` to drive step-by-step conformance PBT, offline trace validation (`validateTrace`), counterexample replay, and BFS-prefix generator seeding.
- Consequences: Preserves the `build_runner`-free, zero-dependency core contract while closing the drift gap between `TemporalModel` proofs and concrete ViewModel implementations.
