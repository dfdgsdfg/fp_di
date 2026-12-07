---
type: spec
title: "View Model and Flutter Binding — Spec"
description: "Design of dangular_view_model (pure-Dart UI channels and FakeViewModel) and dangular_view_model_flutter (ViewModelScope, watchVm/selectVm, notification and transform widgets)."
tags: [view-model, flutter, ui, reactive]
---

# View Model and Flutter Binding — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_view_model` specializes `dangular_state_machine` for UI screens in
pure Dart by adding a seeded `transition` status channel (`TransitionStatus`)
and a one-shot `notification` broadcast stream, plus a built-in `FakeViewModel`.
`dangular_view_model_flutter` binds that public contract to Flutter without
`provider`, using an `InheritedWidget` (`ViewModelScope`), Element-scoped
partial rebuilds (`watchVm` / `selectVm`), `ViewModelNotificationListener`, and
`ViewEventTransformBuilder`.

This design fulfills [the view model requirements](requirements.md) and records
durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Flutter or Dart host isolate**.

```mermaid
flowchart LR
  subgraph vmpkg[dangular_view_model - Pure Dart]
    vmContract[ViewModel, TransitionStatus, ViewCommand, ViewModelObserver]
    vmBase[CommandViewModel extends CommandStateMachine]
    fakeVm[FakeViewModel]
    vmContract --> vmBase
    vmContract --> fakeVm
  end
  subgraph fltpkg[dangular_view_model_flutter - Flutter, No provider]
    scope[ViewModelScope InheritedWidget]
    sub[Element Subscriber: watchVm / selectVm]
    notif[ViewModelNotificationListener]
    xform[ViewEventTransformBuilder]
  end
  sm[dangular_state_machine]
  vmpkg -->|public API| sm
  fltpkg -->|public API| vmpkg
```

## Building Blocks

### 1. Pure-Dart `dangular_view_model` (`packages/dangular_view_model/lib/src/view_model/`)

- `enum TransitionStatus { init, busy, idle, failure }` with convenience getters
  `isInit`, `isBusy`, `isIdle`, `isFailure`.
- `abstract interface class ViewModel<S, N, E> implements StateMachine<S, E>`:
  - `StateSource<TransitionStatus> get transition;`
  - `Stream<N> get notification;`
  - `bool get isBusy;`
- `abstract interface class ViewModelObserver implements StateMachineObserver`:
  - `void onTransition(ViewModel<dynamic, dynamic, dynamic> vm, TransitionStatus status) {}`
  - `void onNotification(ViewModel<dynamic, dynamic, dynamic> vm, Object notification) {}`
- `abstract interface class ViewCommandContext<S, N, E> implements CommandContext<S, E>`:
  - `TransitionStatus get currentTransition;`
  - `bool get isBusy;`
  - `void emitTransition(TransitionStatus status);`
  - `void emitNotification(N notification);`
- `abstract interface class ViewChannels<N>`: public capability interface for view transition and notification channels.
- `abstract class ViewCommand<S, N, E> extends Command<S, E>`:
  - Adapts `CommandContext<S, E>` via the host's `ViewChannels<N>` capability
    so `executeView(ViewCommandContext<S, N, E> context)` is strongly typed
    without forcing UI channels onto `dangular_state_machine` or `CommandViewModel`.
- `abstract class CommandViewModel<S, N, E> extends CommandStateMachine<S, E> implements ViewModel<S, N, E>`:
  - Owns a seeded `StateCell<TransitionStatus>(initialValue: TransitionStatus.init)`
    and a broadcast `StreamController<N>.broadcast(sync: false)`.
  - Registers both channels with `registerDisposer` for automatic disposal.
  - Supports optional shared `transitionCell` / `notificationSink` injection for
    parent-child bubbling (e.g., list item VM bubbling notifications to screen VM).
- `class FakeViewModel<S, N, E> implements ViewModel<S, N, E>`:
  - Stores recorded `List<E> events`, exposes `emitState(S)`,
    `emitTransition(TransitionStatus)`, `emitNotification(N)` for mid-weight
    widget testing without real commands.

### 2. Flutter Adapter `dangular_view_model_flutter` (`packages/dangular_view_model_flutter/lib/src/`)

- `ViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>`:
  - `ViewModelScope({required VM Function(BuildContext) create, bool autoInit = true, required Widget child})` —
    creates `VM` in `initState`, calls `init()` if `autoInit`, disposes `VM` on
    `dispose()`.
  - `ViewModelScope.value({required VM viewModel, required Widget child})` —
    publishes caller-owned `VM` without calling `dispose()`.
  - Backed by a private `InheritedWidget` keyed by generic `VM`.
  - Context lookup: `context.readVm<VM>()` (non-listening, throws `StateError`
    if missing) and `context.maybeReadVm<VM>()`.
- Element-scoped partial rebuilds (`lib/src/watch_select.dart`):
  - `context.watchVm<VM>()` — subscribes the calling `Element` to `vm.state` and
    `vm.transition` via an `Expando<_ElementSubscriptionBag>` tied to element
    lifetime; checks `element.mounted` before `markNeedsBuild()`, deferring via
    `SchedulerBinding.addPostFrameCallback` if called while scheduler phase is
    `persistentCallbacks`.
  - `context.selectVm<VM, R>(R Function(VM vm) selector, {bool Function(R prev, R next)? equals})` —
    evaluates `selector(vm)` during build, caches result, and marks the element
    dirty ONLY when the new selected value differs under `equals ?? ==`.
  - Direct extensions on `StateSource<T>`: `source.watchIn(context)` and
    `source.selectIn(context, selector, equals: ...)`.
  - Automatic pruning: on each build pass, subscriptions not re-read in that
    build (or when the element is unmounted) are unsubscribed cleanly.
- `ViewModelNotificationListener<N>`:
  - Subscribes to `Stream<N>` (or `vm.notification`), resubscribes on stream/VM
    identity change in `didUpdateWidget`, cancels in `dispose()`.
- `ViewEventTransformBuilder<T>`:
  - Named constructors `.debounce(duration:)`, `.throttle(duration:)`,
    `.distinct(equals:)`, `.debounceDistinct(duration:, equals:)`; cancels
    pending timers in `dispose()`.

## Runtime Behavior

### Element-Scoped `selectVm` Rebuild & Cleanup Lifecycle

```mermaid
sequenceDiagram
  participant W as Descendant Widget (Element)
  participant Bag as _ElementSubscriptionBag (Expando)
  participant VM as CommandViewModel
  participant Cell as StateCell

  W->>Bag: context.selectVm((vm) => vm.state.value.count)
  Bag->>Cell: listen(onUpdate) (once per build-tracked source)
  Bag-->>W: returns selected count = 1
  VM->>Cell: emit(state.copyWith(title: 'new', count: 1))
  Cell->>Bag: onUpdate()
  Bag->>Bag: re-evaluate selector -> 1 == 1 (unchanged)
  Note over Bag,W: No markNeedsBuild() scheduled
  VM->>Cell: emit(state.copyWith(count: 2))
  Cell->>Bag: onUpdate()
  Bag->>Bag: re-evaluate selector -> 2 != 1 (changed)
  Bag->>W: element.markNeedsBuild() (deferred if building)
  Note over W,Bag: On unmount, Element check detaches all listeners
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-vm-core-001"></a>V-T-VM-CORE-001 — `[test]` Pure-Dart `CommandViewModel` channels and observer

- **Layer:** unit (Dart VM)
- **Target:** `CommandViewModel`, `ViewChannels`, `ViewCommand`, `ViewModelObserver`
- **Files:** `packages/dangular_view_model/test/view_model_test.dart`
- **Fakes / Fixtures:** pure-Dart test ViewModel and `ViewCommand`
- **Pass:** `transition` starts at `init`, toggles `busy`/`idle`, one-shot notifications do not replay to late listeners, observer captures transition and notification events, disposal closes all channels cleanly.
- **Evidence:** present

#### <a id="v-t-vm-core-002"></a>V-T-VM-CORE-002 — `[test]` `FakeViewModel` test double

- **Layer:** unit (Dart VM)
- **Target:** `FakeViewModel`
- **Files:** `packages/dangular_view_model/test/fake_view_model_test.dart`
- **Fakes / Fixtures:** `FakeViewModel` instance
- **Pass:** imperative `emitState`/`emitTransition`/`emitNotification` notify subscribers immediately and `events` records every dispatched event in order.
- **Evidence:** present

#### <a id="v-t-vm-core-003"></a>V-T-VM-CORE-003 — `[test]` `ViewModelScope` owned and `.value` lifecycles

- **Layer:** widget (`flutter test`)
- **Target:** `ViewModelScope`, `readVm`, `maybeReadVm`
- **Files:** `packages/dangular_view_model_flutter/test/view_model_scope_test.dart`
- **Fakes / Fixtures:** `FakeViewModel` and tracking `CommandViewModel`
- **Pass:** owned scope calls `init()` once and `dispose()` on unmount; `.value` scope preserves caller VM on unmount and updates descendants on swap; missing scope throws on `readVm` and returns `null` on `maybeReadVm`.
- **Evidence:** present

#### <a id="v-t-vm-core-004"></a>V-T-VM-CORE-004 — `[test]` `watchVm` and `selectVm` partial rebuilds and unmount cleanup

- **Layer:** widget (`flutter test`)
- **Target:** `watchVm`, `selectVm`, `StateSource.watchIn`, `StateSource.selectIn`
- **Files:** `packages/dangular_view_model_flutter/test/watch_select_test.dart`
- **Fakes / Fixtures:** rebuild-counting test widgets with multi-field state
- **Pass:** mutating unselected fields triggers 0 rebuilds; mutating selected fields or custom-comparator changes triggers 1 rebuild; unmounting removes listeners cleanly without throwing on later emissions.
- **Evidence:** present

#### <a id="v-t-vm-core-005"></a>V-T-VM-CORE-005 — `[test]` `ViewModelNotificationListener` and `ViewEventTransformBuilder`

- **Layer:** widget (`flutter test`)
- **Target:** `ViewModelNotificationListener`, `ViewEventTransformBuilder`
- **Files:** `packages/dangular_view_model_flutter/test/widgets_test.dart`
- **Fakes / Fixtures:** `FakeViewModel` and `tester.pump` fake clock
- **Pass:** notifications fire once across VM swaps without replay; `debounce`, `throttle`, and `distinct` filter rapid inputs accurately; disposal cancels subscriptions and pending timers.
- **Evidence:** present

#### <a id="v-l-vm-core-001"></a>V-L-VM-CORE-001 — `[lint]` Pure-Dart and `provider`-free boundaries

- **Layer:** static-analysis
- **Target:** `packages/dangular_view_model/`, `packages/dangular_view_model_flutter/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze` exit 0.
- **Evidence:** present
