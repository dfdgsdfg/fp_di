# Changelog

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
