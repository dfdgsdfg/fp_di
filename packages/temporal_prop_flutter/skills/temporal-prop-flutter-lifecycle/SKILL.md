---
name: temporal-prop-flutter-lifecycle
description: >-
  Verify Flutter widget lifecycles, element/frame/gesture ordering, controller
  disposal, and visual state spaces using temporal_prop_flutter. Use when
  hunting route exit races, build/dispose bugs, uncancelled timers, or leaked
  controllers in Flutter tests.
---

# Flutter Lifecycle & Phase Verification (`temporal_prop_flutter`)

Use this two-layer workflow to verify Flutter phase ordering quickly in pure
Dart and shrink timing, disposal, and visual UI bugs in `flutter_test`.

## Dart 3 & Flutter Harness Idioms

- **Type keys and state tokens with `extension type` or records**: Use
  `extension type const ScreenKey(String value) {}` or immutable records for
  `observeState` keys, `TemporalWidgetScope.paramKey` in-place hop keys, and
  route/modal identifiers to avoid stringly-typed collisions in state graphs.
- **Alias verbose 5-channel types with `typedef`**: Declare local `typedef`s
  for `TemporalSpec<S, N, E, ExtE, ExtN>` and `TemporalWidgetScope<...>` so
  widget harnesses stay concise.

## 1. Pure-Dart Phase Model Checking (`package:temporal_prop_flutter/models.dart`)

Import `package:temporal_prop_flutter/models.dart` without initializing Flutter
bindings to exhaustively model-check framework phase interactions:

- `ElementTreeLifecycleModel`: mount, inherited dependency subscriptions,
  reparenting, and no-use-after-deactivate checks.
- `FlutterFrameSchedulerModel`: idle, mid-frame microtasks, persistent
  callbacks (build/layout/paint), post-frame callbacks, and leaked `Ticker`
  prevention.
- `GesturePointerFocusModel`: pointer down/move/up/cancel, route-cover cancel
  requirements, and focus-after-dispose checks.
- `FlutterWidgetModel`: widget mount/dispose and async VM update races (paired
  with `DartAsyncModel`).

Compose modules with `ComposedSystem.compose` and verify pass + negative-control
scenarios using `ModelChecker.verifySuite`.

## 2. Live Widget & `flutter_test` Bindings

Import `package:temporal_prop_flutter/temporal_prop_flutter.dart` inside
`TemporalTestZone`, `widgetPropertyTest`, or `runWidgetPropertyTest`, where
monitoring activates automatically (while staying off by default in normal
debug apps unless opted in with `TemporalRegistry.enabled = true` or
`--dart-define=TEMPORAL_PROP_ENABLED=true`):

- Attach `TemporalNavigatorObserver` to `MaterialApp.navigatorObservers` and
  pass it to `TemporalWidgetScope(navigatorObserver: ...)` to track active
  modals (`activeModalCount`) and the exit animation window
  (`RouteLifecyclePhase.popping`).
- Compose `FlutterTemporalSpecs` presets (`noBuildPhaseSideEffects`,
  `noLeakedTimerOnDispose`, `noDoubleModal`, `noWorkAfterRoutePop`,
  `noPostFrameAfterDispose`, `noBackgroundTimers`, `standard()`).
- Schedule UI post-frame callbacks via `TemporalWidgetScope.schedulePostFrame`
  to catch ghost callbacks firing after route exit or widget unmount.
- Run `widgetPropertyTest` or `runWidgetPropertyTest` inside `testWidgets` to
  interleave UI actions, fractional `tester.pump(duration)` advances, and
  `AsyncFuzzController` completions inside `FakeAsync`, shrinking failures
  automatically.
- Pass `trackDisposedObjects: true` (or use `TemporalAllocationTracker` built on
  `FlutterMemoryAllocations`) to catch and shrink controller overwrites in
  `didUpdateWidget` and create-after-dispose `ValueNotifier` leaks as
  `NoLeakedDisposables`. Call `stopAndCheckLeaks()` / `checkNoLeaksAsync()`
  inside `tester.runAsync(...)` to also catch `notGced` retained objects
  (`reachabilityBarrier` fallback in plain `flutter test`, or `RetainingPath`
  when `--enable-vmservice` is passed).
- Pass `initialPrefixes` (from `ModelChecker.extractShortestPrefixes`),
  `observeState`, `captureFrame` (`captureRepaintBoundaryPng` via
  `tester.runAsync`), and `artifactDir` (`temporalArtifactPathFor(...)` under
  gitignored `build/temporal_prop/`) to emit `manifest.json`, `report.json`,
  `report.md` (with Mermaid + PNG links), `properties.csv`, `transitions.csv`,
  and `screenshots/*.png` bundles.
- Build interactive developer previews using `TemporalReplayPreview` and
  `TemporalStateGallery` with `@Preview()`, and drive Flutter LCOV line-coverage
  hill-climbing via
  `dart run temporal_prop:temporal_hunt run --flutter --coverage`.
- Run asynchronous operations inside `TemporalAsyncZone.run` so pending timers
  and microtasks populate `AsyncLifecycleSnapshot` (`activeTimers`) and fail
  `NoLeakedTimerOnDispose` immediately if leaked on `dispose()`.

## Pitfalls & Caveats

- **Never put `async` `tester.*` calls in `WidgetPbtAction.sync`**:
  `WidgetPbtAction.sync` takes `void Function(H)` and drops returned `Future`s;
  use `WidgetPbtAction<H>(name: ..., run: (h, _, _) async { ... })` so
  `pumpWidget` and `tap` complete before the step ends.
- **Unmounting and leak assertions with `trackDisposedObjects: true`**: Unmount
  the tree (`await tester.pumpWidget(const SizedBox.shrink());`) and dispose
  harness-owned `ValueNotifier`s or controllers in `teardown`. Inspect
  `TemporalLeakedObject.runtimeTypeName` (not `className`, which reports
  `'ChangeNotifier'` for subclasses).
- **Capture PNGs inside `tester.runAsync`**: Wrap `captureRepaintBoundaryPng`
  inside `tester.runAsync(...)` so `ui.Image.toByteData` does not stall under
  `FakeAsync`, and attach a `RepaintBoundary` key to the captured subtree.
- **Isolate `TemporalNavigatorObserver` per trial**: Construct a fresh observer
  inside `setup` (or call `reset()` in `teardown`) so modal counts never leak
  across shrunk replays.
- **Keep debug apps lightweight**: Leave `TemporalRegistry.enabled` at its
  `false` default during general `flutter run` sessions so 4x-per-build
  snapshots, microtask hooks, 64-step trace buffers, and debugger breakpoint
  `Duration` timeouts do not interfere with UI work.
