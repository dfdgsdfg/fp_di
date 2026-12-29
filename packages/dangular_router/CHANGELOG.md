# Changelog

## 0.1.0

- Initial public release of `dangular_router` over `dangular_state_machine: ^0.1.0`,
  `fp_key: ^0.1.2`, `fp_key_flutter: ^0.2.0`, and `fp_path: ^0.2.0`.
- Added `RouterStateMachine` with queued `RouterQueuePolicy` (`sequential`,
  `restartable`, `droppable`), `Parse -> Resolve -> Apply` raw-path resolution,
  `RouteDefinition` / `PatternRouteParser`, and `CancelGuardedRouterEvent`.
- Added `NavigationRouterDelegate` with 4-tier system-back precedence
  (`onSystemBack` -> `PopScope` -> stack pop -> `onRootBack`), Web URL sync,
  cold-start `bufferPlatformRoutePaths` buffering, `ModalNavigationRoute`, and
  `NoTransitionRouterPage` / `RouterModalPage`.
- Added `RouterProxy` (imperative and `.fromSignal`) and `RouterSupervisor`
  (`SupervisorPlan` / `RouteScopeGraph`, rollback, `reboot`, `RouteExitTracker`,
  and hierarchical `pageIdentityPrefix` isolation across nested scopes).
- Added observability and coordination primitives: `RouterNavigatorObserver`,
  `RouteTransition`, `RouterHistoryStore`, and `RouterPlanSteps`.
- Split entry points into `dangular_router.dart`, `contract.dart`,
  `temporal.dart`, and `testing.dart`.
