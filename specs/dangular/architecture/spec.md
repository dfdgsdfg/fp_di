---
type: spec
title: "Workspace Architecture — Spec"
description: "Package topology, dependency DAG, naming boundaries, and interoperability design for the dangular workspace."
tags: [architecture, dart, flutter, boundaries]
---

# Workspace Architecture — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular` is a composable six-package Dart and Flutter architecture suite
consisting of one functional-programming algebraic library (`fp_path`) and five
OOP/Flutter architecture libraries (`dangular_state_machine`,
`dangular_view_model`, `dangular_view_model_flutter`, `dangular_router`, and
`dangular_overlay`). Core packages run purely on the Dart VM with zero external
runtime dependencies, while Flutter packages layer UI bindings, routing, and
overlay orchestration strictly on top of core public contracts.

This specification answers [the workspace architecture requirements](requirements.md)
and records durable structural choices in [the decision log](log.md).

## Context & Boundaries

C4 component view inside a **host Flutter or Dart application (single isolate)**.
Workspace packages are compile-time source libraries, not separately deployed
containers. Sibling libraries (`fp_di` for resource DAG DI and `fp_temporal`
for temporal logic verification) connect at the host boundary without entering
workspace runtime dependencies.

```mermaid
flowchart LR
  subgraph host[Host Application - Dart Isolate]
    app[Host Composition Root & Screens]
    fpdi[fp_di - optional sibling DI]
    temporal[fp_temporal - optional sibling verification]
    subgraph suite[dangular Workspace Packages]
      path[fp_path - Pure Dart]
      sm[dangular_state_machine - Pure Dart]
      vm[dangular_view_model - Pure Dart]
      vmf[dangular_view_model_flutter - Flutter]
      rtr[dangular_router - Flutter]
      ovl[dangular_overlay - Flutter]
    end
    app --> vmf
    app --> rtr
    app --> ovl
    app -.optional wiring.-> fpdi
    app -.optional observer.-> temporal
    vm --> sm
    vmf --> vm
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
| `fp_path` | None | No | [path/spec.md](../../path/core/spec.md) |
| `dangular_state_machine` | None | No | [state_machine/spec.md](../../state_machine/core/spec.md) |
| `dangular_view_model` | `dangular_state_machine` | No | [view_model/spec.md](../../state_machine/view_model/spec.md) |
| `dangular_view_model_flutter` | `dangular_view_model`, `flutter` | Yes | [view_model/spec.md](../../state_machine/view_model/spec.md) |
| `dangular_router` | `fp_path`, `dangular_state_machine`, `flutter` | Yes | [router/spec.md](../../router/core/spec.md) |
| `dangular_overlay` | `fp_path`, `dangular_state_machine`, `dangular_router`, `flutter` | Yes | [overlay/spec.md](../../router/overlay/spec.md) |
| `dangular_fp_di` (optional binding) | `dangular_state_machine`, `dangular_view_model`, `fp_di` | No | [fp_di_binding/spec.md](../fp_di_binding/spec.md) |
| `dangular_fp_di_flutter` (optional binding) | `dangular_fp_di`, `dangular_view_model`, `dangular_view_model_flutter`, `dangular_router`, `fp_di`, `fp_di_flutter`, `flutter` | Yes | [fp_di_binding/spec.md](../fp_di_binding/spec.md) |
| `dangular_temporal` (optional binding) | `dangular_state_machine`, `dangular_view_model`, `fp_temporal` | No | [temporal_binding/spec.md](../temporal_binding/spec.md) |
| `dangular_temporal_flutter` (optional binding) | `dangular_temporal`, `dangular_view_model`, `dangular_view_model_flutter`, `dangular_router`, `fp_path`, `fp_temporal`, `fp_temporal_flutter`, `flutter` | Yes | [temporal_binding/spec.md](../temporal_binding/spec.md) |

- Every cross-package import **MUST** target the package's root public library
  (`package:<pkg>/<pkg>.dart`). Cross-package `src/` imports **MUST NOT** exist.
- `dangular_router` **MUST NOT** depend on `dangular_overlay` or
  `dangular_view_model`; router state management runs directly on
  `dangular_state_machine`.
- None of the six core packages **MUST** depend on `provider`, `rxdart`,
  `get_it`, `fp_di`, or `fp_temporal` at runtime.
- Optional binding packages (`dangular_fp_di*`, `dangular_temporal*`) **MUST**
  remain mutually isolated and free of `provider`.

## Runtime Behavior

### Host Composition Lifecycle Across Suite & Sibling Libraries

```mermaid
sequenceDiagram
  participant Host as Host Composition Root
  participant DI as fp_di Scope (optional)
  participant SM as StateMachine / ViewModel
  participant Rtr as dangular_router
  participant Ovl as dangular_overlay
  participant Tmp as fp_temporal Observer (optional)

  Host->>DI: initialize app/session scope
  Host->>SM: construct with pure fields + parentCancelToken + observers
  SM->>Tmp: onCreate() via StateMachineObserver
  Host->>SM: init() explicitly in resource create or widget mount
  Host->>Rtr: create RouterStateMachine + AppRouterDelegate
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
- **Target:** all six workspace `pubspec.yaml` manifests and `lib/`/`test/` imports
- **Files:** `agents/scripts/check_boundaries.dart`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` exits 0 with zero boundary violations.
- **Evidence:** present

#### <a id="v-t-ar-dg-001"></a>V-T-AR-DG-001 — `[test]` Pure-Dart VM execution of core suites

- **Layer:** unit (Dart VM)
- **Target:** `fp_path`, `dangular_state_machine`, `dangular_view_model`
- **Files:** `packages/fp_path/test/`, `packages/dangular_state_machine/test/`, `packages/dangular_view_model/test/`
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

- **Six packages instead of one umbrella package:** Adds manifest and export
  maintenance overhead, but guarantees that non-UI Dart consumers never pull
  Flutter and that router/overlay decoupling stays compiler-enforced.
- **Zero `rxdart` and `provider` dependencies:** Requires owning a small set of
  async event transformers and an `InheritedWidget` scope, but eliminates
  third-party version conflicts and keeps the suite lightweight.
