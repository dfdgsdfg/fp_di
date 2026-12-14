# Production Contract Embedding, AOT Tree-Shaking, and Test Conventions

Follow these rules when deciding whether to keep `temporal_prop` strictly in `dev_dependencies` or expose first-class contracts from a library with `temporal_prop_core`.

## Recommended Default: App Code vs. First-Class Libraries

Do not run continuous temporal monitoring in production apps. Put `temporal_prop` in `dev_dependencies:` by default, and add `temporal_prop_core` to `dependencies:` only when building a first-class library whose consumers wire specs in `test/`.

| Target | `dependencies:` | `dev_dependencies:` | Release AOT Cost | Pattern |
|---|---|---|---|---|
| **Standard app or package** *(recommended default)* | None (`temporal_prop*` absent) | `temporal_prop` (+ `temporal_prop_flutter`) | 0 (not imported) | Keep production `lib/` plain Dart/Flutter; wire `TemporalSpec`, `ModelChecker`, `temporalPropertyTest`, and `widgetPropertyTest` only inside `test/` |
| **First-class library — declarative contract** | `temporal_prop_core` (`contract.dart` only) | `temporal_prop` | 0 (TFA tree-shaken) | Expose pure `TemporalSpec` definitions from `lib/`; wire `ModelChecker` and PBT in `test/` |
| **First-class library — internal transition hooks** | `temporal_prop_core` (`temporal_prop_core.dart`) | `temporal_prop` | 0 (`assert` stripped + TFA) | Emit internal cancellation, rollback, or batch transitions strictly inside `assert(...)` via `TemporalRegistry` (off by default; active only inside `TemporalTestZone` and PBT runners) |

## 1. Package Dependency Split

Keep production runtime dependencies minimal by splitting runtime contracts from test and CLI harnesses in `pubspec.yaml`:

```yaml
dependencies:
  temporal_prop_core: ^0.1.0 # Pure contracts + assert-only runtime monitor

dev_dependencies:
  temporal_prop: ^0.1.2      # ModelChecker, PBT, memory/leak harnesses, temporal_hunt CLI
```

- **Production `lib/`**: Import only `package:temporal_prop_core/contract.dart` or `package:temporal_prop_core/temporal_prop_core.dart`.
- **Verification `test/`**: Import `package:temporal_prop/temporal_prop.dart` (and `package:temporal_prop_flutter/temporal_prop_flutter.dart` for widget tests).

## 2. Embedding Contracts in Production Code

### Pattern A: Declarative Contract Only (`contract.dart`)

Use `package:temporal_prop_core/contract.dart` when a library exposes invariants as pure values without emitting runtime snapshots itself:

```dart
import 'package:temporal_prop_core/contract.dart';

typedef SessionState = ({bool open, int pending});
typedef SessionSpec = TemporalSpec<SessionState, void, String, void, void>;

SessionSpec buildSessionContract() => SessionSpec.all([
  SessionSpec.invariant(
    'NonNegativePending',
    holds: (s) => s.state!.pending >= 0,
  ),
  SessionSpec.leadsTo(
    'CloseDrainsPending',
    trigger: (s) => !s.state!.open,
    target: (s) => s.state!.pending == 0,
  ),
]);
```

Consumers import `buildSessionContract` only inside `test/` or build `TemporalSpec` lazily inside `assert(...)`.

### Pattern B: Live `assert`-Guarded Instrumentation (`temporal_prop_core.dart`)

Use `TemporalHostMixin` or `TemporalRegistry` when a library records its own lifecycle transitions so black-box `temporalPropertyTest` runs catch internal bugs automatically:

```dart
import 'package:temporal_prop_core/temporal_prop_core.dart';

final class SessionHost
    with TemporalHostMixin<SessionState, void, String, void, void> {
  SessionHost() {
    initTemporalMonitor(initialState: _state);
  }

  SessionState _state = (open: true, pending: 0);

  @override
  TemporalSpec<SessionState, void, String, void, void> get temporalSpec =>
      buildSessionContract();

  void addWork() {
    _state = (open: _state.open, pending: _state.pending + 1);
    recordTemporal((m) => m.onStateChange(_state, event: 'AddWork'));
  }

  void dispose() {
    _state = (open: false, pending: _state.pending);
    recordTemporal((m) => m.onStateChange(_state, event: 'Close'));
    disposeTemporalMonitor();
  }
}
```

If you wrap `TemporalRegistry` manually instead of mixing in `TemporalHostMixin`, pair `TemporalRegistry.attachSpec` (taking a lazy `spec: () => ...` closure), `TemporalRegistry.record`, and `TemporalRegistry.detach`.
When abstracting over generic `TemporalSpec<S, dynamic, E, dynamic, dynamic>` hosts, use `TemporalSpecRuntime.createMonitor` (backed by `TemporalSpec.withReifiedTypes`) or `TemporalRegistry.attachSpec` so all five channel type parameters stay reified at runtime.

## 3. Release AOT Tree-Shaking Rules (Zero Cost)

Dart release AOT builds (`dart compile exe`, `flutter build ... --release`) strip `assert(...)` bodies completely, allowing Tree-Shaking Type Flow Analysis (TFA) to delete unreferenced contract builders and monitor code.

| Rule | Do | Avoid |
|---|---|---|
| **Contract construction** | Build specs inside `TemporalHostMixin.temporalSpec` getters or `TemporalRegistry.attachSpec(spec: () => ...)` closures | Storing eagerly constructed `TemporalSpec` or `TemporalMonitor` in instance fields outside `assert(...)` |
| **Monitor calls** | Use `TemporalHostMixin`, `TemporalRegistry.*`, or `assert(() { ... return true; }())` | Calling `monitor.onStateChange(...)` directly in non-assert production statements |
| **Debug activation** | Keep `TemporalRegistry.enabled` at its `false` default; activate via `TemporalTestZone`, `temporalPropertyTest`, or `--dart-define=TEMPORAL_PROP_ENABLED=true` | Setting `TemporalRegistry.enabled = true` unconditionally in library constructors or `main()` |
| **Package boundary** | Depend only on `temporal_prop_core` inside `lib/` | Importing `package:temporal_prop/...` or `package:temporal_prop_flutter/temporal_prop_flutter.dart` matchers in `lib/` |

```dart
// Good: getter + assert-only attachment; stripped completely in AOT release.
TemporalSpec<int, void, String, void, void> get temporalSpec =>
    TemporalSpec.invariant('Positive', holds: (s) => !s.hasState || s.state! > 0);

// Bad: eager field pins TemporalSpec strings and monitor types in release binaries.
final TemporalMonitor<int, void, String, void, void> _monitor =
    buildSpec().createMonitor();
```

### Verify Zero-Cost Tree-Shaking

Follow the negative-control pattern in [release_zero_cost_test.dart](../../temporal_prop_core/test/release_zero_cost_test.dart):

1. Place a unique sentinel string inside your contract's `TemporalSpec.invariant('__SENTINEL__', ...)`.
2. Compile a sample entrypoint with `dart compile exe` (release mode) and assert the executable prints expected output while its bytes contain zero occurrences of the sentinel.
3. Compile the same entrypoint with `dart compile exe --enable-asserts` as a negative control and assert the sentinel survives when assertions are enabled.

## 4. Test-Side Contract Conventions

### File and Boundary Layout

- **Library code (`lib/`)**: Place public contracts in `lib/contract.dart` (re-exporting only `package:temporal_prop_core/contract.dart` types) or `lib/src/.../contract.dart`.
- **Unit runtime tests (`test/*_temporal_test.dart`)**: Drive `TemporalHostMixin` hosts inside `TemporalTestZone.capture` / `TemporalTestZone.runManaged`.
- **Exhaustive models (`test/*_model_test.dart`)**: Lift the exact production `TemporalSpec` onto `TemporalModel.withSpec` and verify pass, negative-control, and witness scenarios with `ModelChecker.verifySuite`.
- **Agentic PBT & leak hunts (`test/*_hunt_test.dart`, `test/*_leak_test.dart`)**: Drive live async interleavings with `temporalPropertyTest` / `widgetPropertyTest` and check `DisposalLeakTracker` / `TemporalAllocationTracker`.

### One Spec Across Three Verification Engines

Keep one canonical `TemporalSpec` in production and reuse it across every test layer instead of duplicating rules in test assertions:

1. **Runtime debug check**: Verify normal transitions inside `TemporalTestZone.capture` (`TemporalRegistry` turns on automatically in the zone without changing global state).
2. **Exhaustive model check**: Run `ModelChecker.verifySuite` with `ModelScenario.pass`, `ModelScenario.negative` (verifying injected bug detection), and `ModelScenario.witness`.
3. **Stateful PBT + leak hunting**: Run `temporalPropertyTest` with `requireTriggered` (rejecting vacuous passes) and replay saved `TemporalCounterexampleRecord` / `MemoryRetentionCounterexample` JSON files as permanent regression tests.

### Test Hygiene Rules

- **Prefer `TemporalTestZone` over global flags**: Avoid mutating `TemporalRegistry.enabled` globally; when testing opt-in flag behavior outside a zone, reset `TemporalRegistry.enabled` in `addTearDown`.
- **Never weaken the production oracle**: When a `temporal_hunt` or PBT run fails, fix the production state machine or strengthen a missing generator precondition—never relax `TemporalSpec` invariants to turn a test green.
- **Keep shrinkable factories stateless**: Create a fresh host or widget harness inside `create` / `setup` with zero shared mutable singletons across trials.
- **Check `notGced` leaks outside `FakeAsync`**: Run `TemporalAllocationTracker.stopAndCheckLeaks()` / `checkNoLeaksAsync()` inside `await tester.runAsync(...)` (`--enable-vmservice` adds `RetainingPath` chains; plain `flutter test` uses `DisposalLeakTracker.forceGc` fallback).
