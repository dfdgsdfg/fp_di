---
type: requirement
title: "View Model and Flutter Binding — Requirements"
description: "Requirements for dangular_view_model (pure Dart UI contracts) and dangular_view_model_flutter (provider-free Flutter observation and lifecycle bindings)."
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

The suite needs a pure-Dart view model layer (`dangular_view_model`) that adds
UI-specific channels (`transition` and one-shot `notification`) on top of
`dangular_state_machine`, paired with a `provider`-free Flutter adapter
(`dangular_view_model_flutter`) that provides scoped ownership, Element-level
partial rebuilds (`watchVm` / `selectVm`), declarative notification listening,
and view-layer input transforms.

## Scope

- Pure-Dart `ViewModel` interface and base class extending
  `dangular_state_machine` with a `transition` status channel (`init`, `busy`,
  `idle`, `failure`), a one-shot `notification` broadcast stream, UI command
  context helpers, and a `ViewModelObserver` extension.
- Lightweight `FakeViewModel` test double in `dangular_view_model` enabling
  widget tests without real command or DI wiring.
- `provider`-free `InheritedWidget` scope (`ViewModelScope`) supporting both
  owned (create + `init()` + `dispose()`) and externally owned (`.value`)
  lifecycles.
- Element-level widget observation (`watchVm`, `selectVm`, and direct
  `StateSource` watch/select extensions) with equality filtering and automatic
  listener cleanup on unmount.
- Declarative `ViewModelNotificationListener` widget managing one-shot
  notification subscription lifecycle automatically.
- `ViewEventTransformBuilder` widget providing view-layer `debounce`,
  `throttle`, and `distinct` input transforms without polling or leaks.

## Out of Scope

- Core command execution, concurrency policies, and cancellation internals
  (owned by [state machine requirements](../core/requirements.md)).
- App-specific `Failure` models, analytics SDKs, or `provider` package
  integration.
- URL routing or overlay stacks (owned by [router](../../router/core/requirements.md)
  and [overlay](../../router/overlay/requirements.md)).

## User Stories

- <a id="r-us-vm-core-001"></a>**R-US-VM-CORE-001** — As a UI engineer, I want transient loading status and one-shot side-effect notifications separated from data state, so that screen state stays clean and snackbars or navigation never replay on rebuild.
- <a id="r-us-vm-core-002"></a>**R-US-VM-CORE-002** — As a Flutter developer, I want scoped view model binding and `selectVm` partial rebuilds without `provider` or `StreamBuilder` boilerplate, so that widgets rebuild only when their selected slice changes.
- <a id="r-us-vm-core-003"></a>**R-US-VM-CORE-003** — As a test author, I want a built-in `FakeViewModel` implementing the `ViewModel` interface, so that widget behavior tests drive states, transitions, and notifications directly without real commands.

## Use Cases

- <a id="r-uc-vm-core-001"></a>**R-UC-VM-CORE-001** — Separate data state, transition status, and one-shot notifications
  - Actor: view command or view model
  - Trigger: emitting state, transition status, or notification
  - Preconditions: view model initialized and not disposed
  - Main flow: `transition` **MUST** start seeded at `TransitionStatus.init` and support synchronous reads (`isBusy`) and listener subscriptions. `notification` **MUST** be a fire-once broadcast stream that does not replay past notifications to late subscribers and closes on disposal. `ViewCommandContext` **MUST** expose `emitTransition` and `emitNotification` alongside core `CommandContext` operations.
  - Alternative flows: Disposing a view model **MUST** close both `transition` and `notification` channels cleanly and ignore subsequent emissions.
  - Postcondition: Loading state and one-shot UI effects stay decoupled from screen data state.

- <a id="r-uc-vm-core-002"></a>**R-UC-VM-CORE-002** — Provide view models cleanly to a Flutter subtree
  - Actor: Flutter screen or widget
  - Trigger: mounting, updating, or unmounting `ViewModelScope`
  - Preconditions: Flutter widget tree
  - Main flow: An owning `ViewModelScope(create: ...)` **MUST** construct the view model once in `initState`, call `init()`, expose it to descendants via `context.readVm<VM>()`, and call `dispose()` on unmount. A non-owning `ViewModelScope.value(viewModel: ...)` **MUST** expose the caller-owned instance without calling `dispose()` on unmount, and **MUST** update descendants if replaced by a new instance.
  - Alternative flows: Reading a missing `VM` type via `context.readVm<VM>()` **MUST** throw a clear `StateError`, while `context.maybeReadVm<VM>()` **MUST** return `null`.
  - Postcondition: Ownership is explicit and view models never leak across route unmounts.

- <a id="r-uc-vm-core-003"></a>**R-UC-VM-CORE-003** — Rebuild widgets selectively via `watchVm` and `selectVm`
  - Actor: descendant Flutter widget
  - Trigger: calling `context.watchVm<VM>()`, `context.selectVm<VM, R>(selector)`, or `StateSource` watch/select extensions during `build`
  - Preconditions: view model or `StateSource` available
  - Main flow: `watchVm` **MUST** rebuild the calling element when either `state` or `transition` changes. `selectVm` **MUST** compare the selected slice using `==` (or a caller-supplied `equals` comparator) and **MUST NOT** schedule a rebuild when the selected slice is unchanged. When a widget unmounts or stops watching a source on a subsequent build, stale listeners **MUST** be removed automatically.
  - Alternative flows: If a notification fires during build or while the tree is locked, scheduling **MUST** defer safely without crashing the framework.
  - Postcondition: Unrelated state mutations do not trigger unnecessary descendant rebuilds and unmounted widgets retain zero listeners.

- <a id="r-uc-vm-core-004"></a>**R-UC-VM-CORE-004** — Handle one-shot notifications and input transforms declaratively
  - Actor: Flutter screen or input widget
  - Trigger: mounting `ViewModelNotificationListener` or `ViewEventTransformBuilder`
  - Preconditions: view model or input callback provided
  - Main flow: `ViewModelNotificationListener` **MUST** subscribe on mount, resubscribe cleanly if the view model instance changes in `didUpdateWidget`, deliver each notification once to `onNotification`, and cancel its subscription on dispose. `ViewEventTransformBuilder` **MUST** support `debounce`, `throttle`, and `distinct` modes and cancel pending timers on dispose.
  - Alternative flows: Notifications emitted before listener mount **MUST NOT** replay.
  - Postcondition: Widgets require zero manual `StreamSubscription` or `Timer` management for notifications and input debouncing.

## Verification

- <a id="v-t-vm-core-001"></a>**V-T-VM-CORE-001** `[test]` Given `CommandViewModel` and `ViewCommand` running on the Dart VM, when commands emit data state, `transition` changes, and one-shot `notification` events, then `transition` starts at `init`, notifications do not replay to late listeners, `ViewModelObserver` captures all channels, and disposal closes all channels cleanly. Covers: R-US-VM-CORE-001, R-UC-VM-CORE-001.
- <a id="v-t-vm-core-002"></a>**V-T-VM-CORE-002** `[test]` Given `FakeViewModel`, when a test pushes states, transitions, and notifications and dispatches events, then listeners receive values immediately and recorded events are inspectable without real commands. Covers: R-US-VM-CORE-003, R-UC-VM-CORE-001.
- <a id="v-t-vm-core-003"></a>**V-T-VM-CORE-003** `[test]` Given owned and `.value` `ViewModelScope` widgets in `testWidgets`, when mounted, swapped to a new instance, and unmounted, then owned scopes call `init()` and `dispose()`, `.value` scopes never dispose caller-owned VMs, and `readVm`/`maybeReadVm` report missing scopes accurately. Covers: R-US-VM-CORE-002, R-UC-VM-CORE-002.
- <a id="v-t-vm-core-004"></a>**V-T-VM-CORE-004** `[test]` Given widgets using `watchVm`, `selectVm` (default `==` and custom `equals`), and direct `StateSource` extensions, when unrelated vs. selected fields mutate and when widgets unmount or stop watching, then only affected widgets rebuild and all listeners detach cleanly on unmount. Covers: R-US-VM-CORE-002, R-UC-VM-CORE-003.
- <a id="v-t-vm-core-005"></a>**V-T-VM-CORE-005** `[test]` Given `ViewModelNotificationListener` and `ViewEventTransformBuilder` (`debounce`, `throttle`, `distinct`), when notifications fire across VM swaps and rapid inputs arrive before unmount, then notifications deliver once without replay, transforms filter accurately, and disposal cancels pending subscriptions and timers. Covers: R-US-VM-CORE-001, R-US-VM-CORE-002, R-UC-VM-CORE-004.
- <a id="v-l-vm-core-001"></a>**V-L-VM-CORE-001** `[lint]` Given `packages/dangular_view_model` and `packages/dangular_view_model_flutter`, when boundary checks and `dart analyze` run, then `dangular_view_model` has no Flutter dependency, `dangular_view_model_flutter` has no `provider` dependency and no cross-package `src/` imports, and analysis reports zero issues. Covers: R-US-VM-CORE-001, R-US-VM-CORE-002.
