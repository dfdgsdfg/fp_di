---
type: requirement
title: "Signal Temporal Contracts — Requirements"
description: "Contract-only temporal_prop_core integration, zero-runtime production isolation, 1-channel signal specs, and test-only verification observers for fp_signal and fp_listenable."
tags: [signal, listenable, temporal, contracts, verification]
id_prefix: "SG-TMP"
---

# Signal Temporal Contracts — Requirements

[Design](spec.md) · [Decision log](log.md)

## Problem Statement

Pure-Dart `Signal<T>` values and Flutter `ValueListenable<T>` adapters form the synchronous time-axis state layer, yet authors currently express temporal invariants for those observables only inside ad-hoc test assertions or custom harness wrappers.
Without a shared contract-only temporal entrypoint (`package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart`), signal-level invariants and liveness expectations cannot compose directly with `temporal_prop` specifications or higher-level `StateMachine` and `ViewModel` specifications, while core `fp_signal` and `fp_listenable` callers must avoid importing `temporal_prop_core` symbols needlessly.

Embedding runtime monitors (`TemporalMonitor`, `TemporalRegistry`, `Expando` tables, or timers) inside production signal implementations would pollute hot evaluation paths and attach lifecycle overhead even in benchmarks and unmonitored builds.
`fp_signal` and `fp_listenable` **MUST** therefore isolate pure `temporal_prop_core/contract.dart` declarations behind dedicated `temporal.dart` entry points (matching `package:fp_di/temporal.dart`) while isolating live runtime observation to dedicated `testing.dart` entry points.

## Scope

- Pure contract-only `temporal_prop_core` integration isolated behind `package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart`, keeping core production barrels (`fp_signal.dart`, `contract.dart`, `tooling.dart`, `fp_listenable.dart`) completely free of `temporal_prop_core` imports.
- Release AOT tree-shaking guarantees: signal instances carry no temporal spec fields or constructor parameters, and unreferenced specs are eliminated cleanly from release binaries.
- Types-only export compliance ([`R-UC-AR-SG-003`](../architecture/requirements.md#r-uc-ar-sg-003)) across every public signal and listenable library.
- Ergonomic 1-channel signal specification contracts (`SignalTemporalSpec<T>`, `SignalTemporalSpecs`, `SignalTemporalSpecifiable<T>`), nullable state and transition support (`hasInitialState`, `hasPrevState`), and lifting helpers (`projectState`, `liftTo`) onto 5-channel `TemporalSpec` host contracts.
- Re-export of signal temporal contracts through `package:fp_listenable/temporal.dart` without adding direct `temporal_prop_core` or `temporal_prop` production dependencies.
- Isolated test-only observer bridges (`package:fp_signal/testing.dart` and `package:fp_listenable/testing.dart`) connecting any `Signal<T>` or `ValueListenable<T>` to `TemporalMonitor`, `TemporalTestZone`, `TemporalGenerator`, and `widgetPropertyTest`.

## Out of Scope

- Embedding `TemporalMonitor`, `TemporalRegistry`, `Expando` attachments, or `assert`-guarded recording hooks inside `MutableSignal`, `BatchValueNotifier`, or derived signal nodes.
- Modifying the internal `fp_signal` scheduler or adding runtime hooks for engine-internal invariants such as selective inactive-branch detachment (covered by `fp_signal` unit, property, and formal test suites).
- Standalone `ModelChecker` or `TemporalGenerator` exploration algorithms (owned by [Verification checker](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/checker/requirements.md)).
- ViewModel and state-machine 6+2 channel temporal integration (owned by [State machine temporal verification](../../state_machine/temporal/requirements.md)).

## User Stories

- <a id="r-us-sg-tmp-001"></a>**R-US-SG-TMP-001** — As a pure-Dart domain author, I want to declare first-class temporal specs in `package:fp_signal/temporal.dart` without polluting core signal barrels or importing runtime monitors, so that domain contracts compose cleanly with zero release AOT overhead.
- <a id="r-us-sg-tmp-002"></a>**R-US-SG-TMP-002** — As a Flutter author, I want to reuse identical temporal specs through `package:fp_listenable/temporal.dart` and lift 1-channel signal specs into 5-channel `ViewModel` or `StateMachine` specs, so that signal invariants scale up without manual translation.
- <a id="r-us-sg-tmp-003"></a>**R-US-SG-TMP-003** — As a test author, I want to observe live `Signal<T>` and `ValueListenable<T>` timelines (including batched waves and selective branches) inside `TemporalTestZone`, `TemporalGenerator`, `ModelChecker`, and `widgetPropertyTest`, so that runtime tests and property checks share one `TemporalSpec` oracle.

## Use Cases

- <a id="r-uc-sg-tmp-001"></a>**R-UC-SG-TMP-001** — Enforce contract-only production boundaries and release AOT tree-shaking
  - Actor: library maintainer or compiler optimizer
  - Trigger: importing `fp_signal` or `fp_listenable` production libraries or compiling a release AOT binary
  - Preconditions: `temporal_prop_core` separates pure contracts (`contract.dart`) from runtime monitoring (`runtime.dart`)
  - Main flow:
    - `package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart` **MUST** import only pure signal or listenable contracts plus `package:temporal_prop_core/contract.dart` (directly or via `fp_signal/temporal.dart`) and **MUST NOT** import or export `temporal_prop_core/runtime.dart`, `temporal_prop`, or `temporal_prop_flutter`.
    - Core production entry points (`fp_signal.dart`, `fp_signal/contract.dart`, `fp_signal/tooling.dart`, `fp_listenable.dart`, `fp_listenable/contract.dart`, `fp_listenable/tooling.dart`) **MUST NOT** import or export `package:temporal_prop_core/*`.
    - Production signal and listenable classes (`MutableSignal`, `ReadOnlySignal`, `ConstantSignal`, `BatchValueNotifier`, and all derived `*Signal` and `*ValueListenable` classes) **MUST NOT** add `TemporalSpec` constructor arguments, instance fields, or runtime monitor hooks.
    - Standalone `SignalTemporalSpec` constants and `SignalTemporalSpecifiable.temporalSpec` getters **MUST** remain uninvoked by production runtime code so Dart AOT Type Flow Analysis eliminates all spec ASTs, predicate closures, and formula strings from release binaries.
    - Public libraries **MUST** preserve [`R-UC-AR-SG-003`](../architecture/requirements.md#r-uc-ar-sg-003) by exporting types and extensions only, with no top-level functions or variables.
  - Alternative flows:
    - Host code **MAY** pass or invoke `SignalTemporalSpec` values inside test suites or explicit caller-owned `assert(...)` blocks without polluting release AOT builds.
  - Postconditions:
    - Production signal evaluation paths incur zero allocation, zero field-size growth, and zero monitoring overhead, and unreferenced specs vanish from release AOT artifacts.

- <a id="r-uc-sg-tmp-002"></a>**R-UC-SG-TMP-002** — Author ergonomic 1-channel signal specs and lift them to 5-channel host specs
  - Actor: pure-Dart or Flutter domain author
  - Trigger: declaring temporal safety or liveness formulas for a `Signal<T>` or composing a signal spec into a `ViewModel` or `StateMachine` spec
  - Preconditions: availability of `temporal_prop_core` pure spec and expression types
  - Main flow:
    - `fp_signal` **MUST** expose in `package:fp_signal/temporal.dart` a 1-channel type alias (`SignalTemporalSpec<T>`) over `TemporalSpec` and a types-only factory namespace (`SignalTemporalSpecs`) supporting `empty`, `all`, `invariant`, `never`, `transition`, `always`, `leadsTo`, and `eventually` over `T` values (including Dart records produced by `.zip` and nullable `T?` timelines guarded by `s.hasState` and `s.hasPrevState` rather than `s.state != null`).
    - `fp_signal` **MUST** expose contravariant projection helpers (`projectState` for 1-channel state mapping and `liftTo` for lifting 1-channel specs onto arbitrary 5-channel `TemporalSpec<S2, N2, E2, ExtE2, ExtN2>` host contracts without `Never`-channel contravariance errors).
    - `fp_signal` **MUST** expose a pure capability interface (`SignalTemporalSpecifiable<T>`) for domain abstractions that publish a governing `SignalTemporalSpec<T>?`.
  - Alternative flows:
    - Domain specs **MAY** combine multiple `SignalTemporalSpec<T>` modules with `+`, `without`, `where`, and `overriddenBy` prior to lifting.
  - Postconditions:
    - Authors write concise 1-parameter signal contracts that compose seamlessly into 5-channel host specifications.

- <a id="r-uc-sg-tmp-003"></a>**R-UC-SG-TMP-003** — Preserve `fp_listenable` contract parity without extra package dependencies
  - Actor: Flutter adapter maintainer or Flutter application author
  - Trigger: importing `fp_listenable` in widgets, view models, or pure contract layers
  - Preconditions: `fp_listenable` depends on `fp_signal` and the Flutter SDK
  - Main flow:
    - `fp_listenable` **MUST** re-export the signal temporal contract surface through `package:fp_listenable/temporal.dart` without polluting `fp_listenable.dart` or `contract.dart`, and without adding direct `temporal_prop_core` or `temporal_prop` production dependencies beyond `fp_signal`.
    - Flutter callers **MUST** be able to attach test observation directly to any `ValueListenable<T>` (including `BatchValueNotifier`, `readOnly` views, derived `*ValueListenable`, and plain `ValueNotifier`) via `asSignal()` without duplicating monitor plumbing.
  - Alternative flows:
    - Flutter contract modules **MAY** import `package:fp_listenable/temporal.dart` together with `package:fp_listenable/contract.dart` to declare `SignalTemporalSpecifiable<T>` or `SignalTemporalSpec<T>` without pulling in Flutter widget selectors or runtime monitors.
  - Postconditions:
    - `fp_listenable` mirrors `fp_signal` temporal contracts without duplicating dependency declarations or runtime logic.

- <a id="r-uc-sg-tmp-004"></a>**R-UC-SG-TMP-004** — Observe live signals and listenables in isolated test-only entry points
  - Actor: test author or property-based test runner
  - Trigger: attaching a `SignalTemporalSpec<T>` oracle to a live `Signal<T>` or `ValueListenable<T>` in unit tests, stateful PBT, or Flutter widget tests
  - Preconditions: test code imports `package:fp_signal/testing.dart` or `package:fp_listenable/testing.dart`
  - Main flow:
    - `fp_signal` **MUST** provide an isolated test-only entry point (`package:fp_signal/testing.dart`) and `fp_listenable` **MUST** provide `package:fp_listenable/testing.dart` that bridge any `Signal<T>` or `ValueListenable<T>` (via `addListener` and `.value`) into `temporal_prop_core`'s `TemporalMonitor` and `TemporalTestZone`.
    - Observers **MUST** record initial value on attachment (`monitor.onCreate(initialState: signal.value, hasInitialState: true)` when `captureInitial` is `true`), committed value transitions on listener notifications (`onStateChange`), explicit disposal (`recordDispose` mapping to `onDispose`), and quiescence checks (`checkQuiescence`), while detaching listeners and monitor timers cleanly on `dispose()`.
    - Multi-signal invariants over `SignalBatch.run` or `ListenableBatch.run` **MUST** observe post-commit glitch-free snapshots when attached to composed tuple signals (such as `(a, b).zip`), and `TemporalViolation` errors **MUST** integrate with `TemporalTestZone` capture and `temporal_prop` PBT/shrinking runners.
    - `SignalTemporalObserver` and `ListenableTemporalObserver` **MAY** accept an `onTemporalViolation` handler so plain Flutter `ValueNotifier` timelines (`ChangeNotifier.notifyListeners`, which catches listener throws via `FlutterError.reportError`) still surface violations deterministically outside `TemporalTestZone` capture without emitting spurious `FlutterError` noise when captured.
  - Alternative flows:
    - `SignalTemporalObserver.attachHost` **MAY** discover a non-null `SignalTemporalSpec<T>` directly from a `SignalTemporalSpecifiable<T>` host and attach the monitor cleanly in tests.
  - Postconditions:
    - Tests verify safety, transition, and bounded liveness formulas over real signals and listenables with automatic cleanup and zero production runtime coupling.

## Verification

- <a id="v-l-sg-tmp-001"></a>**V-L-SG-TMP-001** `[lint]` Given the `specs/signal/temporal` topic, `packages/fp_signal`, and `packages/fp_listenable`, when strict spec validation, vocabulary checks, boundary checks, types-only namespace checks, and `dart analyze` run, then `package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart` import only contract-layer types (zero `runtime.dart` or `temporal_prop` imports and zero top-level functions or variables exported), core production barrels (`fp_signal.dart`, `fp_signal/contract.dart`, `fp_signal/tooling.dart`, `fp_listenable.dart`, `fp_listenable/contract.dart`, `fp_listenable/tooling.dart`) carry zero `temporal_prop_core` imports, `fp_listenable` declares zero direct `temporal_prop*` runtime dependencies, and all static checks pass with zero warnings. Covers: `R-US-SG-TMP-001`, `R-US-SG-TMP-002`, `R-UC-SG-TMP-001`, `R-UC-SG-TMP-003`.
- <a id="v-t-sg-tmp-001"></a>**V-T-SG-TMP-001** `[test]` Given `SignalTemporalSpecs` factories (`empty`, `all`, `invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`) imported from `package:fp_signal/temporal.dart` over scalar, nullable (`Signal<int?>` including initial `null` states and `null <-> non-null` transitions), and zipped record signal types, when composed with `+`, `without`, `where`, `overriddenBy`, `projectState`, and `liftTo`, then the resulting `SignalTemporalSpec<T>` and 5-channel `TemporalSpec<S2, N2, E2, ExtE2, ExtN2>` evaluate identically against projected state and host snapshots (including `null` states guarded by `s.hasState` and `s.hasPrevState`) without `Never`-channel contravariance failures. Covers: `R-US-SG-TMP-001`, `R-US-SG-TMP-002`, `R-UC-SG-TMP-002`.
- <a id="v-t-sg-tmp-002"></a>**V-T-SG-TMP-002** `[test]` Given `MutableSignal`, `ReadOnlySignal`, `ConstantSignal`, `BatchValueNotifier`, and derived combinator instances plus a release AOT fixture containing unreferenced `SignalTemporalSpecs` definitions and an uninvoked `SignalTemporalSpecifiable.temporalSpec` getter, when hot-path signal construction/writes run and a release AOT binary is compiled and inspected, then signal instances hold zero monitor hooks, `TemporalRegistry` records zero entries during signal operations, and unreferenced spec formula strings are absent from the release AOT snapshot. Covers: `R-US-SG-TMP-001`, `R-UC-SG-TMP-001`.
- <a id="v-t-sg-tmp-003"></a>**V-T-SG-TMP-003** `[test]` Given `SignalTemporalObserver` attached to `MutableSignal` (including `Signal<int?>` initialized with `null` and transitioning `null -> 1 -> null`), composed diamonds, `.zip` multi-signal tuples inside `SignalBatch.run`, selective signals, and `SignalTemporalSpecifiable` hosts inside `TemporalTestZone` and `TemporalGenerator`, when valid updates, multi-source batch mutations, violating transitions, `recordDispose`, `checkQuiescence`, and `dispose()` execute, then initial and post-commit snapshots satisfy safety/liveness checks, violating updates trigger `TemporalViolation` capture and PBT shrinking, and listener counts return to zero on observer disposal. Covers: `R-US-SG-TMP-003`, `R-UC-SG-TMP-004`.
- <a id="v-t-sg-tmp-004"></a>**V-T-SG-TMP-004** `[test]` Given `package:fp_listenable/temporal.dart`, `package:fp_listenable/fp_listenable.dart`, and `package:fp_listenable/testing.dart` used with `BatchValueNotifier`, plain `ValueNotifier`, `ListenableBatch.run`, and `testWidgets`, when `ListenableTemporalObserver` and `SignalTemporalSpecs` execute across widget lifecycles and batch updates, then Flutter callers consume shared contracts directly via `temporal.dart`, batched multi-notifier updates emit a single post-commit observation, `TemporalViolation` failures surface deterministically via `TemporalTestZone.capture` (zero spurious `FlutterError.reportError`) or `onTemporalViolation` even on plain `ValueNotifier`, and listeners detach cleanly on observer disposal. Covers: `R-US-SG-TMP-002`, `R-US-SG-TMP-003`, `R-UC-SG-TMP-003`, `R-UC-SG-TMP-004`.
