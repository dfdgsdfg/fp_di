# Changelog

## 0.2.1

- Upgrade dependencies to `dangular_state_machine: ^0.2.1` and
  `dangular_router: ^0.2.1`.
- Add `CancelGuardedOverlayEvent` and `CancelGuardedPageOverlayEvent`,
  override `eventCancelToken` and multi-layer `unwrapEvent` on
  `OverlayNavigatorStateMachine` and `PageOverlayStateMachine`, drop
  pre-cancelled guarded events in `OverlayNavigatorProxy`, and guard
  `OverlayPlanSteps.show` dispatches with `context.cancelToken`.

## 0.2.0

- **Breaking:** Upgrade dependencies to `dangular_state_machine: ^0.2.0`
  (`CommandPolicy`, `CommandLane`, `DispatchPolicy`, `onUnstartedEventSettled`)
  and `dangular_router: ^0.2.0`.
- Add shared `commandLane` to `OverlayNavigatorStateMachine` and
  `PageOverlayStateMachine` so built-in commands, constructor `extraCommands`,
  `onPlan`, and `runPlan` serialize FIFO without interleaving.
- Support first-class OOP subclass overriding via `on`, `onDelegated`, and
  `onPlan` (with deferred default registration in `init()`),
  `applyDefaultOverlayEvent`, `applyDefaultPageOverlayEvent`,
  `CommandStateMachine` constructor parity (`parentCancelToken`, `stateEmitter`,
  `selectorOverrides`, `stateMachineObservers`/`observers`), and automatic
  `OverlayNavigator` / `PageOverlayTarget` capability registration.
- Add `OverlayObserverNotifier` capability and `@protected` observer helpers
  (`notifyDidPush`, `notifyDidReplace`, `notifyDidPop`, `navigatorObservers`)
  so overriding and custom commands emit `OverlayNavigatorObserver` callbacks.
- Settle unstarted dropped/cancelled/inactive `PushOverlayEvent`,
  `SetStackOverlayEvent`, and `PushPageOverlayEvent` route futures via
  `@mustCallSuper onUnstartedEventSettled`.

## 0.1.0

- Initial public release of `dangular_overlay` over `dangular_router: ^0.1.0`,
  `dangular_state_machine: ^0.1.0`, `fp_key: ^0.1.2`, `fp_key_flutter: ^0.2.0`,
  and `fp_path: ^0.2.0`.
- Added `OverlayNavigatorStateMachine`, `OverlayRoute` (`DialogOverlayRoute`,
  `BottomSheetOverlayRoute`, `PersistentOverlayRoute`), z-order `OverlayLayer`
  lanes, `visibleStack` / `paintStack` / `topVisible`, `userDismissResult` vs
  programmatic settlement, atomic `setStack`, and `OverlayNavigatorObserver`.
- Added `OverlayNavigatorProxy` (imperative and `.fromSignal`) for switching
  between guest and session overlay navigators behind one stable handle.
- Added `OverlayHostView` with `OverlayRouteNavigator`, focus isolation,
  custom `routeViewBuilder`, and `retainExitingRoutes` exit-transition support.
- Added `PageOverlayStateMachine` and `PageOverlayHost` (caller-owned default,
  `PageOverlayHost.owned`, and `useOverlayPortal` support).
- Added `PriorityOverlayScheduler` (priority ordering, key deduplication,
  `removeWhere`, and dispatch-filter evaluation), `RouterOverlayMediator`
  (system back, `allowedRoutes` filtering, reactive `snapshots`, and
  configurable withdrawal policies), and `OverlayPlanSteps`.
- Split entry points into `dangular_overlay.dart`, `contract.dart`,
  `temporal.dart`, and `testing.dart`.
