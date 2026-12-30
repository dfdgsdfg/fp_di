---
type: log
title: "Router — Decision Log"
description: "Accepted design decisions for dangular_router."
tags: [router, log]
---

# Router — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Consolidate route spec and factory into a single RouteDefinition value

- Context: Splitting every route across separate Spec VO, Factory class, path constant, and DI registry list created repetitive boilerplate and silent registration omissions.
- Decision: Represent each route declaration as one `RouteDefinition(pattern:, name:, builder:)` value registered into `RouteParser`.
- Consequences: Eliminates multi-file boilerplate per route while keeping `Parse -> Resolve -> Apply` and `fp_path` type safety intact.

## [2026-12-06] decision | Keep SystemBackHandleable generic and forbid overlay imports in dangular_router

- Context: Modal overlays need to intercept Android system back before the page router pops, yet importing overlay types into the router creates a circular dependency.
- Decision: Expose a generic `Future<bool> Function()? onSystemBack` slot via `SystemBackHandleable` on `RouterStateMachine` and let `dangular_overlay`'s mediator install and clear its handler at lifecycle boundaries.
- Consequences: `dangular_router` stays completely standalone and testable without `dangular_overlay`.

## [2026-12-06] decision | Keep RouterEvent and RouterStateMachine open for external extension

- Context: `RouterStateMachine` accepts `extraCommands` for custom application navigation events, but declaring `RouterEvent` as `sealed` prevented external packages from defining top-level custom `RouterEvent` subclasses, and `base class RouterStateMachine` forced modifier propagation.
- Decision: Declare `RouterEvent` as an open `abstract class` and `RouterStateMachine` as an open `class`.
- Consequences: Applications can define first-class custom `RouterEvent` types handled via `extraCommands` and subclass `RouterStateMachine` without modifier friction.

## [2026-12-14] decision | Harden router disposal cleanup and add sync scheduling fast-path

- Context: Profiling and 7-probe leak analysis found redundant `_QueueEntry` allocations on idle synchronous navigation, `SessionRouterProxy` state listeners remaining attached after `detach()`, missing `RouteExitTracker.dispose()`, and linear pattern lookups in `PatternRouteParser`.
- Decision: Add an idle synchronous fast-path and parent-cancel queue clearing in `RouterStateMachine`, make `SessionRouterProxy.state` a lazy mirror detached and released at `detach()`, add `RouteExitTracker.dispose()` and stale-route pruning, skip no-op emits in resolved mutations, and pre-index `PatternRouteParser`.
- Consequences: Synchronous navigation avoids queue allocations while retaining strict FIFO ordering, post-detach listeners receive zero cross-session updates, and disposed routes and timers release cleanly.

## [2026-12-14] decision | Add PopScope 3-tier system back, page decoration, popup classification, and router observability

- Context: Adopting `dangular_router` in production Flutter apps (such as `us-app`) requires `PopScope` respect during Android system back, page decoration for per-route scope boundaries, Material internal popup exemptions in `StrayModalRouteDetector`, typed page metadata and transition streams, bounded stack history, `DelegatableEvent` queue type unwrapping, and query preservation on root initial URLs.
- Decision: Extend `AppRouterDelegate` (`NotificationListener<NavigationNotification>` 3-tier `popRoute()`, `decoratePage` / `pageDecorator`, `onTransition`, `setRestoredRoutePath`, root-query `setInitialRoutePath`), add `RouterPageable` (`RouterMaterialPage`, `NoTransitionAppPage`), add direct `builder` + `RouterModalRoute` to `RouterModalPage`, filter popups via `classifyPopupRoute`, add `RouterNavigatorObserver` and `RouterHistoryStore`, unwrap `DelegatableEvent` in `RouterStateMachine`, and expose `onAliasMatched` on `PatternRouteParser`.
- Consequences: Feature apps gain full production parity inside `dangular_router` without app-specific routing forks or overlay coupling.

## [2026-12-14] decision | Switch independent per-scope RouterStateMachines via SwitchingRouter and RoutePageDecoratorHost

- Context: Authenticated sessions and feature scopes need distinct parsers, resolvers, custom commands, DI-injected services, and `ScopeBoundary` page wrappers, yet adding dynamic command-override layers inside `RouterStateMachine` duplicates `CommandStateMachine` dispatch and breaks ergonomic `on<E>(...)` / `stateMachineComponent` patterns.
- Decision: Keep each scope's router as an independent `RouterStateMachine` (for example `GuestRouter` and `fp_di`-owned `SessionRouter`) behind a thin `SwitchingRouter` proxy (`AppRouter`, `SystemBackHandleable`, `RoutePageDecoratorHost`) that bumps monotonic `RouterState.scopeGeneration` on each `switchRouter`, filters expired-generation page removals, suppresses detached-router emissions, and integrates with `FpDiSessionRouterController`.
- Consequences: Each scope declares ordinary `RouterStateMachine` commands, policies, lanes, and `fp_di` disposal lifecycles without dynamic override plumbing, while `AppRouterDelegate`, `RouterOverlayMediator`, and `RouterHistoryStore` observe one stable `AppRouter` handle.

## [2026-12-14] decision | Model router switching as algebraic values via RouteScope, RouteScopeGraph, and SwitchingRouter.fromSignal

- Context: Imperative `switchRouter(...)` calls alone do not enforce which phase transitions are legal, cannot detect unreachable states statically, and require manual coordination to prevent torn router/decorator updates.
- Decision: Add immutable `RouteScope`, statically validated `RouteScopeGraph<K>` (with `union`, `restrict`, `product`, and `toMermaid()`), guarded `RouteScopeController<K>`, and declarative `SwitchingRouter.fromSignal(Signal<RouteScope>)` driven glitch-free through `fp_signal`.
- Consequences: Phase transitions become static graph invariants, reactive `Signal` composition eliminates torn switches and redundant generation bumps, and finite graphs bridge directly into `ModelChecker` verification.

## [2026-12-17] decision | Promote RouteScopeController to StateMachinePlanKeySource in dangular_state_machine

- Context: `RouteScopeController<K>` depended only on `SupervisorPlan<K>` (`RouteScopeGraph<K>`) and `fp_signal`, with no dependency on `AppRouter`, `RouteScope`, or Flutter. Keeping it in `dangular_router` under a router-specific controller name obscured its shared role across `StateMachineSupervisor`, `ViewModelSupervisor`, and `SwitchingRouter`.
- Decision: Remove `RouteScopeController<K>` from `dangular_router` and replace its usages with `StateMachinePlanKeySource<K>` in `dangular_state_machine`.
- Consequences: Router and supervisor modules share one pure-Dart guarded key source alongside `SupervisorPlan<K>`.

## [2026-12-17] decision | Add RouterSupervisor and AppRouterDelegate root-back/pre-install buffering

- Context: Multi-phase applications transitioning across bootstrap (`splash`), visitor (`guest`), and authenticated (`member`) sessions need automatic scope factory execution, rollback on failed scope initialization, `RouteExitTracker`-aware outgoing teardown, pre-install platform deep-link buffering, and a tier-4 `onRootBack` fallback—matching `StateMachineSupervisor` and `ViewModelSupervisor` ergonomics.
- Decision: Add `RouterSupervisor<K>` and `SupervisedRouteScope` (unnamed and `.fromSignal`) in `dangular_router`, and extend `AppRouterDelegate` with `onRootBack`, `bufferPlatformRoutePaths`, `pendingRouteInformationPaths`, and the `onNewRoutePath` getter/setter with FIFO pre-install replay while retaining `SwitchingRouter`.
- Consequences: Feature apps gain full cold-start, multi-phase lifecycle supervision behind one `AppRouterDelegate` without breaking existing `SwitchingRouter` or `FpDiSessionRouterController` callers.

## [2026-12-24] decision | Rename AppRoute family and RouterModalRoute to NavigationRoute, ModalNavigationRoute, NavigationRouter, NavigationRouterDelegate, and NoTransitionRouterPage

- Context: `AppRoute` sounded like a root or app-global route and occupied the preferred `AppRoute` / `AppRouter` names in application code, `RouterModalRoute` duplicated `Router`/`Route` and broke hierarchy symmetry with `NavigationRoute`, and `NoTransitionAppPage` diverged from `RouterMaterialPage` and `RouterModalPage`.
- Decision: Rename `AppRoute` to `NavigationRoute`, `RouterModalRoute` to `ModalNavigationRoute`, `AppRouter` to `NavigationRouter`, `AppRouterDelegate` to `NavigationRouterDelegate`, and `NoTransitionAppPage` to `NoTransitionRouterPage` across packages, specs, and docs, while retaining `AppOverlaySchedulerRoute` in `dangular_overlay` for app-wide overlays.
- Consequences: Navigation routes align by role with `OverlayRoute` and `DialogOverlayRoute`, `NoTransitionRouterPage` aligns with sibling `Router*Page` types, and applications can define `AppRoute` without symbol collision.

## [2026-12-28] decision | Rename SwitchingRouter to RouterProxy and compose RouterProxy inside RouterSupervisor

- Context: `SwitchingRouter` and `RouterSupervisor` duplicated scope generation stamping, stale `PopRouterEvent.forPage` filtering, `DelegatableEvent` drop settlement, `activePageDecorator` forwarding, and `onSystemBack` chaining, while `SwitchingRouter` broke naming alignment with `RouterStateMachine`, `SessionRouterProxy`, and `RouterSupervisor`.
- Decision: Rename `SwitchingRouter` (`switching_router.dart`) to `RouterProxy` (`router_proxy.dart`) and refactor `RouterSupervisor<K>` to delegate routing plumbing to an internal `RouterProxy` instance.
- Consequences: The `Router*` family (`RouterStateMachine`, `RouterProxy`, `SessionRouterProxy`, `RouterSupervisor`) expresses ownership boundaries clearly, and `RouterProxy` becomes the single implementation of scope-isolated forwarding.

## [2026-12-28] decision | Remove Material/app-specific couplings from dangular_router and relocate SessionRouterProxy to dangular

- Context: `StrayModalRouteDetector` / `classifyPopupRoute` depended on private Flutter Material runtime-type string prefixes (`_DropdownRoute`, `_PopupMenuRoute`, `_SearchPageRoute`), `RouterMaterialPage` was the sole `package:flutter/material.dart` import in `dangular_router/lib/`, `RouterPageable.patternPathName` leaked an analytics string label alongside `CanonicalPath`/`PatternPath`, and `SessionRouterProxy` existed specifically for `FpDiSessionRouterController` in `dangular`.
- Decision: Remove `StrayModalRouteDetector`, `classifyPopupRoute`, `PopupRouteKind`, `RouterMaterialPage`, and `patternPathName` from `dangular_router`, and move `SessionRouterProxy` into `packages/dangular/lib/src/session/session_router_proxy.dart`.
- Consequences: `dangular_router/lib/` depends strictly on `package:flutter/widgets.dart` with zero Material or app-policy coupling, while `dangular` retains `SessionRouterProxy` alongside `FpDiSessionRouterController`.

## [2026-12-28] decision | Seal concrete router implementations and built-in RouterEvent subtypes

- Context: Concrete implementations (`NavigationRouterDelegate`, `PatternRouteParser`, `FpDiSessionRouterController`) and built-in `RouterEvent` subtypes were open `class` types without safe subclassing hooks, allowing subclasses to bypass `pageDecorator` caching or distort `runtimeType`-keyed queue policies.
- Decision: Mark `NavigationRouterDelegate` (unifying decoration on `pageDecorator`), `PatternRouteParser`, `FpDiSessionRouterController`, and built-in `RouterEvent` subtypes as `final class`, and unwrap `DelegatableEvent` inside `RouterProxy._translateEvent`.
- Consequences: Custom router events extend `RouterEvent` or compose built-ins via `DelegatableEvent` cleanly while preserving queue policy and page-cache invariants.

## [2026-12-30] decision | Replace dual _queue in RouterStateMachine with commandLane hooks

- Context: `RouterStateMachine` maintained a hand-rolled `scheduleEvent` FIFO `_queue` alongside `commandLane`, allowing `runPlan(onLane(commandLane))` to overtake queued events and leaving `CancelGuardedRouterEvent` unmonitored while waiting on `commandLane`.
- Decision: Remove `_queue`, `_drain`, `_QueueEntry`, and the `scheduleEvent` override in `RouterStateMachine`, and override `eventCancelToken` and `laneQueueBehavior` to run built-in events, `extraCommands`, `onPlan`, and `runPlan` through one `commandLane`.
- Consequences: Dual-queue overtaking and queued cancellation gaps are eliminated, ~193 lines of queue boilerplate are removed, and dropped router events settle with `UnstartedEventReason.policyDropped` while cancelled guarded events settle with `UnstartedEventReason.cancelled`.
- References: [Router spec](spec.md), [Coordination spec](../../state_machine/coordination/spec.md).
