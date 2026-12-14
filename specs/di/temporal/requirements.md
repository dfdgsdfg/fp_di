---
type: requirement
title: "DI Temporal Contracts — Requirements"
description: "Requirements for contract-only temporal_prop_core adoption in fp_di, types-only DiTemporalSpecs and lifting contracts, isolated testing.dart observation, and release AOT tree-shaking."
tags: [di, temporal, contract, verification]
id_prefix: "DI-TMP"
---

# DI Temporal Contracts — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Users of `fp_di` currently cannot express reusable `TemporalSpec` contracts directly against `ScopeState` and DI lifecycle events without importing `temporal_prop_core` directly, repeating multi-channel type arguments, and wiring `TemporalMonitor` listeners by hand. At the same time, core runtime consumers of `fp_di` MUST NOT inherit `temporal_prop` search harnesses, Flutter dependencies, or release-mode monitor overhead.

Separating pure contracts in `package:fp_di/temporal.dart` from live observation in `package:fp_di/testing.dart` aligns `fp_di` with `fp_signal`. Domain modules declare immutable `DiTemporalSpec` contracts with zero runtime dependencies, while tests and debug hosts attach `TemporalScope` cleanly over `ScopeBase`.

## Scope

- Pure-Dart dependency from `fp_di` on `temporal_prop_core` (`dependencies: {}`, zero external packages, once `temporal_prop_core 0.1.0` publishes on pub.dev).
- Pure contract-only entrypoint `package:fp_di/temporal.dart` importing only `package:fp_di/contract.dart` and `package:temporal_prop_core/contract.dart` (explicit type `show` re-exports only, zero top-level functions or variables, and zero `runtime.dart` imports).
- Ergonomic DI contract types (`ScopeTemporalEvent`, `DiTemporalSpec`, `DiTemporalSnapshot`, `DiTemporalSpecifiable`), types-only `DiTemporalSpecs` factory namespace, and `DiTemporalSpecLift.liftTo` for 5-channel host spec composition.
- Isolated runtime observation in `package:fp_di/testing.dart` providing `TemporalScope extends ScopeBase` (`TemporalScope(...)`, `TemporalScope.attachHost(...)`, and zero-cost `assert`-only `TemporalScope.wrap(...)`) plus `TemporalMonitor`, `TemporalTestZone`, and `TemporalViolation` exports.
- Release AOT tree-shaking guarantees: `Scope`, `_Runtime`, and core DI constructors accept zero temporal parameters or fields, and `TemporalScope.wrap` leaves no wrapper allocation or unreferenced spec closures in release builds.
- Isolation of `TemporalViolation` inside `delegate.addListener` and `delegate.errors` callbacks so `_RuntimeChangeBroadcaster` does not emit `DiListenerException` or detach listeners.
- Unified interoperability with `TemporalTestZone`, `temporal_prop` (`ModelChecker`, `TemporalGenerator`, `TemporalSpecBridge`, `SpecInspector`), and `temporal_prop_flutter` + `fp_di_flutter` (`ScopeProvider` and `ScopeBoundary`).

## Out of Scope

- Adding `TemporalSpec` parameters, fields, or hooks directly to the `Scope` interface, `package:fp_di/fp_di.dart`, `package:fp_di/contract.dart`, `lib/src/core/`, or `_Runtime`.
- Depending on `temporal_prop` (`ModelChecker` / PBT harness) or `temporal_prop_flutter` in `fp_di` production `dependencies`.
- Intercepting internally created child scopes inside `fp_di_flutter` `ScopeBuilder` widgets (`ScopeProvider` and `ScopeBoundary` receive caller-owned `TemporalScope` wrappers directly).
- Release-mode runtime enforcement, rollback shields, or production telemetry backed by `TemporalMonitor`.
- Internal per-activation-step tracing below the public `Scope` boundary (`Scope.state`, `Scope.errors`, `Scope.addListener`, `initialize`, `dispose`, `disposeHold`, `child`).

## User Stories

- <a id="r-us-di-tmp-001"></a>**R-US-DI-TMP-001** — As an `fp_di` domain author, I want pure-Dart temporal contracts (`DiTemporalSpec`, `DiTemporalSpecs`, `DiTemporalSpecifiable`, `DiTemporalSpecLift`, and `ScopeTemporalEvent`) in `package:fp_di/temporal.dart`, so that I can declare reusable scope invariants and lift them into host specs without importing `temporal_prop_core` runtime monitors.
- <a id="r-us-di-tmp-002"></a>**R-US-DI-TMP-002** — As a library or application author, I want an isolated `TemporalScope` observer in `package:fp_di/testing.dart` (with an `assert`-guarded `TemporalScope.wrap` helper), so that debug and test runs verify live `Scope` lifecycles while release AOT builds eliminate wrappers, runtime monitors, and unreferenced formulas completely.
- <a id="r-us-di-tmp-003"></a>**R-US-DI-TMP-003** — As a test engineer, I want `DiTemporalSpec` and `TemporalScope` to work seamlessly with `TemporalTestZone`, `temporal_prop` (`ModelChecker`, `TemporalGenerator`, `SpecInspector`), and `temporal_prop_flutter` + `fp_di_flutter`, so that one specification drives unit tests, property tests, model checks, and widget tests.

## Use Cases

- <a id="r-uc-di-tmp-001"></a>**R-UC-DI-TMP-001** — Enforce contract-only `temporal.dart` isolation and release AOT tree-shaking
  - Actor: `fp_di` maintainer or compiler optimizer
  - Trigger: importing `package:fp_di/fp_di.dart`, `package:fp_di/contract.dart`, or `package:fp_di/temporal.dart`, or compiling a release AOT binary
  - Preconditions: `fp_di` separates pure contracts (`temporal.dart`) from test observation (`testing.dart`)
  - Main flow:
    - `package:fp_di/temporal.dart` **MUST** import only `package:fp_di/contract.dart` and `package:temporal_prop_core/contract.dart` (re-exporting explicit type symbols via `show` only, with zero top-level functions or variables) and **MUST NOT** import or export `temporal_prop_core/runtime.dart`, `TemporalMonitor`, `TemporalRegistry`, or `TemporalHostMixin`.
    - `package:fp_di/fp_di.dart`, `package:fp_di/contract.dart`, `lib/src/model/`, `lib/src/core/`, and `lib/src/runtime/` **MUST NOT** import `package:temporal_prop_core/*` or declare temporal fields or constructor arguments on `Scope` or `_Runtime`.
    - Standalone `DiTemporalSpec` values and `DiTemporalSpecifiable.temporalSpec` getters **MUST** remain uninvoked by production DI runtime code so Dart AOT Type Flow Analysis eliminates unreferenced specs, closures, and formula strings from release binaries.
  - Alternative flows:
    - Callers needing optional live debug monitoring in a host root **MAY** call `TemporalScope.wrap(...)`, which **MUST** return `delegate` unchanged without allocating a wrapper or invoking `spec` when assertions are disabled or `TemporalRegistry.enabled` is `false`.
  - Postcondition: Temporal declarations carry zero runtime monitor imports, and release AOT builds tree-shake unreferenced formulas and runtime monitors cleanly.

- <a id="r-uc-di-tmp-002"></a>**R-UC-DI-TMP-002** — Declare types-only `DiTemporalSpecs`, composable events, and 5-channel lifting
  - Actor: `fp_di` consumer or test author importing `package:fp_di/temporal.dart`
  - Trigger: declaring `DiTemporalSpec` formulas via `DiTemporalSpecs`, implementing `DiTemporalSpecifiable`, or lifting a DI spec into a 5-channel `TemporalSpec`
  - Preconditions: caller supplies valid `ScopeState`, `DiKeyBase`, or predicate callbacks
  - Main flow:
    - `package:fp_di/temporal.dart` **MUST** expose the immutable sealed `ScopeTemporalEvent` hierarchy with structural `==` and `hashCode`, `DiTemporalSpec` and `DiTemporalSnapshot` aliases, `DiTemporalSpecifiable`, and the types-only `DiTemporalSpecs` factory namespace (`empty`, `all`, `invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`, `lifecycle`, `nodeActiveRequiresKey`, `nodesMutuallyExclusive`, `nodeEventuallyActive`, `scopeEventuallyDisposed`).
    - Liveness builders (`lifecycle`, `nodeEventuallyActive`, `scopeEventuallyDisposed`) **MUST** expose standard `withinSteps`, `within`, and `allowDispose` controls matching `TemporalSpec`.
    - `DiTemporalSpecLift` **MUST** provide `liftTo<S2, N2, E2, ExtE2, ExtN2>` delegating to `TemporalSpec.contramap` so 3-channel DI specs compose into 5-channel `ViewModel` or `StateMachine` specs without `Never`-channel contravariance failures.
  - Alternative flows:
    - Authors **MAY** combine multiple `DiTemporalSpec` values using `+`, `TemporalSpec.all`, `without`, `where`, and `overriddenBy` prior to lifting.
  - Postcondition: Pure `DiTemporalSpec` declarations allocate zero monitors or timers and compose cleanly across unit tests, host specs, and `temporal_prop` tooling.

- <a id="r-uc-di-tmp-003"></a>**R-UC-DI-TMP-003** — Observe live `Scope` lifecycles through `package:fp_di/testing.dart`
  - Actor: test author or debug host wrapping a `Scope` with `TemporalScope`
  - Trigger: attaching `TemporalScope(...)`, `TemporalScope.attachHost(...)`, or `TemporalScope.wrap(...)` and invoking `initialize()`, `dispose()`, `disposeHold()`, `child()`, or triggering `Scope.addListener` and `Scope.errors`
  - Preconditions: caller imports `package:fp_di/testing.dart` (or uses `TemporalScope.wrap` inside debug assertions)
  - Main flow:
    - Direct test construction `TemporalScope(delegate, spec: ...)` and `TemporalScope.attachHost(host, delegate, ...)` **MUST** instantiate a `TemporalMonitor` via `spec.createMonitor(...)` (which registers automatically with `TemporalTestZone.current`), record initial `delegate.state` when `captureInitial` is `true`, subscribe to `delegate.addListener` and `delegate.errors`, wrap `disposeHold` with `_TemporalDisposeHold` to emit `ScopeHoldOpened` and `ScopeHoldClosed`, optionally wrap child scopes via `childSpec`, support `checkQuiescence()`, and idempotently finalize the monitor (`ScopeDisposed`, `monitor.onDispose()`, listener removal, and `errors` subscription cancellation) both on explicit `TemporalScope.dispose()` and when `delegate.addListener` observes an indirect transition to `ScopePhase.disposed` (such as a parent `Scope.dispose()` tearing down a `childSpec`-wrapped child scope).
  - Alternative flows:
    - `TemporalScope.wrap(delegate, spec: ...)` **MUST** evaluate `spec()` and wrap `delegate` in `TemporalScope` only inside `assert(...)` when `TemporalRegistry.enabled` is `true`, returning `delegate` directly in release builds or when `TemporalRegistry.enabled` is `false`.
  - Postcondition: Test and active debug runs record complete `Scope` traces while unmonitored runs and release AOT binaries allocate zero wrapper or monitor objects.

- <a id="r-uc-di-tmp-004"></a>**R-UC-DI-TMP-004** — Isolate `TemporalViolation` inside runtime listener and error callbacks
  - Actor: `TemporalScope` listener and error-stream handlers
  - Trigger: a temporal property raises `TemporalViolation` during `delegate.addListener`, `delegate.errors`, or `dispose()`
  - Preconditions: `TemporalScope` has an active `TemporalMonitor` attached
  - Main flow:
    - `TemporalScope` **MUST** catch `TemporalViolation` inside its `delegate.addListener` and `delegate.errors` callbacks before control returns to `_RuntimeChangeBroadcaster`, preventing `DiListenerException` emission and accidental listener detachment.
    - `TemporalScope` **MUST NOT** forward a `TemporalViolation` into `monitor.onFailure`.
    - Outside a capturing `TemporalTestZone` (`throwOnViolation: false`), the callback **MUST** invoke `onTemporalViolation` when provided or forward to `Zone.current.handleUncaughtError`.
  - Alternative flows:
    - Inside an active `TemporalTestZone` capture block (`throwOnViolation: false`), `TemporalMonitor` records the violation into the zone without throwing out of runtime callbacks. Non-violation errors thrown by `delegate.initialize()` or `delegate.dispose()` **MUST** still record via `monitor.onFailure(error)` and rethrow.
  - Postcondition: Temporal violations surface deterministically to test zones and error handlers without feedback loops or silent listener detachment.

- <a id="r-uc-di-tmp-005"></a>**R-UC-DI-TMP-005** — Unify DI specifications with `TemporalTestZone`, `temporal_prop`, and `temporal_prop_flutter`
  - Actor: Dart unit test, `temporal_prop` harness, or Flutter widget test using `fp_di_flutter`
  - Trigger: passing `TemporalScope` into `TemporalTestZone.capture`, lifting `DiTemporalSpec` via `TemporalSpecBridge.lift`, or passing `TemporalScope` into `ScopeProvider` or `ScopeBoundary` inside `widgetPropertyTest`
  - Preconditions: test imports `temporal_prop` or `temporal_prop_flutter` as a test or verification dependency
  - Main flow:
    - `TemporalScope` monitors **MUST** register automatically into active `TemporalTestZone.current` scopes and pass transparently through `ScopeProvider` and `ScopeBoundary` without modifying `fp_di_flutter`.
    - `DiTemporalSpec` values **MUST** project onto `TemporalModel` in `temporal_prop` without adapter wrappers.
  - Alternative flows:
    - When `TemporalScope.wrap` runs inside a `Scope` created before entering `TemporalTestZone.capture`, callers needing full lifecycle recording create or wrap the scope inside the test zone.
  - Postcondition: One `DiTemporalSpec` and one `TemporalScope` drive unit tests, exhaustive model checks, stateful PBT, and Flutter widget tests uniformly.

## Verification

- <a id="v-t-di-tmp-001"></a>**V-T-DI-TMP-001** `[test]` Given `package:fp_di/temporal.dart`, when imported in a pure-Dart test, then explicit `temporal_prop_core/contract.dart` types (`TemporalSpec`, `TemporalProperty`, `TemporalSnapshot`, `TemporalViolation`) are exported with zero top-level functions or variables, `TemporalMonitor` and `TemporalRegistry` are excluded, `ScopeTemporalEvent` satisfies structural equality, and instantiating `DiTemporalSpec` allocates no monitor or active timer. Covers: `R-US-DI-TMP-001`, `R-UC-DI-TMP-001`, `R-UC-DI-TMP-002`.
- <a id="v-t-di-tmp-002"></a>**V-T-DI-TMP-002** `[test]` Given `DiTemporalSpecs` factories (`lifecycle`, `invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`, `nodeActiveRequiresKey`, `nodesMutuallyExclusive`, `nodeEventuallyActive`, `scopeEventuallyDisposed`) and composition operators (`+`, `TemporalSpec.all`, `without`, `where`, `overriddenBy`, `DiTemporalSpecLift.liftTo`), when evaluated against conforming and deliberately violating `ScopeState` / `ScopeTemporalEvent` traces and 5-channel host snapshots, then conforming traces pass, lifted specs evaluate cleanly without `Never`-channel errors, and violating traces fail accurately. Covers: `R-US-DI-TMP-001`, `R-UC-DI-TMP-002`.
- <a id="v-t-di-tmp-003"></a>**V-T-DI-TMP-003** `[test]` Given `TemporalScope`, `TemporalScope.attachHost`, and `TemporalScope.wrap` in `package:fp_di/testing.dart`, when executed across `initialize()`, state listener diffs, `errors`, idempotent `disposeHold()` counts, `child()`, `checkQuiescence()`, explicit `dispose()` (finalizing in `finally` after any `DisposeException` records via `monitor.onFailure`), and parent-initiated indirect disposal of a `childSpec`-wrapped child scope, then active observers record complete `ScopeTemporalEvent` timelines via `monitor.onStateChange`, finalize `ScopeDisposed` and `monitor.onDispose()` on both direct and indirect disposal, and detach listeners cleanly, while `TemporalScope.wrap` returns raw `delegate` untouched without calling `spec` when `TemporalRegistry.enabled` is `false`. Covers: `R-US-DI-TMP-002`, `R-UC-DI-TMP-003`.
- <a id="v-t-di-tmp-004"></a>**V-T-DI-TMP-004** `[test]` Given a `TemporalScope` whose `DiTemporalSpec` violates inside a `delegate.addListener` transition or `delegate.errors` emission, when run inside `TemporalTestZone.capture`, with `onTemporalViolation`, and with default uncaught-zone routing, then no `DiListenerException` fires on `delegate.errors`, the listener stays attached, `monitor.onFailure` is not called recursively, and violations route accurately. Covers: `R-US-DI-TMP-002`, `R-UC-DI-TMP-004`.
- <a id="v-t-di-tmp-005"></a>**V-T-DI-TMP-005** `[test]` Given `DiTemporalSpec` and `TemporalScope` exercised under `TemporalTestZone.capture`, `temporal_prop` (`TemporalSpecBridge.lift`, `ModelChecker`, `TemporalGenerator`, `SpecInspector`), and `temporal_prop_flutter` + `fp_di_flutter` (`ScopeProvider`, `ScopeBoundary` in `testWidgets`), then cross-package traces, lifted model checks, and Flutter widget tree tests verify without extra adapters or `fp_di_flutter` changes. Covers: `R-US-DI-TMP-003`, `R-UC-DI-TMP-005`.
- <a id="v-l-di-tmp-001"></a>**V-L-DI-TMP-001** `[lint]` Given `packages/fp_di/`, when `dart analyze`, `dart run agents/scripts/check_boundaries.dart`, dependency/export inspection, and a release AOT compile (`dart compile exe`) run, then `fp_di` depends only on `fp_cancel` and `temporal_prop_core`, `temporal.dart` imports zero `runtime.dart`, `fp_di.dart`/`contract.dart`/`src/{model,core,runtime}/` contain zero `temporal_prop_core` imports, and the release binary omits unreferenced `DiTemporalSpecs` formula strings and `TemporalScope.wrap` monitor code. Covers: `R-US-DI-TMP-001`, `R-US-DI-TMP-002`.
