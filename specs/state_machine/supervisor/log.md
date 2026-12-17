---
type: log
title: "Supervised State Machine & ViewModel Lifecycle — Decision Log"
description: "Accepted architectural decisions for SupervisorPlan, StateMachineSupervisor, ViewModelSupervisor, and RouteScopeGraph unification."
tags: [state-machine, view-model, supervisor, lifecycle, cancel, log]
---

# Supervised State Machine & ViewModel Lifecycle — Decision Log

[Requirements](requirements.md) · [Spec](spec.md)

Append accepted decisions only. Newest at the bottom.

## [2026-12-15] decision | Name the transition graph SupervisorPlan and runtime adapters StateMachineSupervisor / ViewModelSupervisor

- **Context**: `CommandStateMachine` and `CommandViewModel` intentionally forbid restart after `dispose()` so async cleanup and late events stay race-free. Adding external reboot/swap lifecycle control directly under the name `*Scope` would collide with Flutter's existing `ViewModelScope` widget (`packages/dangular_view_model`), while calling the graph `*ShapeGraph` would blur runtime graph composition with static DevTools inspection graphs (`tooling.dart`).
- **Decision**: Introduce `SupervisorPlan<K>` and `SupervisedMachineFactory<K, M>` in `dangular_state_machine/contract.dart`, `StateMachineSupervisor<K, S, E>` in `dangular_state_machine`, and `ViewModelSupervisor<K, S, N, E>` in `dangular_view_model`, while unifying `dangular_router`'s `RouteScopeGraph<K>` as a typedef of `SupervisorPlan<K>`.
- **Consequences**: Every single-use child machine stays strictly monotonic and unchanged, existing `ViewModelScope` widgets work directly with `ViewModelSupervisor`, zero duplicate graph algebra remains between router and state-machine packages, and `contract.dart` DAG boundaries stay intact.

## [2026-12-15] decision | Support both atomic swap rollback (default) and disposeBeforeCreate exclusive teardown

- **Context**: Authentication/session swaps prefer building and initializing the incoming machine before cancelling the outgoing one so failed initialization rolls back to a healthy session. Exclusive hardware controllers (such as media decoders or camera sessions) cannot allocate two active instances simultaneously and must release the old instance first.
- **Decision**: Serialize all lifecycle operations (`init`, `transitionTo`, `reboot`, `dispose`) on an internal queue and provide `bool disposeBeforeCreate = false` on `StateMachineSupervisor` and `ViewModelSupervisor`.
- **Consequences**: Both atomic rollback and mutually-exclusive resource handoff work safely through one verified serialization mechanism without exposing unstable intermediate states to concurrent callers.

## [2026-12-17] decision | Promote RouteScopeController to StateMachinePlanKeySource in dangular_state_machine

- **Context**: `RouteScopeController<K>` in `dangular_router` guarded a `MutableSignal<K>` against a `RouteScopeGraph<K>` (`SupervisorPlan<K>`) without depending on Flutter, `AppRouter`, or `RouteScope`. The name `RouteScopeController` suggested router scope orchestration and duplicated ownership after `SupervisorPlan<K>` moved to `dangular_state_machine`.
- **Decision**: Remove `RouteScopeController<K>` from `dangular_router` and promote it into `dangular_state_machine` as `StateMachinePlanKeySource<K>` (`packages/dangular_state_machine/lib/src/supervisor/state_machine_plan_key_source.dart`).
- **Consequences**: One guarded `Signal<K>` key source drives `StateMachineSupervisor.fromSignal`, `ViewModelSupervisor.fromSignal`, and `SwitchingRouter.fromSignal` uniformly while keeping `supervisor/contract.dart` free of `fp_signal`.
