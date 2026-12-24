# dangular_router

Event-queued state-machine Flutter RouterDelegate built on fp_path and dangular_state_machine with Parse -> Resolve -> Apply, session detach, exit tracking, stray modal detection, `SwitchingRouter`, and `RouterSupervisor`.

See [specs/router/core/spec.md](../../specs/router/core/spec.md) for contracts and architecture.

## Examples

| Example | Focus | Test |
|---|---|---|
| `example/main.dart` | Typed `RouteDefinition`, `Parse -> Resolve -> Apply`, legacy aliases, `NoTransitionRouterPage`, Web URL sync | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/back_and_modals.dart` | 3-tier back (`onSystemBack` -> `PopScope` -> stack pop), `ModalNavigationRoute`, `PopupMenuButton`, `StrayModalRouteDetector` | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/observability_and_queues.dart` | FIFO `droppable`/`restartable` policies, `DelegatableEvent`, `RouterNavigatorObserver`, `RouteTransition`, `RouterHistoryStore` | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/switching_scopes.dart` | Supervisor-switched `GuestRouter`/`MemberRouter` via `SwitchingRouter`, `RoutePageDecorator`, pre-login deep-link replay | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/router_supervisor.dart` | Phase-supervised routers via `RouterSupervisor`, `StateMachinePlanKeySource`, cold-start `bufferPlatformRoutePaths` flush, and 4-tier `onRootBack` | `flutter test packages/dangular_router/test/example_test.dart` |
