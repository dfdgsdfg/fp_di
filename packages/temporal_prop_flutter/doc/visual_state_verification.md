# Visual State Screenshots and `@Preview` Replay

`temporal_prop_flutter` pairs stateful widget property testing with
`ObservedStateGraph`, PNG screenshot capture, and interactive `@Preview` widgets.
You can capture a screenshot for every reachable UI state in one test run and
inspect counterexamples visually in the IDE.

This workflow is also useful when comparing rendered widget states against a
design-system or Figma component state matrix.

See [preview_replay_and_gallery.dart](../example/preview_replay_and_gallery.dart)
and [flutter_visual_and_preview_test.dart](../test/flutter_visual_and_preview_test.dart)
for runnable code.

## 1. Capturing Per-State PNG Screenshots

Wrap the target widget subtree in a `RepaintBoundary` with a `GlobalKey`, then
pass `observeState`, `initialPrefixes`, and `captureFrame` to
`runWidgetPropertyTest` (or `widgetPropertyTest`):

```dart
final prefixes = ModelChecker.extractShortestPrefixes(model);

final result = await runWidgetPropertyTest<_FlowHarness>(
  name: 'FlowVisualSweep',
  setup: (_, _) => mountFlow(),
  pump: ([d]) => tester.pump(d),
  teardown: teardownFlow,
  initialPrefixes: prefixes,
  visitAllPrefixes: true,
  observeState: (h) => h.vm.phase,
  captureFrame: (h) => tester.runAsync<Uint8List?>(
    () => captureRepaintBoundaryPng(h.boundaryKey, pixelRatio: 2.0),
  ),
  actions: actions,
  runs: 4,
  maxSteps: 4,
  seed: 2026,
);

final graph = result.report!.stateGraph!;
for (final entry in graph.stateScreenshots.entries) {
  File('build/state_shots/${entry.key}.png').writeAsBytesSync(entry.value);
}
File('build/state_shots/report.html').writeAsStringSync(
  graph.toHtmlReport(title: 'Flow Visual Sweep'),
);
```

- `visitAllPrefixes: true` runs each prefix from `initialPrefixes` once before
  seeded random fuzzing, guaranteeing a screenshot for every reachable state.
- `graph.stateScreenshots` stores the first-visit PNG bytes per `observeState`
  key.
- `graph.toHtmlReport(...)` produces a self-contained HTML report with a
  Mermaid `stateDiagram-v2` graph and embedded PNG cards.

## 2. Shrunk Counterexample Filmstrips

When a property run fails, `runWidgetPropertyTest` shrinks the action sequence
to a minimal trace and replays it once to populate `failure.filmstrip`
(`List<ObservedFilmstripFrame>`):

- Pass `counterexampleFilmstrip: failure.filmstrip` and
  `violationSummary: failure.violation.toString()` to `stateGraph.toHtmlReport(...)`.
- The HTML report highlights the exact frame where `TemporalViolation` fired so
  reviewers see the visual state alongside the trace.

## 3. Capture Checklist in `flutter test`

Keep widget-test screenshots readable and reproducible:

- **Load real fonts**: `flutter test` uses the block Ahem font by default. Load
  app and icon fonts with `FontLoader` in `setUpAll` before rendering text.
- **Fix viewport and pixel ratio**: Set `tester.view.physicalSize` and
  `tester.view.devicePixelRatio`, and reset them in `addTearDown`.
- **Advance animations with fixed `pump(duration)`**: Avoid `pumpAndSettle()`
  when infinite animations such as `CircularProgressIndicator` are mounted.
- **Wrap PNG encoding in `tester.runAsync`**: `captureRepaintBoundaryPng` calls
  `ui.Image.toByteData`, which stalls under `FakeAsync` without `runAsync`.

## 4. Interactive `@Preview` Inspection

Import `package:flutter/widget_previews.dart` and expose two debug previews in
your package:

- `TemporalReplayPreview`: Replays a harness and `List<TemporalReplayStep>`
  step-by-step in the IDE preview pane. It displays `TemporalViolation` banners
  live on the offending step and keys the child subtree (`KeyedSubtree`) so
  rewinding or resetting rebuilds child `State` and `Navigator` trees cleanly.
- `TemporalStateGallery`: Displays discovered reachable states (`TemporalGalleryEntry`)
  side-by-side with their shortest action traces (`traceSteps`).
