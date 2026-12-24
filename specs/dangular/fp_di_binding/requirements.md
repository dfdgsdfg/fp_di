---
type: requirement
title: "fp_di Binding — Requirements"
description: "Requirements for dangular_fp_di and dangular umbrella Flutter DI integration: cancellation bridging, managed StateMachine/ViewModel dependencies, ScopeProvider ViewModel binding, and safe session router teardown."
tags: [fp-di, binding, di, lifecycle, flutter]
id_prefix: "BD-FPDI"
---

# fp_di Binding — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Core `dangular` packages do not depend on `fp_di` so applications can choose
any dependency injection container. Applications that adopt `fp_di` still need
integration lifecycle wiring between `fp_di` activations (`CancelToken`,
`Component`, `Scope`, `ScopeProvider`) and `dangular` primitives (`StateMachine`,
`ViewModelScope`, `SessionRouterProxy`).

Repeating cancellation adapters, `init()` / `dispose()` wrappers, `ScopeProvider`
to `ViewModelScope` bridges, and session scope teardown ordering in every host
application causes subtle leaks, forgotten `init()` calls, or `DisposedScopeError`
crashes during logout. The workspace needs dedicated optional binding packages
(`dangular_fp_di` in pure Dart and the full-stack Flutter umbrella `dangular`) that
preserve core suite isolation.

## Scope

- Pure-Dart `dangular_fp_di` package depending only on `fp_di` and
  `dangular_state_machine`:
  - Direct `fp_di.Dependency.cancellation()` (`CancelToken`) integration into
    `StateMachine` components without an adapter layer.
  - Lifecycle-managed `Dependency` and `Component` helpers (`withStateMachineLifecycle`,
    `stateMachineComponent`) for `StateMachine` instances that invoke `init()` on
    activation, roll back via `dispose()` if `init()` fails, and invoke
    `dispose()` on component teardown.
  - Reactive `StateSource` adapter exposing an `fp_di.Scope` key lookup as a
    `dangular_state_machine.StateSource` with clean listener detach.
- Flutter umbrella `dangular` package (`packages/dangular/`, re-exporting
  `dangular_fp_di`, `fp_di`, `fp_di_flutter`, `dangular_view_model`,
  `dangular_router`, and `flutter`):
  - `viewModelComponent` typed convenience wrapper over `stateMachineComponent`
    for `dangular_view_model` `ViewModel` instances.
  - `DiViewModelScope<VM>` widget bridging `ScopeProvider` to `ViewModelScope`
    for both ancestor-owned (`fp_di` scope) and widget-owned child `Scope`
    lifecycles, with loading/fallback handling while nodes are not active.
  - `FpDiSessionRouterController` (or session bridge helper) coordinating
    `ValueNotifier<Scope>`, `SessionRouterProxy`, and session `Scope.dispose()`
    so the active scope switches and session dispatch detaches synchronously
    before old scope disposal begins.

## Out of Scope

- Adding `fp_di` dependencies to any of the five core `dangular` packages.
- Adding `temporal_prop` or `provider` dependencies to `dangular_fp_di`.
- Re-implementing `fp_di` scheduling, reconciliation, or `ScopeProvider`
  internals (owned by the sibling `fp_di` repository).

## User Stories

- <a id="r-us-bd-fpdi-001"></a>**R-US-BD-FPDI-001** — As a Dart engineer using `fp_di`, I want `StateMachine` and `ViewModel` components to bind automatically to `fp_di` activation cancellation, `init()`, and reverse-order `dispose()`, so that in-flight commands cancel cooperatively and resources never leak on rollback or teardown.
- <a id="r-us-bd-fpdi-002"></a>**R-US-BD-FPDI-002** — As a Flutter engineer using `fp_di_flutter`, I want `DiViewModelScope` to resolve a `ViewModel` from `ScopeProvider` (or a widget-local child `Scope`) and expose it to descendants using `vmOf`/`readVm` and `fp_listenable` (`ValueListenableBuilder`/`ValueListenableSelector`) without double-disposal, so that screens compose DI and partial rebuilds cleanly.
- <a id="r-us-bd-fpdi-003"></a>**R-US-BD-FPDI-003** — As an application architect, I want a session teardown helper that detaches `SessionRouterProxy` and switches `ScopeProvider`'s `ValueNotifier<Scope>` before calling `sessionScope.dispose()`, so that logout never triggers `DisposedScopeError` or stray post-logout navigation.

## Use Cases

- <a id="r-uc-bd-fpdi-001"></a>**R-UC-BD-FPDI-001** — Wire `fp_di` `CancelToken` to `dangular` `StateMachine`
  - Actor: `fp_di` activation running a `Dependency`
  - Trigger: passing `Dependency.cancellation()` into a `CommandStateMachine` (`parentCancelToken:`)
  - Preconditions: `fp_di` activation `CancelToken`
  - Main flow: `Dependency.cancellation()` **MUST** provide a read-only `CancelToken` that composes directly with `fp_cancel` combinators (`|`, `&`) and cancels active `CommandStateMachine` commands immediately on `Scope.dispose()` or node deactivation without intermediate adapter hops.
  - Alternative flows: Disposing an owning `Scope` before an active command settles **MUST** transition the machine `CancelToken` synchronously and cleanly dispose the machine.
  - Postcondition: `fp_di` scope disposal or node deactivation cooperatively cancels dependent `StateMachine` commands.

- <a id="r-uc-bd-fpdi-002"></a>**R-UC-BD-FPDI-002** — Manage `StateMachine` and `ViewModel` lifecycles as `fp_di` components
  - Actor: `fp_di.Scope` during `initialize()` and `dispose()`
  - Trigger: activating or deactivating a component created with `withStateMachineLifecycle` or `stateMachineComponent`
  - Preconditions: `StateMachine` or `ViewModel` dependency registered in a `Module`
  - Main flow: On activation, the binding **MUST** call `await machine.init()` when `autoInit` is true and the machine is not yet initialized. On deactivation or scope disposal, the binding **MUST** call `await machine.dispose()` in `fp_di`'s reverse dependency order.
  - Alternative flows: If `machine.init()` throws during activation, the binding **MUST** call `await machine.dispose()` before rethrowing so failed startup leaves zero open channels or timers.
  - Postcondition: Every `fp_di`-owned `StateMachine` or `ViewModel` is initialized before publication and disposed before its dependencies release.

- <a id="r-uc-bd-fpdi-003"></a>**R-UC-BD-FPDI-003** — Observe an `fp_di` key as a `dangular` `StateSource`
  - Actor: `StateMachine` or `ViewModel` reacting to `fp_di` reactive rebinding
  - Trigger: creating a `ScopeKeyStateSource<T>` on an active `Scope`
  - Preconditions: `Scope` is not disposed
  - Main flow: `ScopeKeyStateSource<T>` **MUST** seed immediately with the current `scope.maybeGet<T>(key: key)` value, emit new values only when the resolved instance or availability changes on scope transitions, and detach its `Scope` listener when closed.
  - Alternative flows: If the observed `Scope` begins disposal, `ScopeKeyStateSource` **MUST** detach safely and stop reading the scope without throwing `DisposedScopeError`.
  - Postcondition: `StateMachine` instances can subscribe to reactive `fp_di` bindings via standard `StateSource` / `ExternalChannelMixin` APIs.

- <a id="r-uc-bd-fpdi-004"></a>**R-UC-BD-FPDI-004** — Publish `fp_di`-resolved `ViewModel` instances to Flutter descendants via `DiViewModelScope`
  - Actor: Flutter screen or feature subtree
  - Trigger: mounting `DiViewModelScope` or `DiViewModelScope.childScope`
  - Preconditions: `ScopeProvider` mounted above the widget
  - Main flow: `DiViewModelScope<VM>` **MUST** observe the requested `TypedIdentityKey<VM>` in `ScopeProvider`, render `placeholderBuilder` (or `SizedBox.shrink()`) while the node is inactive/pending, publish the active `VM` through `ViewModelScope.value` so descendants read via `vmOf`/`readVm` and observe via `fp_listenable` (`ValueListenableBuilder` / `ValueListenableSelector`) without `ViewModelScope` disposing the `fp_di`-owned `VM`, and rebind automatically if `fp_di` reactivates or replaces the `VM`. `DiViewModelScope.childScope` **MUST** create a child `Scope` from the ancestor scope, initialize it on mount, publish it via `ScopeProvider.fixed` and `ViewModelScope.value`, render `errorBuilder` on initialization failure, and dispose the child `Scope` on unmount.
  - Alternative flows: If `DiViewModelScope.childScope` unmounts while child `Scope.initialize()` is still in flight, it **MUST** dispose the child `Scope` cleanly without throwing or calling `setState` after unmount.
  - Postcondition: `fp_di` owns DI lifecycle while `dangular_view_model` and `fp_listenable` own fine-grained UI rebuilds.

- <a id="r-uc-bd-fpdi-005"></a>**R-UC-BD-FPDI-005** — Swap and tear down session `Scope` and `SessionRouterProxy` in safe order
  - Actor: application session controller
  - Trigger: starting a session scope (`openSession`) or ending it (`closeSession`)
  - Preconditions: root app `Scope`, `ValueNotifier<Scope>` feeding `ScopeProvider.listenable`, and root `NavigationRouter`
  - Main flow: `openSession` **MUST** initialize the child session `Scope` before updating `scopeListenable.value` to the session scope. `closeSession` **MUST** detach the active `SessionRouterProxy` synchronously, switch `scopeListenable.value` back to the app scope BEFORE calling `sessionScope.dispose()`, and then await `sessionScope.dispose()`.
  - Alternative flows: Calling `closeSession` when no session is active or concurrently **MUST** be idempotent and safe.
  - Postcondition: Flutter widgets never observe a disposing session scope and stale session code cannot mutate the router after logout.

## Verification

- <a id="v-t-bd-fpdi-001"></a>**V-T-BD-FPDI-001** `[test]` Given `Dependency.cancellation()` wired directly to `CommandStateMachine(parentCancelToken:)` on the Dart VM, when `Scope.dispose()` cancels an activation, then the shared `CancelToken` cancels immediately, notifies listeners once, and cancels active `StateMachine` commands cooperatively. Covers: R-US-BD-FPDI-001, R-UC-BD-FPDI-001.
- <a id="v-t-bd-fpdi-002"></a>**V-T-BD-FPDI-002** `[test]` Given `StateMachine` and `ViewModel` components built via `withStateMachineLifecycle` / `stateMachineComponent` in an `fp_di.Scope`, when the scope initializes, rolls back on `init()` failure, and disposes, then `init()` runs before publication, failed `init()` disposes the machine before rollback completes, and normal disposal runs in reverse dependency order. Covers: R-US-BD-FPDI-001, R-UC-BD-FPDI-002.
- <a id="v-t-bd-fpdi-003"></a>**V-T-BD-FPDI-003** `[test]` Given `ScopeKeyStateSource<T>` observing an `fp_di.Scope`, when a key activates, reactivates with a new value, withdraws, or the scope disposes, then subscribers receive exact transitions without throwing `DisposedScopeError` and listener cleanup works on `close()`. Covers: R-US-BD-FPDI-001, R-UC-BD-FPDI-003.
- <a id="v-t-bd-fpdi-004"></a>**V-T-BD-FPDI-004** `[test]` Given `DiViewModelScope` and `DiViewModelScope.childScope` in `testWidgets`, when an ancestor `fp_di` node activates, rebinds, or unmounts and when a child scope initializes, fails, or unmounts mid-flight, then `vmOf` + `fp_listenable` builders rebuild accurately, ancestor-owned VMs are never disposed by `ViewModelScope`, and child scopes dispose cleanly on unmount. Covers: R-US-BD-FPDI-002, R-UC-BD-FPDI-004.
- <a id="v-t-bd-fpdi-005"></a>**V-T-BD-FPDI-005** `[test]` Given `FpDiSessionRouterController` wired to `ScopeProvider.listenable` and `RouterStateMachine`, when opening and closing a session scope, then `SessionRouterProxy` detaches and `scopeListenable.value` switches back to the app scope strictly before `sessionScope.dispose()` executes, preventing `DisposedScopeError` and post-logout route mutations. Covers: R-US-BD-FPDI-003, R-UC-BD-FPDI-005.
- <a id="v-l-bd-fpdi-001"></a>**V-L-BD-FPDI-001** `[lint]` Given `packages/dangular_fp_di` and `packages/dangular`, when boundary checks and `dart analyze` run, then `dangular_fp_di` has no Flutter or `temporal_prop` dependency, neither package imports `provider` or cross-package `src/`, core packages remain free of `fp_di`, and analysis reports zero issues. Covers: R-US-BD-FPDI-001, R-US-BD-FPDI-002, R-US-BD-FPDI-003.
