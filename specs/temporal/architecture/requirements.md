---
type: requirement
title: "Project Architecture Requirements"
description: "Package boundaries, algebraic TemporalSpec composition, release AOT zero-cost isolation, Flutter lifecycle binding, and non-executing tooling."
tags: [architecture, dart, flutter, zero-cost]
id_prefix: "AR-TP"
---

# Project Architecture Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Stateful Dart and Flutter applications suffer from temporal bugs across async
interleavings, widget lifecycles, and external mediation channels. Existing
formal tools separate specification languages from production code, while
code-generation frameworks add `build_runner` latency, generated files, and
analyzer dependency conflicts across large monorepos.

`temporal_prop` provides a single `build_runner`-free Dart architecture where
temporal specifications are immutable values that run inside `assert` during
debug and test execution and disappear completely from release AOT builds.

## Scope

- Package boundary between the zero-dependency Dart core (`temporal_prop`) and
  the Flutter adapter (`temporal_prop_flutter`).
- First-class algebraic `TemporalSpec` construction (`invariant`, `never`,
  `transition`, `always`, `leadsTo`, `eventually`, `property`) and composition
  (`+`, `TemporalSpec.all`, `prefixed`, `when`, `whenExpr`, `contramap`,
  `contramapState`, `contramapEvent`, `contramapNotification`,
  `contramapSnapshot`, `without`, `overriddenBy`, `where`) without
  `build_runner` or generated files.
- Release AOT zero-cost isolation via `assert` and `Expando`.
- Flutter widget rendering, `AppLifecycleState`, route visibility, and
  `FakeAsync`-compatible Zone async observation.
- Read-only specification and model inspection via `package:temporal_prop/tooling.dart`.

## Out of Scope

- Online ptLTL/LTLf evaluation semantics and obligation state machines, owned
  by [Runtime monitor](../monitor/requirements.md).
- Explicit-state BFS, Tarjan SCC fairness pruning, built-in environment
  modules, and stateful PBT shrinking, owned by
  [Verification checker](../checker/requirements.md).
- Code generation (`build_runner`, `source_gen`) and TLA+ SANY text parsing.

## User Stories

- <a id="r-us-ar-tp-001"></a>**R-US-AR-TP-001** — As a Dart library or backend author, I want the temporal core to have zero runtime dependencies and no Flutter imports, so that I can verify state machines on the Dart VM.
- <a id="r-us-ar-tp-002"></a>**R-US-AR-TP-002** — As a ViewModel author in a large monorepo, I want to declare and compose temporal contracts as plain Dart values without `build_runner`, so that IDE refactoring works immediately and no generated files pollute the repository.
- <a id="r-us-ar-tp-003"></a>**R-US-AR-TP-003** — As a mobile release engineer, I want debug temporal monitoring to incur zero CPU, memory, and binary-size overhead in release AOT builds, so that production builds pay no runtime penalty.
- <a id="r-us-ar-tp-004"></a>**R-US-AR-TP-004** — As a Flutter developer, I want widget rendering phases, `AppLifecycleState`, and active timers fed into my ViewModel's temporal monitor during `widget_test` and debug runs, so that cross-boundary UI bugs fail immediately.
- <a id="r-us-ar-tp-005"></a>**R-US-AR-TP-005** — As a maintainer, I want to export `TemporalSpec` and `TemporalModel` structures to JSON and Mermaid without running a ViewModel, so that CI scripts and documentation stay synchronized with code.

## Use Cases

- <a id="r-uc-ar-tp-001"></a>**R-UC-AR-TP-001** — Enforce acyclic zero-dependency package boundary
  - Actor: host application or Flutter adapter
  - Trigger: importing `temporal_prop` or `temporal_prop_flutter`
  - Preconditions: Dart SDK >= 3.10.0 workspace
  - Main flow: `packages/temporal_prop` **MUST** declare zero runtime dependencies and **MUST NOT** import Flutter or `temporal_prop_flutter`. `packages/temporal_prop_flutter` **MUST** depend only on the public entry points of `temporal_prop`, Flutter, and `matcher`.
  - Alternative flows: Development and test packages **MAY** appear under `dev_dependencies`.
  - Postcondition: Core tests execute directly on the Dart VM without the Flutter test engine.

- <a id="r-uc-ar-tp-002"></a>**R-UC-AR-TP-002** — Compose and edit immutable `TemporalSpec` values
  - Actor: ViewModel author or test author
  - Trigger: constructing atomic `TemporalSpec` values, projecting channels (`contramap`, `contramapState`, `contramapEvent`, `contramapNotification`, `contramapSnapshot`), prefixing (`prefixed`), scoping (`when`, `whenExpr`), combining (`+`, `TemporalSpec.all`), or editing contracts (`without`, `overriddenBy`, `where`)
  - Preconditions: One or more `TemporalSpec` values
  - Main flow: Composition **MUST** satisfy monoid identity (`empty + A == A`, `A + empty == A`) and associativity (`(A + B) + C == A + (B + C)`), preserve property order, and reject duplicate property names with an `ArgumentError`. Contravariant projection **MUST** satisfy functor identity and composition laws across channels. `prefixed` **MUST** distribute over `+`, and `when` / `whenExpr` **MUST** scope all safety, transition, and liveness properties consistently. `overriddenBy` **MUST** replace matching properties in place and **MUST** reject unknown property names with an `ArgumentError`.
  - Alternative flows: `without` and `where` return new immutable `TemporalSpec` values without mutating the source spec.
  - Postcondition: Shared contracts compose safely across domain hierarchies without `build_runner` or silent property shadowing.

- <a id="r-uc-ar-tp-003"></a>**R-UC-AR-TP-003** — Strip monitoring completely in release AOT builds
  - Actor: release compiler (`dart compile exe` or Flutter release AOT)
  - Trigger: compiling an application whose ViewModels mix in `TemporalHostMixin` or call `TemporalRegistry`
  - Preconditions: Assertions disabled (release mode)
  - Main flow: `TemporalRegistry` **MUST** reference its `Expando` and monitor closures only inside `assert(...)` blocks. Host ViewModels **MUST NOT** hold instance fields for monitors. Release AOT compilation **MUST** tree-shake monitor classes, spec factories, and property name strings so violated debug invariants become no-ops and sentinel strings do not appear in the compiled binary.
  - Alternative flows: Debug and test builds enable assertions and attach monitors automatically.
  - Postcondition: Release binaries contain zero monitor overhead and zero spec strings.

- <a id="r-uc-ar-tp-004"></a>**R-UC-AR-TP-004** — Observe Flutter widget and async lifecycles in `widget_test`
  - Actor: Flutter screen or `testWidgets` harness
  - Trigger: mounting `TemporalWidgetScope`, calling `build`, updating `paramKey`, changing `AppLifecycleState`, creating timers inside `TemporalAsyncZone`, or unmounting
  - Preconditions: Host ViewModel attached through `TemporalRegistry`
  - Main flow: `TemporalWidgetObserver` **MUST** publish `WidgetRenderPhase`, `AppLifecyclePhase`, `RouteLifecyclePhase`, and `paramKey` transitions to the host monitor inside `assert(...)`. `TemporalAsyncZone` **MUST** delegate timer and microtask scheduling to the parent zone so `FakeAsync` virtual time (`tester.pump`) drives bounded liveness timers deterministically and active timer counts remain accurate through disposal.
  - Alternative flows: In release builds, `TemporalWidgetScope` and `TemporalAsyncZone.run` execute the child builder and body directly without allocating observers or zones.
  - Postcondition: Widget-VM-Async cross-boundary invariants fail inside `flutter test` with zero release cost.

- <a id="r-uc-ar-tp-005"></a>**R-UC-AR-TP-005** — Inspect specifications and models without runtime execution
  - Actor: developer or CI script
  - Trigger: calling `temporalSpecToJson`, `temporalSpecToMermaid`, or `temporalModelToMermaid` from `package:temporal_prop/tooling.dart`
  - Preconditions: Constructed `TemporalSpec` or `TemporalModel` value
  - Main flow: Tooling functions **MUST** produce valid JSON or Mermaid diagrams without instantiating a ViewModel or Flutter binding.
  - Alternative flows: `temporalModelToMermaid` bounds exploration by `maxStates` to terminate on large graphs.
  - Postcondition: Machine-readable and visual documentation derives directly from code values.

## Verification

- <a id="v-t-ar-tp-001"></a>**V-T-AR-TP-001** `[test]` Given `packages/temporal_prop`, when core tests run on the Dart VM via `agents/scripts/test_core.dart`, then all core tests pass without the Flutter engine. Covers: R-US-AR-TP-001, R-UC-AR-TP-001.
- <a id="v-l-ar-tp-001"></a>**V-L-AR-TP-001** `[lint]` Given workspace manifests and source files, when `dart analyze` and manifest inspection run, then `packages/temporal_prop/pubspec.yaml` declares zero runtime dependencies, core code has no Flutter imports, and `temporal_prop_flutter` imports no `temporal_prop/lib/src` path. Covers: R-US-AR-TP-001, R-UC-AR-TP-001.
- <a id="v-t-ar-tp-002"></a>**V-T-AR-TP-002** `[test]` Given algebraic `TemporalSpec` values, when constructed atomically and combined with `+`, `prefixed`, `when`, `whenExpr`, `contramap*`, `without`, and `overriddenBy`, then monoid, functor, distributivity, and scoping laws hold. Covers: R-US-AR-TP-002, R-UC-AR-TP-002.
- <a id="v-t-ar-tp-003"></a>**V-T-AR-TP-003** `[test]` Given a Dart entrypoint mixing in `TemporalHostMixin` with a unique sentinel property name, when compiled with `dart compile exe` and executed with an invariant violation, then the binary exits 0 and its raw bytes do not contain the sentinel string. Covers: R-US-AR-TP-003, R-UC-AR-TP-003.
- <a id="v-t-ar-tp-004"></a>**V-T-AR-TP-004** `[test]` Given `TemporalWidgetScope` and `TemporalAsyncZone` inside `testWidgets`, when a VM emits synchronously during `build`, exceeds `within: Duration` under `tester.pump`, unmounts under strong liveness, or leaks a periodic `Timer` at dispose, then each violation is captured deterministically. Covers: R-US-AR-TP-004, R-UC-AR-TP-004.
- <a id="v-t-ar-tp-005"></a>**V-T-AR-TP-005** `[test]` Given a `TemporalSpec` and a `TemporalModel`, when exported through `package:temporal_prop/tooling.dart`, then valid JSON and Mermaid (`flowchart TD` and `stateDiagram-v2`) outputs are produced without instantiating a ViewModel. Covers: R-US-AR-TP-005, R-UC-AR-TP-005.
- <a id="v-l-ar-tp-002"></a>**V-L-AR-TP-002** `[lint]` Given the repository `specs/` tree, when `dart run agents/scripts/validate_specs.dart --final` executes, then all spec triads, IDs, anchors, diagrams, and cross-links pass with zero errors and zero warnings. Covers: R-UC-AR-TP-001.
