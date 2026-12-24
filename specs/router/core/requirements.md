---
type: requirement
title: "Router — Requirements"
description: "Requirements for dangular_router: event-queued state-machine RouterDelegate, Parse -> Resolve -> Apply pipeline, session detach, exit tracking, and stray modal detection."
tags: [router, navigation, flutter]
id_prefix: "NV-RTR"
---

# Router — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

URL-centric Flutter routers struggle with concurrent cold-start triggers
(authentication restore, push notifications, deep links, forced updates),
stale navigation callbacks from expired user sessions, duplicate route pushes,
untracked `showDialog` modal routes colliding with the navigation stack, and
boilerplate scattered across string paths and parser switch tables.

The suite needs a deterministic, event-queued router built on `fp_path` and
`dangular_state_machine` that serializes every stack mutation, separates URL
parsing from entry-type redirect/fallback policy, preserves `Page` identity via
deterministic caching, isolates session-bound navigation via instant detach and
unmount tracking, detects stray modal routes, and keeps overlay types completely
out of the router package.

## Scope

- Typed route definitions (`RouteDefinition`, `NavigationRoute`) bound to `fp_path`
  `PatternPath` and `CanonicalPath`, with deterministic page keys and caching.
- Event-queued `RouterStateMachine` supporting `sequential`, `restartable`, and
  `droppable` scheduling policies and awaitable `CompletableEvent` completion
  across push, pop, popUntil, replaceTop, and setStack mutations.
- Clean three-stage `Parse -> Resolve -> Apply` pipeline separating URL parsing
  (`RouteParser`) from synchronous entry-type policy (`RouteResolver`:
  `Proceed`, `Redirect`, `Rejected`).
- `NavigationRouterDelegate` (`RouterDelegate`) with deferred notification, page
  caching, one-shot `setInitialRoutePath` replay guard, and optional Web
  `RouteInformationParser` opt-in adapter.
- Generic `SystemBackHandleable` pre-handler slot (`Future<bool> Function()?`)
  with zero overlay imports.
- Session safety primitives: `SessionRouterProxy` (instant `detach()` rejecting
  stale session events) and `RouteExitTracker` (bounded wait for session page
  unmount before scope teardown).
- `SwitchingRouter` (`RoutePageDecoratorHost`) delegating to independent
  per-scope `RouterStateMachine` instances while isolating `Page` cache keys,
  per-route decorators, `SystemBackHandleable` chains, and algebraic value
  switching (`RouteScope`, `RouteScopeGraph`, `StateMachinePlanKeySource`, and
  `SwitchingRouter.fromSignal`).
- `StrayModalRouteDetector` (`NavigatorObserver`) flagging unauthorized raw
  `showDialog` / `showModalBottomSheet` modal routes pushed directly onto the
  page `Navigator`.

## Out of Scope

- App-global modal stacks, persistent overlays, and cross-subsystem overlay
  scheduling (owned by [overlay requirements](../overlay/requirements.md)).
- App-specific auth/update/deep-link product policies or analytics SDKs.
- Dependency on `dangular_overlay`, `dangular_view_model`, or `go_router`.

## User Stories

- <a id="r-us-nv-rtr-001"></a>**R-US-NV-RTR-001** — As a Flutter architect, I want every route stack mutation ordered through a deterministic event queue backed by typed `fp_path` routes, so that concurrent auth, deep-link, and tap events never interleave into broken stacks.
- <a id="r-us-nv-rtr-002"></a>**R-US-NV-RTR-002** — As an app maintainer, I want URL parsing cleanly separated from entry-type redirect/fallback policy and legacy alias handling, so that push notifications, deep links, and internal links can apply distinct policies without duplicating parsers.
- <a id="r-us-nv-rtr-003"></a>**R-US-NV-RTR-003** — As an engineer managing login/logout lifecycles, I want session-bound router handles that immediately reject stale events on detach and wait for session routes to unmount, so that logout never crashes mounted session screens or lets old session taps move new screens.

## Use Cases

- <a id="r-uc-nv-rtr-001"></a>**R-UC-NV-RTR-001** — Serialize stack mutations and enforce stack invariants
  - Actor: view, command, or external entry source
  - Trigger: dispatching push, pop, popUntil, replaceTop, or setStack router events
  - Preconditions: router initialized
  - Main flow: Every router event **MUST** pass through the router's `scheduleEvent` queue (supporting `sequential`, `restartable`, and `droppable`). `scheduleEvent` **MUST** resolve the queue policy type of a `DelegatableEvent` from its unwrapped event runtime type. `RouterEvent` **MUST** remain open (`abstract class`, not `sealed`) so external applications can declare custom top-level router events handled via `extraCommands`, and `RouterStateMachine` **MUST** permit plain `class` subclassing. `setStack` **MUST** reject an empty route list. `pop` **MUST** keep at least one route on the stack. `push` **MUST** suppress duplicate pushes when the top route already matches the same `CanonicalPath` (unless explicitly forced). Every `addCompletable` event **MUST** settle cleanly whether executed, dropped, or superseded.
  - Alternative flows: A disposed router **MUST** reject or settle pending completers without mutating the stack.
  - Postcondition: The route stack is never empty and async commands cannot interleave stack mutations.

- <a id="r-uc-nv-rtr-002"></a>**R-UC-NV-RTR-002** — Execute `Parse -> Resolve -> Apply` and guard platform initial routes
  - Actor: router delegate or deep-link handler
  - Trigger: receiving an inbound URL string or platform route callback
  - Preconditions: `RouteDefinition` table and `RouteResolver` configured
  - Main flow: `RouteParser.parseResult(uri)` **MUST** return a sealed `RouteParseSuccess` or `RouteParseFailure` without embedding UX fallbacks. `PatternRouteParser` **MAY** notify an `onAliasMatched` callback when a URL matches a pattern alias. `RouteResolver.resolve(parseResult, entryType:, mutationType:)` **MUST** synchronously return `RouteResolveProceed`, `RouteResolveRedirect`, or `RouteResolveRejected`. `NavigationRouterDelegate.setInitialRoutePath` **MUST** accept non-root initial platform routes (including root `/` URLs that carry query parameters) at most once per delegate lifecycle so Flutter `Router.restoreState` rebuilds cannot replay stale initial paths. `NavigationRouterDelegate.setRestoredRoutePath` **MUST** forward restored non-root or query-bearing paths to `setNewRoutePath`.
  - Alternative flows: Callers **MAY** opt into bidirectional web URL reporting via `currentConfiguration` and a pass-through `RouteInformationParser`.
  - Postcondition: Parse, policy, and stack mutation remain cleanly decoupled and resilient to platform replay.

- <a id="r-uc-nv-rtr-003"></a>**R-UC-NV-RTR-003** — Preserve page cache identity and handle system back generically
  - Actor: Flutter `Navigator` and platform back button
  - Trigger: stack rebuild or `popRoute()`
  - Preconditions: `NavigationRouterDelegate` mounted inside `MaterialApp.router`
  - Main flow: `NavigationRouterDelegate` **MUST** cache built `Page` instances by deterministic `RouterState.pageIdentityAt(index)` (`IdentityKey` combining `scopePrefix(scopeGeneration)`, `route.key`, stack `index`, and `route.path.identityKey`) keys projected via `toLocalKey()`, decorate new pages through `decoratePage` (or `pageDecorator`), and evict stale entries when popped so surviving pages keep their widget state. `RouterPageable` (`RouterMaterialPage`, `NoTransitionRouterPage` with `withChild`) **MUST** expose typed route metadata on built pages. On `popRoute()`, the delegate **MUST** invoke the generic `onSystemBack` handler first, then call `Navigator.maybePop()` when `NavigationNotification` indicates a `PopScope` or route handler, then pop the router stack if `canPop`, and otherwise return `false`.
  - Alternative flows: Replacing a route at the same index with a different identity key **MUST** produce a new `Page` key so the screen remounts cleanly.
  - Postcondition: System back integrates cleanly with external subsystems without importing overlay types.

- <a id="r-uc-nv-rtr-004"></a>**R-UC-NV-RTR-004** — Isolate session navigation, track unmount, and detect stray modals
  - Actor: session lifecycle coordinator or Navigator observer
  - Trigger: session logout/expiry or raw modal push on the page `Navigator`
  - Preconditions: `SessionRouterProxy`, `RouteExitTracker`, and `StrayModalRouteDetector` installed
  - Main flow: Calling `SessionRouterProxy.detach()` **MUST** synchronously reject all subsequent navigation calls through that session handle without waiting for the global router queue. `RouteExitTracker.waitForExit(predicate, timeout:)` **MUST** complete as soon as all matching tracked pages unmount or when the bounded timeout expires (supporting background frames). `StrayModalRouteDetector` **MUST** classify pushed `PopupRoute` instances via `classifyPopupRoute` and invoke its violation callback (or assert in debug mode) only for stray popups, exempting `RouterModalPage` and Flutter Material internal popups. `RouterModalPage` **MAY** take a `builder` directly, and `ModalNavigationRoute` **MUST** wrap it as a declarative modal route. `RouterNavigatorObserver`, `RouteTransition`, and bounded `RouterHistoryStore` **MUST** provide typed transition streams and stack history snapshots and release resources on `dispose()`.
  - Alternative flows: Router-owned modal pages marked with the router modal contract **MUST NOT** trigger `StrayModalRouteDetector`.
  - Postcondition: Expired sessions cannot mutate future routes, scope teardown waits safely for unmounts, and raw `showDialog` bypasses are caught immediately.

- <a id="r-uc-nv-rtr-005"></a>**R-UC-NV-RTR-005** — Switch independent per-scope routers behind a stable NavigationRouter host
  - Actor: session supervisor or scope coordinator
  - Trigger: calling `switchRouter` on `SwitchingRouter` when entering or leaving a scoped lifecycle
  - Preconditions: outgoing and incoming `NavigationRouter` instances managed independently (for example, by `fp_di`)
  - Main flow: `SwitchingRouter` **MUST** implement `NavigationRouter`, `SystemBackHandleable`, and `RoutePageDecoratorHost` over an active delegate `NavigationRouter` without modifying `RouterStateMachine` registration rules. Calling `switchRouter(nextRouter, scopeId:, pageDecorator:)` **MUST** detach the previous active-state listener synchronously, increment monotonic `scopeGeneration`, install `nextRouter`, attach the new active-state listener, install `pageDecorator`, and emit `nextRouter`'s current stack under the new `scopeId` and `scopeGeneration`. `SwitchingRouter` **MUST** suppress emissions from any previously detached router, translate generation-prefixed `PopRouterEvent.forPage` removals to the active router while dropping removals from expired generations, and chain global `onSystemBack` before the active router's `onSystemBack`.
  - Alternative flows: Activating a disposed router or switching a disposed `SwitchingRouter` **MUST** throw a `StateError`. Disposing `SwitchingRouter` **MUST** release references cleanly and optionally dispose the active router only when `disposeActiveOnDispose` is `true`.
  - Postcondition: `NavigationRouterDelegate`, overlays, and history stores observe one stable `NavigationRouter` while independent scoped routers isolate parsers, resolvers, commands, and disposal.

- <a id="r-uc-nv-rtr-006"></a>**R-UC-NV-RTR-006** — Compose algebraic route-scope graphs and declarative signal-driven switching
  - Actor: application state coordinator
  - Trigger: declaring a `RouteScopeGraph<K>`, transitioning via `StateMachinePlanKeySource<K>`, or attaching `SwitchingRouter.fromSignal`
  - Preconditions: finite route-scope keys `K` and immutable `RouteScope` targets
  - Main flow: `RouteScope` **MUST** bundle `router`, optional `id`, and optional `pageDecorator` as a single equality-comparable product value. `RouteScopeGraph<K>` **MUST** validate at construction that `initial` is declared, every transition target is declared, and every node is reachable from `initial`, while exposing algebraic `union`, `restrict`, `product`, `reachableNodes`, `terminalNodes`, and `toMermaid()`. `StateMachinePlanKeySource<K>` **MUST** enforce `plan.canTransition` on transitions and expose a read-only `Signal<K>`. `SwitchingRouter.fromSignal(Signal<RouteScope>)` **MUST** deduplicate equal scopes, reject imperative `switchRouter` calls with a `StateError`, detach its signal listener on `dispose()`, and switch once per `SignalBatch` commit.
  - Alternative flows: Declaring an unreachable node or dangling target in `RouteScopeGraph`, transitioning to an illegal key in `StateMachinePlanKeySource`, or calling `switchRouter` on a signal-driven `SwitchingRouter` **MUST** throw a `StateError`.
  - Postcondition: Route topology legality and scope switching derive deterministically from pure algebraic values without stale leaks or torn transitions.

- <a id="r-uc-nv-rtr-007"></a>**R-UC-NV-RTR-007** — Supervise phase-owned routers and cold-start delegate routing
  - Actor: application bootstrapper or phase coordinator
  - Trigger: calling `init()`, `transitionTo()`, `tryTransitionTo()`, `reboot()`, or receiving platform routes/back events before routes install
  - Preconditions: a `SupervisorPlan<K>`, a `SupervisedRouterFactory<K>`, and a non-empty `initialRoutes` list
  - Main flow: `RouterSupervisor<K>` **MUST** expose one `NavigationRouter`, `LifecycleManageable`, `SystemBackHandleable`, and `RoutePageDecoratorHost` endpoint to `NavigationRouterDelegate`. It **MUST** serialize lifecycle operations, enforce `SupervisorPlan<K>` transitions, auto-initialize `LifecycleManageable` routers, stamp `scopeId` and monotonic `scopeGeneration`, drop stale `PopRouterEvent.forPage` events, and cancel superseded async factories via `CancelToken`. When `RouteExitTracker` is provided, teardown **MUST** wait for outgoing-generation pages before disposing the outgoing router (when `disposeRouter` is `true`) and invoking `onDispose(exitTimedOut:)`. `NavigationRouterDelegate` **MUST** invoke `onRootBack` as a tier-4 back fallback and buffer platform routes in `pendingRouteInformationPaths` until `onNewRoutePath` is installed when `bufferPlatformRoutePaths` is `true`.
  - Alternative flows: A failing incoming factory or `router.init()` **MUST** roll back the incoming scope and keep the active previous scope intact. Calling `transitionTo()` or `reboot()` before `init()` or after `dispose()` **MUST** throw a `StateError`.
  - Postcondition: Multi-phase apps keep one mounted `Navigator` while cleanly isolating resources, back handling, and cold-start URLs across phases.

## Verification

- <a id="v-t-nv-rtr-001"></a>**V-T-NV-RTR-001** `[test]` Given `RouterStateMachine` with `sequential`, `restartable`, and `droppable` events, when push/pop/popUntil/replaceTop/setStack events arrive concurrently or with invalid empty stacks, then ordering holds, empty stacks are rejected, duplicate top pushes are dropped, and every `addCompletable` future settles cleanly. Covers: R-US-NV-RTR-001, R-UC-NV-RTR-001.
- <a id="v-t-nv-rtr-002"></a>**V-T-NV-RTR-002** `[test]` Given `RouteParser`, `RouteResolver`, and `NavigationRouterDelegate`, when valid URLs, legacy aliases, unknown URLs under distinct entry types, and repeated `setInitialRoutePath` calls run, then `Parse -> Resolve -> Apply` applies proceed/redirect/rejected accurately and stale initial-route replays are ignored. Covers: R-US-NV-RTR-002, R-UC-NV-RTR-002.
- <a id="v-t-nv-rtr-003"></a>**V-T-NV-RTR-003** `[test]` Given `NavigationRouterDelegate` inside `MaterialApp.router` with a `SystemBackHandleable` handler, when pages push/pop/replace and `popRoute()` fires, then surviving pages preserve state via page cache, identity swaps remount cleanly, and system back follows `onSystemBack -> stack pop -> false`. Covers: R-US-NV-RTR-001, R-UC-NV-RTR-003.
- <a id="v-t-nv-rtr-004"></a>**V-T-NV-RTR-004** `[test]` Given `SessionRouterProxy`, `RouteExitTracker`, and `StrayModalRouteDetector`, when a session detaches, session pages unmount (or hit timeout), and a raw `showDialog` vs. router-owned modal page pushes, then detached calls are rejected immediately, exit wait completes on unmount or timeout, and stray modals trigger the detector while allowed router modals do not. Covers: R-US-NV-RTR-003, R-UC-NV-RTR-004.
- <a id="v-t-nv-rtr-005"></a>**V-T-NV-RTR-005** `[test]` Given an external plain `class` subclass of `RouterEvent` and a plain `class` subclass of `RouterStateMachine`, when dispatched through `extraCommands`, then the custom event executes in the router FIFO queue and settles `addCompletable` cleanly without requiring `base` or `final` modifiers. Covers: R-US-NV-RTR-001, R-UC-NV-RTR-001.
- <a id="v-t-nv-rtr-006"></a>**V-T-NV-RTR-006** `[test]` Given `NavigationRouterDelegate` with `decoratePage`, `onTransition`, `PopScope`, `RouterMaterialPage`, `NoTransitionRouterPage`, `ModalNavigationRoute`, `StrayModalRouteDetector` (`classifyPopupRoute`), `RouterNavigatorObserver`, `RouterHistoryStore`, `DelegatableEvent` wrappers, alias callbacks, and root-query initial routes, when exercised across unit and widget scenarios, then all 3-tier back checks, page decorations, popup exemptions, metadata streams, history ring eviction, and unwrapping rules pass without leaks. Covers: R-US-NV-RTR-001, R-US-NV-RTR-002, R-US-NV-RTR-003.
- <a id="v-t-nv-rtr-007"></a>**V-T-NV-RTR-007** `[test]` Given `SwitchingRouter` and `FpDiSessionRouterController` switching between independent guest and `fp_di`-owned session `RouterStateMachine` instances with `ScopeBoundary` decorators, when scopes switch, async commands cancel on `Scope.dispose()`, stale `PopRouterEvent.forPage` calls arrive, or churn loops run, then `scopeGeneration` isolates pages, stale emissions/pops drop safely, zero `notGced` leaks occur, and temporal properties hold. Covers: R-US-NV-RTR-003, R-UC-NV-RTR-005.
- <a id="v-t-nv-rtr-008"></a>**V-T-NV-RTR-008** `[test]` Given `RouteScope`, `RouteScopeGraph`, `StateMachinePlanKeySource`, and `SwitchingRouter.fromSignal`, when graph validation, `union` semilattice laws, `restrict`, `product`, key-source transitions, nested signals, `SignalBatch.run`, `ModelChecker` graph bridges, and 7-probe churn run, then all algebraic laws, batch single-switch guarantees, temporal properties, and `notGced == 0` pass cleanly. Covers: R-US-NV-RTR-003, R-UC-NV-RTR-006.
- <a id="v-t-nv-rtr-009"></a>**V-T-NV-RTR-009** `[test]` Given `RouterSupervisor`, `SupervisedRouteScope`, `StateMachinePlanKeySource`, and `NavigationRouterDelegate` with `onRootBack` and `bufferPlatformRoutePaths`, when phase transitions, rollbacks, exit waits, 4-tier back presses, FIFO URL flushes, `TemporalGenerator` runs, and 7-probe churn execute, then all transitions, isolation rules, and `notGced == 0` pass cleanly. Covers: R-US-NV-RTR-003, R-UC-NV-RTR-007.
- <a id="v-l-nv-rtr-001"></a>**V-L-NV-RTR-001** `[lint]` Given `packages/dangular_router`, when boundary checks and `dart analyze` run, then `dangular_router` has zero `dangular_overlay` or cross-package `src/` imports and passes analysis cleanly. Covers: R-US-NV-RTR-001.
