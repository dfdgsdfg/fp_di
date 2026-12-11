---
type: spec
title: "temporal_prop Binding — Spec"
description: "Design of dangular umbrella Flutter temporal bindings (TemporalViewModelScope, fallback TemporalViewModelObserver, and TemporalRouterVisibilityObserver) after pure-Dart dangular_temporal retired into dangular_state_machine and Flutter bindings consolidated into dangular."
tags: [temporal, binding, verification, monitoring, flutter]
---

# temporal_prop Binding — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The full-stack Flutter umbrella `dangular` binds `temporal_prop` /
`temporal_prop_flutter` to `dangular`'s widget scope and router contracts.
Pure-Dart `dangular_temporal` retired into `dangular_state_machine` ([State Machine Temporal Verification](../../state_machine/temporal/spec.md)),
and Flutter adapters consolidated into `packages/dangular/`, unifying
`TemporalViewModelScope` (sharing the monitor of spec-bound
`TemporalSpecifiable` ViewModels with optional `spec:` or falling back to
`TemporalViewModelObserver`), `TemporalWidgetScope`, and
`TemporalRouterVisibilityObserver` strictly inside Dart `assert(...)` blocks.
Runtime exports live in `lib/dangular.dart`, while verification and test
helpers (`StateMachineVerifier`, `TemporalTestZone`, matchers) live in
`lib/testing.dart`.

This design fulfills [the temporal_prop binding requirements](requirements.md)
and records durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Flutter application isolate**.

```mermaid
flowchart LR
  subgraph core[dangular Suite]
    sm[dangular_state_machine + view_model.dart]
    vm[dangular_view_model - Flutter]
    rtr[dangular_router]
  end
  subgraph ext[Sibling temporal_prop Suite]
    dt[temporal_prop - Pure Dart]
    dtf[temporal_prop_flutter - Flutter]
  end
  subgraph bind[dangular Full-Stack Flutter Umbrella]
    bdtf[dangular]
  end
  sm --> dt
  bdtf --> sm
  bdtf --> dt
  bdtf --> dtf
  bdtf --> vm
  bdtf --> rtr
```

## Building Blocks

### 1. Fallback ViewModel Observer (`packages/dangular/lib/src/temporal/temporal_view_model_observer.dart`)

- `class TemporalViewModelObserver<S, N, E, ExtE, ExtN> implements ViewModelObserver`:
  - Provides an external `assert`-only `ViewModelObserver` fallback for
    ViewModels that do not declare a self-owned spec via `TemporalSpecifiable`.
  - Uses `TemporalTransitionStatusMapper` from `package:dangular_state_machine/view_model.dart`
    to map `TransitionStatus` 1:1 to `TemporalTransitionStatus`.
  - Isolates `TemporalViolation` in `onError`, `onTransition`, and `onNotification`
    so violations never recurse into `monitor.onFailure` and surface cleanly via
    `TemporalTestZone`, `onViolation`, or `Zone.current.handleUncaughtError`.
  - Detaches via `TemporalRegistry.detach(sm)` on `onDispose` or `detachFrom`.

### 2. Flutter Umbrella Temporal Adapters (`packages/dangular/lib/src/temporal/`)

- `TemporalViewModelScope<VM extends ViewModel<S, N, E>, S, N, E, ExtE, ExtN>` (`lib/src/temporal/temporal_view_model_scope.dart`):
  - Owned constructor `TemporalViewModelScope({required VM Function(BuildContext) create, TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec, bool autoInit = true, Object? paramKey, String? monitorName, void Function(TemporalViolation)? onViolation, required Widget child})`:
    - Wraps `ViewModelScope<VM>(create: ..., autoInit: autoInit, ...)`.
    - Inside `assert(...)`, if `vm` implements `TemporalSpecifiable` with a
      non-null spec (`attachTemporalMonitor()` sets `hasOwnTemporalMonitor == true`),
      shares the VM-owned monitor; otherwise requires `spec != null` and attaches
      `TemporalViewModelObserver` before `init()`.
    - Wraps `child` in `TemporalWidgetScope<dynamic, dynamic, dynamic, dynamic, dynamic>(host: vm, paramKey: paramKey, builder: (_) => child)`.
  - Non-owning constructor `TemporalViewModelScope.value({required VM viewModel, TemporalSpec<S, N, E, ExtE, ExtN> Function()? spec, Object? paramKey, String? monitorName, void Function(TemporalViolation)? onViolation, required Widget child})`:
    - Wraps `ViewModelScope<VM>.value(viewModel: viewModel, ...)`.
    - Inside `assert(...)`, attaches the VM's own monitor or fallback observer on
      mount, wraps `child` in `TemporalWidgetScope`, and on unmount detaches only
      when `!vm.hasOwnTemporalMonitor` without disposing `viewModel`.
- `TemporalRouterVisibilityObserver` (`lib/src/temporal/temporal_router_visibility_observer.dart`):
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
- Test matchers (`isTemporalViolation`, `containsTemporalViolation`) and
  verification/testing runners live in `package:dangular/testing.dart`, keeping
  `package:dangular/dangular.dart` free of test/verification drivers.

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
- **Files:** `packages/dangular/test/temporal_view_model_observer_test.dart`
- **Fakes / Fixtures:** non-spec-bound `CommandViewModel`, `TemporalSpec`, `TemporalTestZone`
- **Pass:** all VM channels (create, event, state, transition, notification, dispose) record accurately; `TransitionStatus` maps 1:1; liveness obligations check on quiescence and dispose; monitor detaches on dispose.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-002"></a>V-T-BD-TMP-002 — `[test]` `TemporalViolation` isolation and error routing in `TemporalViewModelObserver`

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelObserver.onError`, `onTransition`, `onNotification`
- **Files:** `packages/dangular/test/temporal_view_model_observer_test.dart`
- **Fakes / Fixtures:** violating `TemporalSpec`, non-spec-bound `CommandViewModel` emitting both domain errors and invariant violations
- **Pass:** domain errors record via `onFailure`; `TemporalViolation` never recurses into `onFailure`; violations capture in `TemporalTestZone.capture` and surface via `onViolation` or uncaught zone error outside a capturing zone.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-003"></a>V-T-BD-TMP-003 — `[test]` `TemporalViewModelScope` owned and `.value` lifecycles

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalViewModelScope`, `TemporalViewModelScope.value`
- **Files:** `packages/dangular/test/temporal_view_model_scope_test.dart`
- **Fakes / Fixtures:** `CommandViewModel`, `TemporalSpec`, `TemporalTestZone`, `testWidgets`
- **Pass:** widget render phases, `paramKey` updates, and VM channels unify on one `TemporalMonitor`; violating widget+VM properties report via `containsTemporalViolation`; `.value` scope unregisters cleanly across swap and unmount without disposing caller VM.
- **Evidence:** present.

#### <a id="v-t-bd-tmp-004"></a>V-T-BD-TMP-004 — `[test]` `TemporalRouterVisibilityObserver` route visibility transitions

- **Layer:** widget (`flutter test`)
- **Target:** `TemporalRouterVisibilityObserver`
- **Files:** `packages/dangular/test/temporal_router_visibility_test.dart`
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
