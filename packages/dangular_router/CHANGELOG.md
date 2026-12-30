# Changelog

## 0.2.1

- Upgrade `dangular_state_machine` dependency to `^0.2.1` and unify
  `RouterStateMachine` onto a single `commandLane` using `eventCancelToken`
  and `laneQueueBehavior` (removing the separate `_queue` / `scheduleEvent`
  dual queue).
- Add declarative `PageRetention` value object (`none`, `onPath`,
  `acrossScope`, `always`, `copyWith`, `merge`, `|`),
  `NavigationRoute.pageRetention`, and `RouterState.pageKeyIdentityAt` so
  routes control Flutter `Page.canUpdate` state preservation across path
  updates and scope switches while keeping `RouterState.pageIdentityAt` cache
  invalidation and `PopRouterEvent.forPage` scope isolation invariant.

## 0.2.0

- **Breaking:** Upgrade `dangular_state_machine` dependency to `^0.2.0`
  (`CommandPolicy`, `CommandLane`, `DispatchPolicy`, `onUnstartedEventSettled`).
- Add shared `commandLane` to `RouterStateMachine` so built-in navigation
  commands, constructor `extraCommands`, `onPlan`, and `runPlan` coordinate on
  one FIFO `CommandLane`.
- Support first-class OOP subclass overriding of built-in router commands via
  `on`, `onDelegated`, and `onPlan` (with deferred default registration in
  `init()`), `applyDefaultRouterEvent`, `applyResolvedRoutes`, `stateEmitter`,
  `selectorOverrides`, and automatic `NavigationRouter` capability registration.

## 0.1.1

- Handle errored `TransitionRoute.completed` futures in `RouteExitTracker`
  without leaking unhandled async errors, deduplicate repeated tracking, and
  expose `hasExitingRoute` / `settled`.
- Track `NavigationRouterDelegate` departing transitions by `Page` instance
  identity with `Page.canUpdate` mounted-page replacement so custom or
  path-free shell `Page.key` policies preserve `RouteTransition.departing`
  without leaking cached route entries.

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
