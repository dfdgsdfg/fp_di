# temporal_prop_flutter — Catch Flutter route, modal, frame, and async timing bugs

`temporal_prop_flutter` brings `temporal_prop`'s temporal specs and shrinking
property tests into Flutter's widget tree, `Navigator`, `SchedulerBinding`,
and `FakeAsync`—with zero overhead in release builds via `assert`.

## Why `temporal_prop_flutter`?

Single-path `testWidgets` checks miss subtle Flutter timing bugs that only fail
when route animations, modals, frame callbacks, and async tasks interleave.
`temporal_prop_flutter` observes Flutter's real lifecycle phases and lets
`widgetPropertyTest` explore and shrink those timing races inside `FakeAsync`:

| Flutter Timing Bug | What Happens in Production | Built-in Preset & Hook |
|---|---|---|
| Route exit 300ms race | `Navigator.pop()` finishes visually later; async reply hits `setState` or dialog before `dispose()` | `FlutterTemporalSpecs.noWorkAfterRoutePop` + `TemporalNavigatorObserver` |
| Double modal / sheet | Concurrent retries call `showDialog` twice, stacking duplicate overlays | `FlutterTemporalSpecs.noDoubleModal` + `TemporalNavigatorObserver` |
| Ghost `addPostFrameCallback` | Callback fires after widget unmount or route exit and touches stale `BuildContext` | `FlutterTemporalSpecs.noPostFrameAfterDispose` + `TemporalWidgetScope.schedulePostFrame` |
| Side effects in `build()` | Sync state change or notification fires during `persistentCallbacks` | `FlutterTemporalSpecs.noBuildPhaseSideEffects` |
| Leaked or background timers | `Timer` stays alive across `dispose()` or `AppLifecycleState.paused` | `FlutterTemporalSpecs.noLeakedTimerOnDispose` / `noBackgroundTimers` + `TemporalAsyncZone` |

Compared to standard Flutter test tools:

- **Plain `testWidgets`**: checks one hand-written path; rarely triggers route, modal, frame, and async interleavings.
- **Golden tests**: snapshot manually arranged states; they do not discover unexpected transition paths or shrink temporal failures.
- **`temporal_prop_flutter`**: explores UI and async interleavings under `FakeAsync`, enforces `TemporalSpec` invariants, shrinks failing sequences, captures per-state PNGs and counterexample filmstrips, and replays traces in `@Preview`.

## Features

- **Stateful `WidgetTester` PBT with shrinking (`widgetPropertyTest`).**
  Interleave UI actions, partial `tester.pump(duration)` frame advances, route
  transitions, and `AsyncFuzzController` completions inside `FakeAsync`, then
  shrink failing UI sequences automatically via DDMin.
- **Automatic route pop & modal stack tracking (`TemporalNavigatorObserver`).**
  Detect state updates during the 300ms `didPop` exit animation before
  `dispose()` (`RouteLifecyclePhase.popping`) and overlapping dialogs/sheets
  (`activeModalCount`) via `TemporalWidgetScope(navigatorObserver: ...)`.
- **Ghost post-frame & `SchedulerBinding` safety.** Track user callbacks via
  `TemporalWidgetScope.schedulePostFrame` to catch callbacks resolving after
  route exit or unmount alongside `WidgetRenderPhase` and `AppLifecyclePhase`.
- **Ready-to-use `FlutterTemporalSpecs` presets.** Compose
  `noBuildPhaseSideEffects`, `noLeakedTimerOnDispose`, `noDoubleModal`,
  `noWorkAfterRoutePop`, `noPostFrameAfterDispose`, `noBackgroundTimers`, or
  `standard()` directly with `+`.
- **Zone-tracked async timers and microtasks (`TemporalAsyncZone`).** Capture
  pending timers and microtasks deterministically under `flutter_test` and
  `FakeAsync`, stripping all hooks in release builds via `assert`.
- **State-space maps, PNG filmstrips, standard artifacts, and `@Preview` replay.**
  Record `ObservedStateGraph` (`toMermaid`, `toJson`), emit standard
  gitignored bundles under `build/temporal_prop/` (`manifest.json`,
  `report.json`, `report.md`, `properties.csv`, `transitions.csv`,
  `counterexample.json`, `screenshots/*.png`), inspect live states via
  `TemporalReplayPreview` / `TemporalStateGallery`, and hill-climb Flutter
  coverage via `temporal_hunt run --flutter --coverage`.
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

## Examples

| File | Description |
|---|---|
| [main.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/main.dart) | Flutter demo wiring `TemporalNavigatorObserver`, `FlutterTemporalSpecs`, `TemporalWidgetScope.schedulePostFrame`, `TemporalAsyncZone`, modal dialog, and detail route |
| [preview_replay_and_gallery.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/preview_replay_and_gallery.dart) | Flutter `@Preview` showcase using `TemporalReplayPreview` and `TemporalStateGallery` |
| [widget_frame_ordering.dart](https://github.com/dfdgsdfg/fp_di/blob/main/packages/temporal_prop_flutter/example/widget_frame_ordering.dart) | Pure-Dart verification suite across `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, and `GesturePointerFocusModel` |

## Documentation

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
