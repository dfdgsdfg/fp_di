---
type: gap
title: "Runtime Lifecycle — Known Gaps"
description: "Verified open differences between the accepted runtime lifecycle spec and the implementation."
tags: [runtime, lifecycle, gap]
---

# Runtime Lifecycle — Known Gaps

## <a id="g-rt-lc-008"></a>G-RT-LC-008 — No concurrent `zipPar` composition

- Spec: [`spec.md#composition-and-concurrency`](spec.md#composition-and-concurrency) and R-UC-RT-LC-022 require a `zipPar` getter on a record of 2 to 8 `Dependency` values, whose branches overlap and release at the same time, with `branchFailures` on the activation exceptions.
- Implementation: [`dependency.dart`](../../../packages/fp_di/lib/src/model/dependency.dart) defines only `zip`, whose `_zip2` awaits the left `Dependency` before it starts the right one. [`exception.dart`](../../../packages/fp_di/lib/src/model/exception.dart) has no `branchFailures` field and no `BranchFailure` type. `_Runtime.activate` in [`runtime.dart`](../../../packages/fp_di/lib/src/runtime/runtime.dart) reports `ActivationCanceledException` whenever the token was canceled before its catch, whatever the reason, so a branch failure that cancels with `CancelReason.failure` would be misreported. The same path throws before `node.activationFailed = true`, so `ComponentNode.state` and `describe` would show such a node as `inactive`, not as `activation failed`.
- Impact: A component cannot create independent owned values at the same time. Its activation and release take the sum of the branch latencies.
- Resolution condition: The runtime implements the linked design and V-T-RT-LC-024 passes, or the accepted spec is revised.
- Evidence: Inspected code path `_zip2` in `packages/fp_di/lib/src/model/dependency.dart`; no `zipPar` symbol under `packages/fp_di/lib`. Inspected the `canceledBy != null` branch of `_Runtime.activate`, which precedes the only assignment of `activationFailed`.

## <a id="g-rt-lc-011"></a>G-RT-LC-011 — No module in the state of a scope

- Spec: [`spec.md#state-of-the-runtime`](spec.md#state-of-the-runtime), R-UC-RT-LC-028, and R-UC-RT-LC-029 require the member `module` of a `ScopeState`, and an equality of two `ScopeState` values that compares their modules by identity.
- Implementation: `ScopeState` in [`state.dart`](../../../packages/fp_di/lib/src/model/state.dart) has the members `phase`, `nodeStates`, `childStates`, and `changedSince`. Its `==` and its `hashCode` read the phase, the nodes, and the children only.
- Impact: A tool that holds only the root cannot read the declarations of a child scope: `childStates` gives values without a module and without a scope. Two child scopes in the phase `declared` with different modules have equal values.
- Resolution condition: `ScopeState` satisfies the sentences on the module of R-UC-RT-LC-028 and R-UC-RT-LC-029 and V-T-RT-LC-034 passes, or the accepted spec is revised.
- Evidence: Inspected `packages/fp_di/lib/src/model/state.dart`: the constructor `ScopeState._` takes `phase`, `nodeStates`, and `childStates`, and `operator ==` compares those three members.

## <a id="g-rt-lc-014"></a>G-RT-LC-014 — No order exploration for tests

- Spec: [`spec.md#order-exploration`](spec.md#order-exploration) and R-UC-RT-LC-033 require `exploreOrders` in `package:fp_di/testing.dart`, and pumps that start one chosen ready item at a time during an exploration.
- Implementation: `packages/fp_di/lib` has no `testing.dart` and no `exploreOrders` symbol. The pump of `activateMembers` in [`runtime.dart`](../../../packages/fp_di/lib/src/runtime/runtime.dart) and the pump of `releaseAlongReads` in [`runtime_teardown.dart`](../../../packages/fp_di/lib/src/runtime/runtime_teardown.dart) start every ready item and read no choice function.
- Impact: An author who follows the lifecycle notes and tests a module in more than one completion order writes the gates by hand. An order dependence between overlapping effects shows only in a run whose completion order happens to expose it.
- Resolution condition: The implementation satisfies the linked design and V-T-RT-LC-039 and V-T-RT-LC-040 pass, or the accepted spec is revised.
- Evidence: Inspected `packages/fp_di/lib`: the libraries are `fp_di.dart` and `tooling.dart`. Inspected the two pumps, which call `start` for each ready item while items remain.

## <a id="g-rt-lc-016"></a>G-RT-LC-016 — No Selective Applicative combinators or Under/Over conditional gating

- Spec: [`spec.md#selective-composition`](spec.md#selective-composition), [`spec.md#shape-algebra`](spec.md#shape-algebra), R-UC-RT-LC-035, and R-UC-RT-LC-036 require `DiChoice<L, R>` (`DiLeft`, `DiRight`), `select`, `branch`, `choose`, `when`, `orElse`, `conditionalRequires`, `conditionalCollectionKeys`, `Under`/`Over` gating with branch-unsatisfied dormancy, and `DiShapeEdgeKind.conditionalRequire` / `conditionalCollection`.
- Implementation: `packages/fp_di/lib/src/model/` has no `choice.dart` or `DiChoice` type. [`dependency.dart`](../../../packages/fp_di/lib/src/model/dependency.dart) defines only unconditional `requires`, `optional`, `collectionKeys`, and `optionalCollectionKeys` with `map`, `zip`, and `lazy`. [`dependency_runner.dart`](../../../packages/fp_di/lib/src/runtime/model/dependency_runner.dart) and [`runtime.dart`](../../../packages/fp_di/lib/src/runtime/runtime.dart) have no selective step execution, no branch-unsatisfied rollback dormancy, and no `dynamicWaitTarget` tracking. [`core_node.dart`](../../../packages/fp_di/lib/src/core/core_node.dart) (`coreTargetChanged`) iterates static `declaredPlainReads` and `collectionKeys`/`optionalCollectionKeys` instead of committed episode reads. [`shape_graph.dart`](../../../packages/fp_di/lib/src/model/shape_graph.dart) defines only four `DiShapeEdgeKind` values (`require`, `optional`, `collection`, `optionalCollection`).
- Impact: Components cannot conditionally activate or skip effectful `Dependency` branches at runtime based on discriminant keys, nor isolate unchosen branch keys from `UndeclaredKeyError` or post-commit withdrawals.
- Resolution condition: The implementation satisfies the linked design and V-T-RT-LC-044, V-T-RT-LC-045, and V-T-RT-LC-046 pass, or the accepted spec is revised.
- Evidence: Inspected `packages/fp_di/lib/src/model/dependency.dart`, `packages/fp_di/lib/src/runtime/model/dependency_runner.dart`, `packages/fp_di/lib/src/runtime/runtime.dart`, `packages/fp_di/lib/src/core/core_node.dart`, and `packages/fp_di/lib/src/model/shape_graph.dart`; no `DiChoice`, `select`, `branch`, `choose`, `when`, `orElse`, or `conditionalRequires` symbol exists, and `coreTargetChanged` iterates static `declaredPlainReads`.
