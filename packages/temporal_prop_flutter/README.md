# temporal_prop_flutter — The missing piece of agentic Flutter widget verification

`temporal_prop_flutter` lets coding agents hunt Flutter widget bugs in seconds
beyond the happy path—exploring hundreds to thousands of UI states,
hill-climbing coverage toward untouched edge cases, and shrinking every timing,
lifecycle, or leak failure into a minimal reproducible trace.

## Why `temporal_prop_flutter`?

Every standard Flutter test layer leaves an agentic verification blind spot:

| Test Layer | What It Checks | Where It Stops |
|---|---|---|
| **Plain `testWidgets`** | Hand-written single paths and widget assertions | Misses route, modal, frame-callback, and async interleavings |
| **Golden tests** | Pixel accuracy of manually arranged single states | Does not discover unexpected transition states or shrink timing failures |
| **Integration / E2E tests** | Real device and platform flows end-to-end | Too slow and flaky to explore hundreds of timing races or shrink bugs |
| **`temporal_prop_flutter`** | **Agent-driven temporal verification & property-based UI testing** | **Closes the gap**: shrinks timing races deterministically, captures per-state PNGs + gitignored `build/temporal_prop/` bundles (`manifest.json`, `report.md`, `*.csv`), hill-climbs LCOV coverage, and replays failures in `@Preview` |

## Features

- **Stateful `WidgetTester` PBT with shrinking (`widgetPropertyTest` / `runWidgetPropertyTest`).**
  Interleave UI actions, partial `tester.pump(duration)` frame advances, route
  transitions, and `AsyncFuzzController` completions inside `FakeAsync`, then
  shrink failing UI sequences automatically via DDMin.
- **Route exit 300ms race & double modal guards (`TemporalNavigatorObserver`).**
  Detect stale state updates or dialogs arriving during the 300ms `didPop` exit
  transition before `dispose()` (`RouteLifecyclePhase.popping`,
  `noWorkAfterRoutePop`) and catch concurrent duplicate dialogs/sheets
  (`activeModalCount`, `noDoubleModal`).
- **Ghost `addPostFrameCallback` & `build()` side-effect safety (`TemporalWidgetScope`).**
  Track deferred UI work via `TemporalWidgetScope.schedulePostFrame`
  (`noPostFrameAfterDispose`) and catch synchronous state changes inside
  `build()` (`noBuildPhaseSideEffects`) alongside `WidgetRenderPhase` and
  `AppLifecyclePhase`.
- **Leaked & background `Timer` tracking (`TemporalAsyncZone`).** Capture
  pending timers and microtasks deterministically under `flutter_test` and
  `FakeAsync` so leaked or background-paused timers fail
  `noLeakedTimerOnDispose` and `noBackgroundTimers` immediately.
- **Controller & disposable leak shrinking (`FlutterMemoryAllocations`).**
  Enable `trackDisposedObjects: true` on `widgetPropertyTest` /
  `runWidgetPropertyTest` (or `TemporalAllocationTracker`) to catch and shrink
  runtime leaks static lints miss—such as overwriting a `TextEditingController`
  in `didUpdateWidget` without disposing the old instance or creating a
  `ValueNotifier` after unmount.
- **Composable `FlutterTemporalSpecs` presets.** Combine `noWorkAfterRoutePop`,
  `noDoubleModal`, `noPostFrameAfterDispose`, `noBuildPhaseSideEffects`,
  `noLeakedTimerOnDispose`, `noBackgroundTimers`, or `standard()` directly with
  `+`.
- **State-space PNGs, standard artifacts, `@Preview` replay, and LCOV hill-climbing.**
  Record `ObservedStateGraph` (`toMermaid`, `toJson`), emit gitignored
  `build/temporal_prop/` bundles (`manifest.json`, `report.json`, `report.md`,
  `properties.csv`, `transitions.csv`, `counterexample.json`,
  `screenshots/*.png`), scrub traces and reachable states interactively with
  `TemporalReplayPreview` / `TemporalStateGallery`, and iterate on UI fuzzers
  via `temporal_hunt run --flutter --coverage`.
- **Batteries-included Flutter native temporal models.** Explore pure-Dart
  models for widget trees, element lifecycles, frame scheduling, and
  gesture/pointer/focus flows (`package:temporal_prop_flutter/models.dart`) with
  `ModelChecker` without launching the Flutter engine.

## Quickstart

### 1. Compose Flutter preset specs and wire `TemporalWidgetScope`

```dart
import 'package:flutter/material.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

typedef PageSpec = TemporalSpec<String, void, String, void, void>;

final appObserver = TemporalNavigatorObserver();

final PageSpec routeUiSpec =
    FlutterTemporalSpecs.standard<String, void, String, void, void>() +
    FlutterTemporalSpecs.noWorkAfterRoutePop();

Widget buildScopedPage(Object host, WidgetBuilder builder) {
  return TemporalWidgetScope<String, void, String, void, void>(
    host: host,
    navigatorObserver: appObserver,
    disposeHostMonitorOnUnmount: true,
    builder: (context) =>
        TemporalAsyncZone.run<Widget, String, void, String, void, void>(
          host,
          () => builder(context),
        ),
  );
}
```

Pass `appObserver` to `MaterialApp(navigatorObservers: [appObserver], ...)`. Use
`TemporalWidgetScope.schedulePostFrame(context, callback)` instead of raw
`addPostFrameCallback` so callbacks firing after exit fail
`NoPostFrameAfterDispose`.

### 2. Fuzz Flutter UI, frames, and async races with `widgetPropertyTest`

```dart
await widgetPropertyTest<DetailRouteHarness>(
  setup: (_, fuzz) => setupDetailRoute(tester, fuzz),
  pump: ([duration]) => tester.pump(duration),
  teardown: (h) => h.dispose(tester),
  actions: [
    WidgetPbtAction.sync('PopDetail', (h) => h.navigator.pop()),
    WidgetPbtAction(
      name: 'StartFetch',
      run: (h, _, fuzz) => fuzz.schedule('fetch', () => h.vm.applyResult()),
    ),
  ],
  requireTriggered: const ['NoWorkAfterRoutePop'],
);
```

When an async callback completes during the pop transition window,
`widgetPropertyTest` shrinks the interleaved failure to the smallest sequence:

```text
[WidgetPropertyFailure] seed=2026, run=#1 (shrunk 7 steps -> 2 steps)
  Minimal Action Sequence:
    1. PopDetail
    2. StartFetch
[TemporalViolation] DetailRouteVM :: NoWorkAfterRoutePop (Always)
  # 8 [widgetLifecycle] | route.popping | Widget(phase=idle, route=popping)
  # 9 [transition] | event=FetchDone | Widget(phase=idle, route=popping) <-- violated here
```

### 3. Map UI states visually, emit PNG artifact bundles, and replay with `@Preview`

Extract shortest reachability paths from a pure-Dart model, sweep every reachable
state in `runWidgetPropertyTest` to emit PNGs, CSVs, Markdown/Mermaid reports,
and a provenance manifest under gitignored `build/temporal_prop/`, and print
hunt metrics for `temporal_hunt --flutter --coverage`:

```dart
final prefixes = ModelChecker.extractShortestPrefixes(flowModel);

final result = await runWidgetPropertyTest<FlowHarness>(
  name: 'FlowVisualSweep',
  setup: (_, _) => mountFlow(tester),
  pump: ([d]) => tester.pump(d),
  teardown: teardownFlow,
  artifactDir: temporalArtifactPathFor('flow_visual_sweep'),
  initialPrefixes: prefixes,
  visitAllPrefixes: true,
  observeState: (h) => h.vm.phase,
  captureFrame: (h) => tester.runAsync<Uint8List?>(
    () => captureRepaintBoundaryPng(h.boundaryKey),
  ),
  actions: actions,
);

print(result.formatHuntOutput());
```

```sh
dart run temporal_prop:temporal_hunt run --flutter --coverage \
  --target test/widget_hunt_test.dart --json
```

Replay shrunk sequences or browse reachable state cards interactively inside
Flutter's `@Preview()` (see
[preview_replay_and_gallery.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/preview_replay_and_gallery.dart)
for both `TemporalReplayPreview` and `TemporalStateGallery`, and
[Visual State Screenshots and `@Preview` Replay](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/doc/visual_state_verification.md)):

```dart
@Preview(group: 'Temporal Prop', name: 'Route Pop Bug Replay')
Widget previewRoutePopReplay() => TemporalReplayPreview<ReplayHarness>(
  title: 'Route Pop 300ms Race Replay',
  createHarness: ReplayHarness.new,
  disposeHarness: (h) => h.dispose(),
  stepsBuilder: (h) => [
    TemporalReplayStep(label: 'PopDetail', apply: h.popRoute),
    TemporalReplayStep(label: 'FetchDone', apply: h.applyLateFetch),
  ],
  builder: (_, h) => Center(child: Text(h.status)),
);
```

### Opt-in runtime monitoring in debug builds

`TemporalWidgetScope`, `TemporalNavigatorObserver`, and `TemporalAsyncZone`
stay off by default in debug apps so heavy rebuilds and microtasks add no
continuous tracing overhead, and activate automatically inside
`TemporalTestZone`, `widgetPropertyTest`, and `runWidgetPropertyTest`. To opt in
during `flutter run`, set `TemporalRegistry.enabled = true` or pass
`flutter run --dart-define=TEMPORAL_PROP_ENABLED=true`.

## Examples

| File | Description |
|---|---|
| [example.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/example.dart) | Flutter demo wiring `TemporalNavigatorObserver`, `FlutterTemporalSpecs`, `TemporalWidgetScope.schedulePostFrame`, `TemporalAsyncZone`, modal dialog, and detail route |
| [controller_leak_detection.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/controller_leak_detection.dart) | Widgets demonstrating `didUpdateWidget` controller overwrite and async `create-after-dispose` leaks caught via `TemporalAllocationTracker` |
| [preview_replay_and_gallery.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/preview_replay_and_gallery.dart) | Flutter `@Preview` showcase using `TemporalReplayPreview` and `TemporalStateGallery` |
| [widget_frame_ordering.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/widget_frame_ordering.dart) | Pure-Dart verification suite across `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, and `GesturePointerFocusModel` |

## Documentation

- [Flutter UI Bug and Memory Leak Hunting Scenarios](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/doc/flutter_hunting_scenarios.md) — end-to-end Flutter playbooks for route-pop/double-modal exploration, LCOV hill-climbing, and `notDisposed` / `notGced` leak hunting
- [Catching Real Flutter Timing Bugs](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/doc/flutter_timing_bugs.md) — recipes for route pop gaps, double modals, ghost post-frame callbacks, build-phase side effects, and timer leaks
- [Visual State Screenshots and `@Preview` Replay](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/doc/visual_state_verification.md) — per-state PNG sweeps, shrunk counterexample filmstrips, capture checklist, and IDE `@Preview` widgets
- [Flutter UI Hill-Climbing with `temporal_hunt`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/doc/flutter_hill_climbing.md) — `runWidgetPropertyTest` + `temporal_hunt --flutter --coverage` + LCOV diff loop
- [When to Use `temporal_prop`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop/doc/when_to_use.md) — cross-boundary async teardown, channels, and ordering overview
- [Temporal Architecture Spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/temporal/architecture/spec.md) — adapter contracts and Flutter model boundaries

## Agent Skills

`temporal_prop_flutter` bundles a Dart `package:skills`-compliant skill under `skills/`:

- [`temporal-prop-flutter-lifecycle`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/skills/temporal-prop-flutter-lifecycle/SKILL.md) — pure-Dart Flutter lifecycle model checking and live `TemporalWidgetScope` / `TemporalAsyncZone` testing

Install bundled skills into your workspace with:

```sh
dart run skills@ get
```
