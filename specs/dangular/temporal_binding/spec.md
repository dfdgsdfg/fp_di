---
type: spec
title: "temporal_prop Binding — Spec"
description: "Design of dangular umbrella Flutter temporal bindings (TemporalViewModelScope, fallback TemporalViewModelObserver, and TemporalRouterVisibilityObserver) after pure-Dart dangular_temporal retired into dangular_state_machine and Flutter bindings consolidated into dangular."
tags: [temporal, binding, verification, monitoring, flutter]
---

# temporal_prop Binding — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The full-stack Flutter umbrella `dangular` separates zero-temporal production runtime APIs (`package:dangular/dangular.dart`) from contract-only `package:dangular/temporal.dart` (`fp_di/temporal.dart`, `fp_listenable/temporal.dart`, `dangular_view_model/temporal.dart`) and test/debug monitoring in `package:dangular/testing.dart` (`TemporalViewModelScope`, `TemporalViewModelObserver`, `TemporalRouterVisibilityObserver`, `StateMachineVerifier`, `TemporalTestZone`).

This design fulfills [the temporal_prop binding requirements](requirements.md) and records durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Flutter application isolate**.

```mermaid
flowchart LR
  subgraph core[dangular Suite]
    sm[dangular_state_machine]
    vm[dangular_view_model - Flutter]
    rtr[dangular_router]
  end
  subgraph ext[Sibling temporal_prop Suite]
    dt["temporal_prop_core and temporal_prop (Pure Dart)"]
    dtf["temporal_prop_flutter (Flutter)"]
  end
  subgraph bind[dangular Full-Stack Flutter Umbrella]
    bdtf["dangular (temporal.dart + testing.dart)"]
  end
  sm --> dt
  bdtf --> sm
  bdtf --> dt
  bdtf --> dtf
  bdtf --> vm
  bdtf --> rtr
```

## Building Blocks

### 1. External ViewModel Observer (`packages/dangular/lib/src/temporal/temporal_view_model_observer.dart`, exported via `testing.dart`)

- `class TemporalViewModelObserver<S, N, E, ExtE, ExtN> implements ViewModelObserver, ExternalChannelObserver`:
  - Provides an external `assert`-only `ViewModelObserver` + `ExternalChannelObserver` attaching a `TemporalSpec` to any `ViewModel` via `temporal_prop_core/runtime.dart`.
  - Uses `TemporalTransitionStatusMapper` from `package:dangular_view_model/temporal.dart` to map `TransitionStatus` 1:1 to `TemporalTransitionStatus`.
  - Guards `onCreate` against double creation across `attachTo` and `registerObserver`, forwards `onExternalEvent` and `onExternalNotification`, and isolates `TemporalViolation` in `onError`, `onTransition`, `onNotification`, and external callbacks.
  - Detaches via `TemporalRegistry.detach(sm)` on `onDispose` or `detachFrom`.

### 2. Flutter Umbrella Temporal Scopes (`packages/dangular/lib/src/temporal/`, exported via `testing.dart`)

- `TemporalViewModelScope<VM extends ViewModel<S, N, E>, S, N, E, ExtE, ExtN>` (`lib/src/temporal/temporal_view_model_scope.dart`):
  - Owned constructor `TemporalViewModelScope({required VM Function(BuildContext) create, TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec, bool autoInit = true, Object? paramKey, String? monitorName, void Function(TemporalViolation)? onViolation, required Widget child})`:
    - Wraps `ViewModelScope<VM>(create: ..., autoInit: autoInit, ...)`.
    - Inside `assert(...)`, reuses any monitor already registered in `TemporalRegistry.monitorOf(vm)`, or resolves `widget.spec ?? host.temporalSpec` (from `StateMachineTemporalSpecifiable`) before `init()` and attaches `TemporalViewModelObserver` (throwing `StateError` if absent).
    - Wraps `child` in `TemporalWidgetScope<dynamic, dynamic, dynamic, dynamic, dynamic>(host: vm, paramKey: paramKey, builder: (_) => child)`.
  - Non-owning constructor `TemporalViewModelScope.value({required VM viewModel, TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec, Object? paramKey, String? monitorName, void Function(TemporalViolation)? onViolation, required Widget child})`:
    - Wraps `ViewModelScope<VM>.value(viewModel: viewModel, ...)`.
    - Inside `assert(...)`, reuses a pre-attached monitor or attaches `TemporalViewModelObserver`, wraps `child` in `TemporalWidgetScope`, and on unmount detaches only observers attached by this scope without disposing `viewModel` or pre-existing caller monitors.
- `TemporalRouterVisibilityObserver` (`lib/src/temporal/temporal_router_visibility_observer.dart`):
  - Constructor takes `NavigationRouter router`, `TemporalWidgetObserver<dynamic, dynamic, dynamic, dynamic, dynamic> widgetObserver`, and `bool Function(NavigationRoute route) matchesRoute` (plus `.forPattern(PatternPath<Object?> patternPath, ...)`).
  - Subscribes to `router.state` inside `assert(...)`, emitting `onRouteCovered()` / `onRouteRevealed()` only on top <-> covered transitions and detaching cleanly on `dispose()`.
- Contract-only `package:dangular/temporal.dart` exports `fp_di/temporal.dart`, `fp_listenable/temporal.dart`, and `dangular_view_model/temporal.dart`; production `package:dangular/dangular.dart` exports zero `temporal_prop*` or `testing.dart` symbols.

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

#### <a id="v-t-bd-tmp-001"></a>V-T-BD-TMP-001 — `[test]` Fallback `TemporalViewModelObserver` channel recording

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelObserver`, `TemporalTransitionStatusMapper`
- **Files:** `packages/dangular_view_model/test/temporal/temporal_view_model_observer_test.dart`
- **Fakes / Fixtures:** non-spec-bound `CommandViewModel`, `TemporalSpec`, `TemporalTestZone`
- **Pass:** all VM channels (create, event, state, transition, notification, dispose) record accurately; `TransitionStatus` maps 1:1; liveness obligations check on quiescence and dispose; monitor detaches on dispose.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-002"></a>V-T-BD-TMP-002 — `[test]` `TemporalViolation` isolation and error routing in `TemporalViewModelObserver`

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelObserver.onError`, `onTransition`, `onNotification`
- **Files:** `packages/dangular_view_model/test/temporal/temporal_view_model_observer_test.dart`
- **Fakes / Fixtures:** violating `TemporalSpec`, non-spec-bound `CommandViewModel` emitting both domain errors and invariant violations
- **Pass:** domain errors record via `onFailure`; `TemporalViolation` never recurses into `onFailure`; violations capture in `TemporalTestZone.capture` and surface via `onViolation` or uncaught zone error outside a capturing zone.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-003"></a>V-T-BD-TMP-003 — `[test]` `TemporalViewModelScope` owned and `.value` lifecycles

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelScope`, `TemporalViewModelScope.value`
- **Files:** `packages/dangular_view_model/test/temporal/temporal_view_model_scope_test.dart`
- **Fakes / Fixtures:** `CommandViewModel`, `TemporalSpec`, `TemporalTestZone`, `testWidgets`
- **Pass:** widget render phases, `paramKey` updates, and VM channels unify on one `TemporalMonitor`; violating widget+VM properties report via `containsTemporalViolation`; `.value` scope unregisters cleanly across swap and unmount without disposing caller VM.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-004"></a>V-T-BD-TMP-004 — `[test]` `TemporalRouterVisibilityObserver` route visibility transitions

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalRouterVisibilityObserver`
- **Files:** `packages/dangular_router/test/temporal/temporal_router_visibility_test.dart`
- **Fakes / Fixtures:** `RouterStateMachine`, `TemporalWidgetObserver`, `TemporalMonitor`
- **Pass:** pushing above tracked route emits `covered` once; pushing another route while already covered emits no duplicate; popping back emits `top`; `dispose()` detaches router listener cleanly.
- **Evidence:** present.

#### <a id="v-l-bd-tmp-001"></a>V-L-BD-TMP-001 — `[lint]` `temporal_prop` binding boundary and static analysis

- **Layer:** static-analysis
- **Target:** `packages/dangular/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze` exit 0 with zero issues.
- **Evidence:** present.
