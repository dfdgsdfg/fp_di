---
type: requirement
title: "View Model and Flutter Binding — Requirements"
description: "Requirements for the Flutter ViewModel package (dangular_view_model over fp_listenable and dangular_state_machine), including CommandViewModel, FakeViewModel, ListenableStateEmitter, registerNotifier, ViewModelScope, notification listener, and event transforms."
tags: [view-model, flutter, ui, reactive]
id_prefix: "VM-CORE"
---

# View Model and Flutter Binding — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Mixing UI loading indicators and one-shot side effects (snackbars, dialogs,
navigation triggers) into a single data state forces repetitive state-reset
flags and unnecessary full-subtree rebuilds. Meanwhile, binding view models to
Flutter through `StreamBuilder` boilerplate or third-party `provider` creates
first-frame null flicker, coarse rebuilds, and extra runtime dependencies.

The suite needs one unified Flutter ViewModel package (`dangular_view_model`)
built on `dangular_state_machine`, `fp_listenable`, and `flutter` that adds
UI-specific channels (`transition` and one-shot `notification`), direct
`ListenableStateSource` / `ValueListenable` emitters, standalone
`BatchValueNotifier` UI slots (`registerNotifier`), `FakeViewModel`, scoped
ownership (`ViewModelScope`), widget-injected partial rebuilds over
`fp_listenable`, declarative notification listening, and view-layer input
transforms without `provider` or redundant `.listenable` boilerplate.

## Scope

- Flutter `ViewModel` interface composing `StateMachine<S, E>`,
  `TransitionReadable`, and `NotificationReadable<N>`, `SeededListenableStateSource<TransitionStatus>`
  channel (`init`, `busy`, `idle`, `failure`), direct `ListenableStateSource<S>`
  state exposure, one-shot `notification` broadcast stream, standalone
  `BatchValueNotifier` UI slots (`registerNotifier`), `ListenableBatch.run` atomic
  state+transition commits, `ViewCommand` constructing `ViewCommandContext<S, N, E>`
  once in `bindContext` (resolving exact `N` or supertype `BaseN` via
  `ViewChannels<N>`) and delivering it across all four lifecycle hooks
  (`before`, `execute`, `onError`, `after` accepting `covariant ViewCommandContext<S, N, E>`), and
  `ViewModelObserver` inside `dangular_view_model`,
  backed by one concrete `CommandViewModel<S, N, E>` engine with unconstrained
  `<S, N, E>` generics (host applications **MAY** enforce domain marker bounds
  in a host subclass such as `AppViewModel<S extends ViewState, N extends ViewNotification, E extends ViewEvent>`).
- Lightweight `FakeViewModel` test double backed by `fp_listenable` in
  `dangular_view_model` enabling widget tests without real command or DI wiring.
- `provider`-free `InheritedWidget` scope (`ViewModelScope`) in Flutter
  `dangular_view_model` supporting both owned (create + `init()` + `dispose()`)
  and externally owned (`.value`) lifecycles with VM-swap-subscribing
  `vmOf` / `maybeVmOf` and non-listening `readVm` / `maybeReadVm` lookup (zero
  `Expando` element bags).
- Widget-injected partial rebuilds over `fp_listenable`:
  `StateSource.listenable` / `SeededStateSource.listenable` bridges,
  `ValueListenableBuilder`, `ValueListenableSelector`, cached `StateSelector`
  listenables, and `ListenableBatch` coordination with synchronous unmount
  cleanup (`State.dispose()`), replacing `watchVm` / `selectVm` / `watchIn` /
  `selectIn`.
- Declarative `ViewModelNotificationListener` widget managing one-shot
  notification subscription lifecycle safely across unrelated parent rebuilds.
- `ViewEventTransformBuilder` widget applying view-layer `debounce`, `throttle`,
  and `distinct` input transforms without resetting active timers on inline
  equality closure rebuilds.

## Out of Scope

- Core command execution, concurrency policies, `StateEmitter` replay stream, and
  cancellation internals (owned by
  [state machine requirements](../core/requirements.md)).
- General-purpose `ValueListenable` combinators, batching, and
  `ValueListenableSelector` internals (owned by
  [ValueListenable adapter requirements](../../signal/listenable/requirements.md)).
- App-specific `Failure` models, analytics SDKs, or `provider` package
  integration.
- URL routing or overlay stacks (owned by [router](../../router/core/requirements.md)
  and [overlay](../../router/overlay/requirements.md)).

## User Stories

- <a id="r-us-vm-core-001"></a>**R-US-VM-CORE-001** — As a UI engineer, I want transient loading status and one-shot side-effect notifications separated from data state while atomically batchable with `SignalBatch`, so that screen state stays clean, banners/buttons update in lockstep, and snackbars never replay on rebuild.
- <a id="r-us-vm-core-002"></a>**R-US-VM-CORE-002** — As a Flutter developer, I want pure `ViewModelScope` lookup paired with `fp_listenable` (`ValueListenableBuilder`, `ValueListenableSelector`, and `StateSelector` cached listenables) without `provider` or `Expando` workarounds, so that widgets rebuild only when their selected slice changes and detach synchronously on unmount.
- <a id="r-us-vm-core-003"></a>**R-US-VM-CORE-003** — As a test author, I want a built-in `FakeViewModel` implementing the `ViewModel` interface, so that widget behavior tests drive states, transitions, and notifications directly without real commands.

## Use Cases

- <a id="r-uc-vm-core-001"></a>**R-UC-VM-CORE-001** — Separate data state, seeded transition status, standalone slots, and one-shot notifications
  - Actor: view command or view model
  - Trigger: emitting state, transition status, standalone signal slot, or notification
  - Preconditions: view model initialized and not disposed
  - Main flow: `ViewModel<S, N, E>` **MUST** compose `StateMachine<S, E>`, `TransitionReadable` (exposing `transition` and `isBusy`), and `NotificationReadable<N>` (exposing `notification`), narrowing `state` to `ListenableStateSource<S>`. `transition` **MUST** expose a `SeededListenableStateSource<TransitionStatus>` seeded at `TransitionStatus.init` with synchronous `listenable` / `signal` / `isBusy` reads. `notification` **MUST** be a fire-once broadcast stream that does not replay past notifications to late subscribers and closes on disposal. `CommandViewModel` **MUST** be the single concrete ViewModel engine (with unconstrained `<S, N, E>` generics so host applications can wrap it in domain-marker-bounded subclasses) and **MUST** allow registering standalone UI notifiers via `registerNotifier<T>` (returning `BatchValueNotifier<T>`, auto-disposed via `registerDisposer`). `ListenableBatch.run` **MUST** commit `state`, `transition`, and registered UI slots atomically in Phase 1a before derived listenables notify. `ViewCommand.bindContext` **MUST** resolve `ViewChannels<N>` (including supertype `BaseN` on delegated view commands via subtype-compatible `capability<T>()`) once before `before` runs so `before`, `execute`, `onError`, and `after` all receive the bound `ViewCommandContext<S, N, E>` exposing `emitTransition` and `emitNotification` (and host subclasses **MAY** narrow `context` further via `bindContext` and `covariant` hook overrides). Domain value-based success/failure branching (such as `Either<Failure, R>`) belongs in host command subclasses (for example, a single `AppViewCommand<S, N, E>`).
  - Alternative flows: Disposing a view model **MUST** close `transition`, registered UI slots, and `notification` channels cleanly and ignore subsequent emissions.
  - Postcondition: Loading state, high-frequency UI flags, and one-shot UI effects stay decoupled from screen data state while remaining atomically batchable.

- <a id="r-uc-vm-core-002"></a>**R-UC-VM-CORE-002** — Supply view models cleanly to a Flutter subtree via pure `ViewModelScope`
  - Actor: Flutter screen or widget
  - Trigger: mounting, updating, or unmounting `ViewModelScope`
  - Preconditions: Flutter widget tree
  - Main flow: An owning `ViewModelScope(create: ...)` **MUST** construct the view model once in `initState`, call `init()`, expose it to descendants via standard `InheritedWidget` lookup (`context.vmOf<VM>()` subscribing strictly to VM identity swaps and `context.readVm<VM>()` for non-listening callbacks), and call `dispose()` on unmount without maintaining per-element listener bags or `Expando` subscriptions. A non-owning `ViewModelScope.value(viewModel: ...)` **MUST** expose the caller-owned instance without calling `dispose()` on unmount, and **MUST** rebuild `vmOf` descendants when replaced by a new VM instance.
  - Alternative flows: Reading a missing `VM` type via `context.vmOf<VM>()` or `context.readVm<VM>()` **MUST** throw a clear `StateError`, while `context.maybeVmOf<VM>()` and `context.maybeReadVm<VM>()` **MUST** return `null`.
  - Postcondition: Ownership is explicit, descendants experience zero hidden element retention, and view models never leak across route unmounts.

- <a id="r-uc-vm-core-003"></a>**R-UC-VM-CORE-003** — Rebuild widgets selectively via `fp_listenable` partial observation
  - Actor: descendant Flutter widget
  - Trigger: reading `vm.state.listenable`, `vm.transition.listenable`, `vm.state.selectBy(selector).asValueListenable()`, or standalone read-only slots inside `ValueListenableBuilder` or `ValueListenableSelector`
  - Preconditions: view model or `StateSource` available
  - Main flow: `StateSource<S>.listenable` **MUST** adapt `signal` to `ValueListenable<S?>`, `SeededStateSource<S>.listenable` **MUST** adapt `signal` to non-null `ValueListenable<S>`, `selectListenable` / `selectSeededListenable` **MUST** expose cached selector listenables directly, and `StateSelector.overrideWithListenable` **MUST** adapt a `ValueListenable<R>` replacement into `StateSelectorOverride`. Partial rebuilds **MUST** bind explicitly through `ValueListenableBuilder` (preserving static `child` caching) or `ValueListenableSelector` (comparing slices under `equals ?? ==`, skipping `setState` when equal, swapping sources cleanly, and detaching listeners synchronously in `State.dispose()`). Unadopted `Expando` context extensions (`watchVm`, `selectVm`, `watchIn`, `selectIn`) **MUST NOT** exist.
  - Alternative flows: Memoized or shared derived slices **MAY** bind via cached `StateSelector` listenables so `fp_listenable` detaches upstream subscriptions immediately when the last downstream widget unmounts.
  - Postcondition: Unrelated state mutations trigger zero unnecessary descendant rebuilds and unmounted widgets detach synchronously on disposal.

- <a id="r-uc-vm-core-004"></a>**R-UC-VM-CORE-004** — Handle one-shot notifications and input transforms declaratively
  - Actor: Flutter screen or input widget
  - Trigger: mounting or updating `ViewModelNotificationListener` or `ViewEventTransformBuilder`
  - Preconditions: view model or input callback provided
  - Main flow: `ViewModelNotificationListener` **MAY** bind against `NotificationReadable<N>` via its existing `viewModel:` parameter (including any `ViewModel<S, N, E>`) or an explicit `Stream<N>` via `stream:`. `ViewModelNotificationListener` **MUST** subscribe on mount, compare `viewModel` and `stream` inputs in `didUpdateWidget` so unrelated parent rebuilds on the same source do not cancel and re-subscribe on every build, deliver each notification once to `onNotification`, and cancel its subscription on dispose. `ViewEventTransformBuilder` **MUST** support `debounce`, `throttle`, and `distinct` modes, cancel pending timers on dispose, and reset active timers or distinct history only when mode or `duration` changes (inline `equals` closure identity changes during parent rebuilds **MUST NOT** cancel pending debounce timers or clear distinct state).
  - Alternative flows: Notifications emitted before listener mount **MUST NOT** replay.
  - Postcondition: Widgets require zero manual `StreamSubscription` or `Timer` management and tolerate parent rebuilds cleanly.

## Verification

- <a id="v-t-vm-core-001"></a>**V-T-VM-CORE-001** `[test]` Given `CommandViewModel` and `ViewCommand` (including supertype-state/notification delegated `ViewCommand`s) running in Flutter tests, when commands emit data state, `transition` changes, `registerNotifier` slots, `ListenableBatch.run` atomic batches, and one-shot `notification` events across `before`, `execute`, `onError`, and `after`, then `transition` starts seeded at `init`, batches commit atomically in one notification, delegated supertype commands emit transitions and notifications through `ViewCommandContext`, all four view lifecycle hooks receive the same bound context (`onError` only on uncaught exceptions), notifications do not replay to late listeners, `ViewModelObserver` captures all channels, and disposal closes all channels cleanly. Covers: R-US-VM-CORE-001, R-UC-VM-CORE-001.
- <a id="v-t-vm-core-002"></a>**V-T-VM-CORE-002** `[test]` Given `FakeViewModel` backed by `fp_listenable`, when a test pushes states, transitions, and notifications and dispatches events, then `ValueListenable` and derived listeners receive values immediately and recorded events are inspectable without real commands. Covers: R-US-VM-CORE-003, R-UC-VM-CORE-001.
- <a id="v-t-vm-core-003"></a>**V-T-VM-CORE-003** `[test]` Given owned and `.value` `ViewModelScope` widgets in `testWidgets`, when mounted, swapped to a new instance, and unmounted, then owned scopes call `init()` and `dispose()`, `.value` scopes never dispose caller-owned VMs while rebuilding `vmOf` descendants on VM swaps (without rebuilding on state emissions), and `vmOf`/`readVm`/`maybeVmOf`/`maybeReadVm` report missing scopes accurately without element listener bags. Covers: R-US-VM-CORE-002, R-UC-VM-CORE-002.
- <a id="v-t-vm-core-004"></a>**V-T-VM-CORE-004** `[test]` Given widgets binding `vm.state.listenable`, `vm.transition.listenable`, and `StateSelector` listenables via `ValueListenableBuilder` and `ValueListenableSelector` (default `==` and custom `equals`), when unrelated vs. selected fields mutate, when sources/selectors swap, and when widgets unmount, then only affected subtrees rebuild, derived upstream listeners cascade to zero synchronously in `State.dispose()`, and zero `watchVm`/`selectVm` symbols exist. Covers: R-US-VM-CORE-002, R-UC-VM-CORE-003.
- <a id="v-t-vm-core-005"></a>**V-T-VM-CORE-005** `[test]` Given `ViewModelNotificationListener` and `ViewEventTransformBuilder` (`debounce`, `throttle`, `distinct`), when parent widgets rebuild with inline `equals` closures, when notifications fire across VM swaps, and when rapid inputs arrive before unmount, then `ViewModelNotificationListener` retains its subscription across unchanged `viewModel`/`stream` rebuilds, pending debounce timers and `distinct` state survive parent rebuilds, and disposal cancels pending subscriptions and timers. Covers: R-US-VM-CORE-001, R-US-VM-CORE-002, R-UC-VM-CORE-004.
- <a id="v-l-vm-core-001"></a>**V-L-VM-CORE-001** `[lint]` Given `packages/dangular_state_machine` (pure Dart `StateMachine` only) and Flutter `packages/dangular_view_model`, when boundary checks and `dart analyze` run, then `dangular_state_machine` has zero Flutter or `ViewModel` dependency, `dangular_view_model` depends only on `dangular_state_machine`, `fp_listenable`, and `flutter` (zero `provider`), no cross-package `src/` imports exist, and analysis reports zero issues. Covers: R-US-VM-CORE-001, R-US-VM-CORE-002.
