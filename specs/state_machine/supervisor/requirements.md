---
type: requirement
title: "Supervised State Machine & ViewModel Lifecycle — Requirements"
description: "Requirements for SupervisorPlan, StateMachineSupervisor, and ViewModelSupervisor providing algebraic external lifecycle control and monotonic child swaps."
tags: [state-machine, view-model, supervisor, lifecycle, cancel]
id_prefix: "SM-SUP"
---

# Supervised State Machine & ViewModel Lifecycle — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

`CommandStateMachine` and `CommandViewModel` enforce a single-use monotonic lifecycle (`create -> init -> work -> dispose`). Reusing one instance across a reboot, authentication change, or hardware recovery breaks stale-callback isolation and leaks subscriptions.

At the same time, callers and `ViewModelScope` widgets expect one stable `StateMachine` or `ViewModel` handle across child replacements. Routing domains also need one reusable transition graph value without duplicating graph algebra across packages.

## Scope

- Pure-Dart `SupervisorPlan<K>` and `SupervisedMachineFactory<K, M>` contract values exported from `dangular_state_machine/contract.dart`.
- Algebraic graph operations on `SupervisorPlan<K>` (`single`, `complete`, `union`, `restrict`, `product`, `canTransition`, `targetsOf`, `reachableNodes`, `terminalNodes`, `toMermaid`).
- Pure-Dart `StateMachinePlanKeySource<K>` signal-backed key source enforcing `SupervisorPlan<K>` transitions over `fp_signal`.
- Pure-Dart `StateMachineSupervisor<K, S, E>` implementing `StateMachine<S, E>` with imperative transitions, `fromSignal` binding, `reboot`, serialized async operations, rollback, and `CancelToken` isolation.
- Flutter `ViewModelSupervisor<K, S, N, E>` extending `StateMachineSupervisor<K, S, E>` and implementing `ViewModel<S, N, E>` with stable `listenable` and broadcast `notification` channels.
- Type alias unification of `RouteScopeGraph<K>` in `dangular_router` onto `SupervisorPlan<K>`.

## Out of Scope

- Making `CommandStateMachine` itself restartable after `dispose()` finishes.
- Automatic `fp_di` scope creation inside `StateMachineSupervisor` factories without explicit user wiring.
- Replacing `ViewModelScope` widget names or removing `SwitchingRouter`.

## User Stories

- <a id="r-us-sm-sup-001"></a>**R-US-SM-SUP-001** — As a state machine author, I want an immutable `SupervisorPlan<K>` transition graph, so that I can declare, compose, and inspect legal machine key transitions as pure data.
- <a id="r-us-sm-sup-002"></a>**R-US-SM-SUP-002** — As a domain or media engineer, I want `StateMachineSupervisor<K, S, E>` to manage single-use child machines with serialized transitions, configurable teardown order, and rollback on failure, so that reboots stay race-free and monotonic.
- <a id="r-us-sm-sup-003"></a>**R-US-SM-SUP-003** — As a Flutter engineer, I want `ViewModelSupervisor<K, S, N, E>` to implement `ViewModel<S, N, E>` for `ViewModelScope`, so that widgets keep stable listenables and notification streams while child view models rotate cleanly.

## Use Cases

- <a id="r-uc-sm-sup-001"></a>**R-UC-SM-SUP-001** — Define and compose `SupervisorPlan<K>` transition graphs
  - Actor: `SupervisorPlan` caller or verification harness
  - Trigger: constructing or combining a `SupervisorPlan<K>`
  - Preconditions: `initial` belongs to `transitions.keys` and all transition targets exist in `transitions.keys`
  - Main flow: `SupervisorPlan<K>` **MUST** reject missing initial keys with `ArgumentError` and reject dangling edges or unreachable nodes with `StateError`. Graph combinators (`union`, `restrict`, `product`) **MUST** return validated immutable plans without aliasing caller collections. `toMermaid` **MUST** render a deterministic Mermaid state diagram matching all declared edges.
  - Alternative flows: `SupervisorPlan.single(key)` **MUST** build a one-node graph with zero outgoing edges. `SupervisorPlan.complete(nodes, initial: initial)` **MUST** allow transitions between every ordered pair of distinct nodes.
  - Postcondition: `RouteScopeGraph<K>` aliases `SupervisorPlan<K>` directly with full source compatibility.

- <a id="r-uc-sm-sup-002"></a>**R-UC-SM-SUP-002** — Execute supervised lifecycle transitions, reboots, and signal bindings
  - Actor: `StateMachineSupervisor` runtime coordinator
  - Trigger: calling `init()`, `transitionTo(target)`, `tryTransitionTo(target)`, `reboot()`, `dispose()`, or changing the bound `Signal<K>`
  - Preconditions: the target key satisfies `plan.canTransition(currentKey, target)` (for non-idempotent transitions) and the supervisor is not disposed
  - Main flow: The supervisor **MUST** serialize `init`, `transitionTo`, `reboot`, and `dispose` calls on an internal operation queue. By default (`disposeBeforeCreate: false`), the supervisor **MUST** build and initialize the incoming child before cancelling and disposing the outgoing child. If the incoming child throws during `create` or `init`, the supervisor **MUST** roll back the failed incoming child and retain the prior healthy child.
  - Alternative flows: When `disposeBeforeCreate` is `true`, the supervisor **MUST** cancel and dispose the outgoing child before calling `create` for the incoming child. Calling `transitionTo(currentKey)` with an active child **MUST** be an idempotent no-op, while `reboot()` **MUST** force a fresh child generation for `currentKey`. Illegal edges **MUST** throw `StateError` in `transitionTo` and return `false` in `tryTransitionTo`. When the supervisor cancels a child `CancelToken`, late emissions from that stale child **MUST NOT** mutate supervisor state or observers.
  - Postcondition: Every child machine stays strictly single-use, generation counts increment monotonically, and `dispose()` disposes any active child cleanly.

- <a id="r-uc-sm-sup-003"></a>**R-UC-SM-SUP-003** — Supervise Flutter `ViewModel` children inside `ViewModelScope`
  - Actor: Flutter widget tree and `ViewModelSupervisor<K, S, N, E>`
  - Trigger: mounting `ViewModelScope`, triggering transitions or notifications, and disposing the supervisor
  - Preconditions: the child factory returns `ViewModel<S, N, E>` instances bound to the supplied `CancelToken`
  - Main flow: `ViewModelSupervisor` **MUST** expose stable `state.listenable`, `transition.listenable`, and broadcast `notification` streams across child replacements. The supervisor **MUST** map `ViewModelSupervisor` child changes onto `TransitionStatus` (`init`, `busy`, `idle`, `failure`) and forward child notifications only from the currently active child.
  - Alternative flows: When a child replacement fails before disposal, the supervisor **MUST** preserve existing listeners and keep widget subscriptions alive without closing the outer notification stream. When `dispose()` finishes, the supervisor **MUST** close outer channels and dispose active child resources.
  - Postcondition: Widgets subscribed via `ViewModelScope` and `ValueListenableBuilder` react across child rotations with zero subscription leaks.

## Verification

- <a id="v-t-sm-sup-001"></a>**V-T-SM-SUP-001** `[test]` Given `SupervisorPlan<K>` constructors (`new`, `single`, `complete`) and algebra (`union`, `restrict`, `product`, `toMermaid`), when validated and combined, then missing `initial` throws `ArgumentError`, dangling targets or unreachable nodes throw `StateError`, algebraic laws hold, and `RouteScopeGraph<K>` interoperates cleanly. Covers: `R-US-SM-SUP-001`, `R-UC-SM-SUP-001`.
- <a id="v-t-sm-sup-002"></a>**V-T-SM-SUP-002** `[test]` Given `StateMachinePlanKeySource<K>` and `StateMachineSupervisor<K, S, E>` with async children under `init`, `transitionTo`, `tryTransitionTo`, `reboot`, `disposeBeforeCreate: true/false`, `fromSignal`, and `parentCancelToken`, when incoming `init` fails, calls overlap concurrently, or stale children emit late, then key transitions validate against `SupervisorPlan<K>`, operations serialize cleanly, rollback preserves healthy state on `disposeBeforeCreate: false`, `disposeBeforeCreate: true` frees exclusive resources first, and stale children never leak state. Covers: `R-US-SM-SUP-002`, `R-UC-SM-SUP-002`.
- <a id="v-t-sm-sup-003"></a>**V-T-SM-SUP-003** `[test]` Given a supervised session over 7-probe `DisposalLeakTracker` leak tests, when repeatedly cycling transitions, failed rollbacks, reboots, and signal disposal, then zero child machines, tokens, or payloads remain retained. Covers: `R-US-SM-SUP-002`, `R-UC-SM-SUP-002`.
- <a id="v-t-sm-sup-004"></a>**V-T-SM-SUP-004** `[test]` Given `ViewModelSupervisor<K, S, N, E>` hosted inside `ViewModelScope.value`, when rotating child view models, failing transitions, forwarding notifications, and unmounting widgets, then `ValueListenableBuilder` and notification listeners remain intact across rotations and dispose cleanly. Covers: `R-US-SM-SUP-003`, `R-UC-SM-SUP-003`.
- <a id="v-t-sm-sup-005"></a>**V-T-SM-SUP-005** `[test]` Given `ModelChecker` BFS verification on `SupervisorPlan.product` and `TemporalGenerator` PBT traces over `StateMachineSupervisor`, when checking reachability and safety invariants inside `TemporalTestZone`, then zero unreachable dead-end violations or temporal invariant violations occur. Covers: `R-US-SM-SUP-001`, `R-US-SM-SUP-002`.
- <a id="v-l-sm-sup-001"></a>**V-L-SM-SUP-001** `[lint]` Given `dangular_state_machine`, `dangular_view_model`, and `dangular_router` edits, when running `check_boundaries.dart`, `dart analyze`, `validate_specs.dart --final`, and `check_vocabulary.dart --prose`, then all boundary, contract DAG, STE, and vocabulary checks pass with zero errors. Covers: `R-US-SM-SUP-001`, `R-US-SM-SUP-002`, `R-US-SM-SUP-003`.
