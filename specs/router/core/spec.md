---
type: spec
title: "Router — Spec"
description: "Design of dangular_router: queued RouterStateMachine, AppRouterDelegate with page cache, Parse -> Resolve -> Apply, session proxy, exit tracker, and stray modal detector."
tags: [router, navigation, flutter]
---

# Router — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_router` is a Flutter navigation library built directly on `fp_path`
and `dangular_state_machine` (zero dependency on `dangular_overlay` or
`dangular_view_model`). It models the route stack as a queued state machine
(`RouterStateMachine`) paired with a dumb `AppRouterDelegate` (`RouterDelegate`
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
    defs[RouteDefinition & AppRoute]
    pipeline[RouteParser -> RouteResolver -> Apply]
    sm[RouterStateMachine - Queued scheduleEvent]
    delegate[AppRouterDelegate - Page Cache & Navigator]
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

### 1. Unified `RouteDefinition<P>` & `AppRoute` (`lib/src/route/`)

- Simplifies route declaration into one value (`RouteDefinition<P>`) instead of
  separate Spec + Factory + path-list boilerplate:
  - `final PatternPath<P> pattern;`
  - `final String name;`
  - `final List<AppRoute> Function(CanonicalPath<P> path) builder;`
  - `List<AppRoute>? buildIfMatched(CanonicalPath<Object?> path)`
- `abstract class AppRoute`:
  - `PatternPath<Object?> get patternPath;`
  - `CanonicalPath<Object?> get path;`
  - `String get key;` (deterministic identity key for `Page` cache & remount)
  - `Page<dynamic> buildPage(LocalKey pageKey);`
- `class RouterModalPage<T> extends Page<T>` (marker base for URL-addressable
  modals exempt from `StrayModalRouteDetector`).

### 2. Queued `RouterStateMachine` (`lib/src/router/`)

- `final class RouterState`: immutable `{List<AppRoute> stack}` with getters
  `currentRoute`, `currentPath`, `currentPatternPath`, `canPop`, `length`.
- `abstract class RouterEvent`: open base event class (`PushRouterEvent` with
  optional `allowDuplicate`, `PopRouterEvent`, `PopUntilRouterEvent`,
  `ReplaceTopRouterEvent`, `SetStackRouterEvent`, `ResolveRawPathRouterEvent`)
  so external applications can define top-level custom `RouterEvent` subtypes
  handled by `extraCommands`.
- `enum RouterQueuePolicy { sequential, restartable, droppable }` per event
  (default `sequential`).
- `class RouterStateMachine extends CommandStateMachine<RouterState, RouterEvent> implements AppRouter, SystemBackHandleable`:
  - Overrides `scheduleEvent` with a single FIFO command queue supporting
    `sequential`, `restartable` (cancelling/dropping queued same-type pending
    work), and `droppable` (dropping incoming event if same type is active or
    queued).
  - Guarantees every scheduled `CompletableEvent` settles on completion, error,
    drop, or machine disposal.
  - Enforces invariants: `SetStackRouterEvent.routes` non-empty, `PopRouterEvent`
    leaves `stack.length >= 1`, `PushRouterEvent` suppresses duplicate top
    `CanonicalPath` unless `allowDuplicate: true`.

### 3. `Parse -> Resolve -> Apply` (`lib/src/parser/`, `lib/src/resolver/`)

- `abstract interface class RouteParser` (`PatternRouteParser` default implementation):
  - `RouteParseResult parseResult(Uri uri);`

- `sealed class RouteParseResult`:
  - `RouteParseSuccess(CanonicalPath<Object?> path, List<AppRoute> routes)`
  - `RouteParseFailure(Uri uri, RouteParseFailureReason reason)`
- `enum RouteStackMutationType { none, push, pop, popUntil, setStack, replaceTop }`
- `sealed class RouteResolveResult`:
  - `RouteResolveProceed(List<AppRoute> routes, RouteStackMutationType mutationType)`
  - `RouteResolveRedirect(List<AppRoute> routes, RouteStackMutationType mutationType)`
  - `RouteResolveRejected(String reason)`
- `abstract interface class RouteResolver<Entry>`:
  - Synchronous `RouteResolveResult resolve(RouteParseResult parseResult, {required Entry entryType, required RouteStackMutationType mutationType});`

### 4. `AppRouterDelegate` & Opt-In Web Sync (`lib/src/delegate/`)

- Implements `RouterDelegate<String>` with `ChangeNotifier`, listening to
  `AppRouter.state` and deferring `notifyListeners()` via microtask if
  triggered mid-build.
- Page cache: `cacheKey = '${route.key}#$index#${route.path}'`; evicts keys not
  in the active stack on rebuild.
- `setInitialRoutePath`: accepts non-root initial platform paths at most once
  per delegate lifecycle, preventing stale Flutter `Router.restoreState` replays.
- `popRoute()`: awaits `onSystemBack?.call()` first; if `true`, consumes back;
  else if `canPop`, dispatches `PopRouterEvent` and returns `true`; else returns
  `false`.
- Opt-in Web adapter: `PassThroughRouteInformationParser` (`RouteInformationParser<String>`)
  and `enableWebUrlSync` flag exposing `currentConfiguration` as `currentPath.toString()`.

### 5. Session Safety & Stray Modal Detection (`lib/src/router/`, `lib/src/delegate/`)

- `final class SessionRouterProxy implements AppRouter`: wraps an underlying
  `AppRouter` during a session lifetime. On `detach()`, it detaches its lazy
  state-mirror listener synchronously, freezes `state`, releases the underlying
  `AppRouter`, and ignores subsequent dispatches.
- `final class RouteExitTracker extends NavigatorObserver`: tracks active
  `Route` entries and exposes `Future<bool> waitForExit(bool Function(Route<dynamic>) matcher, {Duration timeout = const Duration(milliseconds: 1500)})`
  plus `dispose()`. `waitForExit` resolves `true` immediately when no matching
  routes remain mounted or `false` on `timeout` or `dispose()`.
- `final class StrayModalRouteDetector extends NavigatorObserver`: inspects
  `didPush`; if `route is PopupRoute` and `route.settings is! RouterModalPage`,
  invokes `onStrayModalDetected(route)` (and asserts in debug mode by default).

## Algebraic Invariants

- **Non-empty stack quotient:** Every valid `RouterState` satisfies `stack.length >= 1`; `PopRouterEvent` clamps at length 1 and `PushRouterEvent` deduplicates consecutive equal `CanonicalPath` tops unless `allowDuplicate` is `true`.
- **Sum-type pipeline (`Parse -> Resolve -> Apply`):** `RouteParser` and `RouteResolver` form pure total transitions into closed `RouteParseResult` and `RouteResolveResult` sums before `RouterStateMachine` mutates stack state.
- **Monotone authority revocation (`SessionRouterProxy`):** Transitions monotonically from `Active -> Detached`; once detached, future mutations settle as no-ops without mutating the underlying `AppRouter`.
- **Queue policy distinction (`RouterQueuePolicy.restartable`):** Unlike `EventPolicy.restartable` (which cancels active runs), `RouterQueuePolicy.restartable` drops only pending queued events of the same `runtimeType` while letting an active `_active` step finish.

## Runtime Behavior

### Queued Mutation, System Back & Session Detach Flow

```mermaid
sequenceDiagram
  participant Caller
  participant Proxy as SessionRouterProxy
  participant SM as RouterStateMachine (Queue)
  participant Del as AppRouterDelegate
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
- **Target:** `RouteParser`, `RouteResolver`, `AppRouterDelegate.setInitialRoutePath`
- **Files:** `packages/dangular_router/test/parse_resolve_test.dart`
- **Fakes / Fixtures:** primary + alias `RouteDefinition` set and entry-type resolver
- **Pass:** valid, alias, and failure URLs resolve cleanly per entry type; repeated non-root `setInitialRoutePath` replays are ignored; opt-in Web `currentConfiguration` reflects top `CanonicalPath`.
- **Evidence:** present

#### <a id="v-t-nv-rtr-003"></a>V-T-NV-RTR-003 — `[test]` `AppRouterDelegate` page cache and system-back chain

- **Layer:** widget (`flutter test`)
- **Target:** `AppRouterDelegate`, `SystemBackHandleable`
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

#### <a id="v-l-nv-rtr-001"></a>V-L-NV-RTR-001 — `[lint]` Router isolation from overlay and static analysis

- **Layer:** static-analysis
- **Target:** `packages/dangular_router/`
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/dangular_router` exit 0.
- **Evidence:** present
