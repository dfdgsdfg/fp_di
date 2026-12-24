---
type: spec
title: "Overlay and Orchestration — Spec"
description: "Design of dangular_overlay: declarative OverlayRoute<T>, OverlayNavigatorStateMachine, OverlayHostView, OverlayScheduler, RouterOverlayMediator, and PageOverlayHost."
tags: [overlay, modal, scheduler, mediator, flutter]
---

# Overlay and Orchestration — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_overlay` provides a declarative, state-machine-driven overlay
substrate and cross-subsystem orchestration layer for Flutter. It separates
rendering substrates (`OverlayNavigatorStateMachine` + `OverlayHostView` for
app-global lanes; `PageOverlayStateMachine` + `PageOverlayHost` for page-scoped
overlays) from sequencing (`OverlayScheduler`) and router coordination
(`RouterOverlayMediator`), preserving strict one-way dependency from
`dangular_overlay` to `dangular_router`.

This design fulfills [the overlay requirements](requirements.md) and records
durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Flutter application isolate**.

```mermaid
flowchart LR
  subgraph ovl[dangular_overlay - Flutter]
    routes[OverlayRoute<T>: Dialog, BottomSheet, Persistent, Debug]
    nav[OverlayNavigatorStateMachine & OverlayHostView]
    page[PageOverlayStateMachine & PageOverlayHost]
    sched[OverlayScheduler - Single-Active Priority Queue]
    med[RouterOverlayMediator]
    routes --> nav
    med -->|enqueue / clear / listen| sched
    med -->|push / routeChanged / systemBack| nav
    med -->|register / push / popAll| page
  end
  rtr[dangular_router - NavigationRouter & SystemBackHandleable]
  path[fp_path - PatternPath]
  sm[dangular_state_machine]
  med -->|generic SystemBackHandleable & state| rtr
  ovl -->|public API| path
  ovl -->|public API| sm
```

## Building Blocks

### 1. Declarative `OverlayRoute<T>` Hierarchy (`lib/src/route/`)

- `enum OverlayLayer { persistent, bottomSheet, dialog, debug }` (ascending z-order).
- `abstract class OverlayRoute<T>`:
  - `IdentityKey get key;`
  - `OverlayLayer get layer;`
  - `int get priority => 0;` (smaller promotes/renders higher within a layer)
  - `Set<PatternPath<Object?>>? get allowedRoutes => null;` (`null` = all routes; `{}` = none; exact `PatternPath` match)
  - `bool get isPinned => false;`
  - `WidgetBuilder get builder;`
  - Lazy internal `Completer<T?>` exposed as `Future<T?> get future;`
  - `void onDismiss(T? result)` — completes the internal completer once (safe
    against double completion).
- Concrete / base variants:
  - `DialogOverlayRoute<T>` (`layer: OverlayLayer.dialog`, `barrierDismissible`, `barrierColor`)
  - `BottomSheetOverlayRoute<T>` (`layer: OverlayLayer.bottomSheet`, `isDismissible`, `barrierColor`)
  - `PersistentOverlayRoute` (`layer: OverlayLayer.persistent`, `isPinned: true`, no scrim)
  - `DebugOverlayRoute` (`layer: OverlayLayer.debug`, `isPinned: true`, no scrim; ignored when assertions are disabled)

### 2. App-Global Navigator & Host Renderer (`lib/src/navigator/`)

- `OverlayNavigatorState`: immutable `{List<OverlayRoute<dynamic>> stack, PatternPath<Object?>? currentPatternPath}`
  with computed `visibleStack` (filtered by exact `allowedRoutes` match and
  sorted by `layer.index`, then ascending `priority`, then insertion order),
  `paintStack` (inverting `priority` polarity so lower numeric priority paints
  last and renders topmost while ties preserve insertion order), and
  `topVisible` (`paintStack.lastOrNull`).
- `abstract interface class OverlayNavigator implements EventSink<OverlayNavigatorEvent>`:
  - `StateSource<OverlayNavigatorState> get state;`
  - `OverlayNavigatorState get currentState;`
  - `bool get isDisposed;`
  - `Future<void> push(OverlayRoute<dynamic> route);`
  - `Future<void> pop(IdentityKey key, [Object? result]);`
  - `Future<void> popByPrefix(IdentityKey prefix, {bool includePinned = false, bool includePersistent = false});`
  - `Future<void> popAll({bool includePinned = false, bool includePersistent = false});`
  - `Future<void> setCurrentPatternPath(PatternPath<Object?>? patternPath);`
- `abstract class OverlayNavigatorEvent`: open base event class so external
  applications can declare custom overlay events handled via `extraCommands`.
  Built-in subtypes: `PushOverlayEvent`, `PopOverlayEvent(key:, result:)`,
  `PopOverlayByPrefixEvent(prefix:, includePinned: false, includePersistent: false)`,
  `PopAllOverlayEvent({includePinned: false, includePersistent: false})`,
  `RouteChangedOverlayEvent(PatternPath<Object?>?)`.
- `class OverlayNavigatorStateMachine extends CommandStateMachine<OverlayNavigatorState, OverlayNavigatorEvent> implements OverlayNavigator`:
  - Open `class` (not `base`) accepting optional
    `List<Command<OverlayNavigatorState, dynamic>> extraCommands = const []`.
  - Duplicate `key` push replaces the existing entry and calls
    `previous.onDismiss(null)`.
  - `onDispose()` calls `onDismiss(null)` on all remaining routes so no caller
    hangs on `route.future`.
- `OverlayRouteNavigator` (`InheritedWidget`): injected per rendered route by
  `OverlayHostView`, exposing `OverlayRouteNavigator.of<T>(context).pop([T? result])`
  and `OverlayRouteNavigator.maybeOf(context)`.
- `OverlayHostView`: accepts `OverlayNavigator overlayNavigator`, renders
  `child` beneath the sorted `visibleStack` lanes inside a `Stack`, wrapping
  modal lanes with scrim/barrier tap-to-dismiss and `OverlayRouteNavigator`.

### 3. `OverlayScheduler` (`lib/src/scheduler/`)

- `abstract interface class OverlayScheduler`:
  - Exposes `StateSource<OverlaySchedulerState> get state`,
    `OverlaySchedulerState get currentState`, `bool get isDisposed`,
    `void enqueue(OverlaySchedulerRoute route)`, `void notifyActiveDismissed()`,
    `void clear()`, and `void dispose()`.
- `class PriorityOverlayScheduler implements OverlayScheduler`:
  - Open `class` backed by a pure-Dart priority queue (`SplayTreeMap<int, Queue<OverlaySchedulerRoute>>`),
    enforcing strictly one active entry at a time (lowest integer `priority`
    first, FIFO among equal priorities).
- `sealed class OverlaySchedulerRoute`:
  - `AppOverlaySchedulerRoute(OverlayRoute<dynamic> route, {int? priority})`
  - `PageOverlaySchedulerRoute({required PageOverlayTarget target, required PageOverlayRoute<dynamic> route, int? priority})`

### 4. Page-Scoped Overlays (`lib/src/page/`)

- `abstract class PageOverlayEvent`: open base event class with built-in
  subtypes (`PushPageOverlayEvent`, `PopPageOverlayEvent`,
  `PopPageOverlaysByPrefixEvent`, `PopAllPageOverlaysEvent`).
- `abstract interface class PageOverlayTarget`: `bool get isAlive;`,
  `void pushPageOverlay(PageOverlayRoute<dynamic> route);`,
  `void popPageOverlay(IdentityKey key, [Object? result]);`,
  `void popPageOverlaysByPrefix(IdentityKey prefix);`,
  `void popAllPageOverlays();`.
- `class PageOverlayStateMachine extends CommandStateMachine<PageOverlayState, PageOverlayEvent> implements PageOverlayTarget`:
  open `class` (not `base`) accepting optional `extraCommands` and completing
  all open page overlay futures on `onDispose()`.
- `PageOverlayHost`: renders page content beneath its local `PageOverlayStateMachine`
  stack, automatically below app-global `OverlayHostView` lanes.

### 5. `OverlayMediator` & `RouterOverlayMediator` (`lib/src/mediator/`)

- Constructor takes `NavigationRouter router`, `OverlayNavigator overlayNavigator`,
  and optional `OverlayScheduler? scheduler`.
- `initialize()`:
  - Subscribes to `router.state`, immediately syncing `currentPatternPath` via
    `RouteChangedOverlayEvent` and popping registered page overlays on route
    transitions.
  - If `router is SystemBackHandleable`, installs `handleSystemBack` into
    `router.onSystemBack`.
  - Subscribes to `scheduler.state` to dispatch promoted `active` entries to
    `overlayNavigator` or the registered `PageOverlayTarget`, awaiting
    `route.future` (or skipping dead/unregistered targets immediately) to call
    `scheduler.notifyActiveDismissed()`.
- `handleSystemBack()`:
  - Checks `overlayNavigator.state.value.topVisible`:
    - `DialogOverlayRoute`: if `barrierDismissible`, pops with `null`; returns `true`.
    - `BottomSheetOverlayRoute`: if `isDismissible`, pops with `null`; returns `true`.
    - `PersistentOverlayRoute`, `DebugOverlayRoute`, or `null`: returns `false`.
- `dispose()`: clears `router.onSystemBack`, unsubscribes listeners, clears
  scheduler, and clears page registries.

## Algebraic Invariants

- **Lexicographic total order:** `visibleStack` orders filtered routes by `(layer.index, +priority, insertionIndex)` while `paintStack` orders by `(layer.index, -priority, insertionIndex)` so `topVisible` aligns with Flutter paint order.
- **Single-active priority automaton:** `PriorityOverlayScheduler` maintains `|active| <= 1` and promotes candidates strictly by ascending `priority` with FIFO tie-breaking.
- **Linear one-shot settlement:** Every pushed or enqueued `OverlayRoute<T>` settles `future` **exactly once** across dismissal, duplicate-key replacement, `popByPrefix`, `popAll`, `popPageOverlaysByPrefix`, dead `PageOverlayTarget` skipping, `scheduler.clear()`, and machine `dispose()`. See [Workspace Algebraic Architecture](../../algebra/spec.md#6-cross-subsystem-teardown-order--linear-resource-settlement-fp_di--viewmodel--router--overlay).

## Runtime Behavior

### Cross-Subsystem Priority Scheduling & System Back Dispatch

```mermaid
stateDiagram-v2
  [*] --> SchedulerIdle
  SchedulerIdle --> Promoting: enqueue(candidate)
  Promoting --> ActiveAppModal: AppOverlaySchedulerRoute -> push to OverlayNavigator
  Promoting --> ActivePageOverlay: PageOverlaySchedulerRoute & target alive
  Promoting --> SchedulerIdle: target dead/unregistered & queue empty
  Promoting --> Promoting: target dead/unregistered & more pending
  ActiveAppModal --> Promoting: route.future completes & more pending
  ActiveAppModal --> SchedulerIdle: route.future completes & queue empty
  ActivePageOverlay --> Promoting: route.future completes & more pending
  ActivePageOverlay --> SchedulerIdle: route.future completes & queue empty
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-nv-ovl-001"></a>V-T-NV-OVL-001 — `[test]` Declarative overlay stack, lanes, filtering, and `route.future`

- **Layer:** widget (`flutter test`)
- **Target:** `OverlayNavigatorStateMachine`, `OverlayHostView`, `OverlayRouteNavigator`, `OverlayRoute`
- **Files:** `packages/dangular_overlay/test/overlay_navigator_test.dart`
- **Fakes / Fixtures:** dialog, bottom sheet, persistent, pinned, and debug route fixtures
- **Pass:** exact `PatternPath` filtering works; lane z-order holds; duplicate `key` replaces and completes old future with `null`; `OverlayRouteNavigator.of(context).pop(result)` resolves `route.future` with typed result; `PopAllOverlayEvent` preserves persistent and pinned entries by default.
- **Evidence:** present

#### <a id="v-t-nv-ovl-002"></a>V-T-NV-OVL-002 — `[test]` `OverlayScheduler` single-active priority ordering and dead-target skipping

- **Layer:** unit / widget (`flutter test`)
- **Target:** `OverlayScheduler`, `RouterOverlayMediator`
- **Files:** `packages/dangular_overlay/test/overlay_scheduler_test.dart`
- **Fakes / Fixtures:** mixed-priority app-global and page-scoped candidates including a disposed page target
- **Pass:** at most one scheduled overlay is active at a time; candidates promote by priority ascending (FIFO on tie); dead/unregistered page targets skip cleanly without stalling subsequent items.
- **Evidence:** present

#### <a id="v-t-nv-ovl-003"></a>V-T-NV-OVL-003 — `[test]` `RouterOverlayMediator` route sync and system-back precedence

- **Layer:** widget (`flutter test`)
- **Target:** `RouterOverlayMediator`, `SystemBackHandleable`
- **Files:** `packages/dangular_overlay/test/router_overlay_mediator_test.dart`
- **Fakes / Fixtures:** `RouterStateMachine` + `OverlayNavigatorStateMachine`
- **Pass:** route changes update `allowedRoutes` visibility; `handleSystemBack()` dismisses dismissible modals (`true`), blocks on non-dismissible modals (`true`), falls through on persistent/debug/empty (`false`), and `dispose()` clears `onSystemBack`.
- **Evidence:** present

#### <a id="v-t-nv-ovl-004"></a>V-T-NV-OVL-004 — `[test]` Page-scoped `PageOverlayHost` lifecycle

- **Layer:** widget (`flutter test`)
- **Target:** `PageOverlayStateMachine`, `PageOverlayHost`
- **Files:** `packages/dangular_overlay/test/page_overlay_test.dart`
- **Fakes / Fixtures:** page subtree inside `OverlayHostView`
- **Pass:** page overlays render inside the page below app-global overlays and complete pending futures with `null` upon page disposal.
- **Evidence:** present

#### <a id="v-t-nv-ovl-005"></a>V-T-NV-OVL-005 — `[test]` Overlay interfaces, open events, and plain subclassing

- **Layer:** unit / widget (`flutter test`)
- **Target:** `OverlayNavigator`, `OverlayScheduler`, `PriorityOverlayScheduler`, `OverlayMediator`, `OverlayNavigatorEvent`, `PageOverlayEvent`, `OverlayNavigatorStateMachine`, `PageOverlayStateMachine`
- **Files:** `packages/dangular_overlay/test/overlay_extensibility_test.dart`
- **Fakes / Fixtures:** external plain `class` custom events, `extraCommands`, and custom `implements OverlayNavigator` / `implements OverlayScheduler` fakes
- **Pass:** custom external overlay/page events run via `extraCommands`; custom `OverlayNavigator` and `OverlayScheduler` implementations work directly in `OverlayHostView` and `RouterOverlayMediator`; plain `class` subclasses compile without `base` or `final`.
- **Evidence:** present

#### <a id="v-l-nv-ovl-001"></a>V-L-NV-OVL-001 — `[lint]` Overlay boundary and static analysis

- **Layer:** static-analysis
- **Target:** `packages/dangular_overlay/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/dangular_overlay` exit 0.
- **Evidence:** present
