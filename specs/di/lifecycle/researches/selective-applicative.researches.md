---
type: research
title: "Selective Applicative Functors for fp_di"
description: "Comparison of Applicative, Selective, and Monad dependency composition and Under/Over static shape analysis."
tags: [runtime, lifecycle, selective, research]
---

# Selective Applicative Functors for fp_di

## Subject

Conditional effect composition in `Dependency` using Selective Applicative Functors and `Under`/`Over` static shape analysis.

## Why

[Lifecycle requirements](../requirements.md#scope) and [Lifecycle design](../spec.md#shape-algebra) currently allow only unconditional `Applicative` combinations (`zip`, `zipPar`) and runtime-blind value transforms (`map`).
A component cannot branch on a runtime configuration, feature flag, or fallback value without activating both branches' resources and requiring every branch's keys.

## Source

- Andrey Mokhov, Georgy Lukyanov, Simon Marlow, and Jeremie Dimino, *Selective Applicative Functors*, Proc. ACM Program. Lang. 3, ICFP, Article 90 (August 2019), 29 pages. DOI: [10.1145/3341694](https://doi.org/10.1145/3341694).
- Existing `fp_di` AST and interpreter: [`dependency.dart`](../../../../packages/fp_di/lib/src/model/dependency.dart) and [`dependency_runner.dart`](../../../../packages/fp_di/lib/src/runtime/model/dependency_runner.dart).

## Findings

### The Applicative–Monad Expressiveness Gap

Mokhov et al. (2019) place `Selective` strictly between `Applicative` and `Monad` in expressive power and static analyzability:

| Abstraction | Core combinator | Static shape visibility | Conditional effects | `fp_di` suitability |
|---|---|---|---|---|
| `Functor` / `Applicative` | `zip`, `map` | Exact `requires` and `optional` sets | None; all branches run | Supports static gating, but cannot skip effects or branch keys |
| `Selective` | `select`, `branch` | Static `Under` and `Over` bounds | Yes; skips unchosen branch | Preserves static `DiShapeGraph`, `initialize` schedule, and `UndeclaredKeyError` |
| `Monad` | `flatMap` (`A -> Dependency<B>`) | Unknown ahead of execution | Arbitrary dynamic keys | Breaks static `DiShapeGraph`, `Module.requiring`, `Lazy` snapshots, and core-key checks |

### Paper Semantics (§2, §3, §4.1)

1. **Primitive (`§2.1`)**: `select : f (Either a b) -> f (a -> b) -> f b` inspects the sum value first.
   When the value is `Right b`, a **non-rigid** effectful Selective functor skips the second computation (`onLeft`).
   When the value is `Left a`, the runtime evaluates `onLeft` and applies the resulting function to `a`.
2. **Derived branching (`§2.2`)**: `branch : f (Either a b) -> f (a -> c) -> f (b -> c) -> f c` builds on `select`.
   It evaluates either `onLeft` or `onRight`, never both.
   Standard helpers follow directly: `ifS` (`choose`), `whenS` (`when`), and nullable fallback (`orElse`).
3. **Algebraic laws (`§3`)**:
   - **Identity**: `x.select(pure(id))` behaves identically to merging `Right` and `Left`.
   - **Distributivity / Functoriality**: mapping over branches commutes with `select` and `branch`.
   - **Associativity**: nested `select` calls reassociate into one `select` over nested sums.
   - Because `Dependency` steps may own asynchronous effects and cancellation checkpoints, value laws hold on non-canceled executions.
4. **Under/Over static analysis (`§4.1`)**:
   Mokhov et al. analyze any `Selective` program statically by projecting it into two monoids:
   - **`Under`** collects keys that **every** execution path requires (an intersection across branches after unioning the condition).
   - **`Over`** collects keys that **at least one** execution path might read (the union of condition and all branch keys).
   - Every concrete runtime trace `Actual` satisfies `Under ⊆ Actual ⊆ Over`.

### Mapping Under/Over to fp_di Lifecycle Mechanics

`fp_di` performs four distinct static tasks before a component finishes running:

1. **Pre-initialization safety (`UndeclaredKeyError`, `Module.requires`)**:
   Must verify that every key needed on *all* reachable paths is declared somewhere in the scope chain.
   Using `Over` would reject valid production modules that exclude an unused fallback branch's publisher in a variant (`Module.withoutRequiring`).
   Using `Under` ensures declared variants without an unchosen branch key pass `initialize` and `withoutRequiring`.
2. **Initialization ordering (`initialize`) and static visualization (`DiShapeGraph`)**:
   Member `M` might read member `B` in one branch, so `initialize` cannot start `M` before `B` settles without risking a needless miss or race.
   Using `Over` for scheduling edges and `DiShapeGraph.edges` preserves dependency ordering in declaration order without runtime deadlocks.
3. **Runtime gating and branch dormancy**:
   Evaluating the discriminant may pick a branch whose own keys (`requires` or `collectionKeys`) are absent in the scope chain.
   Instead of failing activation with `UnavailableKeyException`, rolling back the discriminant and parking the node dormant (`waiting`) on the missing branch keys keeps `fp_di` reactive when a child or parent scope later publishes the chosen branch's keys.
4. **Withdrawal isolation and in-flight cancellation**:
   - **Committed node**: Only the discriminant and the chosen branch actually ran and read keys.
     Withdrawing a key from an *unchosen* dead branch has zero effect on the active node.
   - **In-flight node**: Before the node settles which branch runs, an external withdrawal of any `Over` key might invalidate the active step.
     Conservative cancellation against `Over` (until commit narrows the read set to actual reads) prevents stale commits.
5. **Memoized activation snapshots (`Dependency.lazy()`)**:
   `Dependency.lazy()` captures external keys at activation time so `Lazy.force()` runs against a consistent snapshot later.
   Capturing `conditionalRequires` as optional (`maybeGet`) during activation records both availability and publisher identities in the owner's committed reads.
   If `force()` later picks a branch whose key was `null` at snapshot time, `force()` throws `UnavailableKeyException`; if that key later appears in the runtime, the owner reactivates and replaces the `Lazy` holder.

## Implications

1. Split `Dependency` static keys into unconditional (`requires`, `collectionKeys`) and conditional (`conditionalRequires`, `conditionalCollectionKeys`, `optional`, `optionalCollectionKeys`) so `Under ∩ conditional = ∅` and `reads = Over`.
2. Expose `DiChoice<L, R>` (`DiLeft`, `DiRight`) alongside canonical `select`/`branch` and Dart ergonomic `choose`/`when`/`orElse` without depending on `fpdart`.
3. Add a branch-unsatisfied outcome to the activation interpreter: roll back any discriminant leases, suppress failure reporting (unless rollback cleanup throws), and track `dynamicWaitTargets` (discriminant reads plus unresolved branch keys) so unrelated transitions do not thrash the dormant node.
4. Extend `DiShapeGraph` with `DiShapeEdgeKind.conditionalRequire` and `DiShapeEdgeKind.conditionalCollection` (dashed edges) and additive JSON fields so tooling visualizes conditional wiring.
