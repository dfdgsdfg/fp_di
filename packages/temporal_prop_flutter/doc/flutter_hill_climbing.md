# Flutter UI Hill-Climbing with `temporal_hunt`

An AI agent can iterate on UI exploration heuristics (`WidgetPbtAction`
guards, weights, `pumpDurations`, and model prefixes) by pairing
`runWidgetPropertyTest` with `dart run temporal_prop:temporal_hunt run --flutter`.

See [widget_hunt_fixture.dart](../test/fixtures/widget_hunt_fixture.dart) and
[flutter_temporal_hunt_cli_test.dart](../test/flutter_temporal_hunt_cli_test.dart)
for a complete end-to-end fixture and CLI test.

## 1. Emit Hunt JSON from `testWidgets`

Call `runWidgetPropertyTest` inside a `testWidgets` test and print
`result.formatHuntOutput()`. That helper wraps the `TemporalPbtDiff`-compatible
report JSON between `TEMPORAL_HUNT_JSON_BEGIN` and `TEMPORAL_HUNT_JSON_END`:

```dart
final result = await runWidgetPropertyTest<_HuntHost>(
  name: 'CheckoutHunt',
  setup: setupHarness,
  pump: ([d]) => tester.pump(d),
  teardown: teardownHarness,
  actions: actions,
  runs: 8,
  maxSteps: 10,
  seed: 2026,
);

print(result.formatHuntOutput());
expect(result.passed, isTrue);
```

Use `WidgetPbtAction.guided` to record `ctx.classify(...)` and `ctx.tag(...)`
buckets inside action handlers.

## 2. Run `temporal_hunt --flutter --coverage` and Diff Candidates

Execute the target widget test through `temporal_hunt run --flutter`:

```sh
dart run temporal_prop:temporal_hunt run --flutter --coverage \
  --scope checkout_page.dart \
  --target test/checkout_hunt_test.dart \
  --json
```

What `--flutter --coverage` does:

1. Runs `flutter test --coverage --coverage-path <tempLcov>` cleanly without
   leaving stale `coverage/` artifacts, while setting `TEMPORAL_HUNT_OUT_DIR`
   to `build/temporal_prop/<target>` (or `--out-dir`, disabled via
   `--no-artifacts`) so `runWidgetPropertyTest` writes screenshots too.
2. Parses the LCOV hit counts in pure Dart, filtered by `--scope` (and optional
   `--scope-root`).
3. Extracts the JSON block from `result.formatHuntOutput()`, merges
   `codeCoverage`, and writes the standard artifact bundle (`manifest.json`,
   `report.json`, `report.md`, `properties.csv`, `transitions.csv`,
   `counterexample.json`, `screenshots/*.png`) under gitignored
   `build/temporal_prop/`.

Compare two candidate `report.json` files with `temporal_hunt diff`:

```sh
dart run temporal_prop:temporal_hunt diff \
  build/temporal_prop/baseline/report.json \
  build/temporal_prop/candidate/report.json --json
```

Pass `--dart-define=...` flags to `flutter test` after `--` when comparing
generator profiles inside one fixture.

## 3. Agent Hill-Climbing Loop

Inspect the diff output (`improved`, `codeCoverage`, `resolvedVacuousProperties`,
and unreached `actionGuards`) after each change and adjust only one lever at a
time:

- **Resolve vacuous temporal properties**: Add preconditions (`initialPrefixes`
  from `ModelChecker.extractShortestPrefixes`) or tune `WidgetPbtAction`
  weights so triggered rules reach `vacuous: false`.
- **Unlock zero-hit action guards**: Check `guard == false` counts and add setup
  steps or prerequisite transitions in earlier actions.
- **Trigger frame and route windows**: Vary `pumpDurations` across partial frame
  and transition durations (`16ms`, `100ms`, `300ms`) so async completions
  land during route exit or post-frame gaps.
