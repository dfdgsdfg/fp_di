# Changelog

## 0.1.3

- Updated `temporal_prop` dependency constraint to `^0.1.3`.
- Guarded `TemporalWidgetObserver.attach()` against re-registering with `WidgetsBinding` after `detach()` / disposal (`_snapshot.isDisposed`).
- Cleared `_TrackedTimer._onCancel` closures in `TemporalAsyncZone` upon timer firing, cancellation, or publish errors so holding settled timer handles does not retain the tracked host or async resources.

## 0.1.2

- Updated `temporal_prop` dependency constraint to `^0.1.2`.
- Extended `TemporalAllocationTracker` (`stopAndCheckLeaks`, `checkNoLeaksAsync`, `TemporalLeakedObject`) with `notGced` leak detection (`reachabilityBarrier` GC fallback in plain `flutter test`) and VM Service `RetainingPath` resolution (with `--enable-vmservice` or an explicit `VmServiceMemorySampler`).
- Added Flutter UI bug and memory leak hunting scenario guide (`doc/flutter_hunting_scenarios.md`).

## 0.1.1

- Updated `temporal_prop` dependency constraint to `^0.1.1` (adding `BenchmarkRunner`, `BenchmarkCase`, `BenchmarkDiff`, and `benchmarks.csv` support).
- Sharpened the pub.dev package description.

## 0.1.0

- Initial public release of `temporal_prop_flutter`.
- Added `TemporalWidgetObserver` and `TemporalWidgetScope` bridging Flutter build/render phases, `AppLifecycleState`, and route visibility into `TemporalMonitor` inside debug `assert(...)` blocks.
- Added `TemporalAsyncZone` for `FakeAsync`-compatible active timer and pending microtask tracking.
- Added `widget_test` matchers (`temporal_prop_flutter.dart`) and pure-Dart Flutter lifecycle models (`package:temporal_prop_flutter/models.dart`).
- Added pure-Dart Flutter phase ordering example (`example/widget_frame_ordering.dart`) and bundled Dart Agent Skill (`skills/temporal-prop-flutter-lifecycle`).
- Added `TemporalNavigatorObserver` (route pop transition and modal stack tracking), `TemporalWidgetScope.schedulePostFrame`, `FlutterTemporalSpecs` presets, and `widgetPropertyTest` (`FakeAsync`/`WidgetTester` stateful PBT with DDMin shrinking).
- Added `ObservedStateGraph` (`toMermaid`, `toJson`), `captureRepaintBoundaryPng`, `initialPrefixes` BFS sweep support, `runWidgetPropertyTest` (`artifactDir` writing `manifest.json`, `report.json`, `report.md`, CSVs, and `screenshots/*.png`, plus `temporal_hunt --flutter` integration), interactive `@Preview` widgets (`TemporalReplayPreview`, `TemporalStateGallery`), and `FlutterMemoryAllocations`-backed `TemporalAllocationTracker` (`trackDisposedObjects: true`) with a controller leak example (`example/controller_leak_detection.dart`).
- Respected `TemporalRegistry.enabled` / `--dart-define=TEMPORAL_PROP_ENABLED=true` across `TemporalWidgetObserver`, `TemporalWidgetScope`, `TemporalNavigatorObserver`, and `TemporalAsyncZone` (off by default in debug apps; auto-enabled inside `TemporalTestZone` and `widgetPropertyTest`).
