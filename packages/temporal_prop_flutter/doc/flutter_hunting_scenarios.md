# Flutter UI Bug and Memory Leak Hunting Scenarios

Use these end-to-end recipes to uncover Flutter frame/route timing races and runtime controller leaks that single-path `testWidgets` checks miss.
See [flutter_timing_bugs.md](flutter_timing_bugs.md), [flutter_hill_climbing.md](flutter_hill_climbing.md), and [visual_state_verification.md](visual_state_verification.md) for focused API details.

## Scenario Selector

| Flutter Bug Pattern | Runner & Tracker | Primary Output |
|---|---|---|
| Async callback hits popped route or opens double modal | `runWidgetPropertyTest` + `TemporalNavigatorObserver` + `TemporalAsyncZone` | Shrunk UI trace, `screenshots/*.png`, `TemporalReplayPreview` |
| Untouched branches or vacuous specs in widget tests | `temporal_hunt run --flutter --coverage` + `initialPrefixes` | `build/temporal_prop/<target>/report.md` & LCOV coverage diff |
| Overwritten `TextEditingController` or `create-after-dispose` (`notDisposed`) | `widgetPropertyTest(..., trackDisposedObjects: true)` | Shrunk step sequence pinpointing `createdStep` & `createdAction` |
| Disposed `ChangeNotifier` kept alive by listener/closure (`notGced`) | `TemporalAllocationTracker.stopAndCheckLeaks` (`tester.runAsync`) | `notGced` leak list + `RetainingPath` (with `--enable-vmservice`) |

## Scenario 1: UI State-Space Bug Hunting (Route-Pop 300ms Gap & Double-Modal Race)

Suppose a user taps Back and pops a route, triggering its 300ms exit animation while a `Future` completes or another tap opens a second modal dialog.

### 1. Wire Observers, Scopes, and Preset Specs

Compose `FlutterTemporalSpecs` and bind the subtree with `TemporalWidgetScope` and `TemporalAsyncZone`:

```dart
final observer = TemporalNavigatorObserver();

final PageSpec uiSpec =
    FlutterTemporalSpecs.standard<String, void, String, void, void>() +
    FlutterTemporalSpecs.noWorkAfterRoutePop();

Widget buildPage(Object host, WidgetBuilder builder) {
  return TemporalWidgetScope<String, void, String, void, void>(
    host: host,
    navigatorObserver: observer,
    disposeHostMonitorOnUnmount: true,
    builder: (context) =>
        TemporalAsyncZone.run<Widget, String, void, String, void, void>(
          host,
          () => builder(context),
        ),
  );
}
```

### 2. Seed from Model Prefixes and Sweep Timing Windows

Extract shortest reachable sequences from your pure-Dart state model, vary `pumpDurations`, and capture per-state screenshots inside `runWidgetPropertyTest`:

```dart
final prefixes = ModelChecker.extractShortestPrefixes(flowModel);

final result = await runWidgetPropertyTest<FlowHarness>(
  name: 'DetailRouteHunt',
  setup: (_, fuzz) => mountDetailRoute(tester, observer, fuzz),
  pump: ([duration]) => tester.pump(duration),
  teardown: (h) => h.dispose(tester),
  initialPrefixes: prefixes,
  pumpDurations: const [
    Duration(milliseconds: 16),
    Duration(milliseconds: 100),
    Duration(milliseconds: 300),
  ],
  observeState: (h) => h.vm.phase,
  captureFrame: (h) => tester.runAsync<Uint8List?>(
    () => captureRepaintBoundaryPng(h.boundaryKey),
  ),
  artifactDir: temporalArtifactPathFor('detail_route_hunt'),
  actions: actions,
  requireTriggered: const ['NoWorkAfterRoutePop', 'NoDoubleModal'],
);

print(result.formatHuntOutput());
```

### 3. Hill-Climb LCOV Coverage and Inspect Visual Artifacts

Drive automated LCOV coverage iteration from `temporal_hunt`:

```sh
dart run temporal_prop:temporal_hunt run --flutter --coverage \
  --scope detail_route.dart \
  --target test/detail_route_hunt_test.dart \
  --json
```

Inspect the generated bundle under gitignored `build/temporal_prop/detail_route_hunt/`:

- `report.md` and `properties.csv`: Check which specs stayed `vacuous` and which `actionGuards` stayed unreached.
- `transitions.csv` and `screenshots/*.png`: View every reached UI state as an image and Mermaid graph.
- `counterexample.json`: Replay shrunk steps interactively inside Flutter `@Preview` using `TemporalReplayPreview`.

See [preview_replay_and_gallery.dart](../example/preview_replay_and_gallery.dart) and [widget_hunt_fixture.dart](../test/fixtures/widget_hunt_fixture.dart) for full examples.

## Scenario 2: Flutter Memory Leak Hunting (`notDisposed` Controllers & `notGced` Notifiers)

Static analyzer rules catch forgotten `dispose()` calls in simple widgets, yet miss dynamic overwrites inside `didUpdateWidget` and retained references held after `dispose()`.

### 1. Shrink `notDisposed` Controller Leaks in `widgetPropertyTest`

Set `trackDisposedObjects: true` on `widgetPropertyTest` or `runWidgetPropertyTest` so `TemporalAllocationTracker` listens to `FlutterMemoryAllocations`:

```dart
await widgetPropertyTest<SearchFieldHarness>(
  setup: (_, _) => mountSearchField(tester),
  pump: ([d]) => tester.pump(d),
  teardown: (h) => h.dispose(tester),
  trackDisposedObjects: true,
  actions: [
    WidgetPbtAction.sync('UpdateQuery', (h) => h.updateQuery()),
    WidgetPbtAction.sync('ReplaceController', (h) => h.replaceController()),
  ],
);
```

When `didUpdateWidget` allocates a new `TextEditingController` without disposing the old one, `widgetPropertyTest` fails at teardown and shrinks the action sequence down to `['ReplaceController']`.

### 2. Catch `notGced` Zombie Notifiers with `stopAndCheckLeaks` / `checkNoLeaksAsync`

Even after calling `dispose()`, a `ValueNotifier` or `ChangeNotifier` leaks memory if a listener, closure, or global cache keeps holding it.
Wrap async leak verification in `tester.runAsync(...)` so real GC and `Finalizer` callbacks execute outside `FakeAsync`:

```dart
await tester.runAsync(() async {
  final tracker = TemporalAllocationTracker()..start();
  tracker.markStep(1, 'mount_and_dispose');

  final controller = ValueNotifier<int>(7);
  leakCache.add(controller); // Zombie strong reference after dispose().
  controller.dispose();

  final leaks = await tracker.stopAndCheckLeaks();
  // leaks.single.kind == DisposalLeakKind.notGced
  // leaks.single.retainingPath?.formatChain() when VM Service is enabled.
});
```

Or use `await tracker.checkNoLeaksAsync()` to receive a formatted `TemporalViolation` when either `notDisposed` or `notGced` leaks occur:

- **Plain `flutter test`**: Uses `DisposalLeakTracker.forceGc` (`reachabilityBarrier` fallback) so `notGced` leaks are still caught even when VM Service is off (`retainingPath` is `null`).
- **With VM Service enabled**: Pass `--enable-vmservice` (or supply a connected `VmServiceMemorySampler`) to populate `RetainingPath` chains showing the exact GC root retaining the disposed Flutter object.

See [controller_leak_detection.dart](../example/controller_leak_detection.dart) and [flutter_allocation_leak_test.dart](../test/flutter_allocation_leak_test.dart) for full runnable examples.
