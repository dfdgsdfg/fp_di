# dangular_overlay

Declarative app and page overlays with typed results, priority scheduling,
and router coordination. See the [canonical spec](../../specs/overlay/spec.md).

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
the page subtree. Push a typed route and await its result:

```dart
final route = DialogOverlayRoute<String>(
  id: 'choice',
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

Persistent and debug routes have no barrier. Their uncovered regions allow
pointer events to reach the page. Dialogs and bottom sheets block these events.
Debug routes are ignored when assertions are disabled. `debugModeOverride`
can disable them in tests; the override cannot enable them in release builds.

Initialize a `PageOverlayStateMachine` before mounting its `PageOverlayHost`.
The host disposes its machine on unmount or replacement. Register the machine
with the mediator to receive scheduled page overlays and clear on navigation.
Place page hosts inside the global host to preserve app overlay precedence.

The scheduler activates the first idle enqueue immediately. It sorts subsequent
candidates by priority, preserving FIFO order for ties. The mediator advances
the queue when an active route completes. `clear()` cancels active and pending
candidates and removes the scheduled active route through the mediator.

Dispose the mediator before disposing the app overlay navigator and scheduler.
Dispose unhosted page machines explicitly. Disposal completes open route futures.
