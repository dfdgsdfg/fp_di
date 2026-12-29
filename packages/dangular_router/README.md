# dangular_router

Event-queued state-machine Flutter `RouterDelegate` built on `fp_path` and
`dangular_state_machine` with `Parse -> Resolve -> Apply`, `RouteExitTracker`,
`RouterProxy`, and `RouterSupervisor`.

See the
[canonical router spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/router/core/spec.md)
for contracts and architecture.

## Quick start

Initialize `RouterStateMachine` before dispatching events or mounting
`NavigationRouterDelegate`:

```dart
final router = RouterStateMachine(
  initialRoutes: [HomeRoute()],
  parser: PatternRouteParser([
    RouteDefinition(
      pattern: PatternPath.root / 'items' / RouteSlot.int('id'),
      name: 'item',
      builder: (path) => [HomeRoute(), ItemRoute(path)],
    ),
  ]),
);
await router.init();

final delegate = NavigationRouterDelegate(
  router: router,
  enableWebUrlSync: true,
);
```

- **Scoped switching & supervision:** Wrap base and session routers behind
  `RouterProxy` (imperative or `.fromSignal`) or `RouterSupervisor`
  (`SupervisorPlan` transitions, `RouteExitTracker` teardown waits, and
  hierarchical `pageIdentityPrefix` isolation).
- **4-tier system back:** `onSystemBack` -> active `PopScope` / modal routes
  -> `RouterState.canPop` -> optional `onRootBack`.
- **Entry points:** `package:dangular_router/dangular_router.dart` (runtime),
  `contract.dart` (pure contracts), `temporal.dart` (contract-only temporal
  surface), and `testing.dart` (test-only runtime observation helpers).

## Examples

| Example | Focus | Test |
|---|---|---|
| `example/main.dart` | Typed `RouteDefinition`, `Parse -> Resolve -> Apply`, legacy aliases, `NoTransitionRouterPage`, Web URL sync | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/back_and_modals.dart` | 3-tier back (`onSystemBack` -> `PopScope` -> stack pop), `ModalNavigationRoute`, `PopupMenuButton` | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/observability_and_queues.dart` | FIFO `droppable`/`restartable` policies, `DelegatableEvent`, `RouterNavigatorObserver`, `RouteTransition`, `RouterHistoryStore` | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/switching_scopes.dart` | Supervisor-switched `GuestRouter`/`MemberRouter` via `RouterProxy`, `RoutePageDecorator`, pre-login deep-link replay | `flutter test packages/dangular_router/test/example_test.dart` |
| `example/router_supervisor.dart` | Phase-supervised routers via `RouterSupervisor`, `StateMachinePlanKeySource`, cold-start `bufferPlatformRoutePaths` flush, and 4-tier `onRootBack` | `flutter test packages/dangular_router/test/example_test.dart` |
