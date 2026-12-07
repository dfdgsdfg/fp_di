---
type: log
title: "View Model and Flutter Binding — Decision Log"
description: "Accepted design decisions for dangular_view_model and dangular_view_model_flutter."
tags: [view-model, log]
---

# View Model and Flutter Binding — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Split ViewModel from StateMachine and remove provider dependency from Flutter binding

- Context: Non-UI state machines (router, media supervisors, session controllers) do not need UI loading status or one-shot view notifications, and depending on `package:provider` locks the Flutter binding to an external state-management package.
- Decision: Keep `dangular_view_model` as a thin pure-Dart UI specialization over `dangular_state_machine` and implement `ViewModelScope` plus Element-level `watchVm` / `selectVm` directly on Flutter's `InheritedWidget` and `Element` primitives in `dangular_view_model_flutter`.
- Consequences: Zero third-party runtime dependencies in the Flutter adapter, fine-grained selector rebuilds out of the box, and clean separation between domain state machines and UI view models.

## [2026-12-06] decision | Keep CommandViewModel open as an abstract class

- Context: Requiring `base` or `final` on every screen ViewModel adds friction without improving interface boundaries, since `ViewModel<S, N, E>` already defines the consumer interface.
- Decision: Declare `CommandViewModel<S, N, E>` (formerly `ViewModelBase`) as an open `abstract class` rather than `abstract base class` and expose `ViewChannels<N>` via `lib/contract.dart`.
- Consequences: Feature ViewModels extend `CommandViewModel` as plain classes, while custom machines implementing `ViewChannels<N>` can reuse `ViewCommand` without extending `CommandViewModel`.
