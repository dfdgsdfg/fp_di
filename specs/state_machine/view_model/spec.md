---
type: spec
title: "View Model and Flutter Binding — Spec"
description: "Design of Flutter ViewModel architecture (CommandViewModel, ViewCommand, FakeViewModel, ListenableStateEmitter, registerNotifier, ViewModelScope) in dangular_view_model over fp_listenable and dangular_state_machine."
tags: [view-model, flutter, ui, reactive, listenable]
---

# View Model and Flutter Binding — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

The Flutter ViewModel package (`dangular_view_model`) builds on
`dangular_state_machine` (state machines over `fp_signal`) and `fp_listenable`
to host `ViewModel`, `CommandViewModel`, `ViewCommand`, `FakeViewModel`,
`ListenableStateSource` / `ListenableStateEmitter`, seeded
`SeededListenableStateSource<TransitionStatus>` channels, a one-shot
`notification` broadcast stream, `registerNotifier` standalone `BatchValueNotifier<T>`
slots, `SignalBatch` / `ListenableBatch` atomic commits, `provider`-free
`ViewModelScope` (`vmOf` / `maybeVmOf` / `readVm` / `maybeReadVm`),
`ViewModelNotificationListener`, and `ViewEventTransformBuilder`.

This design fulfills [the view model requirements](requirements.md) and records
durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Flutter application isolate**.

```mermaid
flowchart LR
  fpsig[fp_signal - Pure Dart]
  fplis[fp_listenable - Flutter]
  subgraph core[dangular_state_machine - Pure Dart]
    sm[CommandStateMachine, StateEmitter, StateSelector]
  end
  subgraph fltpkg[dangular_view_model - Flutter, No provider]
    vmEngine[CommandViewModel, ViewCommand, ListenableStateEmitter, FakeViewModel]
    scope[ViewModelScope: vmOf / readVm]
    notif[ViewModelNotificationListener]
    xform[ViewEventTransformBuilder]
  end
  sm --> fpsig
  fplis --> fpsig
  vmEngine --> sm
  vmEngine --> fplis
  fltpkg -->|partial rebuilds| fplis
```

## Building Blocks

### 1. Flutter ViewModel Contracts & Engine (`packages/dangular_view_model/lib/contract.dart` & `lib/src/view_model/`)

- `abstract interface class ListenableStateSource<S> implements StateSource<S>`:
  - `ValueListenable<S?> get listenable;`
  - `ValueListenable<R> selectListenable<R>(StateSelector<S?, R> selector);`
- `abstract interface class SeededListenableStateSource<S> implements SeededStateSource<S>, ListenableStateSource<S>`:
  - `@override ValueListenable<S> get listenable;`
  - `ValueListenable<R> selectSeededListenable<R>(StateSelector<S, R> selector);`
- `ListenableStateEmitter<S>` and `SeededListenableStateEmitter<S>` wrap
  `StateEmitter<S>` / `SeededStateEmitter<S>` (or an injected
  `MutableStateSource<S>`) while exposing direct `ValueListenable` getters over
  `fp_listenable` (`signal.asValueListenable()`).
- `enum TransitionStatus { init, busy, idle, failure }` with convenience getters
  `isInit`, `isBusy`, `isIdle`, `isFailure`.
- `abstract interface class TransitionReadable`:
  - `SeededListenableStateSource<TransitionStatus> get transition;`
  - `bool get isBusy;`
- `abstract interface class NotificationReadable<N>`:
  - `Stream<N> get notification;`
- `abstract interface class ViewModel<S, N, E> implements StateMachine<S, E>, TransitionReadable, NotificationReadable<N>` (narrowing `@override ListenableStateSource<S> get state;` with unconstrained `<S, N, E>` generics)
- `abstract mixin class ViewModelObserver implements StateMachineObserver`:
  - `void onTransition(ViewModel<dynamic, dynamic, dynamic> vm, TransitionStatus status) {}`
  - `void onNotification(ViewModel<dynamic, dynamic, dynamic> vm, Object notification) {}`
- `abstract interface class ViewCommandContext<S, N, E> implements CommandContext<S, E>`:
  - `TransitionStatus get currentTransition;`
  - `bool get isBusy;`
  - `void emitTransition(TransitionStatus status);`
  - `void emitNotification(N notification);`
  - `bool resetBusyIfOwned([TransitionStatus status = TransitionStatus.idle]);`
- `abstract interface class ViewChannels<N>`: public capability interface exposing `SeededListenableStateSource<TransitionStatus> get transition`, `emitTransition`, and `emitNotification`.
- `abstract interface class EpochViewChannels<N> implements ViewChannels<N>`: optional extension exposing `transitionEpoch` and `emitTransitionIfEpoch(expectedEpoch, status)` so cancelled commands reset only their own `busy` transition.
- `abstract class ViewCommand<S, N, E> extends Command<S, E>`:
  - Overrides `ViewCommandContext<S, N, E> bindContext(CommandContext<dynamic, dynamic> context)` once per run by adapting state/event via `super.bindContext(context)` and resolving `context.capability<ViewChannels<N>>()` (supporting both exact `N` and supertype `BaseN` via subtype-compatible fallback when emitted values are runtime-compatible, or an explicit `registerCapability<ViewChannels<BaseN>>` adapter otherwise, throwing `StateError` inside the runner's cleanup boundary if absent).
  - Narrows `before`, `execute` (abstract), `onError`, and `after` directly to `covariant ViewCommandContext<S, N, E> context` without duplicate `*View` forwarding methods.
  - Exposes `TransitionStatus? get cancelledTransition => null;` and resets owned `busy` status in default `after` when cancelled.
  - Host subclasses (such as `AppViewCommand` -> feature command) **MAY** override `bindContext` to wrap `super.bindContext(context)` into a richer context subtype and narrow parameters via `covariant` across all four view hooks without duplicating registers or adding `contextEnricher` callbacks.
- `abstract class CommandViewModel<S, N, E> extends CommandStateMachine<S, E> implements ViewModel<S, N, E>`:
  - Single concrete ViewModel engine with unconstrained `<S, N, E>` generics over `fp_listenable`; registers `ViewCommand`s in constructor bodies via `on(...)` / `onDelegated(...)`.
  - Accepts `super.initialState`, `super.parentCancelToken`, `super.stateEmitter`, `super.selectorOverrides`, `super.observers`, `MutableSeededStateSource<TransitionStatus>? transitionEmitter`, `List<StateSelectorOverride<TransitionStatus, Object?>> transitionSelectorOverrides = const []`, and `Sink<N>? notificationSink`.
  - Wraps `super.state` with `ListenableStateSourceView<S>`, owns a `SeededListenableStateEmitter<TransitionStatus>` for `transition`, and owns a broadcast `StreamController<N>.broadcast(sync: false)`.
  - Exposes protected `overrideTransitionSelector<R>(StateSelector<TransitionStatus, R> selector, Signal<R> replacement)`
    alongside inherited `overrideSelector<R>` for `onInit()` overrides.
  - Exposes protected `BatchValueNotifier<T> registerNotifier<T>(T initialValue, {ValueEquals<T>? equals, String? debugLabel})`
    for standalone high-frequency UI flags registered via `registerDisposer(slot.dispose)` and exposed read-only (`slot.readOnly`).
  - Exposes `machineStatusTag`, `notifyMachineTransition`, and `notifyMachineNotification` so external observers in `testing.dart` monitor transition and notification channels without coupling `dangular_state_machine` to Flutter or `temporal_prop_core`.
  - Supports optional shared `transitionEmitter` / `notificationSink` injection for
    parent-child bubbling (e.g., list item VM bubbling notifications to screen VM).
- `class FakeViewModel<S, N, E> implements ViewModel<S, N, E>`:
  - Uses `ListenableStateEmitter` / `SeededListenableStateEmitter` over `fp_listenable`, accepts
    `selectorOverrides` and `transitionSelectorOverrides`, exposes `overrideSelector`
    and `overrideTransitionSelector`, stores recorded `List<E> events`, and exposes
    `emitState(S)`, `emitTransition(TransitionStatus)`, and `emitNotification(N)`
    for widget testing without real commands.

### 2. Flutter Package Bindings & Widgets (`packages/dangular_view_model/lib/src/`)

- Umbrellas `package:dangular_state_machine/dangular_state_machine.dart` plus `fp_listenable`'s
  `ValueListenableSelector`, `ListenableBatch`, `BatchValueNotifier`, and algebraic `.map` / `.zip` /
  `.mapN` helpers.
- `final class ViewModelScope<VM extends ViewModel<dynamic, dynamic, dynamic>>`:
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
- `final class ViewModelNotificationListener<N>`:
  - Accepts `NotificationReadable<N>? viewModel` (implemented by every `ViewModel<S, N, E>`, keeping the existing named parameter `viewModel` for source compatibility) or an explicit `Stream<N>? stream`, resubscribing in `didUpdateWidget` only when `oldWidget._stream != widget._stream` (when explicit `stream` is supplied) or `!identical(oldWidget._viewModel, widget._viewModel)` (never comparing the fresh `_ControllerStream` returned by `notification`), and cancels in `dispose()`.
- `final class ViewEventTransformBuilder<T>`:
  - Named constructors `.debounce(duration:)`, `.throttle(duration:)`,
    `.distinct(equals:)`, `.debounceDistinct(duration:, equals:)`; cancels
    pending timers in `dispose()` and resets timers/distinct history in
    `didUpdateWidget` only when mode or `duration` changes (inline `equals`
    closure changes take effect on the next event without cancelling timers).

## Algebraic Laws

Cross-domain contracts for `SignalBatch` atomicity, `LifecyclePhase × CancelState`, and `ViewCommandContext` preservation live in [Workspace Algebraic Architecture](../../algebra/spec.md#cross-domain-morphisms-and-interaction-laws).

- **Product channel structure:** `CommandViewModel<S, N, E>` composes four channels: `StateSource<S>`, `SeededListenableStateSource<TransitionStatus>` (a 4-state automaton `{init, busy, idle, failure}` isomorphic to `TemporalTransitionStatus`), one-shot broadcast `Stream<N>` (with optional `Sink<N>` homomorphism), and `BatchValueNotifier<T>` slots from `registerNotifier`.
- **Natural transformation (`Signal -> ValueListenable`):** `StateSource.listenable` and `selectListenable` preserve `SignalBatch` / `ListenableBatch` Phase 1a/1b/2 atomicity across `state`, `transition`, and `registerNotifier` slots. Both `state` and `transition` updates emitted inside one `ListenableBatch.run` **MUST** commit before derived `ValueListenable` selectors recompute and before `TemporalMonitor` or observers record them.
- **Covariant sink safety (`ViewChannels<N>`):** Subtype fallback in `capability<ViewChannels<BaseN>>()` preserves type safety only when emitted notifications satisfy the host's concrete `N`; otherwise an explicit adapter **MUST** be registered via `registerCapability<ViewChannels<BaseN>>`.
- **Context-combinator channel preservation:** `ViewCommandContextAlgebra` (`withCancel`, `focus`, `withEvent`, `withCapability`) **MUST** preserve `ViewCommandContext` channels when wrapping view commands and gate `emitTransition` / `emitNotification` on `!emit.isDone && !cancelToken.isCancelled`.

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

#### <a id="v-t-vm-core-001"></a>V-T-VM-CORE-001 — `[test]` `CommandViewModel` channels, `registerNotifier`, and `SignalBatch`

- **Layer:** widget (`flutter test`)
- **Target:** `CommandViewModel`, `ViewChannels`, `ViewCommand`, `ViewModelObserver`, `registerNotifier`
- **Files:** `packages/dangular_view_model/test/unit/view_model_test.dart`
- **Fakes / Fixtures:** test ViewModel and `ViewCommand`
- **Pass:** `transition` uses `SeededListenableStateSource` at `init`, toggles `busy`/`idle`, `ListenableBatch.run` commits state and transition atomically in one flush, delegated supertype-state/notification `ViewCommand`s resolve `ViewChannels` cleanly, `before`/`execute`/`onError`/`after` all receive the bound `ViewCommandContext` (`onError` only on uncaught exceptions), one-shot notifications do not replay to late listeners, observer captures transition and notification events, and disposal closes all channels and `registerNotifier` slots cleanly.
- **Evidence:** present

#### <a id="v-t-vm-core-002"></a>V-T-VM-CORE-002 — `[test]` `FakeViewModel` test double over `fp_listenable`

- **Layer:** widget (`flutter test`)
- **Target:** `FakeViewModel`
- **Files:** `packages/dangular_view_model/test/unit/fake_view_model_test.dart`
- **Fakes / Fixtures:** `FakeViewModel` instance
- **Pass:** imperative `emitState`/`emitTransition`/`emitNotification` update `fp_listenable`-backed emitters and notify subscribers immediately, and `events` records every dispatched event in order.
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

#### <a id="v-l-vm-core-001"></a>V-L-VM-CORE-001 — `[lint]` Pure-Dart `dangular_state_machine` and `provider`-free `fp_listenable` `dangular_view_model` boundaries

- **Layer:** static-analysis
- **Target:** `packages/dangular_state_machine/`, `packages/dangular_view_model/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze` exit 0.
- **Evidence:** present
