---
type: log
title: "Signal Temporal Contracts — Decision Log"
description: "Accepted architectural decisions for contract-only temporal_prop_core integration in fp_signal and fp_listenable."
tags: [signal, listenable, temporal, contracts]
---

# Signal Temporal Contracts — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-14] decision | Adopt temporal_prop_core contract-only surface in fp_signal and isolate runtime observation to testing.dart

- Context: `Signal<T>` and `ValueListenable<T>` applications want first-class temporal invariants and liveness specifications that compose with `temporal_prop` and higher-level `ViewModel` / `StateMachine` specs without polluting synchronous hot paths, breaking release AOT tree-shaking, or pulling `TemporalMonitor` and `TemporalRegistry` into production dependency graphs.
- Decision: depend on zero-dependency `temporal_prop_core` from `fp_signal` while importing only `package:temporal_prop_core/contract.dart` (types re-exported via `show`) in production entry points (`contract.dart`, `fp_signal.dart`), exposing a 1-channel ergonomic facade (`SignalTemporalSpec<T>`, `SignalTemporalSpecs`, `SignalTemporalSpecifiable<T>`, `projectState`, `liftTo`), re-exporting those contracts through `fp_listenable`, and isolating all live `TemporalMonitor` / `TemporalTestZone` wiring into `package:fp_signal/testing.dart` and `package:fp_listenable/testing.dart` over `Signal.addListener` with zero constructor arguments or fields added to signal classes.
- Consequences: domain modules declare composable `TemporalSpec` values next to pure-Dart `Signal<T>` abstractions with zero runtime monitor imports, zero hot-path overhead, and complete release AOT removal when unreferenced outside tests or caller-owned `assert(...)`; in exchange, `fp_signal` adopts one external kernel dependency (`temporal_prop_core`) whose `0.1.0` publication on `pub.dev` becomes a prerequisite for publishing dependent `fp_signal` releases, and disposal tracking inside test observers requires explicit `recordDispose()` calls because `Signal.addListener` omits disposal notifications.
- References: [requirements](requirements.md), [spec](spec.md), [Signal architecture](../architecture/spec.md), [Temporal architecture](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/architecture/spec.md).

## [2026-12-14] decision | Align observer violation isolation and nullable hasState guards with fp_di temporal contracts

- Context: Comparative review against [the DI temporal specification](../../di/temporal/spec.md) surfaced two edge-case asymmetries: `ValueNotifier` (`ChangeNotifier.notifyListeners`) catches listener exceptions via `FlutterError.reportError` instead of propagating synchronously like `MutableSignal` and `BatchValueNotifier`, and `SignalTemporalSpecs` predicates over nullable `Signal<T?>` fail if guarded on `s.state != null` rather than `s.hasState`.
- Decision: Guard all `SignalTemporalSpecs` value predicates on `s.hasState` before casting `s.state as T`, add optional `onTemporalViolation` routing to `SignalTemporalObserver` and `ListenableTemporalObserver` alongside `TemporalTestZone.capture`, and document that `SignalTemporalObserver` constructs `TemporalMonitor` directly (registering into `TemporalTestZone.current`) rather than populating `TemporalRegistry`.
- Consequences: `Signal<int?>` handles `null` values faithfully, `BatchValueNotifier` and plain `ValueNotifier` surface temporal violations consistently across unit and widget tests, and test authors have clear semantics for `TemporalTestZone` vs `TemporalRegistry`.

## [2026-12-14] decision | Isolate signal temporal contracts into dedicated temporal.dart entry points matching fp_di

- Context: Comparative review against [the DI temporal specification](../../di/temporal/spec.md) showed that exposing `SignalTemporalSpec` inside `fp_signal/contract.dart` and `fp_signal.dart` mixed temporal symbols into core signal barrels and diverged from `package:fp_di/temporal.dart`, while nullable `Signal<int?>` transitions required explicit `hasInitialState` and `hasPrevState` support in [the temporal runtime monitor](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/monitor/spec.md#unified-62-channel-snapshot-semantics).
- Decision: Keep `fp_signal.dart`, `fp_signal/contract.dart`, `fp_signal/tooling.dart`, `fp_listenable.dart`, `fp_listenable/contract.dart`, and `fp_listenable/tooling.dart` completely free of `temporal_prop_core` imports, expose signal temporal contracts exclusively from `package:fp_signal/temporal.dart` and `package:fp_listenable/temporal.dart`, pass `hasInitialState: true` on `SignalTemporalObserver` attach alongside `TemporalSnapshot.hasPrevState` support, and retain `testing.dart` for runtime observers.
- Supersedes: Placement of temporal contracts in `contract.dart` and `fp_signal.dart` in [Adopt temporal_prop_core contract-only surface in fp_signal and isolate runtime observation to testing.dart](#2026-12-14-decision--adopt-temporal_prop_core-contract-only-surface-in-fp_signal-and-isolate-runtime-observation-to-testingdart).
- Consequences: `fp_di`, `fp_signal`, and `fp_listenable` share identical barrel boundaries (`contract.dart` / core package untouched, `temporal.dart` contract-only, `testing.dart` runtime observer), and nullable `Signal<int?>` lifecycles verify initial `null` states and `null <-> non-null` transitions accurately.
- References: [Signal temporal spec](spec.md), [DI temporal spec](../../di/temporal/spec.md), [Runtime monitor spec](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/monitor/spec.md).
