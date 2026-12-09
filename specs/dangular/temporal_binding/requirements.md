---
type: requirement
title: "temporal_prop Binding — Requirements"
description: "Requirements for dangular_temporal and dangular_temporal_flutter: assert-only observer adapters for StateMachine and ViewModel, TemporalViewModelScope, and router route-visibility bridging."
tags: [temporal, binding, verification, monitoring, flutter]
id_prefix: "BD-TMP"
---

# temporal_prop Binding — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

`temporal_prop` provides an algebraic temporal logic specification language,
assert-only runtime monitor (`TemporalMonitor`, `TemporalRegistry`), and
Flutter widget lifecycle observer (`TemporalWidgetObserver`,
`TemporalWidgetScope`), while core `dangular` packages stay free of
`temporal_prop` dependencies.

Without dedicated binding packages, engineers must manually wire
`StateMachineObserver` / `ViewModelObserver` callbacks into `TemporalRegistry`,
translate `TransitionStatus`, guard against `TemporalViolation` feedback loops
through `CommandStateMachine.onError`, wrap `ViewModelScope` with
`TemporalWidgetScope`, and bridge `dangular_router` stack transitions into
route-visibility snapshots. The workspace needs dedicated optional binding
packages (`dangular_temporal` in pure Dart and `dangular_temporal_flutter` in
Flutter) that preserve release zero-cost `assert(...)` semantics and core suite
isolation.

## Scope

- Pure-Dart `dangular_temporal` package depending only on `temporal_prop` and
  `dangular_state_machine` (including its `view_model.dart` sub-library):
  - `TemporalStateMachineObserver<S, E, ExtE, ExtN>` bridging
    `StateMachineObserver` lifecycle, events, state changes, domain errors, and
    disposal into `TemporalRegistry` / `TemporalMonitor` inside `assert(...)`.
  - `TemporalViewModelObserver<S, N, E, ExtE, ExtN>` extending that bridge for
    `ViewModelObserver`, mapping `TransitionStatus` to
    `TemporalTransitionStatus` and forwarding one-shot `notification` events.
  - External channel helpers (`recordTemporalExternalEvent`,
    `recordTemporalExternalNotification`) and `TemporalSpec` attachment helpers
    inside `assert(...)` blocks.
  - Explicit `TemporalViolation` isolation so violations raised by the monitor
    never recurse into `onFailure` and never disappear silently behind
    `CommandStateMachine` observer error isolation.
- Flutter `dangular_temporal_flutter` package depending on `dangular_temporal`,
  `temporal_prop`, `temporal_prop_flutter`, `dangular_view_model`, `dangular_router`,
  `fp_path`, and `flutter`:
  - `TemporalViewModelScope` combining `ViewModelScope` (owned and `.value`),
    `TemporalViewModelObserver`, and `TemporalWidgetScope` inside `assert(...)`
    blocks (pass-through zero-cost in release builds).
  - `TemporalRouterVisibilityObserver` bridging `dangular_router.AppRouter`
    stack transitions into `TemporalWidgetObserver.onRouteCovered()` and
    `onRouteRevealed()` inside `assert(...)`.

## Out of Scope

- Adding `temporal_prop` dependencies to any of the five core `dangular` packages.
- Adding `fp_di` or `provider` dependencies to `dangular_temporal` or
  `dangular_temporal_flutter`.
- Re-implementing temporal formulas, past-time evaluators, PBT shrinkers, or
  model checking (owned by the sibling `temporal_prop` repository).

## User Stories

- <a id="r-us-bd-tmp-001"></a>**R-US-BD-TMP-001** — As a Dart engineer, I want to attach a `TemporalSpec` to any `StateMachine` or `ViewModel` via an observer without adding temporal fields or release overhead, so that safety, transition, and liveness invariants verify automatically in debug and test runs.
- <a id="r-us-bd-tmp-002"></a>**R-US-BD-TMP-002** — As a Flutter engineer, I want `TemporalViewModelScope` and `TemporalRouterVisibilityObserver` to unify `ViewModel` channels, widget render phases, `AppLifecycleState`, and `dangular_router` route visibility into one temporal trace inside `assert(...)`, so that UI-plus-VM temporal invariants hold end-to-end with zero release cost.

## Use Cases

- <a id="r-uc-bd-tmp-001"></a>**R-UC-BD-TMP-001** — Monitor `StateMachine` and `ViewModel` channels via observers inside `assert(...)`
  - Actor: `CommandStateMachine`, `CommandViewModel`, or test harness
  - Trigger: attaching `TemporalStateMachineObserver` or `TemporalViewModelObserver` and dispatching events
  - Preconditions: assertions enabled in debug/test runs
  - Main flow: On creation or attachment, the observer **MUST** attach the `TemporalSpec` via `TemporalRegistry.attachSpec` inside `assert(...)` (passing initial state if present). Events, state changes, mapped `TransitionStatus` transitions, one-shot notifications, external channel events/notifications, domain errors, and disposal **MUST** forward into the host's `TemporalMonitor`. On `onDispose`, the observer **MUST** invoke `monitor.onDispose()` and detach the monitor via `TemporalRegistry.detach`.
  - Alternative flows: In release mode (assertions disabled), `spec` factory closures **MUST NOT** execute and observer callbacks **MUST** be no-ops.
  - Postcondition: `TemporalTestZone.capture` and `TemporalTestZone.runManaged` observe complete traces, coverage, and quiescence checks across all `StateMachine` and `ViewModel` channels.

- <a id="r-uc-bd-tmp-002"></a>**R-UC-BD-TMP-002** — Isolate `TemporalViolation` from `CommandStateMachine` observer error handling
  - Actor: `TemporalStateMachineObserver` / `TemporalViewModelObserver`
  - Trigger: a temporal property fails during an observer callback
  - Preconditions: monitor detects a safety, transition, or liveness violation
  - Main flow: Inside `TemporalTestZone.capture` (or `runManaged(throwOnViolation: false)`), violations **MUST** be captured cleanly by the zone session without polluting `monitor.onFailure`. Outside a capturing zone (or with `throwOnViolation: true`), if `CommandStateMachine` catches a `TemporalViolation` and passes it to `observer.onError`, the observer **MUST NOT** re-record that `TemporalViolation` as a domain failure and **MUST** surface it via `onViolation` (when supplied) or `Zone.current.handleUncaughtError`.
  - Alternative flows: Non-violation domain errors passed to `onError` **MUST** still be recorded via `monitor.onFailure(error)`.
  - Postcondition: Temporal violations never trigger infinite recursion and never disappear silently behind observer isolation.

- <a id="r-uc-bd-tmp-003"></a>**R-UC-BD-TMP-003** — Unify `ViewModelScope` and `TemporalWidgetScope` in Flutter
  - Actor: Flutter screen using `TemporalViewModelScope`
  - Trigger: mounting, rebuilding, updating `paramKey`, backgrounding, or unmounting `TemporalViewModelScope`
  - Preconditions: Flutter widget tree with a `ViewModel` and `TemporalSpec`
  - Main flow: Owned `TemporalViewModelScope(create:, spec:)` **MUST** create and initialize the VM, register `TemporalViewModelObserver` inside `assert(...)`, wrap the subtree in `TemporalWidgetScope`, and dispose both VM and monitor on unmount. Non-owning `TemporalViewModelScope.value(viewModel:, spec:)` **MUST** attach/unregister the observer cleanly across mount, VM swap, and unmount without disposing the caller-owned VM.
  - Alternative flows: In release mode, `TemporalViewModelScope` **MUST** skip observer attachment and `TemporalWidgetScope` instrumentation while preserving `ViewModelScope` behavior.
  - Postcondition: Widget render phases (`initState`, `building`, `postFrame`, `idle`, `disposed`), `paramKey` updates, and VM state/transition/notification events share one unified `TemporalMonitor` timeline.

- <a id="r-uc-bd-tmp-004"></a>**R-UC-BD-TMP-004** — Bridge `dangular_router` stack visibility into `TemporalWidgetObserver`
  - Actor: `TemporalRouterVisibilityObserver`
  - Trigger: `AppRouter` stack pushes, pops, replaces, or sets routes
  - Preconditions: `AppRouter` and target `TemporalWidgetObserver` attached to a route host
  - Main flow: When another route pushes above the tracked route, `TemporalRouterVisibilityObserver` **MUST** invoke `observer.onRouteCovered()` inside `assert(...)`. When the tracked route returns to the top of the router stack, it **MUST** invoke `observer.onRouteRevealed()`. Disposing the bridge **MUST** detach its listener from `router.state`.
  - Alternative flows: Duplicate consecutive covered or top transitions **MUST NOT** emit redundant lifecycle steps.
  - Postcondition: Temporal formulas asserting route-aware invariants (such as pausing work while covered) receive accurate `RouteLifecyclePhase` transitions from `dangular_router`.

## Verification

- <a id="v-t-bd-tmp-001"></a>**V-T-BD-TMP-001** `[test]` Given `TemporalStateMachineObserver` and `TemporalViewModelObserver` on the Dart VM, when a `StateMachine` and `ViewModel` process events, emit states, transitions, notifications, external channel signals, and dispose inside `TemporalTestZone`, then all channels record in order, `TransitionStatus` maps accurately, liveness obligations check on quiescence/dispose, and monitors detach cleanly on dispose. Covers: R-US-BD-TMP-001, R-UC-BD-TMP-001.
- <a id="v-t-bd-tmp-002"></a>**V-T-BD-TMP-002** `[test]` Given a violating `TemporalSpec` attached via `TemporalViewModelObserver` both inside `TemporalTestZone.capture` and outside a capturing zone, when a safety invariant fails and a separate domain error occurs, then domain errors record via `onFailure`, `TemporalViolation` never recurses into `onFailure`, and violations surface cleanly via zone capture or `onViolation` / uncaught zone error. Covers: R-US-BD-TMP-001, R-UC-BD-TMP-002.
- <a id="v-t-bd-tmp-003"></a>**V-T-BD-TMP-003** `[test]` Given owned and `.value` `TemporalViewModelScope` widgets in `testWidgets`, when mounting, rebuilding, updating `paramKey`, swapping VMs, emitting VM states/notifications, and unmounting, then widget lifecycle snapshots and VM events unify on one `TemporalMonitor` trace, safety/liveness properties evaluate accurately, and `.value` scopes never dispose caller-owned VMs. Covers: R-US-BD-TMP-002, R-UC-BD-TMP-003.
- <a id="v-t-bd-tmp-004"></a>**V-T-BD-TMP-004** `[test]` Given `TemporalRouterVisibilityObserver` wired to `RouterStateMachine` and `TemporalWidgetObserver`, when routes push over the tracked route, push additional routes while already covered, pop back to the tracked route, and dispose, then `RouteLifecyclePhase.covered` and `RouteLifecyclePhase.top` emit without duplicate transitions and listeners detach on dispose. Covers: R-US-BD-TMP-002, R-UC-BD-TMP-004.
- <a id="v-l-bd-tmp-001"></a>**V-L-BD-TMP-001** `[lint]` Given `packages/dangular_temporal` and `packages/dangular_temporal_flutter`, when boundary checks and `dart analyze` run, then `dangular_temporal` has no Flutter dependency, neither package imports `fp_di`, `provider`, or cross-package `src/`, core packages remain free of `temporal_prop`, and analysis reports zero issues. Covers: R-US-BD-TMP-001, R-US-BD-TMP-002.
