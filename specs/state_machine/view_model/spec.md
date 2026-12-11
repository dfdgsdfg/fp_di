---
type: spec
title: "View Model and Flutter Binding — Spec"
description: "Design of the pure-Dart ViewModel sub-library (dangular_state_machine/view_model.dart) and the Flutter ViewModel package (dangular_view_model over fp_listenable)."
tags: [view-model, flutter, ui, reactive, listenable]
---

# View Model and Flutter Binding — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The pure-Dart ViewModel specialization (`package:dangular_state_machine/view_model.dart`)
extends `dangular_state_machine` over `fp_signal` by adding a seeded
`SeededStateSource<TransitionStatus>` channel, a one-shot `notification`
broadcast stream, `registerSignal` standalone slots, `SignalBatch` atomic commits,
and `FakeViewModel`. The Flutter package `dangular_view_model` (retiring
`dangular_view_model_flutter`) re-exports `view_model.dart` and `fp_listenable`
widget helpers while offering `provider`-free `ViewModelScope` (`vmOf` /
`maybeVmOf` / `readVm` / `maybeReadVm`), `.listenable` adapters, `ViewModelNotificationListener`, and
`ViewEventTransformBuilder` (with `watchVm` / `selectVm` retired in favor of
`fp_listenable`'s `ValueListenableBuilder` and `ValueListenableSelector`).

This design fulfills [the view model requirements](requirements.md) and records
durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Flutter or Dart host isolate**.

```mermaid
flowchart LR
  subgraph core[dangular_state_machine - Pure Dart]
    sm[StateMachine, StateEmitter, StateSelector]
    vmSub[lib/view_model.dart: ViewModel, CommandViewModel, TransitionStatus, ViewCommand, FakeViewModel]
    sm --> vmSub
  end
  fpsig[fp_signal - Pure Dart]
  fplis[fp_listenable - Flutter]
  subgraph fltpkg[dangular_view_model - Flutter, No provider]
    scope[ViewModelScope: vmOf / readVm]
    bridge[StateSource.listenable & fp_listenable re-exports]
    notif[ViewModelNotificationListener]
    xform[ViewEventTransformBuilder]
  end
  sm --> fpsig
  fplis --> fpsig
  fltpkg -->|re-exports view_model.dart| vmSub
  fltpkg -->|partial rebuilds| fplis
```

## Building Blocks

### 1. Pure-Dart ViewModel Sub-Library (`packages/dangular_state_machine/lib/view_model.dart`)

- `enum TransitionStatus { init, busy, idle, failure }` with convenience getters
  `isInit`, `isBusy`, `isIdle`, `isFailure`.
- `abstract interface class TransitionReadable`:
  - `SeededStateSource<TransitionStatus> get transition;`
  - `bool get isBusy;`
- `abstract interface class NotificationReadable<N>`:
  - `Stream<N> get notification;`
- `abstract interface class ViewModel<S, N, E> implements StateMachine<S, E>, TransitionReadable, NotificationReadable<N> {}` (pure ISP facet composition with unconstrained `<S, N, E>` generics)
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
  - Overrides `ViewCommandContext<S, N, E> bindContext(CommandContext<dynamic, dynamic> context)` once per run by adapting state/event via `super.bindContext(context)` and resolving `context.capability<ViewChannels<N>>()` (supporting both exact `N` and supertype `BaseN` via subtype-compatible fallback when emitted values are runtime-compatible, or an explicit `registerCapability<ViewChannels<BaseN>>` adapter otherwise, throwing `StateError` inside the runner's cleanup boundary if absent).
  - Narrows `before`, `execute` (abstract), `onError`, and `after` directly to `covariant ViewCommandContext<S, N, E> context` without duplicate `*View` forwarding methods (direct calls to `execute` outside the runner therefore require a `ViewCommandContext` produced by `bindContext`, and `before`/`onError`/`after` default to no-op), so every inheritance layer (`Command` -> `ViewCommand` -> host `AppViewCommand` -> feature command) shares the exact same four hook names.
  - Host subclasses (such as `AppViewCommand` -> feature command) **MAY** override `bindContext` to wrap `super.bindContext(context)` into a richer context subtype and narrow parameters via `covariant` across all four view hooks without duplicating registers or adding `contextEnricher` callbacks. Host applications using value-based error types (`Either<Failure, R>`) **MAY** keep one unified `AppViewCommand<S, N, E>` subclass rather than splitting command hierarchies.
- `abstract class CommandViewModel<S, N, E> extends CommandStateMachine<S, E> implements ViewModel<S, N, E>`:
  - Single concrete ViewModel engine with unconstrained `<S, N, E>` generics; host applications **MAY** add domain marker bounds via a thin host base class (for example, `AppViewModel<S extends ViewState, N extends ViewNotification, E extends ViewEvent>`).
  - Accepts `super.initialState`, `super.parentCancelToken`, `super.stateEmitter`, `super.selectorOverrides`, `super.observers`, `MutableSeededStateSource<TransitionStatus>? transitionEmitter`, `List<StateSelectorOverride<TransitionStatus, Object?>> transitionSelectorOverrides = const []`, and `Sink<N>? notificationSink`.
  - Owns a `SeededStateEmitter<TransitionStatus>(initialState: TransitionStatus.init, overrides: transitionSelectorOverrides)`
    over `fp_signal` and a broadcast `StreamController<N>.broadcast(sync: false)`.
  - Exposes protected `overrideTransitionSelector<R>(StateSelector<TransitionStatus, R> selector, Signal<R> replacement)`
    alongside inherited `overrideSelector<R>` for `onInit()` overrides.
  - Exposes protected `MutableSignal<T> registerSignal<T>(T initialValue, {SignalEquals<T>? equals, String? debugLabel})`
    for standalone high-frequency UI flags registered via `registerDisposer` and
    exposed read-only (`signal.readOnly`).
  - Commands coordinate multi-channel updates atomically inside `SignalBatch.run`.
  - Supports optional shared `transitionEmitter` / `notificationSink` injection for
    parent-child bubbling (e.g., list item VM bubbling notifications to screen VM).
- `class FakeViewModel<S, N, E> implements ViewModel<S, N, E>`:
  - Uses the same `fp_signal`-backed `StateEmitter` / `SeededStateEmitter`, accepts
    `selectorOverrides` and `transitionSelectorOverrides`, exposes `overrideSelector`
    and `overrideTransitionSelector`, stores recorded `List<E> events`, and exposes
    `emitState(S)`, `emitTransition(TransitionStatus)`, and `emitNotification(N)`
    for widget testing without real commands.

### 2. Flutter Package `dangular_view_model` (`packages/dangular_view_model/lib/`)

- Umbrellas `package:dangular_state_machine/view_model.dart` plus `fp_listenable`'s
  `ValueListenableSelector`, `ListenableBatch`, and algebraic `.map` / `.zip` /
  `.mapN` helpers.
- `ViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>`:
  - `ViewModelScope({required VM Function(BuildContext) create, bool autoInit = true, required Widget child})` —
    creates `VM` in `initState`, calls `init()` if `autoInit`, disposes `VM` on
    `dispose()`.
  - `ViewModelScope.value({required VM viewModel, required Widget child})` —
    publishes caller-owned `VM` without calling `dispose()`.
  - Backed strictly by a standard `InheritedWidget` (`updateShouldNotify` checks
    `!identical(vm, oldWidget.vm)`) with zero per-element `Expando` listener bags:
    - `ViewModelScope.of<VM>(context)` / `ViewModelScope.maybeOf<VM>(context)` and
      `context.vmOf<VM>()` / `context.maybeVmOf<VM>()` register an `InheritedWidget`
      dependency so descendants rebuild ONLY when the `VM` instance identity swaps
      (never on state or transition updates).
    - `context.readVm<VM>()` and `context.maybeReadVm<VM>()` perform non-listening
      lookups for event callbacks.
- `fp_listenable` bridges & retired context extensions:
  - `StateSourceListenable<S>`: `StateSource<S>.listenable` returns
    `ValueListenable<S?>` via `signal.asValueListenable()`, and
    `selectListenable<R>(StateSelector<S?, R> selector)` returns
    `selectBy(selector).asValueListenable()`.
  - `SeededStateSourceListenable<S>`: `SeededStateSource<S>.listenable` returns
    non-null `ValueListenable<S>`, and `selectSeededListenable<R>(StateSelector<S, R> selector)`
    returns `selectSeeded(selector).asValueListenable()`.
  - `StateSelectorListenableOverride<S, R>`: `overrideWithListenable(ValueListenable<R> replacement)`
    adapts a Flutter `ValueListenable<R>` into a `StateSelectorOverride<S, R>` via `replacement.asSignal()`.
  - Partial rebuilds bind through widget-injected `ValueListenableBuilder`
    (preserving `child`) and `ValueListenableSelector` with deterministic
    `State.dispose()` cleanup. `watchVm`, `selectVm`, `watchIn`, and `selectIn`
    are retired and removed.
- `ViewModelNotificationListener<N>`:
  - Accepts `NotificationReadable<N>? viewModel` (implemented by every `ViewModel<S, N, E>`, keeping the existing named parameter `viewModel` for source compatibility) or an explicit `Stream<N>? stream`, resubscribing in `didUpdateWidget` only when `oldWidget._stream != widget._stream` (when explicit `stream` is supplied) or `!identical(oldWidget._viewModel, widget._viewModel)` (never comparing the fresh `_ControllerStream` returned by `notification`), and cancels in `dispose()`.
- `ViewEventTransformBuilder<T>`:
  - Named constructors `.debounce(duration:)`, `.throttle(duration:)`,
    `.distinct(equals:)`, `.debounceDistinct(duration:, equals:)`; cancels
    pending timers in `dispose()` and resets timers/distinct history in
    `didUpdateWidget` only when mode or `duration` changes (inline `equals`
    closure changes take effect on the next event without cancelling timers).

## Runtime Behavior

### `fp_listenable` Partial Rebuild & `SignalBatch` Lifecycle

```mermaid
sequenceDiagram
  participant Cmd as ViewCommand
  participant Batch as SignalBatch / ListenableBatch
  participant Emitter as StateEmitter & TransitionEmitter (fp_signal)
  participant Derived as Cached StateSelector (ValueListenable)
  participant Widget as ValueListenableBuilder / ValueListenableSelector

  Cmd->>Batch: SignalBatch.run(...)
  Cmd->>Emitter: emit(nextState) & emitTransition(idle)
  Batch->>Emitter: Phase 1a commitBatch() [all emitters commit first]
  Batch->>Emitter: Phase 1b notifyBatchListeners()
  Emitter->>Derived: Phase 2 recompute dirty derived DAG (once)
  alt selected output unchanged (== / equals)
    Derived-->>Widget: suppress rebuild
  else output changed
    Derived->>Widget: notifyListeners() -> setState()
  end
  Note over Derived,Widget: Widget unmount detaches listener synchronously in State.dispose()
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-vm-core-001"></a>V-T-VM-CORE-001 — `[test]` Pure-Dart `CommandViewModel` channels, `registerSignal`, and `SignalBatch`

- **Layer:** unit (Dart VM)
- **Target:** `CommandViewModel`, `ViewChannels`, `ViewCommand`, `ViewModelObserver`, `registerSignal`
- **Files:** pure-Dart ViewModel tests under `packages/dangular_state_machine/test/`
- **Fakes / Fixtures:** pure-Dart test ViewModel and `ViewCommand`
- **Pass:** `transition` uses `SeededStateSource` at `init`, toggles `busy`/`idle`, `SignalBatch.run` commits state and transition atomically in one flush, delegated supertype-state/notification `ViewCommand`s resolve `ViewChannels` cleanly, `before`/`execute`/`onError`/`after` all receive the bound `ViewCommandContext` (`onError` only on uncaught exceptions), one-shot notifications do not replay to late listeners, observer captures transition and notification events, and disposal closes all channels and `registerSignal` slots cleanly.
- **Evidence:** present

#### <a id="v-t-vm-core-002"></a>V-T-VM-CORE-002 — `[test]` `FakeViewModel` test double over `fp_signal`

- **Layer:** unit (Dart VM)
- **Target:** `FakeViewModel`
- **Files:** fake ViewModel tests under `packages/dangular_state_machine/test/`
- **Fakes / Fixtures:** `FakeViewModel` instance
- **Pass:** imperative `emitState`/`emitTransition`/`emitNotification` update `fp_signal` emitters and notify subscribers immediately, and `events` records every dispatched event in order.
- **Evidence:** present

#### <a id="v-t-vm-core-003"></a>V-T-VM-CORE-003 — `[test]` Pure `ViewModelScope` owned and `.value` lifecycles

- **Layer:** widget (`flutter test`)
- **Target:** `ViewModelScope`, `vmOf`, `maybeVmOf`, `readVm`, `maybeReadVm`
- **Files:** `ViewModelScope` tests under `packages/dangular_view_model/test/`
- **Fakes / Fixtures:** `FakeViewModel` and tracking `CommandViewModel`
- **Pass:** owned scope calls `init()` once and `dispose()` on unmount; `.value` scope preserves caller VM on unmount and rebuilds `vmOf` descendants on VM swap without rebuilding on state/transition updates; missing scope throws on `vmOf`/`readVm` and returns `null` on `maybeVmOf`/`maybeReadVm`; zero `Expando` listener bags exist.
- **Evidence:** present

#### <a id="v-t-vm-core-004"></a>V-T-VM-CORE-004 — `[test]` `fp_listenable` partial rebuilds and unmount cleanup

- **Layer:** widget (`flutter test`)
- **Target:** `StateSource.listenable`, `SeededStateSource.listenable`, `selectListenable`, `selectSeededListenable`, `overrideWithListenable`, `StateSelector`, `ValueListenableBuilder`, `ValueListenableSelector`
- **Files:** partial-rebuild widget and scaling tests under `packages/dangular_view_model/test/`
- **Fakes / Fixtures:** rebuild-counting test widgets with multi-field state
- **Pass:** mutating unselected fields triggers 0 rebuilds; mutating selected fields or custom-comparator changes triggers 1 rebuild; derived upstream listeners detach synchronously in `State.dispose()`; `watchVm`/`selectVm`/`watchIn`/`selectIn` remain absent.
- **Evidence:** present

#### <a id="v-t-vm-core-005"></a>V-T-VM-CORE-005 — `[test]` `ViewModelNotificationListener` and `ViewEventTransformBuilder`

- **Layer:** widget (`flutter test`)
- **Target:** `ViewModelNotificationListener`, `ViewEventTransformBuilder`
- **Files:** widget tests under `packages/dangular_view_model/test/`
- **Fakes / Fixtures:** `FakeViewModel` and `tester.pump` fake clock
- **Pass:** notifications fire once across VM swaps without replay and without resubscribing during unrelated parent rebuilds; `debounce`, `throttle`, and `distinct` filter rapid inputs accurately while tolerating inline `equals` closure updates; disposal cancels subscriptions and pending timers.
- **Evidence:** present

#### <a id="v-l-vm-core-001"></a>V-L-VM-CORE-001 — `[lint]` Pure-Dart sub-library and `provider`-free `fp_listenable` boundaries

- **Layer:** static-analysis
- **Target:** `packages/dangular_state_machine/lib/view_model.dart`, `packages/dangular_view_model/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze` exit 0.
- **Evidence:** present
