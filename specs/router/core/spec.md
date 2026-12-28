---
type: spec
title: "Router — Spec"
description: "Design of dangular_router: queued RouterStateMachine, NavigationRouterDelegate with page cache, Parse -> Resolve -> Apply, session proxy, exit tracker, and stray modal detector."
tags: [router, navigation, flutter]
---

# Router — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_router` is a Flutter navigation library built directly on `fp_path`
and `dangular_state_machine` (zero dependency on `dangular_overlay` or
`dangular_view_model`). It models the route stack as a queued state machine
(`RouterStateMachine`) paired with a dumb `NavigationRouterDelegate` (`RouterDelegate`
with deterministic `Page` caching), a single-object `RouteDefinition` registry
driving `Parse -> Resolve -> Apply`, a generic `SystemBackHandleable` slot,
`SessionRouterProxy`, `RouteExitTracker`, and `StrayModalRouteDetector`.

This design fulfills [the router requirements](requirements.md) and records
durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Flutter application isolate**.

```mermaid
flowchart LR
  subgraph rtr[dangular_router - Flutter, Free of dangular_overlay]
    defs[RouteDefinition & NavigationRoute]
    pipeline[RouteParser -> RouteResolver -> Apply]
    sm[RouterStateMachine - Queued scheduleEvent]
    delegate[NavigationRouterDelegate - Page Cache & Navigator]
    safety[SessionRouterProxy, RouteExitTracker, StrayModalRouteDetector]
    defs --> pipeline
    pipeline --> sm
    sm --> delegate
    safety --> sm
    safety --> delegate
  end
  path[fp_path]
  core[dangular_state_machine]
  rtr -->|public API| path
  rtr -->|public API| core
```

## Building Blocks

### 1. Unified `RouteDefinition<P>` & `NavigationRoute` (`lib/src/route/`)

- Simplifies route declaration into one value (`RouteDefinition<P>`) instead of
  separate Spec + Factory + path-list boilerplate:
  - `final PatternPath<P> pattern;`
  - `final String name;`
  - `final List<NavigationRoute> Function(CanonicalPath<P> path) builder;`
  - `List<NavigationRoute>? buildIfMatched(CanonicalPath<Object?> path)`
- `abstract class NavigationRoute`:
  - `PatternPath<Object?> get patternPath;`
  - `CanonicalPath<Object?> get path;`
  - `String get key;` (deterministic identity key for `Page` cache & remount)
  - `Page<dynamic> buildPage(LocalKey pageKey);`
- `abstract interface class RouterPageable`: exposes read-only page metadata
  (`path`, `patternPath`, `patternPathName`) for observers.
- `class RouterMaterialPage<T> extends MaterialPage<T> implements RouterPageable`
  and `class NoTransitionRouterPage<T> extends Page<T> implements RouterPageable`:
  provide `withChild(Widget child)` copy helpers for `decoratePage` hooks.
- `class RouterModalPage<T> extends Page<T>` (supports optional `builder`,
  `barrierDismissible`, and `barrierColor` via `RawDialogRoute`, or custom
  `createRoute`) and `abstract class ModalNavigationRoute<T> extends NavigationRoute`.

### 2. Queued `RouterStateMachine` (`lib/src/router/`)

- `final class RouterState`: immutable `{List<NavigationRoute> stack, String? scopeId, int scopeGeneration}` with getters
  `currentRoute`, `currentPath`, `currentPatternPath`, `canPop`, `length`, and helpers `pageIdentityAt(int)` and `withScope(...)`.
- `abstract class RouterEvent`: open base event class (`PushRouterEvent` with
  optional `allowDuplicate`, `PopRouterEvent`, `PopUntilRouterEvent`,
  `ReplaceTopRouterEvent`, `SetStackRouterEvent`, `ResolveRawPathRouterEvent`)
  so external applications can define top-level custom `RouterEvent` subtypes
  handled by `extraCommands`.
- `enum RouterQueuePolicy { sequential, restartable, droppable }` per event
  (default `sequential`).
- `class RouterStateMachine extends CommandStateMachine<RouterState, RouterEvent> implements NavigationRouter, SystemBackHandleable`:
  - Overrides `scheduleEvent` with a single FIFO command queue supporting
    `sequential`, `restartable` (dropping queued same-type pending work), and
    `droppable` (dropping incoming event if same type is active or queued),
    resolving `DelegatableEvent` wrappers to the unwrapped event runtime type.
  - Guarantees every scheduled `CompletableEvent` settles on completion, error,
    drop, or machine disposal.
  - Enforces invariants: `SetStackRouterEvent.routes` non-empty, `PopRouterEvent`
    leaves `stack.length >= 1`, `PushRouterEvent` suppresses duplicate top
    `CanonicalPath` unless `allowDuplicate: true`.

### 3. `Parse -> Resolve -> Apply` (`lib/src/parser/`, `lib/src/resolver/`)

- `abstract interface class RouteParser` (`PatternRouteParser` default
  implementation with optional `onAliasMatched` legacy-alias hook):
  - `RouteParseResult parseResult(Uri uri);`

- `sealed class RouteParseResult`:
  - `RouteParseSuccess(CanonicalPath<Object?> path, List<NavigationRoute> routes)`
  - `RouteParseFailure(Uri uri, RouteParseFailureReason reason)`
- `enum RouteStackMutationType { none, push, pop, popUntil, setStack, replaceTop }`
- `sealed class RouteResolveResult`:
  - `RouteResolveProceed(List<NavigationRoute> routes, RouteStackMutationType mutationType)`
  - `RouteResolveRedirect(List<NavigationRoute> routes, RouteStackMutationType mutationType)`
  - `RouteResolveRejected(String reason)`
- `abstract interface class RouteResolver<Entry>`:
  - Synchronous `RouteResolveResult resolve(RouteParseResult parseResult, {required Entry entryType, required RouteStackMutationType mutationType});`

### 4. `NavigationRouterDelegate` & Opt-In Web Sync (`lib/src/delegate/`)

- Implements `RouterDelegate<String>` with `ChangeNotifier`, listening to
  `NavigationRouter.state` and deferring `notifyListeners()` via microtask if
  triggered mid-build.
- Page cache: `cacheKey = '${route.key}#$index#${route.path}'`; runs
  `decoratePage(route, page)` (or `pageDecorator`) on page creation and evicts
  stale keys on rebuild.
- `setInitialRoutePath`: accepts non-root initial paths and root `/` paths with
  query parameters at most once per delegate lifecycle; `setRestoredRoutePath`
  forwards restored non-root or query-bearing paths.
- `popRoute()`: awaits `onSystemBack?.call()` first, then calls
  `Navigator.maybePop()` when `NavigationNotification.canHandlePop` is true
  (`PopScope` or nested routes), then dispatches `PopRouterEvent` if `canPop`,
  or returns `false`.
- Optional `onTransition` callback emits `RouteTransition` snapshots on
  Navigator push, pop, remove, and replace callbacks.
- Opt-in Web adapter: `PassThroughRouteInformationParser` (`RouteInformationParser<String>`)
  and `enableWebUrlSync` flag exposing `currentConfiguration` as `currentPath.toString()`.

### 5. Session Safety & Stray Modal Detection (`lib/src/router/`, `lib/src/delegate/`)

- `final class SessionRouterProxy implements NavigationRouter`: wraps an underlying
  `NavigationRouter` during a session lifetime. On `detach()`, it detaches its lazy
  state-mirror listener synchronously, freezes `state`, releases the underlying
  `NavigationRouter`, and ignores subsequent dispatches.
- `final class RouteExitTracker extends NavigatorObserver`: tracks active
  `Route` entries and exposes `Future<bool> waitForExit(bool Function(Route<dynamic>) matcher, {Duration timeout = const Duration(milliseconds: 1500)})`
  plus `dispose()`. `waitForExit` resolves `true` immediately when no matching
  routes remain mounted or `false` on `timeout` or `dispose()`.
- `enum PopupRouteKind { routerModalPage, materialInternal, stray }`,
  `classifyPopupRoute`, and `defaultMaterialInternalPopupPrefixes` classify
  `PopupRoute` pushes on the `Navigator`.
- `final class StrayModalRouteDetector extends NavigatorObserver`: inspects
  `didPush`; when `classifyPopupRoute` returns `PopupRouteKind.stray`, invokes
  `onStrayModalDetected(route)` (and asserts in debug mode by default).
- `class RouterNavigatorObserver extends NavigatorObserver`: exposes
  `pageableOf`, `latest`, a lazy broadcast `transitions` stream of
  `NavigatorTransitionRecord`, and idempotent `dispose()`.
- `final class RouterHistoryStore`: records deduplicated `RouterHistoryEntry`
  snapshots in a bounded `StateEmitter`-backed ring buffer (`maxEntries`,
  `matchingPattern`, `clear()`, and idempotent `dispose()`).

### 6. Supervisor-Switched `SwitchingRouter` & `RoutePageDecoratorHost` (`lib/src/router/`)

- `typedef RoutePageDecorator = Page<dynamic> Function(NavigationRoute route, Page<dynamic> page);`
- `abstract interface class RoutePageDecoratorHost`: capability interface checked by
  `NavigationRouterDelegate` to apply `activePageDecorator` before `decoratePage`.
- `final class SwitchingRouter implements NavigationRouter, SystemBackHandleable, RoutePageDecoratorHost`:
  - Wraps an active `NavigationRouter` behind a single stable `state` stream,
    `currentState`, `Navigator`, `RouterHistoryStore`, and `SystemBackHandleable`
    endpoint so application scopes (for example `GuestRouter` and
    `fp_di`-managed `SessionRouter`) run as independent `RouterStateMachine`
    instances with their own parsers, resolvers, and custom commands.
  - `switchRouter(NavigationRouter nextRouter, {String? scopeId, RoutePageDecorator? pageDecorator})`
    detaches the outgoing listener, increments `scopeGeneration`, swaps
    `activeRouter` / `activeScopeId` / `activePageDecorator`, attaches to
    `nextRouter.state`, and emits `nextRouter.currentState` tagged with
    `scopeId` and `scopeGeneration`.
  - Drops late emissions from any detached router, translates current-generation
    `PopRouterEvent.forPage(IdentityKey)` removals prefixed by
    `RouterState.scopePrefix(generation)` (`hasPrefix`/`stripPrefix`) to the
    active router while dropping removals from expired generations, and chains
    global `onSystemBack` ahead of the active router's `onSystemBack`.
  - Releases retained closures and listeners on `dispose()` without owning
    scope lifecycles unless `disposeActiveOnDispose: true` is configured.
  - Declarative mode `SwitchingRouter.fromSignal(Signal<RouteScope>, {bool disposeActiveOnDispose = false})`
    tracks a reactive `Signal<RouteScope>` (`switchLatest` / monad `join`
    semantics), skips equal-scope updates without incrementing
    `scopeGeneration`, detaches the signal listener on `dispose()`, and rejects
    imperative `switchRouter` calls with a `StateError`.
- `final class RouteScope`: immutable equality-comparable product
  `{NavigationRouter router, String? id, RoutePageDecorator? pageDecorator}`.
- `typedef RouteScopeGraph<K> = SupervisorPlan<K>`: statically validated
  directed transition graph (`initial`, `Map<K, Set<K>> transitions`) from
  `dangular_state_machine` rejecting missing `initial` (`ArgumentError`) and
  dangling targets or unreachable nodes (`StateError`) at construction; exposes
  `nodes`, `targetsOf`, `canTransition`, `reachableNodes`, `terminalNodes`,
  `toMermaid()`, plus combinators `union`, `restrict`, and `product`.
- `StateMachinePlanKeySource<K>` (from `dangular_state_machine`): mutable key
  source enforcing `SupervisorPlan<K>` (`RouteScopeGraph<K>`) legality on
  `transitionTo` / `tryTransitionTo` and exposing a read-only
  `Signal<K> get keySignal`.

### 7. Phase-Supervised Navigation (`RouterSupervisor` & `SupervisedRouteScope`)

- `final class SupervisedRouteScope`: packages a `NavigationRouter`, optional `scopeId`,
  optional `pageDecorator`, `disposeRouter` ownership flag (`true` by default),
  and an optional `SupervisedRouteScopeDisposer? onDispose` callback invoked with
  `{required bool exitTimedOut}`.
- `final class RouterSupervisor<K> implements NavigationRouter, LifecycleManageable, SystemBackHandleable, RoutePageDecoratorHost`:
  - Mirrors `StateMachineSupervisor` and `ViewModelSupervisor` for phase-scoped
    navigation, accepting either imperative transitions (`RouterSupervisor(...)`)
    or a reactive `Signal<K>` (`RouterSupervisor.fromSignal(...)`).
  - Requires a non-empty `initialRoutes` placeholder before `init()`, serializes
    `init`, `transitionTo`, `tryTransitionTo`, `reboot`, and `resync` (for
    `fromSignal` divergence recovery) operations through an async queue, and
    initializes any uninitialized `LifecycleManageable` router.
  - Commits the incoming scope atomically under the next `scopeGeneration`,
    cancels superseded async factories with `SupersededCancelReason`, rolls back
    failed incoming scopes without disturbing an active previous scope, waits for
    outgoing-generation routes via an optional `RouteExitTracker`, disposes the
    outgoing router (when `disposeRouter` is `true`), and runs `onDispose`.
  - Translates active-generation `PopRouterEvent.forPage(IdentityKey)` pops
    scoped by `RouterState.pageIdentityPrefix` (`stripPrefix`, preserving nested
    switching prefixes), drops expired-generation pops, settles dropped
    `CompletableEvent`s (including `DelegatableEvent`-wrapped events across
    `RouterSupervisor`, `SwitchingRouter`, and `SessionRouterProxy`), and chains
    global `onSystemBack` ahead of the active router's `onSystemBack`.
- `abstract final class RouterPlanSteps` (`lib/src/coordination/router_plan_steps.dart`):
  - Stateless vertical `CommandPlan` adapter (`push`, `pop`, `popUntil`,
    `replaceTop`, `setStack`) resolving an explicit `NavigationRouter` or
    `context.capability<NavigationRouter>()` and awaiting route settlement.
- `NavigationRouterDelegate` root-back & cold-start hooks:
  - `onRootBack`: tier-4 back callback invoked in `popRoute()` when tiers 1-3
    (`onSystemBack`, `PopScope` / `maybePop`, and `RouterState.canPop`) do not
    consume the back press.
  - `bufferPlatformRoutePaths` + `onNewRoutePath` + `pendingRouteInformationPaths`:
    when `bufferPlatformRoutePaths` is `true` and `onNewRoutePath` is `null`,
    `setNewRoutePath` records incoming configurations in FIFO order and replays
    them immediately once `onNewRoutePath` is installed.

## Algebraic Invariants

- **Non-empty stack quotient:** Every valid `RouterState` satisfies `stack.length >= 1`; `PopRouterEvent` clamps at length 1 and `PushRouterEvent` deduplicates consecutive equal `CanonicalPath` tops unless `allowDuplicate` is `true`.
- **Sum-type pipeline (`Parse -> Resolve -> Apply`):** `RouteParser` and `RouteResolver` form pure total transitions into closed `RouteParseResult` and `RouteResolveResult` sums before `RouterStateMachine` mutates stack state.
- **Monotone authority revocation (`SessionRouterProxy`):** Transitions monotonically from `Active -> Detached`; once detached, future mutations settle as no-ops without mutating the underlying `NavigationRouter`.
- **Queue policy distinction (`RouterQueuePolicy.restartable`):** Unlike `EventPolicy.restartable` (which cancels active runs), `RouterQueuePolicy.restartable` drops only pending queued events of the same `runtimeType` while letting an active `_active` step finish.
- **Route scope graph join-semilattice (`RouteScopeGraph.union`):** For graphs sharing `initial`, `union` satisfies idempotence (`g.union(g) == g`), commutativity (`g1.union(g2) == g2.union(g1)`), and associativity; `product` preserves axis transition legality and reachability from `(g1.initial, g2.initial)`.
- **Declarative switching (`SwitchingRouter.fromSignal`):** Satisfies identity under `ConstantSignal`, idempotent scope deduplication, `switchLatest` stale-router isolation, glitch-free single `scopeGeneration` increment per `SignalBatch.run`, and associative nesting.

## Runtime Behavior

### Queued Mutation, System Back & Session Detach Flow

```mermaid
sequenceDiagram
  participant Caller
  participant Proxy as SessionRouterProxy
  participant SM as RouterStateMachine (Queue)
  participant Del as NavigationRouterDelegate
  participant Back as SystemBackHandleable

  Caller->>Proxy: pushRoute(route)
  alt session detached
    Proxy-->>Caller: rejected immediately (no mutation)
  else session active
    Proxy->>SM: addCompletable(PushRouterEvent)
    SM->>SM: enqueue under RouterQueuePolicy
    SM->>SM: execute PushRouterCommand (dedup top path)
    SM->>Del: state cell emits updated RouterState
    Del->>Del: rebuild Navigator pages with Page cache
    SM-->>Caller: complete future
  end

  Note over Del,Back: Android/System Back
  Del->>Back: onSystemBack()
  alt handled by pre-handler (e.g., overlay modal)
    Back-->>Del: true (consumed)
  else fall through
    Back-->>Del: false
    Del->>SM: PopRouterEvent (if canPop)
  end
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-nv-rtr-001"></a>V-T-NV-RTR-001 — `[test]` Queued router state machine and stack invariants

- **Layer:** unit / widget (`flutter test`)
- **Target:** `RouterStateMachine`, `PushRouterEvent`, `PopRouterEvent`, `PopUntilRouterEvent`, `ReplaceTopRouterEvent`, `SetStackRouterEvent`
- **Files:** `packages/dangular_router/test/router_state_machine_test.dart`
- **Fakes / Fixtures:** async command fixtures with `Completer` gates
- **Pass:** `sequential`/`restartable`/`droppable` ordering holds; empty `SetStack` throws or rejects; `Pop` never empties stack; duplicate top push drops; dropped/disposed `addCompletable` futures settle without hanging.
- **Evidence:** present

#### <a id="v-t-nv-rtr-002"></a>V-T-NV-RTR-002 — `[test]` `Parse -> Resolve -> Apply` and one-shot `setInitialRoutePath`

- **Layer:** widget (`flutter test`)
- **Target:** `RouteParser`, `RouteResolver`, `NavigationRouterDelegate.setInitialRoutePath`
- **Files:** `packages/dangular_router/test/parse_resolve_test.dart`
- **Fakes / Fixtures:** primary + alias `RouteDefinition` set and entry-type resolver
- **Pass:** valid, alias, and failure URLs resolve cleanly per entry type; repeated non-root `setInitialRoutePath` replays are ignored; opt-in Web `currentConfiguration` reflects top `CanonicalPath`.
- **Evidence:** present

#### <a id="v-t-nv-rtr-003"></a>V-T-NV-RTR-003 — `[test]` `NavigationRouterDelegate` page cache and system-back chain

- **Layer:** widget (`flutter test`)
- **Target:** `NavigationRouterDelegate`, `SystemBackHandleable`
- **Files:** `packages/dangular_router/test/router_delegate_test.dart`
- **Fakes / Fixtures:** stateful test pages inside `MaterialApp.router`
- **Pass:** surviving pages preserve `State` across pushes/pops; replacing with a different `key` remounts; `popRoute()` invokes `onSystemBack` before stack pop before returning `false`.
- **Evidence:** present

#### <a id="v-t-nv-rtr-004"></a>V-T-NV-RTR-004 — `[test]` `SessionRouterProxy`, `RouteExitTracker`, and `StrayModalRouteDetector`

- **Layer:** widget (`flutter test`)
- **Target:** `SessionRouterProxy`, `RouteExitTracker`, `StrayModalRouteDetector`
- **Files:** `packages/dangular_router/test/session_and_stray_test.dart`
- **Fakes / Fixtures:** `MaterialApp.router`, raw `showDialog`, and `RouterModalPage`
- **Pass:** `detach()` blocks further mutations synchronously; `waitForExit` completes on unmount and returns `false` on timeout; raw `showDialog` triggers `onStrayModalDetected` while `RouterModalPage` does not.
- **Evidence:** present

#### <a id="v-t-nv-rtr-005"></a>V-T-NV-RTR-005 — `[test]` Open `RouterEvent` and `RouterStateMachine` extensibility

- **Layer:** unit (`flutter test`)
- **Target:** `RouterEvent`, `RouterStateMachine(extraCommands:)`
- **Files:** `packages/dangular_router/test/router_state_machine_test.dart`
- **Fakes / Fixtures:** external plain `class` subclass of `RouterEvent` and plain `class` subclass of `RouterStateMachine`
- **Pass:** an external top-level `RouterEvent` subclass dispatches through the router FIFO queue to an `extraCommands` handler and settles `addCompletable`; plain `class` subclassing of `RouterStateMachine` compiles without `base` or `final`.
- **Evidence:** present

#### <a id="v-t-nv-rtr-006"></a>V-T-NV-RTR-006 — `[test]` `PopScope`, `decoratePage`, popup allowlist, observability, and `DelegatableEvent` parity

- **Layer:** unit / widget (`flutter test`)
- **Target:** `NavigationRouterDelegate`, `RouterMaterialPage`, `NoTransitionRouterPage`, `ModalNavigationRoute`, `StrayModalRouteDetector`, `RouterNavigatorObserver`, `RouterHistoryStore`, `PatternRouteParser`, `RouterStateMachine`
- **Files:** `packages/dangular_router/test/router_parity_features_test.dart`, `packages/dangular_router/test/memory_leak_test.dart`
- **Fakes / Fixtures:** `MaterialApp.router` with `PopScope`, `DropdownButton`, `PopupMenuButton`, `DelegatableEvent` wrappers, and `_TaggedRoute` leak fixtures
- **Pass:** `PopScope` intercepts back after `onSystemBack`, `decoratePage` wraps pages once per identity, Material internal popups avoid false positives, `RouterNavigatorObserver` and `RouterHistoryStore` release resources cleanly (`notGced == 0`), `DelegatableEvent` unwraps queue types, and root-query initial routes parse.
- **Evidence:** present

#### <a id="v-t-nv-rtr-007"></a>V-T-NV-RTR-007 — `[test]` `SwitchingRouter` supervisor switching, page isolation, and GC isolation

- **Layer:** unit / widget / temporal / formal (`flutter test`)
- **Target:** `SwitchingRouter`, `RoutePageDecoratorHost`, `NavigationRouterDelegate`, `RouterState`
- **Files:** `packages/dangular_router/test/switching_router_test.dart`, `packages/dangular_router/test/memory_leak_test.dart`, `packages/dangular_router/test/router_temporal_verification_test.dart`
- **Fakes / Fixtures:** independent guest vs. session `RouterStateMachine` pairs, custom scoped commands, `MaterialApp.router` with `RoutePageDecorator`, async cancellable commands, and `_TaggedRoute` leak fixtures
- **Pass:** switching routers isolates parsers, resolvers, commands, `RoutePageDecorator`, `scopeGeneration` page caches, and `onSystemBack` chains; detached routers emit zero events; outgoing routers release cleanly (`notGced == 0`); temporal properties and BFS `ModelChecker` pass.
- **Evidence:** present

#### <a id="v-t-nv-rtr-008"></a>V-T-NV-RTR-008 — `[test]` Algebraic `RouteScopeGraph`, `StateMachinePlanKeySource`, and `SwitchingRouter.fromSignal`

- **Layer:** unit / widget / temporal / formal (`flutter test`)
- **Target:** `RouteScope`, `RouteScopeGraph`, `StateMachinePlanKeySource`, `SwitchingRouter.fromSignal`
- **Files:** `packages/dangular_router/test/algebraic_switching_test.dart`, `packages/dangular_router/test/memory_leak_test.dart`, `packages/dangular_router/test/router_temporal_verification_test.dart`
- **Fakes / Fixtures:** multi-phase `RouteScope` values, derived `SignalBatch` signals, nested `SwitchingRouter` instances, and `RouteScopeGraph` product models
- **Pass:** invalid graphs throw on construction; `union` laws, `restrict`, and `product` hold; `fromSignal` preserves identity, scope deduplication, glitch-free `SignalBatch` switching, nested composition, `ModelChecker` invariants, and zero `notGced` leaks (`Probe 7f`).
- **Evidence:** present

#### <a id="v-t-nv-rtr-009"></a>V-T-NV-RTR-009 — `[test]` `RouterSupervisor`, `NavigationRouterDelegate.onRootBack`, and pre-install buffering

- **Layer:** unit / widget / temporal / leak (`flutter test`)
- **Target:** `RouterSupervisor`, `SupervisedRouteScope`, `NavigationRouterDelegate` (`onRootBack`, `bufferPlatformRoutePaths`, `onNewRoutePath`)
- **Files:** `packages/dangular_router/test/router_supervisor_test.dart`, `packages/dangular_router/test/memory_leak_test.dart`, `packages/dangular_router/test/example_test.dart`
- **Fakes / Fixtures:** multi-phase `_Phase` plan fixtures, `StateMachinePlanKeySource`, async cancellable factories, `RouteExitTracker`, `PopScope` routes, and `_TaggedRoute` leak fixtures
- **Pass:** pre-`init()` state and plan validation work; failed incoming scopes roll back while preserving the active scope; `RouteExitTracker` waits or reports `exitTimedOut`; superseded factories cancel; 4-tier `onRootBack` and FIFO `bufferPlatformRoutePaths` replay pass; `TemporalGenerator` and `Probe 7g` pass with zero `notGced` leaks.
- **Evidence:** present

#### <a id="v-l-nv-rtr-001"></a>V-L-NV-RTR-001 — `[lint]` Router isolation from overlay and static analysis

- **Layer:** static-analysis
- **Target:** `packages/dangular_router/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/dangular_router` exit 0.
- **Evidence:** present
