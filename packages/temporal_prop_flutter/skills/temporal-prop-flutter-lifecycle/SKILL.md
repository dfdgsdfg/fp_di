---
name: temporal-prop-flutter-lifecycle
description: >-
  Verify Flutter widget lifecycles, element/frame/gesture ordering, and async
  timer disposal using temporal_prop_flutter. Use when debugging setState
  during build/dispose, uncancelled timers in widget tests, or phase races.
---

# Flutter Lifecycle & Phase Verification (`temporal_prop_flutter`)

Use this two-layer workflow to verify Flutter phase ordering quickly in pure
Dart and enforce lifecycle invariants in live widgets and `flutter_test`.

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

Import `package:temporal_prop_flutter/temporal_prop_flutter.dart` for runtime
verification inside `TemporalTestZone` / `widgetPropertyTest` (or opt in
outside tests with `TemporalRegistry.enabled = true`):

- Attach `TemporalNavigatorObserver` to `MaterialApp.navigatorObservers` and
  pass it to `TemporalWidgetScope(navigatorObserver: ...)` to automatically
  track active modals (`activeModalCount`) and the exit animation window
  (`RouteLifecyclePhase.popping`).
- Compose `FlutterTemporalSpecs` presets (`noBuildPhaseSideEffects`,
  `noLeakedTimerOnDispose`, `noDoubleModal`, `noWorkAfterRoutePop`,
  `noPostFrameAfterDispose`, `noBackgroundTimers`, `standard()`).
- Schedule UI post-frame callbacks via `TemporalWidgetScope.schedulePostFrame`
  to catch ghost callbacks firing after route exit or widget unmount.
- Run `widgetPropertyTest` or `runWidgetPropertyTest` inside `testWidgets` to
  interleave UI actions, fractional `tester.pump(duration)` advances, and
  `AsyncFuzzController` completions under `FakeAsync`, shrinking failures
  automatically (pass `trackDisposedObjects: true` to catch and shrink
  `FlutterMemoryAllocations` controller/notifier leaks).
- Pass `initialPrefixes` (from `ModelChecker.extractShortestPrefixes`),
  `observeState`, `captureFrame` (`captureRepaintBoundaryPng` via
  `tester.runAsync`), and `artifactDir` (`temporalArtifactPathFor(...)` under
  gitignored `build/temporal_prop/`) to emit `manifest.json`, `report.json`,
  `report.md` (with Mermaid + PNG links), `properties.csv`, `transitions.csv`,
  and `screenshots/*.png` bundles.
- Build interactive developer previews using `TemporalReplayPreview` and
  `TemporalStateGallery` with `@Preview()`, and drive Flutter line-coverage
  hill-climbing via `dart run temporal_prop:temporal_hunt run --flutter --coverage`.
- Run asynchronous operations inside `TemporalAsyncZone.run` so pending timers
  and microtasks populate `AsyncLifecycleSnapshot` (`activeTimers`) and fail
  `NoLeakedTimerOnDispose` immediately if leaked on `dispose()`.
