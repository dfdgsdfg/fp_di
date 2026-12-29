---
type: spec
title: "fp_di Binding — Spec"
description: "Design of dangular_fp_di (pure-Dart cancellation, lifecycle, and ScopeKeyStateSource adapters) and dangular umbrella Flutter DI integration (DiViewModelScope and FpDiSessionRouterController)."
tags: [fp-di, binding, di, lifecycle, flutter]
---

# fp_di Binding — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_fp_di` and the Flutter umbrella `dangular` provide optional
integration between the sibling `fp_di` / `fp_di_flutter` packages and the
`dangular` suite without adding `fp_di` dependencies to any core package.
`dangular_fp_di` stays pure Dart (`StateMachine` component lifecycles and
reactive `StateSource` reads, while `fp_di` supplies `CancelToken` natively via
`Dependency.cancellation()`), while `packages/dangular/` hosts
`viewModelComponent`, `DiViewModelScope`, `SessionRouterController`, and
`FpDiSessionRouterController`.

This design fulfills [the fp_di binding requirements](requirements.md) and
records durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Dart or Flutter application isolate**.

```mermaid
flowchart LR
  subgraph core[Core dangular Suite - Zero fp_di deps]
    sm[dangular_state_machine]
    vm[dangular_view_model - Flutter]
    rtr[dangular_router]
  end
  subgraph ext[Sibling fp_di Suite]
    fpdi[fp_di - Pure Dart]
    fpdif[fp_di_flutter - Flutter]
  end
  subgraph bind[dangular fp_di Bindings]
    bdfp[dangular_fp_di - Pure Dart]
    bdfpf[dangular - Full-Stack Flutter Umbrella]
  end
  bdfp --> fpdi
  bdfp --> sm
  bdfpf --> bdfp
  bdfpf --> fpdi
  bdfpf --> fpdif
  bdfpf --> vm
  bdfpf --> rtr
```

## Building Blocks

### 1. Pure-Dart `dangular_fp_di` (`packages/dangular_fp_di/lib/src/`)

- Shared activation cancellation (`Dependency.cancellation()` from `fp_di`):
  - `fp_di` re-exports `CancelToken` from `fp_cancel` directly, so components
    compose activation cancellation via `Dependency.cancellation()` into
    `CommandStateMachine(parentCancelToken:)` without an adapter bridge.
- Lifecycle-managed `Dependency` and `Component` helpers (`lib/src/lifecycle_dependency.dart`):
  - `extension DangularStateMachineDependency<SM extends StateMachine<dynamic, dynamic>> on Dependency<SM>`:
    - `Dependency<SM> withStateMachineLifecycle({bool autoInit = true})`:
      transforms `Dependency<SM>` via `.map((machine) async { ... }, dispose: (machine) => machine.dispose())`.
      When `autoInit` is true and `!machine.isInitialized`, awaits
      `machine.init()`, catching any error to call `await machine.dispose()`
      before rethrowing so `fp_di` transactional rollback leaves no leaks.
  - `Component<SM> stateMachineComponent<SM extends StateMachine<dynamic, dynamic>>({required Dependency<SM> dependency, TypedIdentityKey<SM>? key, bool autoInit = true, String? debugLabel})`:
    convenience constructor creating an `fp_di.Component<SM>` with
    `dependency.withStateMachineLifecycle(autoInit: autoInit)`.
- Reactive `Scope` key adapter (`lib/src/scope_state_source.dart`):
  - `final class ScopeKeyStateSource<T> implements StateSource<T?>`:
    - Constructor takes `Scope scope`, `{TypedIdentityKey<T>? key}`.
    - Backed by `StateEmitter<T?>(initialState: scope.isDisposed ? null : scope.maybeGet<T>(key: key))`.
    - Registers a listener via `scope.addListener(_onTransition)` while
      `!scope.isDisposed`.
    - On each scope transition: if `scope.isDisposed`, detaches listener and
      closes cleanly (never calls `scope.maybeGet` on a disposing scope);
      otherwise reads `next = scope.maybeGet<T>(key: key)` and emits only if
      `!identical(next, _emitter.valueOrNull)` and `next != _emitter.valueOrNull`.
    - Exposes `void close()` (idempotent) to detach the scope listener and
      close the `StateEmitter`.

### 2. Flutter Umbrella DI Adapters (`packages/dangular/lib/src/`)

- `Component<VM> viewModelComponent<VM extends ViewModel<dynamic, dynamic, dynamic>>(...)` (`lib/src/scope/di_view_model_scope.dart`):
  - Typed convenience helper wrapping `stateMachineComponent<VM>` for `dangular_view_model`'s `ViewModel`.
- `DiViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>` (`lib/src/scope/di_view_model_scope.dart`):
  - Default constructor `DiViewModelScope({TypedIdentityKey<VM>? key, WidgetBuilder? placeholderBuilder, Widget Function(BuildContext, Object error)? errorBuilder, required Widget child})`:
    - Observes `context.watchMaybeDiNode<VM>(key: key)` from the closest
      `ScopeProvider`.
    - When `node?.state.phase == NodePhase.active`, wraps `child` in
      `ViewModelScope<VM>.value(viewModel: node!.value, child: child)`.
    - When `node?.state.phase == NodePhase.activationFailed` and `errorBuilder != null`,
      renders `errorBuilder(context, node!.activationException!.cause)`.
    - Otherwise renders `placeholderBuilder?.call(context) ?? const SizedBox.shrink()`.
    - Never disposes `VM`; `fp_di` retains sole ownership.
  - Child-scope constructor `DiViewModelScope.childScope({required Module Function(BuildContext context) moduleBuilder, TypedIdentityKey<VM>? key, WidgetBuilder? placeholderBuilder, Widget Function(BuildContext, Object error)? errorBuilder, required Widget child})`:
    - In `initState` / `didChangeDependencies` (once), obtains parent `Scope`
      from `ScopeProvider.of(context)`, creates `childScope = parent.child(module: moduleBuilder(context))`,
      and kicks off `childScope.initialize()`.
    - Tracks initialization state (`pending`, `ready`, `failed`). If unmounted
      before `initialize()` completes, suppresses `setState` and awaits/triggers
      `childScope.dispose()` safely.
    - While ready, publishes `ScopeProvider.fixed(scope: childScope, child: DiViewModelScope<VM>(...))`.
    - On `dispose()`, calls `unawaited(childScope.dispose())`.
- `FpDiSessionRouterController` (`lib/src/session/fp_di_session_router_controller.dart`) implements `SessionRouterController`:
  - Coordinates `Scope appScope`, `ValueNotifier<Scope> scopeListenable`, and
    `NavigationRouter rootRouter`, plus optional `NavigationRouter? guestRouter`,
    `String? guestScopeId`, `RoutePageDecorator? guestPageDecorator`,
    `NavigationRouter Function(Scope sessionScope)? sessionRouterResolver`, and
    `RoutePageDecorator Function(Scope sessionScope)? sessionPageDecoratorBuilder`.
  - Exposes `Scope? get activeSessionScope` and
    `SessionRouterProxy? get activeSessionRouter`.
  - `Future<Scope> openSession(Module sessionModule)`:
    - If a session is already active, closes it first via `closeSession()`.
    - Creates `sessionScope = appScope.child(module: sessionModule)` and awaits
      `sessionScope.initialize()`.
    - Resolves `targetRouter` from `sessionRouterResolver(sessionScope)` when
      `rootRouter` is a `RouterProxy` (or uses `rootRouter`), builds
      `SessionRouterProxy(targetRouter)`, updates `scopeListenable.value = sessionScope`,
      and switches `RouterProxy` to `targetRouter` with optional
      `ScopeBoundary`-wrapping `pageDecorator`.
    - If initialization or switching fails, restores `guestRouter` and
      `appScope` and disposes `sessionScope` cleanly.
  - `Future<void> closeSession()`:
    - Idempotent and deduplicated against concurrent calls.
    - Step 1 (synchronous): calls `_activeSessionRouter?.detach()` and clears
      `_activeSessionRouter`.
    - Step 2 (synchronous): sets `scopeListenable.value = appScope` and switches
      `RouterProxy` back to `guestRouter` BEFORE calling `dispose()` so
      session pages unmount (releasing `ScopeBoundary` holds) and Flutter
      descendants never read a disposing scope.
    - Step 3 (asynchronous): awaits `sessionScope.dispose()`, which disposes any
      session `RouterStateMachine` components registered via
      `stateMachineComponent`.

## Runtime Behavior

### Safe Session Teardown Sequence (`FpDiSessionRouterController.closeSession`)

```mermaid
sequenceDiagram
  participant Caller as Logout Caller
  participant Ctrl as FpDiSessionRouterController
  participant Proxy as SessionRouterProxy
  participant Notif as ValueNotifier<Scope>
  participant Scope as Session fp_di Scope
  participant VM as Session ViewModel

  Caller->>Ctrl: closeSession()
  Ctrl->>Proxy: detach() (synchronous)
  Note over Proxy: Future session dispatches become no-ops
  Ctrl->>Notif: value = appScope (synchronous)
  Note over Notif: ScopeProvider reads now hit appScope, never DisposedScopeError
  Ctrl->>Scope: await dispose()
  Scope->>VM: CancelToken canceled synchronously
  Scope->>VM: await dispose() (reverse dependency order)
  Scope-->>Ctrl: disposal complete
  Ctrl-->>Caller: Future<void> completes
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-bd-fpdi-001"></a>V-T-BD-FPDI-001 — `[test]` Direct `CancelToken` cancellation wiring

- **Layer:** unit (Dart VM)
- **Target:** `Dependency.cancellation()` (`CancelToken`), `CommandStateMachine`
- **Files:** `packages/dangular_fp_di/test/lifecycle_dependency_test.dart`
- **Fakes / Fixtures:** `fp_di.Scope`, `CancelSource`, test `CommandStateMachine` with async cancellable command
- **Pass:** activation `CancelToken` composes with `|` lattice combinators and cancels active `StateMachine` commands immediately on `Scope.dispose()`.
- **Evidence:** present.

#### <a id="v-t-bd-fpdi-002"></a>V-T-BD-FPDI-002 — `[test]` Lifecycle-managed `StateMachine` components

- **Layer:** unit (Dart VM)
- **Target:** `withStateMachineLifecycle`, `stateMachineComponent`
- **Files:** `packages/dangular_fp_di/test/lifecycle_dependency_test.dart`
- **Fakes / Fixtures:** tracking `CommandStateMachine` and failing-init `CommandStateMachine`
- **Pass:** `init()` runs before publication; throwing `init()` triggers `dispose()` during rollback; normal `Scope.dispose()` disposes machines strictly before their dependencies release.
- **Evidence:** present.

#### <a id="v-t-bd-fpdi-003"></a>V-T-BD-FPDI-003 — `[test]` `ScopeKeyStateSource` reactive observation

- **Layer:** unit (Dart VM)
- **Target:** `ScopeKeyStateSource`
- **Files:** `packages/dangular_fp_di/test/scope_state_source_test.dart`
- **Fakes / Fixtures:** `fp_di.Scope` with dynamic/withdrawable components
- **Pass:** initial value is seeded synchronously; activations, reactivations, and withdrawals emit accurately; closing detaches listener; disposing the observed scope never throws `DisposedScopeError`.
- **Evidence:** present.

#### <a id="v-t-bd-fpdi-004"></a>V-T-BD-FPDI-004 — `[test]` `DiViewModelScope` ancestor and child-scope lifecycles

- **Layer:** widget (`flutter test`)
- **Target:** `DiViewModelScope`, `DiViewModelScope.childScope`
- **Files:** `packages/dangular/test/integration/di_view_model_scope_test.dart`
- **Fakes / Fixtures:** `ScopeProvider`, tracking `CommandViewModel`, async-init module, failing module
- **Pass:** descendants read `VM` via `vmOf`/`readVm` and rebuild via `fp_listenable` (`ValueListenableBuilder` / `ValueListenableSelector`); ancestor-owned VMs are not disposed on widget unmount; child scopes initialize, render placeholder/error states, rebind cleanly, and dispose on unmount including mid-flight unmount.
- **Evidence:** present.

#### <a id="v-t-bd-fpdi-005"></a>V-T-BD-FPDI-005 — `[test]` `FpDiSessionRouterController` teardown ordering

- **Layer:** widget (`flutter test`)
- **Target:** `FpDiSessionRouterController`
- **Files:** `packages/dangular/test/integration/session_router_controller_test.dart`
- **Fakes / Fixtures:** `ScopeProvider.listenable`, `RouterStateMachine`, slow-dispose session component
- **Pass:** `closeSession()` detaches `SessionRouterProxy` and switches `scopeListenable.value` back to `appScope` before `sessionScope.dispose()` begins; widgets reading `ScopeProvider` during logout never throw `DisposedScopeError`; detached proxy ignores post-logout dispatches.
- **Evidence:** present.

#### <a id="v-l-bd-fpdi-001"></a>V-L-BD-FPDI-001 — `[lint]` `fp_di` binding boundary and static analysis

- **Layer:** static-analysis
- **Target:** `packages/dangular_fp_di/`, `packages/dangular/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze` exit 0 with zero issues.
- **Evidence:** present.
