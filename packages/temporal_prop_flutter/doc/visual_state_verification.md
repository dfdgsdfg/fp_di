# Visual State Screenshots and `@Preview` Replay

`temporal_prop_flutter` pairs stateful widget property testing with
`ObservedStateGraph`, PNG screenshot capture, the standard `temporal_prop`
artifact bundle, and interactive `@Preview` widgets.
You can emit per-state PNGs, CSV tables, Mermaid graphs, and provenance
manifests under gitignored `build/temporal_prop/` in one test run, then
inspect counterexamples visually in the IDE.

This workflow is also useful when comparing rendered widget states against a
design-system or Figma component state matrix.

See [preview_replay_and_gallery.dart](../example/preview_replay_and_gallery.dart)
and [flutter_visual_and_preview_test.dart](../test/flutter_visual_and_preview_test.dart)
for runnable code.

## 1. Writing Per-State PNG Bundles Automatically

Wrap the target widget subtree in a `RepaintBoundary` with a `GlobalKey`, then
pass `observeState`, `initialPrefixes`, `captureFrame`, and `artifactDir` (for
example `temporalArtifactPathFor('flow_sweep')` under `build/temporal_prop/`)
to `runWidgetPropertyTest` or `widgetPropertyTest`:

```dart
final prefixes = ModelChecker.extractShortestPrefixes(model);

final result = await runWidgetPropertyTest<_FlowHarness>(
  name: 'FlowVisualSweep',
  setup: (_, _) => mountFlow(),
  pump: ([d]) => tester.pump(d),
  teardown: teardownFlow,
  artifactDir: temporalArtifactPathFor('flow_visual_sweep'),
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
```

When `artifactDir` is set (or `TEMPORAL_HUNT_OUT_DIR` is supplied by
`temporal_hunt`), the runner writes:

- `manifest.json` (`schemaVersion: 1`, status, seed, timestamps, SDK/OS provenance, and sorted file inventory)
- `report.json` (`TemporalPbtDiff`-compatible telemetry)
- `report.md` (summary tables, Mermaid `stateDiagram-v2`, and relative links to `screenshots/*.png`)
- `properties.csv` and `transitions.csv` (RFC 4180 metrics tables)
- `screenshots/state_<key>.png` (first-visit PNG per `observeState` key)

## 2. Shrunk Counterexample Filmstrips

When a property run fails, `runWidgetPropertyTest` shrinks the action sequence
to a minimal trace and replays it once to populate `failure.filmstrip`
(`List<ObservedFilmstripFrame>`). With `artifactDir` set, the bundle also writes:

- `counterexample.json` (serialized counterexample metadata and step frames)
- `screenshots/step_00_<label>.png` ... (PNG per step of the shrunk sequence)
- A `Shrunk Counterexample Filmstrip` Markdown table inside `report.md` marking
  the offending frame (`Violation: YES`).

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
