---
type: spec
title: "temporal_prop Binding — Spec"
description: "Design of dangular_temporal (assert-only StateMachine/ViewModel observer adapters) and dangular_temporal_flutter (TemporalViewModelScope and TemporalRouterVisibilityObserver)."
tags: [temporal, binding, verification, monitoring, flutter]
---

# temporal_prop Binding — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_temporal` and `dangular_temporal_flutter` bind the sibling
`temporal_prop` / `temporal_prop_flutter` packages to `dangular`'s observer,
widget scope, and router contracts while keeping the five core `dangular`
packages free of temporal dependencies. All monitor attachment, recording, and
widget/router visibility instrumentation execute strictly inside Dart
`assert(...)` blocks so release AOT builds strip them completely.

This design fulfills [the temporal_prop binding requirements](requirements.md)
and records durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Dart or Flutter application isolate**.

```mermaid
flowchart LR
  subgraph core[Core dangular Suite - Zero temporal_prop deps]
    sm[dangular_state_machine + view_model.dart]
    vm[dangular_view_model - Flutter]
    rtr[dangular_router]
  end
  subgraph ext[Sibling temporal_prop Suite]
    dt[temporal_prop - Pure Dart]
    dtf[temporal_prop_flutter - Flutter]
  end
  subgraph bind[dangular Temporal Bindings]
    bdt[dangular_temporal - Pure Dart]
    bdtf[dangular_temporal_flutter - Flutter]
  end
  bdt --> dt
  bdt --> sm
  bdtf --> bdt
  bdtf --> dt
  bdtf --> dtf
  bdtf --> vm
  bdtf --> rtr
```

## Building Blocks

### 1. Pure-Dart `dangular_temporal` (`packages/dangular_temporal/lib/src/`)

- Transition mapping (`lib/src/transition_mapper.dart`):
  - `extension TemporalTransitionStatusMapper on TransitionStatus`:
    maps `init -> TemporalTransitionStatus.init`,
    `busy -> TemporalTransitionStatus.busy`,
    `idle -> TemporalTransitionStatus.idle`,
    `failure -> TemporalTransitionStatus.failure`.
- StateMachine observer adapter (`lib/src/temporal_state_machine_observer.dart`):
  - `class TemporalStateMachineObserver<S, E, ExtE, ExtN> implements StateMachineObserver`:
    - Constructor takes `TemporalSpec<S, dynamic, E, ExtE, ExtN> Function() spec`,
      optional `String? name`, optional `void Function(TemporalViolation violation)? onViolation`,
      and `bool surfaceUncaughtViolations = true`.
    - `attachTo(StateMachine<S, E> machine)`: inside `assert(...)`, calls
      `TemporalRegistry.attachSpec` (if not yet attached to `machine`) with
      `initialState: machine.state.hasValue ? machine.state.value : null`, and
      registers `this` via `machine.registerObserver(this)`.
    - `onCreate(sm)`: inside `assert(...)`, ensures `TemporalRegistry.attachSpec`
      is attached to `sm` (when observer was passed via constructor `observers:`).
    - `onEvent(sm, event)`: inside `assert(...)`, forwards `event as E` to
      `monitor.onEvent(event)` (when `event is E`).
    - `onChange(sm, previous, next)`: inside `assert(...)`, forwards `next as S`
      to `monitor.onStateChange(next)` (when `next is S`).
    - `onError(sm, error, stackTrace)`: inside `assert(...)`:
      - If `error is TemporalViolation`: NEVER calls `monitor.onFailure`. Calls
        `onViolation?.call(error)`; if `onViolation == null && surfaceUncaughtViolations && TemporalTestZone.current == null`,
        reports via `Zone.current.handleUncaughtError(error, stackTrace)`.
      - Otherwise calls `monitor.onFailure(error)`.
    - `onDispose(sm)`: inside `assert(...)`, calls `monitor.onDispose()` inside
      a `try/finally` that always calls `TemporalRegistry.detach(sm)`.
- ViewModel observer adapter (`lib/src/temporal_view_model_observer.dart`):
  - `class TemporalViewModelObserver<S, N, E, ExtE, ExtN> extends TemporalStateMachineObserver<S, E, ExtE, ExtN> implements ViewModelObserver`:
    - Specializes `spec` to `TemporalSpec<S, N, E, ExtE, ExtN> Function()`.
    - `onTransition(vm, status)`: inside `assert(...)`, calls
      `monitor.onTransitionStatus(status.toTemporalTransitionStatus())`.
    - `onNotification(vm, notification)`: inside `assert(...)`, forwards
      `notification as N` (when `notification is N`) to
      `monitor.onNotification(notification)`.
- External channel & registry helpers (`lib/src/temporal_helpers.dart`):
  - `recordTemporalExternalEvent<S, N, E, ExtE, ExtN>(Object host, ExtE event, {String? label})`
  - `recordTemporalExternalNotification<S, N, E, ExtE, ExtN>(Object host, ExtN notification, {String? label})`
  - `temporalMonitorOf<S, N, E, ExtE, ExtN>(Object host)`
  - All execute strictly inside `assert(...)` with `@pragma('vm:prefer-inline')`.

### 2. Flutter Adapter `dangular_temporal_flutter` (`packages/dangular_temporal_flutter/lib/src/`)

- `TemporalViewModelScope<VM extends ViewModel<S, N, E>, S, N, E, ExtE, ExtN>` (`lib/src/temporal_view_model_scope.dart`):
  - Owned constructor `TemporalViewModelScope({required VM Function(BuildContext) create, required TemporalSpec<S, N, E, ExtE, ExtN> Function() spec, bool autoInit = true, Object? paramKey, String? monitorName, void Function(TemporalViolation)? onViolation, required Widget child})`:
    - Wraps `ViewModelScope<VM>(create: ..., autoInit: autoInit, ...)` so that
      inside `assert(...)` the created VM receives `TemporalViewModelObserver`
      before `init()`, and wraps `child` in `TemporalWidgetScope<S, N, E, ExtE, ExtN>(host: vm, paramKey: paramKey, builder: (_) => child)`.
  - Non-owning constructor `TemporalViewModelScope.value({required VM viewModel, required TemporalSpec<S, N, E, ExtE, ExtN> Function() spec, Object? paramKey, String? monitorName, void Function(TemporalViolation)? onViolation, required Widget child})`:
    - Wraps `ViewModelScope<VM>.value(viewModel: viewModel, ...)`.
    - Inside `assert(...)`, attaches `TemporalViewModelObserver` to `viewModel` on
      mount, detaches/reattaches cleanly if `viewModel` changes in
      `didUpdateWidget`, wraps `child` in `TemporalWidgetScope`, and unregisters
      the observer + detaches the monitor on unmount without calling
      `viewModel.dispose()`.
- `TemporalRouterVisibilityObserver` (`lib/src/temporal_router_visibility_observer.dart`):
  - Constructor takes `AppRouter router`, `TemporalWidgetObserver<dynamic, dynamic, dynamic, dynamic, dynamic> widgetObserver`,
    and `bool Function(AppRoute route) matchesRoute` (plus convenience factory
    `.forPattern(PatternPath<Object?> patternPath, ...)` matching `route.patternPath == patternPath`).
  - Inside `assert(...)`:
    - Subscribes to `router.state` and inspects `router.currentState.stack`.
    - Computes whether a matching route is present and topmost (`stack.isNotEmpty && matchesRoute(stack.last)`).
    - Emits `widgetObserver.onRouteCovered()` only on transition from top to
      covered (route present below top); emits `widgetObserver.onRouteRevealed()`
      only on transition from covered back to top.
    - `dispose()` detaches the `router.state` listener cleanly (idempotent).
- Re-exports `isTemporalViolation` and `containsTemporalViolation` from
  `package:temporal_prop_flutter/temporal_prop_flutter.dart`.

## Runtime Behavior

### Unified Widget, Router, and ViewModel Temporal Trace

```mermaid
sequenceDiagram
  participant Rtr as RouterStateMachine
  participant RVis as TemporalRouterVisibilityObserver
  participant WObs as TemporalWidgetObserver
  participant Scope as TemporalViewModelScope
  participant VM as CommandViewModel
  participant VObs as TemporalViewModelObserver
  participant Mon as TemporalMonitor

  Scope->>VM: create() & registerObserver(VObs) [assert]
  VObs->>Mon: onCreate(initialState)
  Scope->>WObs: attach() -> widget.initState [assert]
  WObs->>Mon: onWidgetLifecycle(initState)
  VM->>VObs: onEvent / onTransition / onChange / onNotification
  VObs->>Mon: forward 4 VM channels in order
  Rtr->>RVis: push(DetailRoute) -> tracked route covered
  RVis->>WObs: onRouteCovered() [assert]
  WObs->>Mon: onWidgetLifecycle(route=covered)
  Rtr->>RVis: pop() -> tracked route top again
  RVis->>WObs: onRouteRevealed() [assert]
  WObs->>Mon: onWidgetLifecycle(route=top)
  Scope->>WObs: detach() -> widget.dispose [assert]
  Scope->>VM: dispose() (owned scope)
  VM->>VObs: onDispose(vm)
  VObs->>Mon: onDispose() & TemporalRegistry.detach(vm)
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-bd-tmp-001"></a>V-T-BD-TMP-001 — `[test]` Observer adapters for `StateMachine` and `ViewModel`

- **Layer:** unit (Dart VM)
- **Target:** `TemporalStateMachineObserver`, `TemporalViewModelObserver`, `TransitionStatus` mapper, external channel helpers
- **Files:** `packages/dangular_temporal/test/temporal_observer_test.dart`
- **Fakes / Fixtures:** `CommandStateMachine`, `CommandViewModel`, `TemporalSpec`, `TemporalTestZone`
- **Pass:** all channels (create, event, state, transition, notification, external event/notification, dispose) record accurately; `TransitionStatus` maps 1:1; liveness obligations check on quiescence and dispose; monitor detaches on dispose.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-002"></a>V-T-BD-TMP-002 — `[test]` `TemporalViolation` isolation and error routing

- **Layer:** unit (Dart VM)
- **Target:** `TemporalStateMachineObserver.onError`, `TemporalViewModelObserver.onError`
- **Files:** `packages/dangular_temporal/test/violation_isolation_test.dart`
- **Fakes / Fixtures:** violating `TemporalSpec`, `CommandViewModel` emitting both domain errors and invariant violations
- **Pass:** domain errors record via `onFailure`; `TemporalViolation` never recurses into `onFailure`; violations capture in `TemporalTestZone.capture` and surface via `onViolation` or uncaught zone error outside a capturing zone.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-003"></a>V-T-BD-TMP-003 — `[test]` `TemporalViewModelScope` owned and `.value` lifecycles

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelScope`, `TemporalViewModelScope.value`
- **Files:** `packages/dangular_temporal_flutter/test/temporal_view_model_scope_test.dart`
- **Fakes / Fixtures:** `CommandViewModel`, `TemporalSpec`, `TemporalTestZone`, `testWidgets`
- **Pass:** widget render phases, `paramKey` updates, and VM channels unify on one `TemporalMonitor`; violating widget+VM properties report via `containsTemporalViolation`; `.value` scope unregisters cleanly across swap and unmount without disposing caller VM.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-004"></a>V-T-BD-TMP-004 — `[test]` `TemporalRouterVisibilityObserver` route visibility transitions

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalRouterVisibilityObserver`
- **Files:** `packages/dangular_temporal_flutter/test/temporal_router_visibility_test.dart`
- **Fakes / Fixtures:** `RouterStateMachine`, `TemporalWidgetObserver`, `TemporalMonitor`
- **Pass:** pushing above tracked route emits `covered` once; pushing another route while already covered emits no duplicate; popping back emits `top`; `dispose()` detaches router listener cleanly.
- **Evidence:** present.

#### <a id="v-l-bd-tmp-001"></a>V-L-BD-TMP-001 — `[lint]` `temporal_prop` binding boundary and static analysis

- **Layer:** static-analysis
- **Target:** `packages/dangular_temporal/`, `packages/dangular_temporal_flutter/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze` exit 0 with zero issues.
- **Evidence:** present.
