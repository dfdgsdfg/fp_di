---
type: log
title: "Overlay and Orchestration — Decision Log"
description: "Accepted design decisions for dangular_overlay."
tags: [overlay, log]
---

# Overlay and Orchestration — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Separate persistent/debug overlay lanes from modal back-button consumption

- Context: Treating any non-null top overlay as a back-button consumer breaks Android system back on every screen that displays a persistent FAB or MiniPlayer.
- Decision: Classify overlays into four explicit layers (`persistent`, `bottomSheet`, `dialog`, `debug`) and restrict `RouterOverlayMediator.handleSystemBack()` consumption strictly to modal layers (`dialog`, `bottomSheet`), falling through (`false`) for `persistent`, `debug`, and empty stacks.
- Consequences: Persistent chrome and debug controls coexist with page navigation without blocking system back, while blocking modals retain full back interception.

## [2026-12-06] decision | Extract OverlayNavigator and OverlayScheduler interfaces and open overlay events

- Context: Binding `OverlayHostView` and `RouterOverlayMediator` directly to concrete `OverlayNavigatorStateMachine` and sealing `OverlayNavigatorEvent` / `PageOverlayEvent` prevented custom implementations, lightweight fakes, and app-defined overlay commands.
- Decision: Extract `abstract interface class OverlayNavigator`, `abstract interface class OverlayScheduler` (implemented by `PriorityOverlayScheduler`), and `abstract interface class OverlayMediator` (implemented by `RouterOverlayMediator`), wire `OverlayHostView` and `RouterOverlayMediator` to contract interfaces via `contract.dart`, open `OverlayNavigatorEvent` and `PageOverlayEvent` as `abstract class`es, add `extraCommands`, and declare `OverlayNavigatorStateMachine` and `PageOverlayStateMachine` as open `class`es.
- Consequences: Eliminates concrete `*Base` and `Default*` coupling while giving consumers full interface substitutability and open event extensibility matching `dangular_router`.

## [2026-12-24] decision | Add production overlay contracts: userDismissResult, SetStack, SwitchingOverlayNavigator, renderer exit hooks, caller-owned PageOverlayHost with OverlayPortal, scheduler dedup, and diagnostics

- Context: Production adoption highlighted six gaps in `dangular_overlay`: `PageOverlayHost` violated caller-ownership by unconditionally disposing injected machines, barrier/back dismissal could not distinguish user dismissal from programmatic cleanup, session overlay switching lacked atomic `SetStack` and a `SwitchingOverlayNavigator` proxy, `OverlayHostView` lacked custom renderer and exit-animation hooks and used `ObjectKey` instead of `fp_key_flutter`, `PageOverlayHost` could not render above `AppBar`/`ClipRect`, and `PriorityOverlayScheduler` lacked active/pending key deduplication and mediator diagnostics.
- Decision: Add `OverlayRoute.userDismissResult`, atomic `SetStackOverlayEvent` (`setStack`), `OverlayNavigatorObserver`, `SwitchingOverlayNavigator` (imperative and `.fromSignal`), `OverlayHostView` (`routeViewBuilder`, `retainExitingRoutes`, and `(route.key / ObjectIdentityKey(route)).toLocalKey()`), caller-owned default `PageOverlayHost` (with `PageOverlayHost.owned` and `useOverlayPortal`), default `PriorityOverlayScheduler(deduplicateByKey: true)` with linear `onDismiss(null)` settlement, and `OverlayMediatorSnapshot`.
- Consequences: `dangular_overlay` achieves full production parity with `dangular_router` and `fp_di_flutter` ownership invariants while remaining free of app-specific Material styles.

## [2026-12-28] decision | Auto-withdraw scheduled overlays across ownership boundaries by default with explicit retention opt-out

- Context: Switching `SwitchingOverlayNavigator` scopes or navigating away from `allowedRoutes` left scheduled entries stalling `PriorityOverlayScheduler`, and route changes promoted queued `PageOverlaySchedulerRoute` entries into departed pages.
- Decision: Add `OverlayScheduler.removeWhere(predicate, {includeActive})` and add three default-`true` flags on `RouterOverlayMediator`: `dropActiveSchedulerOverlayOnNavigatorSwitch`, `dropHiddenSchedulerOverlayOnRouteChange`, and `dropPendingPageOverlaysOnRouteChange`. Keep `PageOverlayTarget` outside system-back interception so page overlays dismiss with route pops.
- Consequences: Screen-bound and scope-bound scheduled overlays settle linearly and release VM/command closures on boundary exit by default, session/app notices with `allowedRoutes == null` survive in-scope deep-link navigation, and callers can opt into explicit-clear or unmount-only retention per mediator.

## [2026-12-28] decision | Rename SwitchingOverlayNavigator to OverlayNavigatorProxy

- Context: Renaming `SwitchingRouter` to `RouterProxy` left `SwitchingOverlayNavigator` with an inconsistent `Switching*` prefix for the symmetric non-owning delegation proxy in `dangular_overlay`.
- Decision: Rename `SwitchingOverlayNavigator` (`switching_overlay_navigator.dart`) to `OverlayNavigatorProxy` (`overlay_navigator_proxy.dart`) across code, specs, ontology, and examples.
- Consequences: `OverlayNavigatorStateMachine` and `OverlayNavigatorProxy` mirror `RouterStateMachine` and `RouterProxy` consistently across the workspace.

## [2026-12-28] decision | Generalize OverlayRoute barrier/dismissal contract and remove DebugOverlayRoute core policy

- Context: `OverlayNavigatorStateMachine`, `RouterOverlayMediator`, and `OverlayHostView` imported concrete `overlay_routes.dart` subclasses (`DialogOverlayRoute`, `BottomSheetOverlayRoute`, `DebugOverlayRoute`) and hardcoded `kDebugMode` gating inside the core state machine.
- Decision: Add `hasBarrier`, `isUserDismissible`, `barrierColor`, and `defaultAlignment` to `OverlayRoute<T>`, refactor `RouterOverlayMediator.handleSystemBack` and `OverlayHostView` to depend strictly on `OverlayRoute<T>`, and remove `DebugOverlayRoute`, `OverlayLayer.debug`, and `debugModeOverride` from core.
- Consequences: Core overlay orchestration is decoupled from concrete UI route subclasses and app debug-gating policy, and custom `OverlayRoute<T>` subclasses integrate automatically with default barrier rendering, exit retention, and system back.

## [2026-12-28] decision | Harden overridable overlay contracts (hide HostRebuild, nonVirtual settlement, final implementations, mixin observer)

- Context: Internal `HostRebuild` leaked through the package barrel, `OverlayRoute` settlement members were overridable without `@nonVirtual`, `OverlayNavigatorObserver` was `abstract interface class` despite declaring empty default methods, and concrete `RouterOverlayMediator` / `PriorityOverlayScheduler` were open classes despite dedicated interfaces.
- Decision: Hide `HostRebuild` from `dangular_overlay.dart`, mark `OverlayRoute.isDismissed`/`future`/`onDismiss`/`dismissDynamic` as `@nonVirtual`, change `OverlayNavigatorObserver` to `abstract mixin class`, and mark `RouterOverlayMediator` and `PriorityOverlayScheduler` as `final class`.
- Consequences: External callers can override only intended extension points (`OverlayRoute` metadata, `OverlayNavigatorObserver` hooks, and custom `OverlayNavigatorStateMachine` / `PageOverlayStateMachine` subclasses) without compromising linear settlement or mediator/scheduler invariants.
