---
type: requirement
title: "Workspace Architecture — Requirements"
description: "Package boundaries, naming rules, dependency DAG direction, and external interoperability for the dangular suite."
tags: [architecture, dart, flutter, boundaries]
id_prefix: "AR-DG"
---

# Workspace Architecture — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Large Flutter applications frequently tangle state management, dependency
injection, URL routing, and modal overlays into one monolithic app package.
Coupling pure-Dart logic to Flutter prevents fast Dart VM testing and blocks
reuse across non-UI domains. Conversely, mixing functional-programming algebraic
packages with OOP architecture packages under one prefix obscures each package's
design paradigm.

`dangular` needs one canonical architecture contract that defines package
naming, pure-Dart versus Flutter boundaries, acyclic dependency direction, zero
mandatory code generation, and loose interoperability with sibling repositories
(`fp_di` and `temporal_prop`).

## Scope

- Package naming separation between functional algebraic libraries (`fp_*`) and
  architecture suite packages (`dangular_*`).
- Strict separation between pure-Dart core packages and Flutter adapter/UI
  packages.
- Directed acyclic dependency graph across all workspace packages, including
  strict isolation of router from overlay implementations.
- Zero mandatory `build_runner` code generation and zero `provider` or `rxdart`
  runtime dependencies across workspace packages.
- Non-coupled interoperability boundaries with external `fp_di` and
  `temporal_prop` repositories.
- Semantic public `abstract` naming and single-engine ISP contract composition
  across workspace packages.

## Out of Scope

- Internal algorithms of path parsing, state machines, view models, routing, or
  overlay scheduling (owned by their respective domain specs).
- Publishing pipelines, app-specific business policies, or `temporal_prop`
  implementation (owned by the sibling `temporal_prop` repository).

## User Stories

- <a id="r-us-ar-dg-001"></a>**R-US-AR-DG-001** — As a Dart or Flutter architect, I want pure-Dart core packages isolated from Flutter and external runtime frameworks, so that domain state machines, path schemas, and view models run and test directly on the Dart VM.
- <a id="r-us-ar-dg-002"></a>**R-US-AR-DG-002** — As a suite adopter, I want each package to be independently adoptable with clear naming and acyclic dependencies, so that I can adopt one layer without taking on hidden transitive dependencies or code generation.

## Use Cases

- <a id="r-uc-ar-dg-001"></a>**R-UC-AR-DG-001** — Enforce package naming and pure-Dart boundaries
  - Actor: maintainer or automated boundary check
  - Trigger: adding or editing package manifests or source imports
  - Preconditions: repository checkout
  - Main flow: Functional algebraic packages (`fp_path`, `fp_signal`, `fp_listenable`) **MUST** use the `fp_` prefix, and architecture suite packages **MUST** use the `dangular_` prefix. Pure-Dart packages (`fp_path`, `fp_signal`, `dangular_state_machine` including its pure-Dart `view_model.dart` and `verification.dart` sub-libraries) **MUST NOT** depend on or import `flutter`, `dart:ui`, or `provider`. `fp_path` and `fp_signal` **MUST** declare zero runtime dependencies, and `dangular_state_machine` **MUST** depend only on pure-Dart `fp_signal` and `temporal_prop`. Public `abstract` types **MUST** follow semantic naming: nouns for core role `abstract interface class` contracts (`StateMachine`, `ViewModel`, `StateSource`, `EventSink`, `AppRouter`), `-able` adjectives (or `-able`-qualified event markers) for cross-cutting capability or ISP facet `abstract interface class` contracts (`StateReadable`, `TransitionReadable`, `NotificationReadable`, `LifecycleManageable`, `ObserverManageable`, `TemporalSpecifiable`, `PeriodicEventControllable`, `SystemBackHandleable`, `BatchSignalNotifiable`, `CompletableEvent`, `DelegatableEvent`), and concrete-mechanism nouns for `extends`-based Template Method `abstract class` bases (`CommandStateMachine`, `CommandViewModel`, `Command`, `ViewCommand`).
  - Alternative flows: Flutter-facing packages **MAY** depend on `flutter` and only the public umbrella or sub-library exports of core workspace packages. The full-stack Flutter umbrella package `dangular` **MAY** re-export core packages alongside `fp_di_flutter` and `temporal_prop_flutter`, keeping runtime exports in `lib/dangular.dart` isolated from verification and testing exports in `lib/testing.dart`.
  - Postcondition: Core package test suites execute on the Dart VM without a Flutter test engine.

- <a id="r-uc-ar-dg-002"></a>**R-UC-AR-DG-002** — Preserve acyclic cross-package dependency direction
  - Actor: maintainer or automated boundary check
  - Trigger: adding an import or dependency between workspace packages
  - Preconditions: workspace manifest and source files
  - Main flow: Package dependencies **MUST** form a directed acyclic graph. No package **MUST** import another workspace package's `src/` internals. `dangular_router` **MUST NOT** depend on or import `dangular_overlay` or `dangular_view_model`. `dangular_view_model` (Flutter) depends on `dangular_state_machine`, `fp_listenable`, and `flutter`, and **MUST NOT** depend on `provider`, `dangular_router`, or `dangular_overlay`.
  - Alternative flows: Cross-subsystem coordination between router and overlay lives in `dangular_overlay`'s mediator layer using generic router capability contracts.
  - Postcondition: Each layer compiles and tests independently of higher layers.

- <a id="r-uc-ar-dg-003"></a>**R-UC-AR-DG-003** — Interoperate cleanly with external sibling libraries
  - Actor: host application author
  - Trigger: integrating `dangular` packages with `fp_di` or `temporal_prop`
  - Preconditions: host application depends on the chosen libraries
  - Main flow: Core packages **MUST NOT** require runtime dependencies on `fp_di`, `rxdart`, or `provider`, and only `dangular_state_machine` **MAY** depend on pure-Dart `temporal_prop` (keeping exploration drivers in `lib/verification.dart`). State machines and view models **MUST** expose constructor-injectable lifecycle hooks (`parentCancelToken`, explicit `init()`/`dispose()`, `TemporalSpecifiable`, and `Observer` callbacks) so hosts can bind `fp_di` resources and `temporal_prop` monitors cleanly.
  - Alternative flows: A host **MAY** use any other DI or verification library without modifying workspace packages.
  - Postcondition: Core workspace packages stay standalone and free of lock-in.

## Verification

- <a id="v-l-ar-dg-001"></a>**V-L-AR-DG-001** `[lint]` Given all workspace manifests and source files, when the automated boundary script executes, then zero-dependency, pure-Dart, `provider`-free, no-`src/`-import, and router-free-of-overlay rules all pass. Covers: R-US-AR-DG-001, R-US-AR-DG-002, R-UC-AR-DG-001, R-UC-AR-DG-002, R-UC-AR-DG-003.
- <a id="v-t-ar-dg-001"></a>**V-T-AR-DG-001** `[test]` Given all pure-Dart core packages (`fp_path`, `dangular_state_machine` including its pure-Dart ViewModel tests), when their test suites run on the Dart VM, then every suite passes without a Flutter test engine. Covers: R-US-AR-DG-001, R-UC-AR-DG-001.
- <a id="v-l-ar-dg-002"></a>**V-L-AR-DG-002** `[lint]` Given all canonical spec topics and workspace Dart code, when `validate_specs.dart --final` and `dart analyze` execute, then both report zero errors and zero warnings. Covers: R-US-AR-DG-002, R-UC-AR-DG-002.
