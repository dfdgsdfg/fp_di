---
type: log
title: "State Machine Temporal Verification — Decision Log"
description: "Accepted architectural decisions for first-class fp_temporal integration in dangular_state_machine."
tags: [state-machine, temporal, verification, log]
---

# State Machine Temporal Verification — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-08] decision | Integrate fp_temporal as a first-class verification capability in dangular_state_machine

- Context: External observer adapters in `dangular_temporal` forced engineers to wire `TemporalRegistry` manually, invoke five-generic external-channel helpers, and duplicate `PbtAction` lists, `TemporalSpecBridge.lift` calls, and `TemporalRefinement` harnesses per test suite, turning temporal verification into optional ad-hoc `assert` checks rather than first-class exploration.
- Decision: Integrate `fp_temporal` directly into pure-Dart `dangular_state_machine`, bind `TemporalSpec` via `TemporalSpecifiable` on `CommandStateMachine`, `CommandViewModel`, and `ExternalChannelMixin` with lazy `init()` attachment and `assert`-only runtime recording, place exhaustive exploration and Stateful PBT drivers in `package:dangular_state_machine/verification.dart`, and retire pure-Dart `dangular_temporal` upon migration.
- Consequences: Every `StateMachine` and `ViewModel` becomes a self-contained verifiable unit with zero release-AOT runtime overhead and unified `TemporalViewModelScope` integration in Flutter; `dangular_state_machine` takes a pure-Dart dependency on `fp_temporal`, and `ExternalChannelMixin` adopts the `onExternalEvent` / `handleExternalEvent` Template Method split.

## [2026-12-08] decision | Support dual-track exhaustive exploration via direct finite lift and abstract TemporalModelBinding

- Context: `ModelChecker` requires pure deterministic/nondeterministic transitions over finite equality-comparable states, whereas production `CommandViewModel` instances contain async IO repositories, `EventPolicy` queues, and unbounded domain payloads.
- Decision: Provide two explicit exploration tracks in `package:dangular_state_machine/verification.dart`: Track A (`DirectFiniteModelConfig`) automatically lifts pure synchronous finite machines with finite `EventProbe` lists onto `TemporalModel`, while Track B (`TemporalModelBinding`) pairs async/IO machines with an abstract `TemporalModel<M>` to drive lifted `ModelChecker`, automatic counterexample replay, `TemporalRefinement` conformance, and BFS-prefix Stateful PBT.
- Consequences: Pure finite state machines gain zero-boilerplate exhaustive model checking, while async/IO machines retain tractable finite models and realistic `AsyncFuzzController` concurrency testing without misleading partial exploration.

## [2026-12-11] decision | Support external TemporalSpec injection on verifiers and direct configs

- Context: Requiring `buildTemporalSpec()` on every verified `CommandStateMachine` or `CommandViewModel` placed long specification expressions inside production runtime classes even when tests only needed design-time verification.
- Decision: Add optional `spec:` factories to `DirectFiniteModelConfig` and `StateMachineVerifier` (`.direct`, `.withModel`, `.pbtOnly`) with precedence `verifier.spec ?? config.spec ?? vm.buildTemporalSpec()`, keeping `buildTemporalSpec()` opt-in for live debug monitoring.
- Consequences: Production `StateMachine` and `ViewModel` classes remain concise and free of verification imports by default, while `buildTemporalSpec()` stays tree-shaken in release AOT builds when omitted or guarded under `assert(...)`.

## [2026-12-12] decision | Capture Track A transition/notification channels via CommandStateMachine hooks

- Context: Moving `ViewModel` into Flutter `dangular_view_model` removed `ViewModel`, `TransitionReadable`, and `ViewModelObserver` from `dangular_state_machine`, yet `DirectFiniteModelConfig` still needed to record transition status and notification channels for any `CommandStateMachine` or `CommandViewModel` verified on Track A.
- Decision: Add lightweight temporal channel hooks (`currentTemporalStatus`, `recordTemporalTransition`, `recordTemporalNotification`, and internal `attachMachineChannelTap`) directly on `CommandStateMachine`, replacing `ViewModelObserver` usage inside `direct_finite_model.dart`.
- Consequences: `dangular_state_machine/verification.dart` retains zero Flutter dependencies while verifying both pure-Dart `CommandStateMachine` and Flutter `CommandViewModel` subclasses identically.

## [2026-12-14] decision | Align dangular_state_machine and dangular_view_model with workspace 3-barrel temporal_prop_core split

- Context: `fp_di`, `fp_signal`, and `fp_listenable` adopted the symmetric 3-barrel temporal pattern: zero-temporal core barrels, pure contract-only `temporal.dart` barrels importing `temporal_prop_core/contract.dart` (with explicit `show`), and isolated `testing.dart` external observers. Keeping `buildTemporalSpec()` and `TemporalSpecifiable` inside `CommandStateMachine` core barrels broke workspace symmetry, leaked `temporal_prop` into runtime dependencies, and lacked direct `SignalTemporalSpec` / `ListenableTemporalObserver` bridges.
- Decision: Remove all `temporal_prop*` imports, `TemporalSpecifiable`, and constructor `temporalSpec:` parameters from `dangular_state_machine.dart`, `dangular_view_model.dart`, and `dangular.dart`; introduce `package:dangular_state_machine/temporal.dart` (`StateMachineTemporalSpecifiable`, `StateMachineTemporalSpecs`, `SignalTemporalSpec` lifting) and `package:dangular_view_model/temporal.dart` (`ViewModelTemporalSpecifiable`, `ViewModelTemporalSpecs`); isolate external observers (`StateMachineTemporalObserver`, `ViewModelTemporalObserver`, `TemporalViewModelScope`) into `testing.dart`; and expose pure `ExternalChannelObserver` plus channel taps on core machines.
- Consequences: Production `dangular_*` runtime code contains zero `temporal_prop*` references, release Dart AOT strips unreferenced `StateMachineTemporalSpecifiable.temporalSpec` getters cleanly, `StateMachine`/`ViewModel` specs compose directly with `fp_signal` and `fp_listenable` temporal contracts, and `verification.dart` drives PBT through `StateMachineTemporalObserver`.
