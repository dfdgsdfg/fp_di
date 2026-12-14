---
type: spec
title: "Project Architecture Spec"
description: "Package boundaries, algebraic TemporalSpec values, release AOT zero-cost isolation, Flutter lifecycle binding, and tooling design."
tags: [architecture, dart, flutter, zero-cost]
---

# Project Architecture Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`temporal_prop` separates a zero-dependency pure-Dart runtime/contract core
(`packages/temporal_prop_core`), a pure-Dart verification harness
(`packages/temporal_prop`), and a thin Flutter lifecycle adapter
(`packages/temporal_prop_flutter`). Following the value-oriented architecture
of `fp_di`, temporal contracts are immutable `TemporalSpec` values composed
algebraically in plain Dart without `build_runner`, attached strictly inside
`assert(...)` via an `Expando` so release AOT builds eliminate every byte of
monitoring overhead.

## Context & Boundaries

The workspace consists of three publishable packages and one pilot example in a
Dart Pub Workspace (`pubspec.yaml`, Dart >= 3.10.0, Flutter 3.47.9 via
`.mise.toml`).

- `packages/temporal_prop_core` **MUST NOT** depend on Flutter or any external
  runtime packages (`dependencies: {}`). Its pure contract surface
  (`package:temporal_prop_core/contract.dart`: `formula.dart` + `trace.dart`)
  **MUST NOT** import `runtime/`, while `package:temporal_prop_core/temporal_prop_core.dart`
  exposes contracts plus debug runtime monitoring (`runtime.dart`).
- `packages/temporal_prop` **MUST NOT** depend on Flutter; it depends on
  `temporal_prop_core` and re-exports `contract.dart`, `formula.dart`,
  `trace.dart`, and `runtime.dart` alongside `temporal_prop.dart` (plus
  `pbt.dart`, `model_checker.dart`, `stdlib.dart`, `bridge.dart`,
  `benchmark.dart`) and `package:temporal_prop/tooling.dart`.
- `packages/temporal_prop_flutter` **MUST** import only public entry points of
  `temporal_prop`, Flutter SDK libraries, and `package:matcher`.
- `examples/membership_episode_example` demonstrates shared-spec algebraic
  composition (`busyLifecycleSpec + mediaMediationSpec + episodeScreenSpec`),
  stateful PBT shrinking, and composed model checking against a realistic
  mediated ViewModel pattern.

## Building Blocks

C4 Component view scoped to the two workspace libraries (Dart packages are
logical modules, not C4 containers):

```mermaid
flowchart LR
    subgraph Host["Host Application / Test Runner"]
        VM["Custom ViewModel / State Machine"]
        WT["Flutter Widget Tree / widget_test"]
    end

    subgraph FlutterPkg["packages/temporal_prop_flutter"]
        WO["TemporalWidgetObserver & TemporalWidgetScope"]
        AZ["TemporalAsyncZone"]
        TM["TemporalViolation Matchers"]
    end

    subgraph CorePkg["packages/temporal_prop (zero runtime deps)"]
        FS["Formula AST & Algebraic TemporalSpec"]
        RM["TemporalRegistry (Expando) & TemporalMonitor"]
        PBT["Stateful PBT & AsyncFuzzController"]
        MC["ModelChecker (BFS + Tarjan SCC)"]
        STD["Composable Stdlib Modules"]
        TL["tooling.dart (JSON / Mermaid)"]
    end

    VM -->|"TemporalHostMixin (assert only)"| RM
    VM -->|"composes (+, without, overriddenBy)"| FS
    WT --> WO
    WT --> AZ
    WT --> TM
    WO -->|"onWidgetLifecycle (assert)"| RM
    AZ -->|"onAsyncLifecycle (assert)"| RM
    RM --> FS
    PBT --> RM
    MC --> FS
    MC --> STD
    TL --> FS
    TL --> MC
```

### Core Entry Points

- Algebraic specs and formula AST (`temporal_prop_core`):
  [`packages/temporal_prop_core/lib/src/formula/temporal_spec.dart`](../../../packages/temporal_prop_core/lib/src/formula/temporal_spec.dart),
  [`packages/temporal_prop_core/lib/src/formula/temporal_expr.dart`](../../../packages/temporal_prop_core/lib/src/formula/temporal_expr.dart),
  [`packages/temporal_prop_core/lib/src/formula/temporal_property.dart`](../../../packages/temporal_prop_core/lib/src/formula/temporal_property.dart)
- Zero-cost attachment (`temporal_prop_core`):
  [`packages/temporal_prop_core/lib/src/runtime/temporal_registry.dart`](../../../packages/temporal_prop_core/lib/src/runtime/temporal_registry.dart)
- Benchmark runner, memory samplers, retention PBT, and diff ([Benchmarks & memory verification](../benchmark/spec.md)):
  [`packages/temporal_prop/lib/src/benchmark/benchmark_report.dart`](../../../packages/temporal_prop/lib/src/benchmark/benchmark_report.dart),
  [`packages/temporal_prop/lib/src/benchmark/benchmark_diff.dart`](../../../packages/temporal_prop/lib/src/benchmark/benchmark_diff.dart),
  [`packages/temporal_prop/lib/src/benchmark/benchmark_runner.dart`](../../../packages/temporal_prop/lib/src/benchmark/benchmark_runner.dart),
  [`packages/temporal_prop/lib/src/benchmark/memory_sampler.dart`](../../../packages/temporal_prop/lib/src/benchmark/memory_sampler.dart),
  [`packages/temporal_prop/lib/src/benchmark/memory_sampler_io.dart`](../../../packages/temporal_prop/lib/src/benchmark/memory_sampler_io.dart),
  [`packages/temporal_prop/lib/src/benchmark/memory_sampler_stub.dart`](../../../packages/temporal_prop/lib/src/benchmark/memory_sampler_stub.dart),
  [`packages/temporal_prop/lib/src/benchmark/disposal_leak_tracker.dart`](../../../packages/temporal_prop/lib/src/benchmark/disposal_leak_tracker.dart),
  [`packages/temporal_prop/lib/src/benchmark/memory_retention.dart`](../../../packages/temporal_prop/lib/src/benchmark/memory_retention.dart)
- Non-executing tooling and standard artifacts:
  [`packages/temporal_prop/lib/src/tooling/spec_inspector.dart`](../../../packages/temporal_prop/lib/src/tooling/spec_inspector.dart),
  [`packages/temporal_prop/lib/src/pbt/artifact_bundle.dart`](../../../packages/temporal_prop/lib/src/pbt/artifact_bundle.dart),
  [`packages/temporal_prop/lib/src/pbt/artifact_writer.dart`](../../../packages/temporal_prop/lib/src/pbt/artifact_writer.dart)
- Flutter lifecycle adapter:
  [`packages/temporal_prop_flutter/lib/src/temporal_widget_observer.dart`](../../../packages/temporal_prop_flutter/lib/src/temporal_widget_observer.dart),
  [`packages/temporal_prop_flutter/lib/src/temporal_navigator_observer.dart`](../../../packages/temporal_prop_flutter/lib/src/temporal_navigator_observer.dart),
  [`packages/temporal_prop_flutter/lib/src/temporal_async_zone.dart`](../../../packages/temporal_prop_flutter/lib/src/temporal_async_zone.dart),
  [`packages/temporal_prop_flutter/lib/src/flutter_temporal_specs.dart`](../../../packages/temporal_prop_flutter/lib/src/flutter_temporal_specs.dart),
  [`packages/temporal_prop_flutter/lib/src/observed_state_graph.dart`](../../../packages/temporal_prop_flutter/lib/src/observed_state_graph.dart),
  [`packages/temporal_prop_flutter/lib/src/temporal_allocation_tracker.dart`](../../../packages/temporal_prop_flutter/lib/src/temporal_allocation_tracker.dart),
  [`packages/temporal_prop_flutter/lib/src/temporal_preview_widgets.dart`](../../../packages/temporal_prop_flutter/lib/src/temporal_preview_widgets.dart),
  [`packages/temporal_prop_flutter/lib/src/widget_property_runner.dart`](../../../packages/temporal_prop_flutter/lib/src/widget_property_runner.dart),
  [`packages/temporal_prop_flutter/lib/src/temporal_test_matchers.dart`](../../../packages/temporal_prop_flutter/lib/src/temporal_test_matchers.dart)

## Runtime Behavior

### Debug / Test Observation vs. Release AOT Tree-Shaking

Every registration and observation boundary wraps its closure in
`assert(() { ... return true; }())`. Because `TemporalRegistry._monitors` is
only referenced inside `assert(...)` blocks and `TemporalHostMixin` declares no
instance fields, the Dart AOT compiler removes the `Expando`, `TemporalMonitor`,
`TemporalSpec`, and formula strings completely when compiling release binaries.

```mermaid
sequenceDiagram
    participant App as Host VM / Widget
    participant Scope as TemporalWidgetScope
    participant Reg as TemporalRegistry (Expando)
    participant Mon as TemporalMonitor

    alt Debug / Test Build (--enable-asserts)
        App->>Reg: initTemporalMonitor() inside assert
        Reg->>Mon: attachSpec() -> createMonitor() + onCreate()
        Scope->>Reg: onBuildStart() -> onWidgetLifecycle(building)
        App->>Reg: recordTemporal(onNotification)
        Reg->>Mon: evaluate properties on 6+2 snapshot
        Mon-->>App: throw TemporalViolation (AssertionError) if violated
        Scope->>Reg: detach() -> onWidgetLifecycle(disposed)
        App->>Reg: disposeTemporalMonitor() -> onDispose() + detach()
    else Release AOT Build (asserts stripped)
        App->>App: initTemporalMonitor() compiled to no-op
        Scope->>Scope: renders builder directly (no observer allocated)
        App->>App: recordTemporal() compiled to no-op
    end
```

### Algebraic Composition Rules

`TemporalSpec<S, N, E, ExtE, ExtN>` behaves as a keyed immutable algebraic
module and contravariant functor over `SnapshotProperty` items:

- Atomic factories (`TemporalSpec.invariant`, `never`, `transition`, `always`,
  `leadsTo`, `eventually`, `property`) construct single-property values directly
  for value composition.
- `specA + specB` and `TemporalSpec.all([...])` preserve insertion order and
  throw `ArgumentError` if two specs define the same property name.
- `spec.prefixed(prefix)` namespaces every property name and distributes over
  `+` so reusable sub-specs compose multiple times without name collisions.
- `spec.when(guard)` and `spec.whenExpr(guard)` scope every property in `spec`.
  They conjoin `guard` onto safety `when` clauses, guard transitions, restrict
  `leadsTo` triggers, and conjoin `guard` onto `eventually` `when` guards.
- `spec.contramapSnapshot`, `contramap`, `contramapState`, `contramapEvent`,
  and `contramapNotification` project sub-specs onto parent channel types.
  They preserve omitted channels, skip absent (`null`) mapped sub-states, and
  suppress `prevState` when a parent change leaves mapped state equal.
- `spec.without(names)` and `spec.where(predicate)` return new immutable specs
  without mutating the receiver.
- `spec.overriddenBy(overrides)` replaces properties in place and throws
  `ArgumentError` if any override names a property absent from `spec`.

| Law | Statement | Conditions & Non-Laws |
|---|---|---|
| **Partial keyed monoid** | `(a + b) + c ≡ a + (b + c)`, `a + empty ≡ a`, `empty + a ≡ a` | Partial on property-name disjointness (`ArgumentError` on duplicate names); `+` is non-commutative in list order, left-biased on `debugLabel`, and takes `max` on `maxTraceHistory` |
| **Prefix homomorphism** | `(a + b).prefixed(p) ≡ a.prefixed(p) + b.prefixed(p)`, `s.prefixed(p1).prefixed(p2) ≡ s.prefixed('$p2$p1')` | Empty `p` acts as identity |
| **Guard conjunction** | `s.when(g1).when(g2) ≡ s.when((snap) => g2(snap) && g1(snap))` | Equivalent for `whenExpr`; `when` guards transitions, triggers, and `eventually` clauses uniformly |
| **Contravariant functor** | `s.contramapSnapshot(id) ≡ s`; `s.contramapSnapshot(f).contramapSnapshot(g) ≡ s.contramapSnapshot(f ∘ g)` | Strict composition holds for injective total projections; non-injective projections trigger `suppressParentStutter`, breaking strict composition when parent state changes without changing projected sub-state |

### Flutter Adapter Lifecycle Rules

- `TemporalWidgetObserver` registers with `WidgetsBinding` only inside
  `assert(...)`, schedules a post-frame callback on `onBuildStart()` to advance
  `building -> postFrame -> idle`, tracks user post-frame callbacks via
  `schedulePostFrame`, and unregisters on `detach()`.
- `TemporalNavigatorObserver` tracks `PopupRoute` overlays (`activeModalCount`)
  and `RouteAware` transitions (`top`, `covered`, `popping`, `popped`) when
  wired through `TemporalWidgetScope(navigatorObserver: ...)`.
- `TemporalAsyncZone.run` inspects whether assertions are enabled before
  allocating a `Zone`. When assertions are enabled, it intercepts `createTimer`,
  `createPeriodicTimer`, and `scheduleMicrotask` while delegating directly to
  `parent` so `flutter_test`'s `FakeAsync` controls virtual time without drift.
- `FlutterTemporalSpecs` supplies composable preset contracts
  (`noBuildPhaseSideEffects`, `noLeakedTimerOnDispose`, `noDoubleModal`,
  `noWorkAfterRoutePop`, `noPostFrameAfterDispose`, `noPendingPostFrameOnDispose`,
  `noBackgroundTimers`, and `standard`).
- `widgetPropertyTest` and `runWidgetPropertyTest` interleave UI actions,
  fractional `WidgetTester.pump` advances, `AsyncFuzzController(flush: ...)`
  completions, and `ModelChecker.extractShortestPrefixes` BFS prefixes under
  `FakeAsync`. They record `ObservedStateGraph` diagrams, capture optional
  `RepaintBoundary` PNG screenshots, shrink failures via DDMin, and emit
  `TemporalPbtDiff`-compatible JSON for `temporal_hunt --flutter` without
  adding `flutter_test` as a runtime dependency of `temporal_prop_flutter`.
- `TemporalReplayPreview` and `TemporalStateGallery` render interactive step
  replay and reachable-state galleries compatible with Flutter `@Preview`.

## Trade-offs

- **No `build_runner` or string DSL annotations**: Chosen over `@TemporalSpec`
  code generation to preserve instant hot reload, native IDE rename/type
  checking, algebraic `+` composition of shared contracts, and zero `analyzer`
  dependency coupling. See [decision log](log.md).
- **Expando indirection in debug mode**: Slight debug-only hash lookup per
  recorded step, accepted to guarantee zero extra fields on production VM
  objects and complete AOT tree-shaking.

## Verification

### <a id="v-t-ar-tp-001"></a>V-T-AR-TP-001 — `[test]` Core suite executes on Dart VM without Flutter

- **Layer:** unit
- **Target:** `packages/temporal_prop` full test suite
- **Files:** [`agents/scripts/test_core.dart`](../../../agents/scripts/test_core.dart), `packages/temporal_prop/test/`
- **Fixtures:** none (pure Dart VM runner using `.dart_tool/package_config.json`)
- **Pass:** `dart run agents/scripts/test_core.dart` exits 0 with all core tests passing.
- **Evidence:** present

### <a id="v-l-ar-tp-001"></a>V-L-AR-TP-001 — `[lint]` Zero runtime dependencies and acyclic imports

- **Layer:** static-analysis
- **Target:** `packages/temporal_prop/pubspec.yaml`, `packages/temporal_prop/lib/`, `packages/temporal_prop_flutter/lib/`
- **Files:** [`packages/temporal_prop/pubspec.yaml`](../../../packages/temporal_prop/pubspec.yaml), [`packages/temporal_prop_flutter/pubspec.yaml`](../../../packages/temporal_prop_flutter/pubspec.yaml)
- **Fixtures:** workspace analyzer config [`analysis_options.yaml`](../../../analysis_options.yaml)
- **Pass:** `dart analyze` reports 0 issues; `packages/temporal_prop_core/pubspec.yaml` contains `dependencies: {}`; no core file imports `package:flutter`; `temporal_prop_flutter` imports only public entry points of `temporal_prop`.
- **Evidence:** present

### <a id="v-t-ar-tp-002"></a>V-T-AR-TP-002 — `[test]` Algebraic laws of `TemporalSpec`

- **Layer:** unit
- **Target:** `TemporalSpec` (atomic constructors, `+`, `empty`, `prefixed`, `when`, `whenExpr`, `contramap*`, `without`, `overriddenBy`)
- **Files:** [`packages/temporal_prop_core/test/temporal_spec_laws_test.dart`](../../../packages/temporal_prop_core/test/temporal_spec_laws_test.dart)
- **Fixtures:** pure `TemporalSpec<int, String, String, void, void>` and composite product-state fixtures
- **Pass:** Monoid identity/associativity, duplicate-name rejection, `prefixed` composition/distributivity, `when`/`whenExpr` guard semantics, contravariant functor identity/composition/nullable-substate safety, `without`, and `overriddenBy` all pass.
- **Evidence:** present

### <a id="v-t-ar-tp-003"></a>V-T-AR-TP-003 — `[test]` Release AOT binary zero-cost tree-shaking

- **Layer:** integration (AOT compilation)
- **Target:** `TemporalHostMixin`, `TemporalRegistry`, `TemporalSpec` under `dart compile exe`
- **Files:** [`packages/temporal_prop_core/test/release_zero_cost_test.dart`](../../../packages/temporal_prop_core/test/release_zero_cost_test.dart)
- **Fixtures:** temporary Dart entrypoint with sentinel string `__TEMPORAL_PROP_ZERO_COST_SENTINEL_918273__`
- **Pass:** `dart compile exe` succeeds, executing the binary prints `RELEASE_OK` with exit code 0 despite calling `emitInvalid()`, and the compiled binary bytes do not contain the sentinel string.
- **Evidence:** present

### <a id="v-t-ar-tp-004"></a>V-T-AR-TP-004 — `[test]` Flutter widget lifecycle and `FakeAsync` integration

- **Layer:** widget
- **Target:** `TemporalWidgetScope`, `TemporalWidgetObserver`, `TemporalNavigatorObserver`, `TemporalAsyncZone`, `FlutterTemporalSpecs`, `widgetPropertyTest`, `containsTemporalViolation`
- **Files:** [`packages/temporal_prop_flutter/test/temporal_flutter_widget_test.dart`](../../../packages/temporal_prop_flutter/test/temporal_flutter_widget_test.dart), [`packages/temporal_prop_flutter/test/flutter_temporal_pbt_test.dart`](../../../packages/temporal_prop_flutter/test/flutter_temporal_pbt_test.dart)
- **Fixtures:** `_CounterWidgetVM` and stateful route/modal harnesses inside `testWidgets`
- **Pass:** `flutter test packages/temporal_prop_flutter/test` passes all widget, async-zone, route-pop gap, double-modal, post-frame callback, and `widgetPropertyTest` shrinking scenarios.
- **Evidence:** present

### <a id="v-t-ar-tp-005"></a>V-T-AR-TP-005 — `[test]` Non-executing JSON and Mermaid tooling export

- **Layer:** unit
- **Target:** `temporalSpecToJson`, `temporalSpecToMermaid`, `temporalModelToMermaid`
- **Files:** [`packages/temporal_prop/test/temporal_spec_laws_and_tooling_test.dart`](../../../packages/temporal_prop/test/temporal_spec_laws_and_tooling_test.dart)
- **Fixtures:** pure `TemporalSpec` and `SimpleToggle` `TemporalModel`
- **Pass:** Decoded JSON preserves `label` and `propertyCount`; Mermaid exports contain `flowchart TD` and `stateDiagram-v2` with expected nodes and edges.
- **Evidence:** present

### <a id="v-l-ar-tp-002"></a>V-L-AR-TP-002 — `[lint]` Canonical spec triad and traceability validation

- **Layer:** lint
- **Target:** `specs/` canonical topics
- **Files:** [`agents/scripts/validate_specs.dart`](../../../agents/scripts/validate_specs.dart)
- **Fixtures:** committed `specs/` directory
- **Pass:** `dart run agents/scripts/validate_specs.dart --final` exits 0 with `errors=0` and `warnings=0`.
- **Evidence:** present
