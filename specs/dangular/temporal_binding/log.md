---
type: log
title: "fp_temporal Binding — Decision Log"
description: "Accepted design decisions for dangular_temporal and dangular_temporal_flutter."
tags: [temporal, binding, log]
---

# fp_temporal Binding — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Bind fp_temporal through assert-only observer and Flutter scope adapters

- Context: The core temporal verification engine lives in the sibling `fp_temporal` repository, and `dangular` core packages must remain free of temporal dependencies while still offering ergonomic, zero-release-cost runtime verification.
- Decision: Provide `dangular_temporal` (pure Dart observer adapters over `StateMachineObserver`/`ViewModelObserver`) and `dangular_temporal_flutter` (`TemporalViewModelScope` and `TemporalRouterVisibilityObserver`), isolating `TemporalViolation` from `CommandStateMachine.onError` so violations never recurse into domain failure channels.
- Consequences: Zero runtime overhead in release AOT builds via `assert(...)`, clean separation from `fp_di` and core packages, and unified traces spanning VM channels, widget render phases, and router visibility.

## [2026-12-11] decision | Retire dangular_temporal into dangular_state_machine and keep dangular_temporal_flutter as the Flutter scope adapter

- Context: First-class `temporal_prop` integration in `dangular_state_machine` ([State Machine Temporal Verification](../../state_machine/temporal/log.md)) replaces external `StateMachineObserver` wrappers and manual external-channel helpers with `TemporalSpecifiable` and `ExternalChannelMixin` auto-recording.
- Decision: Retire `dangular_temporal`, move fallback `TemporalViewModelObserver` into `dangular_temporal_flutter` for non-spec-bound ViewModels, and make `spec:` optional on `TemporalViewModelScope` so spec-bound ViewModels share one monitor across VM and widget lifecycles.
- Consequences: Eliminates the redundant pure-Dart binding package while preserving full widget/router instrumentation and backward-compatible `TemporalViewModelObserver` support in Flutter.
- Supersedes: `dangular_temporal` in `Bind fp_temporal through assert-only observer and Flutter scope adapters` (`2026-12-06`).

## [2026-12-11] decision | Consolidate dangular_temporal_flutter into the dangular umbrella package

- Context: Separate `dangular_temporal_flutter` and `dangular_fp_di_flutter` packages forced Flutter adopters of the workspace stack to manage multiple binding packages.
- Decision: Move `TemporalViewModelScope`, `TemporalViewModelObserver`, and `TemporalRouterVisibilityObserver` into `packages/dangular/` (retiring `dangular_temporal_flutter`), keep runtime exports in `lib/dangular.dart`, and expose `dangular_state_machine/verification.dart` plus `temporal_prop_flutter` test helpers/matchers in `lib/testing.dart`.
- Consequences: Flutter apps get unified single-import access with preserved runtime vs testing barrel separation.
- Supersedes: `dangular_temporal_flutter` in `Retire dangular_temporal into dangular_state_machine and keep dangular_temporal_flutter as the Flutter scope adapter` (`2026-12-11`).

## [2026-12-14] decision | Isolate all temporal observers and scopes into dangular/testing.dart with contract-only dangular/temporal.dart

- Context: Following the three-barrel `temporal_prop_core` migration in `fp_di`, `fp_signal`, `dangular_state_machine`, and `dangular_view_model`, keeping `TemporalViewModelObserver`, `TemporalViewModelScope`, and `temporal_prop` runtime re-exports inside `package:dangular/dangular.dart` undermined zero-temporal production runtime isolation.
- Decision: Keep `package:dangular/dangular.dart` free of all `temporal_prop*` and observer/scope exports, add contract-only `package:dangular/temporal.dart`, export `TemporalViewModelScope`, `TemporalViewModelObserver`, and `TemporalRouterVisibilityObserver` from `package:dangular/testing.dart`, and resolve `StateMachineTemporalSpecifiable.temporalSpec` plus pre-attached `TemporalRegistry` monitors inside `TemporalViewModelScope`.
- Consequences: Production `dangular` apps carry zero temporal dependencies in `dangular.dart`, contracts compose uniformly across `fp_di`, `fp_listenable`, and `dangular_view_model` via `dangular/temporal.dart`, and debug/test apps retain full unified widget, router, and VM instrumentation in `dangular/testing.dart`.
