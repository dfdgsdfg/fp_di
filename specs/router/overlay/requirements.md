---
type: requirement
title: "Overlay and Orchestration — Requirements"
description: "Requirements for dangular_overlay: declarative overlay routes, z-order lanes, route-filtered visibility, priority OverlayScheduler, RouterOverlayMediator, and page-scoped overlays."
tags: [overlay, modal, scheduler, mediator, flutter]
id_prefix: "NV-OVL"
---

# Overlay and Orchestration — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Calling imperative `showDialog` or `showModalBottomSheet` mixes transient modal
UI into the page `Navigator`, breaks route-aware visibility filtering, causes
multiple login/marketing/permission popups to stack simultaneously, collides
with persistent MiniPlayer or FAB surfaces, and lets system back buttons close
persistent chrome or pop the wrong underlying screen.

The suite needs a declarative overlay library (`dangular_overlay`) built on
`fp_path`, `dangular_state_machine`, and `dangular_router` that models dialogs,
bottom sheets, persistent surfaces, debug tools, and page-scoped overlays as
typed routes with lazy result futures, route-pattern visibility filtering,
single-active priority scheduling across subsystems, and clean mediator
bridging for route changes and system back.

## Scope

- Declarative typed `OverlayRoute<T>` hierarchy (`DialogOverlayRoute<T>`,
  `BottomSheetOverlayRoute<T>`, `PersistentOverlayRoute`, plus custom
  subclasses) with unique `IdentityKey` `key`, priority/layer bucket,
  `allowedRoutes` (`Set<PatternPath>?`), `isPinned`, `hasBarrier`,
  `isUserDismissible`, `barrierColor`, `defaultAlignment`, `userDismissResult`,
  and lazy `Future<T?> get future` result channel.
- Pure consumer contracts `OverlayNavigator` (`abstract interface class` with
  atomic `setStack`), `OverlayNavigatorObserver`, `OverlayScheduler`
  (`abstract interface class` implemented by `PriorityOverlayScheduler` with
  duplicate-key deduplication), `OverlayMediator` (`abstract interface class`
  with `OverlayMediatorSnapshot` implemented by `RouterOverlayMediator`), plus
  open `abstract class` overlay events (`OverlayNavigatorEvent`,
  `PageOverlayEvent`) and `extraCommands` hooks on `OverlayNavigatorStateMachine`
  and `PageOverlayStateMachine`.
- App-global `OverlayNavigatorStateMachine` (implementing `OverlayNavigator`),
  `OverlayNavigatorProxy` (imperative and `.fromSignal` scope switcher),
  and `OverlayHostView` rendering distinct z-order lanes (persistent ->
  bottomSheet -> dialog) with `fp_key_flutter` `toLocalKey()` widget keys,
  contract-driven default barrier/alignment rendering, optional
  `routeViewBuilder` / `retainExitingRoutes` animation hooks, and route-scoped
  `OverlayRouteNavigator.of(context).pop(result)`.
- Priority-ordered single-active `OverlayScheduler` sequencing candidate
  overlays one at a time across app-global and page-scoped substrates while
  deduplicating active and pending keys.
- Page-scoped `PageOverlayStateMachine` / caller-owned `PageOverlayHost` (with
  explicit `PageOverlayHost.owned` opt-in and `useOverlayPortal` mode) for
  overlays bound to one page's lifecycle and subtree.
- `RouterOverlayMediator` coordinating router path updates, `SystemBackHandleable`
  back-button dispatch (barrier overlays consume back; non-barrier overlays fall
  through), registered page-overlay hosts, and `OverlayScheduler` promotion.

## Out of Scope

- Page-level URL routing or `Navigator` page caching (owned by
  [router requirements](../core/requirements.md)).
- App-specific marketing, permission, or mini-player widgets.
- Dependency on `provider` or raw `showDialog` / `showModalBottomSheet`.

## User Stories

- <a id="r-us-nv-ovl-001"></a>**R-US-NV-OVL-001** — As a Flutter developer, I want dialogs, bottom sheets, persistent chrome, and debug overlays modeled as declarative routes with typed `route.future` results, so that modals are testable data objects that survive or filter cleanly across route changes.
- <a id="r-us-nv-ovl-002"></a>**R-US-NV-OVL-002** — As a product engineer, I want an `OverlayScheduler` that shows competing session modals and page showcases one at a time in priority order, so that users never see stacked popups.
- <a id="r-us-nv-ovl-003"></a>**R-US-NV-OVL-003** — As an Android and iOS user, I want system back to dismiss the topmost dismissible modal while falling through persistent FABs or MiniPlayers to the page router, so that back navigation always behaves predictably.

## Use Cases

- <a id="r-uc-nv-ovl-001"></a>**R-UC-NV-OVL-001** — Push, filter, replace, and pop declarative app-global overlays
  - Actor: caller or mediator
  - Trigger: dispatching push, pop, popAll, or routeChanged overlay events
  - Preconditions: `OverlayNavigatorStateMachine` initialized
  - Main flow: Pushing a route with an existing `key` **MUST** replace that entry cleanly (completing the superseded route's future with `null`). `visibleStack` **MUST** filter entries by exact `PatternPath` membership in `allowedRoutes` (`null` allows all routes; empty set allows none) and order lanes deterministically (persistent < bottomSheet < dialog, then priority ascending). Dismissing a modal via `OverlayRouteNavigator.of(context).pop(result)` or `PopOverlayEvent(key:, result:)` **MUST** complete `route.future` with `result`. User-initiated dismissal (barrier tap, system back, or `routeViewBuilder` `onUserDismiss`) **MUST** deliver `route.userDismissResult`, while programmatic dismissals (`popAll`, `setStack`, duplicate replacement, disposal) **MUST** deliver `null`. `PopAllOverlayEvent` and `SetStackOverlayEvent` **MUST** preserve persistent and pinned entries by default unless explicitly requested to replace or clear them. `OverlayNavigatorProxy` **MUST** expose one stable `OverlayNavigator` across session or scope switches while syncing `currentPatternPath` and suppressing detached emissions. `OverlayNavigatorEvent` and `PageOverlayEvent` **MUST** remain open (`abstract class`, not `sealed`) and their state machines **MUST** support `extraCommands`, `OverlayNavigatorObserver`, and plain `class` subclassing. `OverlayHostView` and `RouterOverlayMediator` **MUST** accept the `OverlayNavigator` and `OverlayScheduler` interfaces rather than concrete classes, consume `OverlayRoute` contract properties (`hasBarrier`, `isUserDismissible`, `barrierColor`, `defaultAlignment`) without hardcoding concrete UI route subclasses, and `OverlayHostView` **MUST** support custom `routeViewBuilder` and `retainExitingRoutes` hooks.
  - Alternative flows: Pushing an already-dismissed route (`route.isDismissed == true`) **MUST** be ignored safely without replacing live routes or introducing zombie entries.
  - Postcondition: Overlay visibility tracks the active `PatternPath` and every awaited `route.future` unblocks on dismiss or replacement.

- <a id="r-uc-nv-ovl-002"></a>**R-UC-NV-OVL-002** — Sequence cross-subsystem overlays one at a time via `OverlayScheduler`
  - Actor: `RouterOverlayMediator` and registered caller hosts
  - Trigger: enqueuing multiple candidate `OverlaySchedulerRoute` entries (app-global or page-scoped)
  - Preconditions: `OverlayScheduler` active
  - Main flow: `OverlayScheduler` **MUST** promote the highest-priority pending candidate (lowest integer priority, FIFO on tie) when no entry is active, wait until that active entry dismisses (completing its future), and then automatically promote the next candidate. When `deduplicateByKey` is enabled (default), enqueuing an entry whose target and `route.key` already match an active or pending entry **MUST** drop the duplicate and immediately settle its `route.future` with `null`. Calling `clear()` **MUST** drop queued candidates cleanly.
  - Alternative flows: If a page-scoped candidate's target host is already disposed or unregistered when promoted, the mediator **MUST** skip it cleanly and advance the scheduler without stalling.
  - Postcondition: At most one scheduled overlay is active across subsystems at any moment.

- <a id="r-uc-nv-ovl-003"></a>**R-UC-NV-OVL-003** — Bridge router path updates and system-back precedence via `RouterOverlayMediator`
  - Actor: `RouterOverlayMediator`
  - Trigger: mediator `initialize()`, router stack change, system back (`popRoute()`), or mediator `dispose()`
  - Preconditions: router implementing `NavigationRouter` + `SystemBackHandleable` and `OverlayNavigatorStateMachine`
  - Main flow: `initialize()` **MUST** subscribe to router state changes, sync the current `PatternPath` to the overlay navigator, and install `handleSystemBack` on `SystemBackHandleable.onSystemBack`. `handleSystemBack()` **MUST** inspect the topmost visible overlay: if it is a dialog or bottom sheet, dismiss it (when dismissible) and return `true`; if it is a persistent overlay, debug overlay, or absent, return `false` so back falls through to the router. `dispose()` **MUST** clear `onSystemBack`, detach listeners, and clear the scheduler.
  - Alternative flows: A non-dismissible modal (`isDismissible == false`) **MUST** still return `true` from `handleSystemBack()` so back cannot escape behind a blocking modal.
  - Postcondition: Persistent chrome never blocks system back, blocking modals cannot be bypassed, and router stays free of overlay imports.

- <a id="r-uc-nv-ovl-004"></a>**R-UC-NV-OVL-004** — Render page-scoped overlays bound to a page subtree
  - Actor: page widget and `PageOverlayStateMachine`
  - Trigger: pushing or popping a page-scoped overlay, or unmounting the owning page
  - Preconditions: `PageOverlayHost` mounted within a page
  - Main flow: Page overlays **MUST** render within their page's `Stack` (or nearest ancestor `Overlay` when `useOverlayPortal` is `true`, still below app-global modals) and **MUST** auto-dismiss (completing pending futures with `null`) when the owning page machine disposes or navigates away. Default `PageOverlayHost` **MUST NOT** dispose a caller-owned `PageOverlayStateMachine` on unmount or widget update; `PageOverlayHost.owned` **MUST** dispose the machine on unmount or replacement.
  - Alternative flows: Page hosts registered with `RouterOverlayMediator` **MAY** receive scheduler-promoted page overlays and automatically clear on route change.
  - Postcondition: Page-local overlays never outlive their page.

## Verification

- <a id="v-t-nv-ovl-001"></a>**V-T-NV-OVL-001** `[test]` Given `OverlayNavigatorStateMachine` and `OverlayHostView`, when dialog, bottom sheet, persistent, and pinned routes are pushed, filtered by `PatternPath`, replaced by duplicate key, popped with typed results via `OverlayRouteNavigator.of(context).pop(result)`, and cleared with `PopAllOverlayEvent`, then lane order, exact `allowedRoutes` filtering, pinned/persistent preservation, and `route.future` completion all match contract. Covers: R-US-NV-OVL-001, R-UC-NV-OVL-001.
- <a id="v-t-nv-ovl-002"></a>**V-T-NV-OVL-002** `[test]` Given `OverlayScheduler` with competing app-global and page-scoped candidates of varying priorities plus an unregistered/disposed target, when enqueued together and dismissed one by one, then candidates promote strictly one at a time in priority order (FIFO on tie) and dead targets skip without stalling. Covers: R-US-NV-OVL-002, R-UC-NV-OVL-002.
- <a id="v-t-nv-ovl-003"></a>**V-T-NV-OVL-003** `[test]` Given `RouterOverlayMediator` wired to `RouterStateMachine` and `OverlayNavigatorStateMachine`, when routes change and `popRoute()` fires across dismissible modal, non-dismissible modal, persistent FAB/MiniPlayer, debug overlay, and empty stack, then route filters update automatically, modals consume back appropriately, persistent/debug overlays fall through (`false`), and `dispose()` clears `onSystemBack`. Covers: R-US-NV-OVL-003, R-UC-NV-OVL-003.
- <a id="v-t-nv-ovl-004"></a>**V-T-NV-OVL-004** `[test]` Given `PageOverlayHost` and `PageOverlayStateMachine`, when page overlays push, pop, or remain open at page unmount, then they render below app-global overlays and resolve pending futures cleanly on dispose. Covers: R-US-NV-OVL-001, R-UC-NV-OVL-004.
- <a id="v-t-nv-ovl-005"></a>**V-T-NV-OVL-005** `[test]` Given custom external subclasses of `OverlayNavigatorEvent`, `PageOverlayEvent`, `OverlayNavigatorStateMachine`, and `PageOverlayStateMachine`, plus custom implementations of `OverlayNavigator` and `OverlayScheduler`, when wired into `extraCommands`, `OverlayHostView`, and `RouterOverlayMediator`, then custom events execute cleanly and interface implementations interoperate without requiring concrete classes or `base`/`final` modifiers. Covers: R-US-NV-OVL-001, R-US-NV-OVL-002, R-UC-NV-OVL-001.
- <a id="v-t-nv-ovl-006"></a>**V-T-NV-OVL-006** `[test]` Given `userDismissResult`, `SetStackOverlayEvent`, `OverlayNavigatorProxy`, `OverlayHostView` (`routeViewBuilder`, `retainExitingRoutes`, `fp_key_flutter` `toLocalKey()`), `OverlayNavigatorObserver`, `PageOverlayHost` (caller-owned vs `.owned` and `useOverlayPortal`), `PriorityOverlayScheduler` duplicate-key deduplication, and `RouterOverlayMediator.snapshot`, when exercised across unit, widget, and example suites, then every production contract holds without leaks or stale state reuse. Covers: R-US-NV-OVL-001, R-US-NV-OVL-002, R-US-NV-OVL-003, R-UC-NV-OVL-001, R-UC-NV-OVL-002, R-UC-NV-OVL-003, R-UC-NV-OVL-004.
- <a id="v-t-nv-ovl-007"></a>**V-T-NV-OVL-007** `[test]` Given finite-state `ModelChecker` and seeded stateful `TemporalGenerator` harnesses over `OverlayNavigatorProxy`, `OverlayNavigatorStateMachine`, `PriorityOverlayScheduler`, `RouterOverlayMediator`, and `PageOverlayStateMachine`, when verified for safety, fairness liveness, and mutation regressions, then all invariants pass with zero vacuous properties and injected regressions shrink cleanly. Covers: R-US-NV-OVL-001, R-US-NV-OVL-002, R-US-NV-OVL-003, R-UC-NV-OVL-001, R-UC-NV-OVL-002.
- <a id="v-l-nv-ovl-001"></a>**V-L-NV-OVL-001** `[lint]` Given `packages/dangular_overlay`, when boundary checks and `dart analyze` run, then `dangular_overlay` has zero cross-package `src/` imports, `dangular_router` remains free of `dangular_overlay`, and analysis reports zero issues. Covers: R-US-NV-OVL-001, R-US-NV-OVL-003.
