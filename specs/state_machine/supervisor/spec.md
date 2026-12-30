---
type: spec
title: "Supervised State Machine & ViewModel Lifecycle — Spec"
description: "Architecture and runtime contract of SupervisorPlan, StateMachineSupervisor, and ViewModelSupervisor across dangular_state_machine and dangular_view_model."
tags: [state-machine, view-model, supervisor, lifecycle, cancel]
---

# Supervised State Machine & ViewModel Lifecycle — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`SupervisorPlan<K>` defines legal external lifecycle keys and allowed directed edges as an immutable algebraic value. `StateMachineSupervisor<K, S, E>` and `ViewModelSupervisor<K, S, N, E>` implement the standard `StateMachine` and `ViewModel` interfaces over single-use child instances.

This specification fulfills [the supervisor requirements](requirements.md) and records design choices in [the decision log](log.md). It aligns with [the state machine core spec](../core/spec.md), [the cooperative cancellation spec](../../cancel/core/spec.md), and [the state machine router integration spec](../../router/core/spec.md).

## Context & Boundaries

Core pure-Dart contracts (`SupervisorPlan<K>`, `SupervisedMachineFactory<K, M>`) reside in `packages/dangular_state_machine/lib/src/supervisor/contract.dart` with zero `fp_signal` or `temporal_prop*` imports. Runtime orchestration lives in `StateMachineSupervisor<K, S, E>` and `StateMachinePlanKeySource<K>`, which depend solely on `fp_cancel` and `fp_signal`. Flutter bindings in `dangular_view_model` add `ViewModelSupervisor<K, S, N, E>` without modifying `ViewModelScope`. `dangular_router` aliases `RouteScopeGraph<K>` to `SupervisorPlan<K>`.

```mermaid
flowchart LR
  fpcnl["fp_cancel"]
  fpsig["fp_signal"]
  fplst["fp_listenable"]
  subgraph smPkg["dangular_state_machine"]
    supContract["supervisor/contract.dart: SupervisorPlan & SupervisedMachineFactory"]
    supKeySource["supervisor/state_machine_plan_key_source.dart: StateMachinePlanKeySource"]
    supRuntime["supervisor/state_machine_supervisor.dart: StateMachineSupervisor"]
    supKeySource --> supContract
    supKeySource --> fpsig
    supRuntime --> supContract
    supRuntime --> fpsig
    supRuntime --> fpcnl
  end
  subgraph vmPkg["dangular_view_model"]
    vmSup["view_model_supervisor.dart: ViewModelSupervisor"]
    vmSup --> supRuntime
    vmSup --> fplst
  end
  subgraph rtrPkg["dangular_router"]
    rtrAlias["RouteScopeGraph = SupervisorPlan"]
    rtrAlias --> supContract
  end
```

## Public API & Contracts

### `SupervisorPlan<K>` (`supervisor/contract.dart`)

`SupervisorPlan<K>` validates its key domain and transition graph at construction time:

```dart
typedef SupervisedMachineFactory<K, M> =
    M Function(K key, CancelToken cancelToken);

final class SupervisorPlan<K> {
  factory SupervisorPlan({
    required K initial,
    required Map<K, Set<K>> transitions,
  });

  factory SupervisorPlan.single(K node);

  factory SupervisorPlan.complete(
    Iterable<K> nodes, {
    required K initial,
    bool allowSelfLoops = false,
  });

  K get initial;
  Map<K, Set<K>> get transitions;
  Set<K> get nodes;
  Set<K> get reachableNodes;
  Set<K> get terminalNodes;

  bool canTransition(K from, K to);
  Set<K> targetsOf(K node);

  SupervisorPlan<K> union(SupervisorPlan<K> other);
  SupervisorPlan<K> restrict(bool Function(K from, K to) predicate);
  SupervisorPlan<(K, K2)> product<K2>(SupervisorPlan<K2> other);
  String toMermaid();
}
```

Invariants enforced by `SupervisorPlan<K>`:

1. `transitions` **MUST** contain `initial` as a key (otherwise throws `ArgumentError`).
2. Every target `to` in `transitions[from]` **MUST** exist in `transitions.keys` and every node **MUST** be reachable from `initial` (otherwise throws `StateError`).
3. `union` **MUST** require matching `initial` nodes (`initial == other.initial`).
4. `restrict` **MUST** retain only edges matching `predicate` and nodes reachable from `initial`.
5. `product<K2>` **MUST** construct the asynchronous Cartesian product graph with initial `(this.initial, other.initial)`.

### `StateMachinePlanKeySource<K>` (`supervisor/state_machine_plan_key_source.dart`)

`StateMachinePlanKeySource<K>` wraps a `MutableSignal<K>` guarded by a `SupervisorPlan<K>`:

- **Constructor**: `StateMachinePlanKeySource({required SupervisorPlan<K> plan, K? initialKey})` validates that `initialKey ?? plan.initial` belongs to `plan.transitions` (otherwise throws `ArgumentError`).
- **Getters & controls**: `plan`, `keySignal` (`Signal<K>`), `currentKey`, `isDisposed`, `canTransitionTo(K target)`, `transitionTo(K target)` (throws `StateError` when disposed or illegal), `tryTransitionTo(K target)`, and `dispose()`.

### `StateMachineSupervisor<K, S, E>`

`base class StateMachineSupervisor<K, S, E>` implements `StateMachine<S, E>` and isolates exceptions thrown by all 7 subclass lifecycle hooks (`onTransitionStarting`, `onActiveMachineChanged`, `onTransitionSucceeded`, `onTransitionFailed`, `onSupervisorDisposeStart`, `onSupervisorDisposeComplete`, `onUnstartedEventSettled`) through error reporting so hook failures never leak children or stall `dispose()`. `onUnstartedEventSettled(E event, UnstartedEventReason reason)` fires synchronously with `UnstartedEventReason.inactive` strictly before any `CompletableEvent` completer settles whenever an event is dropped without reaching an active child (before `init`, during a `disposeBeforeCreate` swap gap, or after cancellation or `dispose`):

- **Constructors**:
  - `StateMachineSupervisor({required SupervisorPlan<K> plan, required SupervisedMachineFactory<K, StateMachine<S, E>> create, K? initialKey, S? initialState, bool disposeBeforeCreate = false, CancelToken? parentCancelToken, Iterable<StateMachineObserver> observers = const [], MutableStateSource<S>? stateEmitter, List<StateSelectorOverride<S?, Object?>> selectorOverrides = const []})`
  - `StateMachineSupervisor.fromSignal({required Signal<K> keySignal, required SupervisorPlan<K> plan, required SupervisedMachineFactory<K, StateMachine<S, E>> create, S? initialState, bool disposeBeforeCreate = false, CancelToken? parentCancelToken, Iterable<StateMachineObserver> observers = const [], MutableStateSource<S>? stateEmitter, List<StateSelectorOverride<S?, Object?>> selectorOverrides = const []})`
- **Observable status getters**: `plan`, `currentKey`, `generation`, `activeMachine`, `settled`, `isCancelled`.
- **Lifecycle controls**:
  - `Future<void> transitionTo(K target)` throws `StateError` if disposed or if `!plan.canTransition(currentKey, target)` (when already active on a different key).
  - `Future<bool> tryTransitionTo(K target)` returns `false` on illegal transitions or disposed supervisors and returns `true` when already on `target` (when active) or after a successful swap.
  - `Future<void> reboot()` forces a fresh child machine for `currentKey` (if active, or initializes on `currentKey` if uninitialized after rollback).
  - `Future<void> resync()` re-synchronizes a `fromSignal` supervisor to the current `keySignal` value, bypassing single-edge checks from a diverged `currentKey` after a failed or coalesced transition.

### `ViewModelSupervisor<K, S, N, E>`

`base class ViewModelSupervisor<K, S, N, E>` extends `StateMachineSupervisor<K, S, E>` and implements `ViewModel<S, N, E>`:

- Bridges `super.state` to `ListenableStateSource<S>` via `ListenableStateSourceView<S>`.
- Maintains a stable `SeededListenableStateEmitter<TransitionStatus>` seeded at `TransitionStatus.init`.
- Maintains a stable broadcast `StreamController<N>` forwarding notifications exclusively from the active child `ViewModel<S, N, E>`.
- Emits `TransitionStatus.busy` during transitions and reboots, restores `TransitionStatus.idle` (or active child status) on success, emits `TransitionStatus.failure` on transition failure (while rolling back safely when `disposeBeforeCreate: false`), and closes outer channels during `dispose()`.

## Serialized Transition & Rollback Flow

```mermaid
sequenceDiagram
  participant Caller as "Caller / keySignal"
  participant Sup as "StateMachineSupervisor"
  participant Old as "Active Child Machine"
  participant New as "Incoming Child Machine"

  Caller->>Sup: transitionTo(target)
  Sup->>Sup: enqueue onto _opChain
  alt disposeBeforeCreate == false (atomic swap)
    Sup->>New: create(target, newCancel.token)
    Sup->>New: init()
    alt init succeeds
      Sup->>Old: detach listeners & cancel OldToken
      Sup->>Old: dispose()
      Sup->>Sup: commit New, emit state, increment generation
    else init fails
      Sup->>New: cancel NewToken & dispose()
      Sup->>Sup: keep Old intact, rethrow error
    end
  else disposeBeforeCreate == true (exclusive resource)
    Sup->>Old: detach, cancel OldToken & dispose()
    Sup->>New: create(target, newCancel.token)
    Sup->>New: init()
    alt init succeeds
      Sup->>Sup: commit New, emit state, increment generation
    else init fails
      Sup->>New: cancel NewToken & dispose()
      Sup->>Sup: _activeMachine = null, rethrow error
    end
  end
```

## Verification

- <a id="v-t-sm-sup-001"></a>**V-T-SM-SUP-001** `[test]` `SupervisorPlan` invariants, graph combinators, and Mermaid rendering
  - **Covers:** `R-US-SM-SUP-001`, `R-UC-SM-SUP-001`
  - **Artifact:** `packages/dangular_state_machine/test/unit/supervisor_test.dart`, `packages/dangular_router/test/unit/router_proxy_test.dart`
  - **Assertion:** Valid plans succeed; missing `initial` throws `ArgumentError`; dangling targets or unreachable nodes throw `StateError`; `single`, `complete`, `union`, `restrict`, `product`, and `toMermaid` produce exact node/edge sets; `RouteScopeGraph<K>` aliases `SupervisorPlan<K>` with zero regressions.
  - **Evidence:** `dart run agents/scripts/test_core.dart packages/dangular_state_machine/test` and `flutter test packages/dangular_router/test` pass (258 and 188 tests passed).
- <a id="v-t-sm-sup-002"></a>**V-T-SM-SUP-002** `[test]` `StateMachineSupervisor` serialization, rollback, teardown ordering, signal sync, and cancellation
  - **Covers:** `R-US-SM-SUP-002`, `R-UC-SM-SUP-002`
  - **Artifact:** `packages/dangular_state_machine/test/unit/supervisor_test.dart`
  - **Assertion:** Concurrent `transitionTo`/`reboot` calls serialize sequentially; failed `init` rolls back leaving the previous child running under `disposeBeforeCreate: false`; `disposeBeforeCreate: true` completes `old.dispose()` before `new.create()`; stale children cancelled by swap or `parentCancelToken` never update outer state; `fromSignal` transitions cleanly and cancels subscriptions on `dispose()`.
  - **Evidence:** `dart run agents/scripts/test_core.dart packages/dangular_state_machine/test` passes (all 258 tests passed, including `supervisor_test.dart`).
- <a id="v-t-sm-sup-003"></a>**V-T-SM-SUP-003** `[test]` Seven-probe memory-leak checks on `StateMachineSupervisor` and `ViewModelSupervisor`
  - **Covers:** `R-US-SM-SUP-002`, `R-UC-SM-SUP-002`
  - **Artifact:** `packages/dangular_state_machine/test/quality/memory_leak_test.dart`, `packages/dangular_view_model/test/quality/memory_leak_test.dart`
  - **Assertion:** Repeated transitions, failed rollbacks, reboots, and signal disposals leave zero retained child instances or payloads under `DisposalLeakTracker.collectLeaks`.
  - **Evidence:** `dart run agents/scripts/test_core.dart packages/dangular_state_machine/test` and `flutter test packages/dangular_view_model/test` pass (`Probe S1` passes with `finalizedCount == createdCount`).
- <a id="v-t-sm-sup-004"></a>**V-T-SM-SUP-004** `[test]` `ViewModelSupervisor` widget binding inside `ViewModelScope`
  - **Covers:** `R-US-SM-SUP-003`, `R-UC-SM-SUP-003`
  - **Artifact:** `packages/dangular_view_model/test/unit/view_model_supervisor_test.dart`
  - **Assertion:** `ViewModelScope.value` hosts `ViewModelSupervisor` seamlessly; `ValueListenableBuilder` over `vm.state.listenable` and `vm.transition.listenable` plus `vm.notification` listeners update across child swaps and rollbacks and release on unmount/dispose.
  - **Evidence:** `flutter test packages/dangular_view_model/test` and `flutter test packages/dangular/test` pass (49 and 32 tests passed).
- <a id="v-t-sm-sup-005"></a>**V-T-SM-SUP-005** `[test]` `ModelChecker` BFS verification on `SupervisorPlan.product` and `TemporalGenerator` PBT on `StateMachineSupervisor`
  - **Covers:** `R-US-SM-SUP-001`, `R-US-SM-SUP-002`
  - **Artifact:** `packages/dangular_state_machine/test/temporal/supervisor_temporal_test.dart`
  - **Assertion:** Explicit-state BFS verifies product graph invariants across composed keys, and PBT over randomized `init`/`transitionTo`/`tryTransitionTo`/`reboot`/`dispose` sequences preserves monotonic generations and zero stale-child leaks inside `TemporalTestZone`.
  - **Evidence:** `dart run agents/scripts/test_core.dart packages/dangular_state_machine/test` passes (`ModelChecker` explores 6 states; 60-run `TemporalGenerator` PBT passes with zero vacuous properties).
- <a id="v-l-sm-sup-001"></a>**V-L-SM-SUP-001** `[lint]` Boundary isolation, static analysis, STE compliance, and vocabulary check
  - **Covers:** `R-US-SM-SUP-001`, `R-US-SM-SUP-002`, `R-US-SM-SUP-003`
  - **Artifact:** `agents/scripts/check_boundaries.dart`, `agents/scripts/validate_specs.dart`, `agents/scripts/check_vocabulary.dart`
  - **Assertion:** Zero boundary violations, analyzer errors, spec warnings, or unknown vocabulary tokens remain.
  - **Evidence:** `dart analyze`, `check_boundaries.dart`, `validate_specs.dart --final`, and `check_vocabulary.dart --prose` pass with zero errors and zero warnings.

## Trade-offs & Future Alignment

- **Stable Facade vs Direct Child Exposure**: Exposing a stable outer `StateEmitter` avoids forcing downstream widgets or `fp_signal` readers to resubscribe across every swap, at the cost of one hop forwarding committed child state.
- **Per-Operation Queue vs Rejecting Concurrent Calls**: Serializing transitions on an internal queue ensures deterministic ordering when `Signal<K>` updates rapidly or user taps reboot concurrently, while `tryTransitionTo` offers non-throwing callers an explicit boolean check for illegal edges.
- **Unifying `RouteScopeGraph<K>`**: Aliasing `RouteScopeGraph<K>` to `SupervisorPlan<K>` keeps router-level graph semantics and state-machine supervision aligned on one verified data type.
