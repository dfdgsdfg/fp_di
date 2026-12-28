---
type: log
title: "View Model and Flutter Binding — Decision Log"
description: "Accepted design decisions for pure-Dart dangular_state_machine/view_model.dart and Flutter dangular_view_model."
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

## [2026-12-07] decision | Move pure-Dart ViewModel into dangular_state_machine, fold Flutter bindings into dangular_view_model over fp_listenable, and retire watchVm/selectVm

- Context: Splitting pure-Dart `dangular_view_model` (3 files) from Flutter `dangular_view_model_flutter` (2 files) added unnecessary package boundaries while `Expando`-based `watchVm`/`selectVm` introduced weak post-frame cleanup races and duplicated `fp_listenable` (`ValueListenableBuilder`/`ValueListenableSelector`) already adopted in the workspace.
- Decision: Move pure-Dart `ViewModel`, `CommandViewModel`, `TransitionStatus`, `ViewCommand`, `ViewChannels`, `registerSignal`, and `FakeViewModel` into `dangular_state_machine/lib/view_model.dart`, repurpose `dangular_view_model` as the Flutter binding package over `dangular_state_machine` and `fp_listenable`, retire `dangular_view_model_flutter` and `watchVm`/`selectVm`/`watchIn`/`selectIn`, and harden `ViewModelNotificationListener` and `ViewEventTransformBuilder` update guards.
- Consequences: Pure-Dart ViewModel unit tests continue executing on the Dart VM, Flutter UI binding unifies on `fp_listenable` with deterministic `State.dispose()` cleanup, `ViewModelScope` shrinks to a pure `InheritedWidget` container, and one redundant package disappears from the suite.
- Supersedes: `Expando` `watchVm`/`selectVm` and `dangular_view_model_flutter` split in `Split ViewModel from StateMachine and remove provider dependency from Flutter binding` (`2026-12-06`).

## [2026-12-08] decision | Factor ViewModel into TransitionReadable and NotificationReadable facets and keep generics unconstrained for host marker bounds

- Context: Widgets such as loading indicators and `ViewModelNotificationListener` often need only `transition` or `notification` without coupling to event dispatch or screen state types, while different host apps choose different marker hierarchies (`ViewState` / `ViewEvent` vs plain value classes).
- Decision: Factor `ViewModel<S, N, E>` into `StateMachine<S, E>`, `TransitionReadable`, and `NotificationReadable<N>` under the workspace semantic naming convention, allow `ViewModelNotificationListener<N>` to bind directly to `NotificationReadable<N>`, and keep `CommandViewModel<S, N, E>` generics unconstrained so host applications can define domain marker bounds in thin host subclasses.
- Consequences: Notification listeners and busy-state widgets depend on minimal facets, one `CommandViewModel` engine serves both generic tests and marker-enforced host applications without duplicating machinery.

## [2026-12-08] decision | Construct ViewCommandContext in ViewCommand.bindContext and propagate it across all aspect hooks

- Context: Wrapping `ViewChannels<N>` only inside `ViewCommand.execute` prevented `before`, `afterSuccess`, `afterFailure`, and `after` overrides (such as emitting screen-specific notifications in `after`) from accessing `ViewCommandContext<S, N, E>` or custom app context subclasses, while invariant `ViewChannels<N>` lookups rejected delegated supertype-notification commands.
- Decision: Construct `ViewCommandContext<S, N, E>` once in `ViewCommand.bindContext` using subtype-compatible `capability<ViewChannels<N>>()` resolution, and forward the bound context across `beforeView`, `executeView`, `afterSuccessView`, `afterFailureView`, and `afterView` with `covariant` overrides.
- Consequences: Feature and delegated view commands share one consistent context lifecycle across every hook, and host command hierarchies wrap `super.bindContext(context)` directly instead of wiring `contextEnricher` hooks.

## [2026-12-08] decision | Unify ViewCommand hooks directly on before/execute/onError/after

- Context: Core `Command` simplified lifecycle hooks to `before`, `execute`, `onError`, and `after` with `bindContext` and `covariant` context parameters. Retaining separate `*View` forwarding methods (`beforeView`, `executeView`, `onErrorView`, `afterView`) on `ViewCommand` duplicated all four hooks across the inheritance hierarchy.
- Decision: Retire `*View` forwarding methods on `ViewCommand<S, N, E>` and narrow `before`, `execute`, `onError`, and `after` directly to `covariant ViewCommandContext<S, N, E> context`, keeping `Either` or domain result branching inside a single host subclass (such as `AppViewCommand<S, N, E>`).
- Consequences: `Command`, `ViewCommand`, and host command subclasses share the exact same four hook names, uncaught exceptions trigger `onError` recovery before `after`, and applications adopt one unified command base without separate async task or `*View` method layers.
- Supersedes: Separate `*View` forwarding methods (`beforeView`, `executeView`, `afterSuccessView`, `afterFailureView`, `afterView`) in `Construct ViewCommandContext in ViewCommand.bindContext and propagate it across all aspect hooks` (`2026-12-08`).

## [2026-12-12] decision | Move ViewModel into Flutter dangular_view_model over fp_listenable and replace registerSignal with registerNotifier

- Context: Hosting `CommandViewModel` inside pure-Dart `dangular_state_machine/view_model.dart` over `fp_signal` split the ViewModel layer across two packages and forced Flutter UI code to wrap every `StateSource`, `TransitionStatus`, and `registerSignal` slot through `.listenable` / `.asValueListenable()` adapters.
- Decision: Move `ViewModel`, `CommandViewModel`, `ViewCommand`, `FakeViewModel`, `TransitionStatus`, `ViewChannels`, and `ViewModelObserver` into `packages/dangular_view_model/` backed natively by `fp_listenable` (`ListenableStateSource`, `SeededListenableStateSource`, `ListenableStateEmitter`, `SeededListenableStateEmitter`, `registerNotifier`), and retire `packages/dangular_state_machine/lib/view_model.dart` and `lib/view_model_contract.dart`.
- Consequences: Layer alignment becomes symmetric (`dangular_state_machine` on pure-Dart `fp_signal`; Flutter `dangular_view_model` on `fp_listenable`), `ViewModel` tests execute under `flutter test`, and pure-Dart DI retains `stateMachineComponent` while `dangular` provides `viewModelComponent`.
- Supersedes: `packages/dangular_state_machine/lib/view_model.dart` and `registerSignal` in `Move pure-Dart ViewModel into dangular_state_machine, fold Flutter bindings into dangular_view_model over fp_listenable, and retire watchVm/selectVm` (`2026-12-07`).

## [2026-12-28] decision | Convert ViewModelObserver to abstract mixin class and lock supervisor and widget modifiers

- Context: `ViewModelObserver` used `abstract interface class` with dead default `{}` bodies, `ViewModelSupervisor` stayed open to external `implements`, leaf widgets allowed unintended subclassing, and `CommandViewModel.dispose()` cleared `_viewObservers` before async `super.dispose()` finished.
- Decision: Declare `ViewModelObserver` as `abstract mixin class`, mark `ViewModelSupervisor` as `base class`, mark `ViewModelScope`, `ViewModelNotificationListener`, and `ViewEventTransformBuilder` as `final class`, document required `super.*` chaining on `ViewModelSupervisor` hooks, and defer `_viewObservers.clear()` until async `super.dispose()` completes.
- Consequences: Callers can mix `ViewModelObserver` with `StateMachineObserver` and `CommandObserver`, supervisor and widget boundaries stay explicit for Semver, and `ViewModelObserver` receives lifecycle callbacks consistently through async disposal.
