# dangular_overlay

Declarative app and page overlays with typed results, priority scheduling,
session switching, and router coordination. See the
[canonical spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/router/overlay/spec.md).

Initialize state machines before dispatching events or initializing a mediator:

```dart
final overlays = OverlayNavigatorStateMachine();
await overlays.init();
final scheduler = PriorityOverlayScheduler();
final mediator = RouterOverlayMediator(
  router: router,
  overlayNavigator: overlays,
  scheduler: scheduler,
);
mediator.initialize();
```

Mount `OverlayHostView(overlayNavigator: overlays, child: pageContent)` above
the page subtree. Push a typed route with an optional `userDismissResult` and
await its result:

```dart
final route = DialogOverlayRoute<String>(
  key: const ValueIdentityKey<String>('choice'),
  userDismissResult: 'dismissed',
  builder: (context) => GestureDetector(
    onTap: () => OverlayRouteNavigator.of<String>(context).pop('accepted'),
    child: const Text('Accept'),
  ),
);
overlays.add(PushOverlayEvent(route));
final result = await route.future;
```

`visibleStack` sorts lanes, ascending priorities, and insertion order.
The host uses `paintStack` to paint smaller priorities above larger priorities
within each lane. Newer entries paint above older entries with equal priority.
`topVisible` reports the last painted route.

- **User vs programmatic dismissal:** Barrier taps, system back presses, and
  custom `routeViewBuilder` `onUserDismiss` callbacks settle `route.future` with
  `route.userDismissResult` (default `null`). Programmatic `popAll`, `setStack`,
  duplicate replacement, scheduler deduplication, and disposal settle with `null`.
- **Atomic stack replacement & session switching:** Use `SetStackOverlayEvent`
  (`setStack`) to replace non-preserved routes atomically while preserving
  pinned/persistent overlays. Wrap base and session navigators behind
  `OverlayNavigatorProxy` (imperative or `.fromSignal`) so `OverlayHostView`
  and `RouterOverlayMediator` observe one stable handle.
- **Custom renderers, exit transitions, and observers:** Supply
  `OverlayHostView(routeViewBuilder: ..., retainExitingRoutes: true)` for custom
  animations, sheet drag gestures, and reverse-before-unmount transitions, and
  pass `OverlayNavigatorObserver`s to `OverlayNavigatorStateMachine`.
- **Page-scoped overlays:** `PageOverlayHost` is caller-owned by default
  (`disposeOnUnmount: false`); use `PageOverlayHost.owned` when the host should
  dispose its `PageOverlayStateMachine` on unmount or swap. Set
  `useOverlayPortal: true` to render page overlays into the nearest ancestor
  `Overlay` above `AppBar` or clipped boxes.
- **Scheduler deduplication & diagnostics:** `PriorityOverlayScheduler` drops
  duplicate-key enqueues while matching entries remain active or pending
  (settling dropped futures with `null`), and `RouterOverlayMediator.snapshot`
  exposes an immutable diagnostic snapshot.
- **Entry points:** `package:dangular_overlay/dangular_overlay.dart` (runtime),
  `contract.dart` (pure contracts), `temporal.dart` (contract-only temporal
  surface), and `testing.dart` (test-only runtime observation helpers).

## Examples

| Example | Focus | Test |
|---|---|---|
| `example/main.dart` | `userDismissResult`, animated `routeViewBuilder` + `retainExitingRoutes`, `OverlayNavigatorObserver`, persistent chrome back fall-through, `PriorityOverlayScheduler` dedup | `flutter test packages/dangular_overlay/test/example_test.dart` |
| `example/session_and_page_portal.dart` | `OverlayNavigatorProxy`, atomic `SetStackOverlayEvent` (preserving `isPinned`), caller-owned `PageOverlayHost(useOverlayPortal: true)`, `RouterOverlayMediator.snapshot` | `flutter test packages/dangular_overlay/test/example_test.dart` |
