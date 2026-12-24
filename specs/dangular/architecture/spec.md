---
type: spec
title: "Workspace Architecture — Spec"
description: "Package topology, dependency DAG, naming boundaries, and interoperability design for the dangular workspace."
tags: [architecture, dart, flutter, boundaries]
---

# Workspace Architecture — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular` is a composable five-package Dart and Flutter architecture suite
consisting of one functional-programming algebraic library (`fp_path`) and four
OOP/Flutter architecture libraries (`dangular_state_machine` over `fp_signal`
with `verification.dart`, `dangular_view_model` hosting `ViewModel` over
`fp_listenable`, `dangular_router`, and `dangular_overlay`). Core packages run
purely on the Dart VM (`fp_path` with zero deps; `dangular_state_machine`
depending on pure-Dart `fp_signal` and `temporal_prop`), while Flutter packages
layer UI `ViewModel` bindings (`fp_listenable` + `ViewModelScope`), routing, and
overlay orchestration strictly on top of core public contracts.

This specification answers [the workspace architecture requirements](requirements.md)
and records durable structural choices in [the decision log](log.md).

## Context & Boundaries

C4 component view inside a **host Flutter or Dart application (single isolate)**.
Workspace packages are compile-time source libraries, not separately deployed
containers. Sibling libraries (`fp_di` for resource DAG DI and `temporal_prop`
for temporal logic verification) connect at the host boundary without entering
workspace runtime dependencies.

```mermaid
flowchart LR
  subgraph host[Host Application - Dart Isolate]
    app[Host Composition Root & Screens]
    fpdi[fp_di - optional sibling DI]
    temporal[temporal_prop - optional sibling verification]
    subgraph signals[Signal / Listenable Core]
      fpsig[fp_signal - Pure Dart]
      fplis[fp_listenable - Flutter]
      fplis --> fpsig
    end
    subgraph suite[dangular Workspace Packages]
      cnl[fp_cancel - Pure Dart]
      path[fp_path - Pure Dart]
      sm[dangular_state_machine - Pure Dart]
      vm[dangular_view_model - Flutter ViewModel]
      rtr[dangular_router - Flutter]
      ovl[dangular_overlay - Flutter]
    end
    app --> vm
    app --> rtr
    app --> ovl
    app -.optional wiring.-> fpdi
    app -.optional observer.-> temporal
    sm --> cnl
    sm --> fpsig
    sm -->|assert-only + verification.dart| temporal
    vm --> sm
    vm --> fplis
    rtr --> path
    rtr --> sm
    ovl --> path
    ovl --> sm
    ovl --> rtr
  end
```

### Package Inventory & Dependency Rules

| Package | Runtime Dependencies | Flutter | Owning Spec |
| --- | --- | :---: | --- |
| `fp_cancel` | None | No | [cancel/spec.md](../../cancel/core/spec.md) |
| `fp_path` | None | No | [path/spec.md](../../path/core/spec.md) |
| `dangular_state_machine` | `fp_cancel`, `fp_signal`, `temporal_prop` | No | [state_machine/spec.md](../../state_machine/core/spec.md) |
| `dangular_view_model` | `dangular_state_machine`, `fp_listenable`, `flutter` | Yes | [view_model/spec.md](../../state_machine/view_model/spec.md) |
| `dangular_router` | `fp_path`, `dangular_state_machine`, `flutter` | Yes | [router/spec.md](../../router/core/spec.md) |
| `dangular_overlay` | `fp_path`, `dangular_state_machine`, `dangular_router`, `flutter` | Yes | [overlay/spec.md](../../router/overlay/spec.md) |
| `dangular_fp_di` (optional pure-Dart binding) | `dangular_state_machine`, `fp_di` | No | [fp_di_binding/spec.md](../fp_di_binding/spec.md) |
| `dangular` (full-stack Flutter umbrella) | `dangular_state_machine`, `dangular_view_model`, `dangular_router`, `dangular_overlay`, `dangular_fp_di`, `fp_cancel`, `fp_path`, `fp_signal`, `fp_listenable`, `fp_di`, `fp_di_flutter`, `temporal_prop`, `temporal_prop_flutter`, `flutter` | Yes | [fp_di_binding/spec.md](../fp_di_binding/spec.md), [temporal_binding/spec.md](../temporal_binding/spec.md) |

- Every cross-package import **MUST** target a package's root public library
  (`package:<pkg>/<pkg>.dart`) or declared public sub-library
  (`package:dangular_state_machine/contract.dart`,
  `package:dangular_state_machine/verification.dart`,
  `package:dangular_view_model/contract.dart`,
  `package:dangular/contract.dart`,
  `package:dangular/testing.dart`). Cross-package `src/` imports **MUST NOT**
  exist.
- `dangular_router` **MUST NOT** depend on `dangular_overlay` or
  `dangular_view_model`; router state management runs directly on
  `dangular_state_machine`.
- None of the five core packages **MUST** depend on `provider`, `rxdart`,
  `get_it`, `fp_di`, or `temporal_prop_flutter` at runtime, and only
  `dangular_state_machine` **MAY** depend on pure-Dart `temporal_prop` (with
  exploration drivers isolated in `lib/verification.dart`).
- Pure-Dart `dangular_fp_di` **MUST** remain isolated from `temporal_prop`
  and `provider`.
- The full-stack Flutter umbrella `packages/dangular/` **MUST** keep runtime
  exports in `lib/dangular.dart` (and `lib/contract.dart`) isolated from
  verification and testing APIs in `lib/testing.dart`.

### Abstract Type Naming & Contract Composition

Workspace packages keep **one concrete engine per layer** (`CommandStateMachine`,
`CommandViewModel`, `StateEmitter`) and compose narrow, zero-cost ISP
blueprint interfaces via `implements` rather than duplicating parallel concrete
hierarchies.

| Declaration Role | Dart Construct | Naming Rule | Canonical Examples |
| --- | --- | --- | --- |
| Core entity / role contract (`implements`) | `abstract interface class` | Noun (no `-able`) | `StateMachine`, `ViewModel`, `StateSource`, `SeededStateSource`, `EventSink`, `CommandContext`, `CancelToken`, `StateMachineObserver`, `CommandObserver`, `NavigationRouter`, `OverlayNavigator`, `ShadowStateAccess`, `ExternalEventSink`, `ExternalNotificationSource`, `ExternalNotificationEmitter` |
| Cross-cutting capability / ISP facet (`implements`) | `abstract interface class` | `-able` adjective (or `-able`-qualified event marker) | `StateReadable`, `TransitionReadable`, `NotificationReadable`, `LifecycleManageable`, `ObserverManageable`, `PeriodicEventControllable`, `SystemBackHandleable`, `BatchSignalNotifiable`, `SignalValueListenable`, `BatchValueNotifiable`, `CompletableEvent`, `DelegatableEvent` |
| Template Method base (`extends`) | `abstract class` | Mechanism prefix + noun | `CommandStateMachine`, `CommandViewModel`, `Command`, `ViewCommand`, `NavigationRoute`, `OverlayRoute` |

## Runtime Behavior

### Host Composition Lifecycle Across Suite & Sibling Libraries

```mermaid
sequenceDiagram
  participant Host as Host Composition Root
  participant DI as fp_di Scope (optional)
  participant SM as StateMachine / ViewModel
  participant Rtr as dangular_router
  participant Ovl as dangular_overlay
  participant Tmp as temporal_prop Observer (optional)

  Host->>DI: initialize app/session scope
  Host->>SM: construct with pure fields + parentCancelToken + observers
  SM->>Tmp: onCreate() via StateMachineObserver
  Host->>SM: init() explicitly in resource create or widget mount
  Host->>Rtr: create RouterStateMachine + NavigationRouterDelegate
  Host->>Ovl: create OverlayNavigator + RouterOverlayMediator.initialize()
  Ovl->>Rtr: install generic onSystemBack hook via SystemBackHandleable
  Host->>DI: end session -> cancel parentCancelToken
  SM->>SM: cancel active commands cooperatively
  Host->>Ovl: dispose mediator -> clear onSystemBack
  Host->>SM: dispose() -> onDispose() + registered disposers
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-l-ar-dg-001"></a>V-L-AR-DG-001 — `[lint]` Workspace dependency and import boundaries

- **Layer:** static-analysis
- **Target:** all core and binding workspace `pubspec.yaml` manifests and `lib/`/`test/` imports
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` exits 0 with zero boundary violations.
- **Evidence:** present

#### <a id="v-t-ar-dg-001"></a>V-T-AR-DG-001 — `[test]` Pure-Dart VM execution of core suites

- **Layer:** unit (Dart VM)
- **Target:** `fp_path`, `dangular_state_machine` (including its pure-Dart ViewModel tests)
- **Files:** `packages/fp_path/test/`, `packages/dangular_state_machine/test/`
- **Fakes / Fixtures:** pure-Dart test doubles
- **Pass:** `dart run agents/scripts/test_core.dart` passes every test suite on the Dart VM without a Flutter test engine.
- **Evidence:** present

#### <a id="v-l-ar-dg-002"></a>V-L-AR-DG-002 — `[lint]` Spec validator and Dart analyzer

- **Layer:** static-analysis
- **Target:** all canonical topics under `specs/` and all workspace Dart code
- **Files:** `specs/`, `packages/`, `agents/scripts/`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/validate_specs.dart --final` and `dart analyze` both exit 0 with zero errors and zero warnings.
- **Evidence:** present

## Risks & Trade-offs

- **Five core packages (`dangular_view_model` folded into two layers):**
  Retaining pure-Dart `view_model.dart` inside `dangular_state_machine` over
  `fp_signal` while making `dangular_view_model` the Flutter adapter over
  `fp_listenable` retires the tiny `dangular_view_model_flutter` package and
  eliminates duplicate reactive schedulers across the workspace.
- **Zero `rxdart` and `provider` dependencies:** Requires owning a small set of
  async event transformers and an `InheritedWidget` scope, but eliminates
  third-party version conflicts and keeps the suite lightweight.
