---
name: temporal-prop-contracts
description: >-
  Embed TemporalSpec contracts and assert-guarded monitoring in Dart or Flutter
  libraries using temporal_prop_core with zero release AOT overhead, and verify
  them in test/ with temporal_prop. Use when designing lib/ contracts, checking
  tree-shaking rules, or setting up test-side ModelChecker and PBT conventions.
---

# Temporal Contracts & Release Tree-Shaking (`temporal_prop_core` + `temporal_prop`)

Follow this checklist when choosing between pure test-only wiring and first-class `temporal_prop_core` integration.

## Default Policy: Apps Stay Free, Libraries Expose Zero-Cost Sockets

- **Standard app or plain package** *(recommended default)*: Omit `temporal_prop*` from `dependencies:`. Add only `dev_dependencies: temporal_prop` (+ `temporal_prop_flutter`) and wire `TemporalSpec`, `ModelChecker`, and PBT strictly inside `test/`.
- **First-class integrated library (declarative)**: Depend on `temporal_prop_core` and import only `package:temporal_prop_core/contract.dart` to expose `TemporalSpec` values without monitor code; wire engines in `test/`.
- **First-class integrated library (live internal hooks)**: Depend on `temporal_prop_core` and guard all `TemporalRegistry` / `TemporalHostMixin` calls inside `assert(...)` so release builds have zero overhead and debug apps stay silent unless inside `TemporalTestZone` / PBT runners.

## 1. Split Runtime vs. Dev Dependencies

Declare only `temporal_prop_core` in `dependencies:` and keep verification harnesses in `dev_dependencies:`:

```yaml
dependencies:
  temporal_prop_core: ^0.1.0

dev_dependencies:
  temporal_prop: ^0.1.2
```

- **Declarative-only libraries**: Import `package:temporal_prop_core/contract.dart` (`TemporalSpec`, `TemporalSnapshot`, `TraceRingBuffer`, `TemporalViolation`) without pulling in the online monitor engine.
- **Instrumented libraries**: Import `package:temporal_prop_core/temporal_prop_core.dart` and mix in `TemporalHostMixin` or call `TemporalRegistry.attachSpec`, `record`, and `detach`.

## 2. Preserve Release AOT Tree-Shaking

Dart release AOT binaries (`dart compile exe`, `flutter build --release`) delete `assert(...)` blocks and tree-shake unreferenced contract specs only when all references stay behind assertions:

- **Build specs lazily**: Define contracts inside the `TemporalHostMixin.temporalSpec` getter or `TemporalRegistry.attachSpec(spec: () => ...)` closures, never inside eager instance fields.
- **Keep monitors assertion-scoped**: Route all `onStateChange`, `onEvent`, and `onDispose` calls through `TemporalHostMixin.recordTemporal`, `TemporalRegistry.record`, or `assert(() { ... return true; }())`.
- **Keep `TemporalRegistry.enabled` opt-in**: Leave the default `false` in production code; activate via `TemporalTestZone` in tests or `--dart-define=TEMPORAL_PROP_ENABLED=true` during debug profiling.
- **Preserve 5-type reification**: Use `TemporalRegistry.attachSpec` or `TemporalSpecRuntime.createMonitor` (via `TemporalSpec.withReifiedTypes`) when widening generic `TemporalSpec` references so typed snapshots never fail casts at runtime.
- **Verify with a sentinel binary test**: Follow `packages/temporal_prop_core/test/release_zero_cost_test.dart`—compile with `dart compile exe` and verify sentinel strings are absent from release bytes (while present under `--enable-asserts`).

## 3. Test-Side Contract Conventions

Organize test files so one production `TemporalSpec` drives all three verification layers:

1. **Contract isolation (`lib/contract.dart`)**: Export pure `TemporalSpec` values from `contract.dart` with zero `ModelChecker` or `PBT` imports.
2. **Runtime zone check (`test/*_temporal_test.dart`)**: Wrap host execution in `TemporalTestZone.capture` or `TemporalTestZone.runManaged`; never leave `TemporalRegistry.enabled = true` leaked across unrelated tests (reset with `addTearDown` if toggled directly).
3. **Model check suite (`test/*_model_test.dart`)**: Project the production spec with `TemporalModel.withSpec` and test `ModelScenario.pass`, `ModelScenario.negative`, and `ModelScenario.witness` via `ModelChecker.verifySuite`.
4. **Live PBT + leak hunting (`test/*_hunt_test.dart`, `test/*_leak_test.dart`)**: Drive `temporalPropertyTest` / `widgetPropertyTest` with `requireTriggered`, isolate trial state inside `create`/`setup`, save shrunk `counterexample.json` files for deterministic `replayCounterexample` tests, and run `DisposalLeakTracker` / `TemporalAllocationTracker.stopAndCheckLeaks` (inside `tester.runAsync(...)`) for `notDisposed` and `notGced` checks.

## Pitfalls & Caveats

- **Eager field initializers**: Initializing `final _spec = ...;` or `final _monitor = ...createMonitor();` on a host field accessed outside `assert(...)` defeats release AOT tree-shaking.
- **Importing `package:temporal_prop/` in `lib/`**: Pulling harness barrels into production `lib/` forces users' `dependencies:` to include test/CLI runners.
- **Weakening the oracle in tests**: Never relax a production `TemporalSpec` invariant to silence a failing PBT or `temporal_hunt` run; fix the host or tighten generator action preconditions instead.
