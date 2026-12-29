---
type: spec
title: "Signal Temporal Contracts — Design"
description: "Contract-only temporal_prop_core integration for fp_signal and fp_listenable with isolated testing.dart runtime observers and zero production overhead."
tags: [signal, listenable, temporal, contracts, verification]
depends_on:
  - "specs/signal/architecture/spec.md"
  - "specs/signal/core/spec.md"
  - "specs/signal/listenable/spec.md"
---

# Signal Temporal Contracts — Design

[Requirements](requirements.md) · [Decision log](log.md)

Architecture: [Signal architecture](../architecture/spec.md). Core signal runtime: [Signal core](../core/spec.md). Flutter adapter: [ValueListenable adapter](../listenable/spec.md). Temporal runtime: [Temporal architecture](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/architecture/spec.md).

## Overview

`fp_signal` and `fp_listenable` promote temporal contracts into dedicated pure entry points (`package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart`, mirroring `package:fp_di/temporal.dart`) that import only `package:temporal_prop_core/contract.dart`, while keeping core barrels (`fp_signal.dart`, `contract.dart`, `tooling.dart`, `fp_listenable.dart`) completely free of `temporal_prop_core` imports and isolating all runtime monitor attachments in `package:fp_signal/testing.dart` and `package:fp_listenable/testing.dart`.
Because `Signal<T>` and `ValueListenable<T>` expose synchronous `.value` reads and `addListener` / `removeListener` notifications directly, test observers evaluate `TemporalSpec` oracles externally over post-commit notifications without adding monitor fields or hooks to production signal nodes.

This design fulfills [the requirements](requirements.md) and records the accepted architectural boundary in [the decision log](log.md).

## Context & Boundaries

C4 component view inside a **Dart VM test runner or Dart/Flutter application isolate**. Production entry points consume only the formula and trace AST types from `temporal_prop_core/contract.dart`, whereas test entry points bridge live signals into `temporal_prop_core/runtime.dart`, `temporal_prop`, and `temporal_prop_flutter`.

```mermaid
flowchart LR
  subgraph TempCore["package:temporal_prop_core (Zero Runtime Deps)"]
    TCContract["contract.dart (TemporalSpec, TemporalSnapshot, Expr AST)"]
    TCRuntime["runtime.dart (TemporalMonitor, TemporalTestZone)"]
  end

  subgraph ProdCore["Core Signal & Listenable Libraries (Zero Temporal Imports)"]
    SigCore["fp_signal.dart & fp_signal/contract.dart"]
    VLCore["fp_listenable.dart & fp_listenable/contract.dart"]
  end

  subgraph ProdTemporal["Dedicated Temporal Contract Barrels"]
    SigTemp["fp_signal/temporal.dart (SignalTemporalSpec, SignalTemporalSpecs, liftTo)"]
    VLTemp["fp_listenable/temporal.dart (re-exports fp_signal/temporal.dart)"]
  end

  subgraph TestBoundary["Isolated Test & Verification Libraries"]
    SigTest["fp_signal/testing.dart (SignalTemporalObserver)"]
    VLTest["fp_listenable/testing.dart (ListenableTemporalObserver)"]
    TempVerify["temporal_prop & temporal_prop_flutter (PBT, ModelChecker, widgetPropertyTest)"]
  end

  SigTemp -->|"uses Signal contracts"| SigCore
  SigTemp -->|"imports contract-only types"| TCContract
  VLTemp -->|"re-exports"| SigTemp
  VLCore -->|"extends & adapts"| SigCore
  SigTest -->|"observes Signal via addListener"| SigCore
  SigTest -->|"consumes signal specs"| SigTemp
  SigTest -->|"feeds snapshots"| TCRuntime
  VLTest -->|"adapts ValueListenable via asSignal"| SigTest
  TempVerify -->|"captures violations & shrinks"| TCRuntime
```

### Entry-Point Ownership Table

| Package & Entry Point | Allowed `temporal_prop*` Imports | Exports | Production Cost |
|---|---|---|---|
| `fp_signal.dart`, `fp_signal/contract.dart`, `fp_signal/tooling.dart` | None | Existing `Signal` core, contracts, and `SignalShapeGraph` | Zero temporal imports or fields |
| `fp_listenable.dart`, `fp_listenable/contract.dart`, `fp_listenable/tooling.dart` | None | Existing `ValueListenable` adapter, contracts, and `ValueShapeGraph` | Zero temporal imports or fields |
| `package:fp_signal/temporal.dart` | `package:temporal_prop_core/contract.dart` (types via `show` only) | `SignalTemporalSpec<T>`, `SignalTemporalSnapshot<T>`, `SignalTemporalSpecifiable<T>`, `SignalTemporalSpecs`, `SignalTemporalSpecLift`, plus pure `temporal_prop_core` types (`TemporalSpec`, `TemporalSnapshot`, `TemporalStepKind`, `TemporalTransitionStatus`, `TemporalFormulaScope`, `TemporalExpr`, `TemporalProperty`, `SnapshotProperty`, `TemporalViolation`) | Zero runtime monitors or hooks |
| `package:fp_listenable/temporal.dart` | None directly (re-exports `package:fp_signal/temporal.dart`) | Identical signal temporal contract surface for Flutter callers | Zero runtime monitors or extra dependencies |
| `package:fp_signal/testing.dart` | `package:temporal_prop_core/runtime.dart` | `SignalTemporalObserver<T>`, `TemporalMonitor`, `TemporalTestZone`, `TemporalViolation` | Test/dev use only (not imported by production barrels) |
| `package:fp_listenable/testing.dart` | `package:fp_signal/testing.dart` (no direct `temporal_prop_core` import needed) | `ListenableTemporalObserver<T>` over `ValueListenable<T>` and `BatchValueNotifier` | Test/dev use only (not imported by production barrels) |

## Constraints & Solution Strategy

1. **Contract-Only `temporal.dart` Isolation & Types-Only Re-Exports**:
   - `package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart` **MUST** import only signal/listenable contracts and `package:temporal_prop_core/contract.dart` and **MUST NOT** import `runtime.dart`, `temporal_prop`, or `temporal_prop_flutter`.
   - Core production barrels (`fp_signal.dart`, `fp_signal/contract.dart`, `fp_signal/tooling.dart`, `fp_listenable.dart`, `fp_listenable/contract.dart`, `fp_listenable/tooling.dart`) **MUST NOT** import or export `package:temporal_prop_core/*`, matching the isolation in [the DI temporal specification](../../di/temporal/spec.md).
   - Because `temporal_prop_core/contract.dart` exports top-level formula builder functions (such as `prop` and `allHold`), `fp_signal/temporal.dart` **MUST** re-export only explicit type symbols via `show` so every signal library obeys [`R-UC-AR-SG-003`](../architecture/requirements.md#r-uc-ar-sg-003).
2. **Release AOT Tree-Shaking Guarantee**:
   - Dart AOT Type Flow Analysis (TFA) eliminates code and AST objects only when runtime paths leave them unreferenced, not merely because an external monitor package is absent.
   - Therefore, concrete signal and listenable constructors (`MutableSignal`, `BatchValueNotifier`, `MapSignal`, `CombiningSignal2..8`, and selective nodes) **MUST NOT** accept a `temporalSpec` parameter or store a spec field.
   - Domain contracts declare specs either as standalone top-level/static getters (e.g., `counterSpec`) or as `SignalTemporalSpecifiable<T>.temporalSpec` getters that production signal code ignores. When caller code invokes `temporalSpec` only inside test code or caller-owned `assert(...)` blocks, Dart AOT strips every `TemporalSpec`, `AtomExpr` closure, and formula label from release binaries.
3. **1-Channel Ergonomic Facade & 5-Channel Contravariance Bridge**:
   - `TemporalSpec<S, N, E, ExtE, ExtN>` carries five channels designed for full `CommandStateMachine` and `ViewModel` hosts. Requiring `Never` type arguments across signal code obscures domain intent.
   - `SignalTemporalSpec<T>` fixes unused channels (`typedef SignalTemporalSpec<T> = TemporalSpec<T, Never, Never, Never, Never>`), and `SignalTemporalSpecs` mirrors `TemporalSpec`'s factories (`empty`, `all`, `invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`) for one `T` parameter.
   - Because `TemporalSpec.contramapState<S2>` preserves `N, E, ExtE, ExtN`, calling `contramapState` on `SignalTemporalSpec<T>` yields `TemporalSpec<S2, Never, Never, Never, Never>` rather than a host spec whose `N, E, ExtE, ExtN` differ from `Never`.
   - Therefore, `SignalTemporalSpecLift<T>` exposes `liftTo<S2, N2, E2, ExtE2, ExtN2>(T? Function(S2 state) project)` delegating to `contramap<S2, N2, E2, ExtE2, ExtN2>(state: project)`, while `projectState<T2>` wraps `contramapState<T2>` for 1-channel composition (including records such as `(a, b).zip`).
4. **External `addListener` Observation vs. Engine-Internal Verification**:
   - `Signal<T>` already publishes committed values and post-flush notifications externally via `.value` and `addListener`, allowing `SignalTemporalObserver` to attach to any signal (built-in, derived, `readOnly`, or custom `SignalBridge`) without altering `fp_signal`'s scheduler.
   - Engine-internal properties such as inactive-branch detachment and two-phase rank flushing remain owned by `fp_signal`'s unit, property, and formal model verification ([`V-T-RT-SG-007`](../core/requirements.md#v-t-rt-sg-007), [`V-T-RT-SG-009`](../core/requirements.md#v-t-rt-sg-009)), rather than adding runtime instrumentation hooks to hot evaluation paths.
5. **Sequential `pub.dev` Publication Prerequisite**:
   - `temporal_prop_core` `0.1.0` **MUST** be published on `pub.dev` before any `fp_signal` version declaring `temporal_prop_core: ^0.1.0` can be published cleanly (`publish_fp_signal.yml` resolves external packages from `pub.dev`).

## Building Blocks

### 1. Pure Signal Temporal Contracts (`packages/fp_signal/lib/src/temporal/signal_temporal.dart`, exported via `package:fp_signal/temporal.dart` & `package:fp_listenable/temporal.dart`)

```dart
import 'package:temporal_prop_core/contract.dart';

/// 1-channel [TemporalSnapshot] specialization for synchronous [Signal] timelines.
typedef SignalTemporalSnapshot<T> =
    TemporalSnapshot<T, Never, Never, Never, Never>;

/// 1-channel immutable algebraic [TemporalSpec] specialization for [Signal<T>].
typedef SignalTemporalSpec<T> = TemporalSpec<T, Never, Never, Never, Never>;

/// Pure capability interface for domain hosts exposing a governing [temporalSpec].
///
/// Production signal code does not invoke [temporalSpec]; unreferenced getters
/// are eliminated by release AOT tree-shaking when read only in tests or asserts.
abstract interface class SignalTemporalSpecifiable<T> {
  /// Governing temporal specification for [T], or `null` when unspecified.
  SignalTemporalSpec<T>? get temporalSpec;
}

/// Types-only constructor namespace for 1-channel [SignalTemporalSpec] values.
abstract final class SignalTemporalSpecs {
  static SignalTemporalSpec<T> empty<T>({String? debugLabel, int? maxTraceHistory});

  static SignalTemporalSpec<T> all<T>(
    Iterable<SignalTemporalSpec<T>> specs, {
    String? debugLabel,
    int? maxTraceHistory,
  });

  static SignalTemporalSpec<T> invariant<T>(
    String name, {
    bool Function(T value)? when,
    required bool Function(T value) holds,
    String? whenLabel,
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  });

  static SignalTemporalSpec<T> never<T>(
    String name,
    bool Function(T value) forbidden, { ... });

  static SignalTemporalSpec<T> transition<T>(
    String name,
    bool Function(T prev, T next, SignalTemporalSnapshot<T> snapshot) holds, { ... });

  static SignalTemporalSpec<T> always<T>(
    String name,
    TemporalExpr<SignalTemporalSnapshot<T>> Function(
      TemporalFormulaScope<SignalTemporalSnapshot<T>> t,
    ) build, { ... });

  static SignalTemporalSpec<T> leadsTo<T>(
    String name, {
    required bool Function(T value) trigger,
    required bool Function(T value) target,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    ...
  });

  static SignalTemporalSpec<T> eventually<T>(
    String name,
    bool Function(T value) target, { ... });
}

/// Contravariant projection and 5-channel lifting extensions on [SignalTemporalSpec<T>].
extension SignalTemporalSpecLift<T> on SignalTemporalSpec<T> {
  /// Projects this 1-channel spec onto another 1-channel state type [T2].
  SignalTemporalSpec<T2> projectState<T2>(
    T? Function(T2 value) project, {
    String? debugLabel,
  }) => contramapState<T2>(project, debugLabel: debugLabel);

  /// Lifts this 1-channel signal spec onto a 5-channel host spec
  /// ([CommandStateMachine] or [CommandViewModel]).
  TemporalSpec<S2, N2, E2, ExtE2, ExtN2> liftTo<S2, N2, E2, ExtE2, ExtN2>(
    T? Function(S2 state) project, {
    String? debugLabel,
  }) => contramap<S2, N2, E2, ExtE2, ExtN2>(
    state: project,
    debugLabel: debugLabel,
  );
}
```

- **Nullable State & Transition Alignment (`hasInitialState`, `hasState`, `hasPrevState`)**: `SignalTemporalSpecs` value predicates (`invariant`, `never`, `leadsTo`, `eventually`) **MUST** check `s.hasState` before casting `s.state as T` rather than checking `s.state != null`. Additionally, [the temporal runtime monitor](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/monitor/spec.md#unified-62-channel-snapshot-semantics) provides `TemporalMonitor.onCreate(..., hasInitialState: true)` and tracks `TemporalSnapshot.hasPrevState` inside `isStateTransition`, so nullable timelines (`Signal<int?>`) evaluate both initial `null` values and `null <-> non-null` transitions accurately. When `T` is nullable (`null is T`), returning `null` from `project` in `projectState` or `liftTo` projects a valid `null` state rather than filtering out the outer step; callers wanting to skip outer steps for nullable `T` **SHOULD** apply `guardedBy` on the lifted spec.

### 2. Test-Only Signal & Listenable Observers (`packages/fp_signal/lib/testing.dart` & `packages/fp_listenable/lib/testing.dart`)

- **`SignalTemporalObserver<T>`** (`packages/fp_signal/lib/testing.dart`, backed by `temporal_prop_core/runtime.dart`):
  - `SignalTemporalObserver.attach(Signal<T> signal, {required SignalTemporalSpec<T> spec, String? name, bool captureInitial = true, void Function(TemporalViolation violation, StackTrace stackTrace)? onTemporalViolation})`: creates a `TemporalMonitor<T, Never, Never, Never, Never>` directly via `spec.createMonitor(name: name)` (which registers automatically with `TemporalTestZone.current` inside `TemporalMonitor`'s constructor without populating `TemporalRegistry`), records `monitor.onCreate(initialState: signal.value, hasInitialState: true)` when `captureInitial` is `true`, and registers a listener forwarding `monitor.onStateChange(signal.value)` on each notification (calling `monitor.disposeMonitor()` before rethrowing if `onCreate` or `addListener` throws).
  - `static SignalTemporalObserver<T>? attachHost<T>(SignalTemporalSpecifiable<T> host, Signal<T> signal, {String? name, bool captureInitial = true, void Function(TemporalViolation violation, StackTrace stackTrace)? onTemporalViolation})`: attaches when `host.temporalSpec` returns non-null.
  - `TemporalMonitor<T, Never, Never, Never, Never> get monitor`: exposes `trace`, `coverage`, and step count for assertions and vacuity checks.
  - `void recordDispose()`: records `monitor.onDispose()` when a test or harness explicitly disposes an underlying `WritableSignal`.
  - `void checkQuiescence()`: delegates to `monitor.checkQuiescence()` to verify unresolved liveness obligations at test end.
  - `void dispose()`: idempotently removes the attached listener from `signal` and calls `monitor.disposeMonitor()` to cancel any bounded-time `within` timers.
- **`ListenableTemporalObserver<T>`** (`packages/fp_listenable/lib/testing.dart`):
  - `ListenableTemporalObserver.attach(ValueListenable<T> listenable, {required SignalTemporalSpec<T> spec, String? name, bool captureInitial = true, void Function(TemporalViolation violation, StackTrace stackTrace)? onTemporalViolation})`: delegates via `listenable.asSignal()` to `SignalTemporalObserver<T>.attach` so Flutter `BatchValueNotifier`, derived `*ValueListenable`, and plain `ValueNotifier` timelines share identical monitoring semantics.

### 3. Planned Package File Layout

| Package | File | Role |
|---|---|---|
| `fp_signal` | `packages/fp_signal/pubspec.yaml` | Add `dependencies: { temporal_prop_core: ^0.1.0 }` |
| `fp_signal` | `packages/fp_signal/lib/src/temporal/signal_temporal.dart` | `SignalTemporalSnapshot`, `SignalTemporalSpec`, `SignalTemporalSpecifiable`, `SignalTemporalSpecs`, `SignalTemporalSpecLift` |
| `fp_signal` | `packages/fp_signal/lib/temporal.dart` | Export `signal_temporal.dart` and `show` pure `temporal_prop_core/contract.dart` types (zero imports in `fp_signal.dart`/`contract.dart`/`tooling.dart`) |
| `fp_signal` | `packages/fp_signal/lib/testing.dart` | `SignalTemporalObserver<T>` and re-exported `TemporalMonitor`, `TemporalTestZone`, `TemporalViolation` |
| `fp_listenable` | `packages/fp_listenable/lib/temporal.dart` | Re-export `package:fp_signal/temporal.dart` (zero `temporal_prop*` imports in `fp_listenable.dart`/`contract.dart`/`tooling.dart`) |
| `fp_listenable` | `packages/fp_listenable/lib/testing.dart` | `ListenableTemporalObserver<T>` adapter over `ValueListenable<T>` |

## Runtime Behavior

### Test Observation Over Coalescing Batches (`SignalBatch.run` / `ListenableBatch.run`)

```mermaid
sequenceDiagram
  participant Test as Test / TemporalTestZone
  participant Obs as SignalTemporalObserver
  participant Composed as Derived or Zipped Signal
  participant SigA as MutableSignal A
  participant SigB as MutableSignal B
  participant Mon as TemporalMonitor

  Test->>Obs: SignalTemporalObserver.attach(Composed, spec)
  Obs->>Mon: createMonitor() & onCreate(initialState: Composed.value, hasInitialState: true)
  Obs->>Composed: addListener(onNotify)
  Test->>SigA: SignalBatch.run(() { A.value = a2; B.value = b2; })
  Note over SigA,Composed: Phase 1a commits A & B before Phase 1b/2 notifications
  Composed->>Obs: single post-commit notification
  Obs->>Mon: onStateChange(Composed.value)
  alt Spec Property Violated
    Mon-->>Obs: throw TemporalViolation (captured by TemporalTestZone or test)
  else All Properties Hold
    Test->>Obs: recordDispose() / checkQuiescence()
    Obs->>Mon: onDispose() / checkQuiescence()
  end
  Test->>Obs: dispose()
  Obs->>Composed: removeListener(onNotify)
  Obs->>Mon: disposeMonitor()
```

### Edge-Case Rules

1. **Idempotent `dispose()`, attach-failure rollback, and late disposal**: if `monitor.onCreate(...)` (including an initial-state `TemporalViolation`) or `signal.addListener(onNotify)` throws during `SignalTemporalObserver.attach`, `attach` **MUST** invoke `monitor.disposeMonitor()` before rethrowing so no orphaned monitor or `within` timer remains registered in `TemporalTestZone`. Calling `dispose()` on `SignalTemporalObserver` or `ListenableTemporalObserver` multiple times **MUST** be safe, **MUST** detach the listener on the first call, and **MUST** reject subsequent `recordDispose()` calls gracefully without feeding disposed monitors.
2. **Violation propagation & Flutter `ChangeNotifier` isolation**: `MutableSignal` and `BatchValueNotifier` flush listeners cleanly inside [Signal core](../core/spec.md#internal-push-pull-engine-contracts), resetting flush state before propagating uncaught throws, whereas plain Flutter `ValueNotifier` (`ChangeNotifier.notifyListeners`) catches listener exceptions internally and routes them to `FlutterError.reportError`. Inside `TemporalTestZone.capture` (`throwOnViolation: false`), `TemporalMonitor` records violations without throwing out of either listener mechanism, avoiding spurious `FlutterError` reports. When `onTemporalViolation` is supplied on `SignalTemporalObserver` or `ListenableTemporalObserver`, the observer catches `TemporalViolation` inside the listener and forwards it directly to `onTemporalViolation` before `ChangeNotifier` swallows it; otherwise `MutableSignal` and `BatchValueNotifier` propagate `TemporalViolation` synchronously and plain `ValueNotifier` reports via `FlutterError.reportError` (failing `testWidgets`).
3. **`WritableSignal.dispose()` visibility**: standard `Signal.addListener` emits no disposal event, so tests verifying `allowDispose: false` liveness obligations call `observer.recordDispose()` or `observer.checkQuiescence()` explicitly after disposing the source signal.
4. **Coalesced `0 -> 1` listener isolation**: while `SignalTemporalObserver` stays attached to a derived or selective signal, normal ref-counting keeps upstream nodes attached; calling `observer.dispose()` transitions `1 -> 0` and detaches upstream branches cleanly.

## Risks & Trade-offs

- **Adding `temporal_prop_core` to `fp_signal` vs. keeping `fp_signal` dependency-free**:
  - `fp_signal` trades its `dependencies: {}` manifest for one zero-dependency kernel package (`temporal_prop_core: ^0.1.0`), matching the pattern already established between `fp_di` and `fp_cancel`.
  - Release binaries keep zero monitor overhead only when host code avoids calling `.temporalSpec` outside tests or `assert(...)`. Direct constructor parameters (`temporalSpec: ...`) on signals remain prohibited because eager closure allocation defeats AOT dead-code elimination.
- **Deferred publication coupling**:
  - Until `temporal_prop_core` `0.1.0` publishes to `pub.dev`, `fp_signal` cannot publish a release depending on `^0.1.0`; local workspace development resolves both via workspace overrides.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification) and execute against pure Dart and Flutter packages following [Automated tests](../../verification/test/spec.md).

- <a id="v-l-sg-tmp-001"></a>**V-L-SG-TMP-001** — `[lint]` Contract-only `temporal.dart` isolation, types-only export, and spec check
  - **Layer:** lint + static-analysis
  - **Target:** `specs/signal/temporal`, `packages/fp_signal`, `packages/fp_listenable`
  - **Files:** `agents/scripts/validate_specs.dart`, `agents/scripts/check_boundaries.dart`, `packages/fp_signal/pubspec.yaml`, `packages/fp_listenable/pubspec.yaml`
  - **Pass:** strict spec validation, prose vocabulary check, boundary check verifying `package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart` contain zero `runtime.dart` or `temporal_prop` imports and zero top-level exported functions or variables, core barrels (`fp_signal.dart`, `fp_signal/contract.dart`, `fp_signal/tooling.dart`, `fp_listenable.dart`, `fp_listenable/contract.dart`, `fp_listenable/tooling.dart`) carry zero `temporal_prop_core` imports, `fp_listenable` declares zero direct `temporal_prop*` runtime dependencies, and `dart analyze --fatal-infos` passes with zero warnings.
  - **Evidence:** present (`packages/fp_signal/pubspec.yaml`, `packages/fp_signal/lib/temporal.dart`, `packages/fp_listenable/lib/temporal.dart`, `agents/scripts/check_boundaries.dart`).

- <a id="v-t-sg-tmp-001"></a>**V-T-SG-TMP-001** — `[test]` 1-channel `SignalTemporalSpecs` algebra and 5-channel `liftTo` projection
  - **Layer:** unit (Dart VM)
  - **Target:** `SignalTemporalSpecs`, `SignalTemporalSpecLift`, `SignalTemporalSpecifiable`
  - **Files:** `packages/fp_signal/test/temporal/temporal_contract_test.dart`
  - **Pass:** all 1-channel constructors (`empty`, `all`, `invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`) imported from `package:fp_signal/temporal.dart` over scalar, nullable (`Signal<int?>` including initial `null` and `null <-> non-null` transitions), and zipped tuple types preserve semantics under `s.hasState`, `s.hasPrevState`, `+`, `without`, `where`, `overriddenBy`, `projectState`, and `liftTo<S2, N2, E2, ExtE2, ExtN2>` without `Never`-channel contravariance errors.
  - **Evidence:** present (`packages/fp_signal/test/temporal/temporal_contract_test.dart`).

- <a id="v-t-sg-tmp-002"></a>**V-T-SG-TMP-002** — `[test]` Zero hot-path monitor coupling and release AOT tree-shaking verification
  - **Layer:** unit + release AOT compile smoke check (Dart VM)
  - **Target:** `MutableSignal`, `ReadOnlySignal`, `ConstantSignal`, `BatchValueNotifier`, derived combinators, `SignalTemporalSpecifiable`
  - **Files:** `packages/fp_signal/test/temporal/temporal_aot_treeshake_test.dart`
  - **Pass:** signal construction and writes never allocate monitors or populate `TemporalRegistry`, signal objects carry no spec fields, and compiling a release fixture via `dart compile exe` strips unreferenced `SignalTemporalSpec` formula strings and closures from the output binary.
  - **Evidence:** present (`packages/fp_signal/test/temporal/temporal_aot_treeshake_test.dart`).

- <a id="v-t-sg-tmp-003"></a>**V-T-SG-TMP-003** — `[test]` `SignalTemporalObserver` lifecycle, batched invariants, and `TemporalGenerator` integration
  - **Layer:** unit + stateful PBT (`temporal_prop`, Dart VM)
  - **Target:** `SignalTemporalObserver` in `package:fp_signal/testing.dart`
  - **Files:** `packages/fp_signal/test/temporal/temporal_observer_test.dart`
  - **Pass:** initial snapshot (including `Signal<int?>(null)` with `hasInitialState: true`), `null <-> non-null` transitions, post-batch `.zip` co-variant invariant checks under `SignalBatch.run`, selective signal transitions, `TemporalViolation` capture inside `TemporalTestZone`, PBT shrinking with `TemporalGenerator`, `recordDispose`, `checkQuiescence`, and `1 -> 0` listener cleanup on `dispose()` all pass.
  - **Evidence:** present (`packages/fp_signal/test/temporal/temporal_observer_test.dart`).

- <a id="v-t-sg-tmp-004"></a>**V-T-SG-TMP-004** — `[test]` `fp_listenable` temporal contract parity and `ListenableTemporalObserver` widget integration
  - **Layer:** unit + widget (`flutter test`)
  - **Target:** `package:fp_listenable/temporal.dart`, `package:fp_listenable/fp_listenable.dart`, `ListenableTemporalObserver` in `package:fp_listenable/testing.dart`
  - **Files:** `packages/fp_listenable/test/temporal/temporal_observer_test.dart`
  - **Pass:** contract types re-export cleanly via `package:fp_listenable/temporal.dart` without extra pubspec dependencies, `ListenableTemporalObserver` records `BatchValueNotifier`, plain `ValueNotifier`, `ListenableBatch.run` coalesced updates, and `testWidgets` interactions accurately, surfaces `TemporalViolation` deterministically via `TemporalTestZone.capture` (zero spurious `FlutterError.reportError`) or `onTemporalViolation` even on plain `ValueNotifier`, and returns listener counts to zero after `dispose()`.
  - **Evidence:** present (`packages/fp_listenable/test/temporal/temporal_observer_test.dart`).
