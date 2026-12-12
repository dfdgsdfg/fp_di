---
type: log
title: "Workspace Architecture — Decision Log"
description: "Accepted architectural decisions for workspace naming, package boundaries, and sibling library separation."
tags: [architecture, log]
---

# Workspace Architecture — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Keep fp_temporal in its own repository and focus dangular on the core architecture suite

- Context: `fp_temporal` is an independent temporal verification platform usable with any Dart or Flutter stack (BLoC, Riverpod, or custom state machines) and now lives in its own repository (`fp_temporal`).
- Decision: Remove `dangular_temporal` packages and specs from `dangular`, and scope `dangular` strictly to `fp_path`, `dangular_state_machine`, `dangular_view_model`, `dangular_view_model_flutter`, `dangular_router`, and `dangular_overlay`.
- Consequences: `dangular` stays focused on application architecture with zero verification-tooling bloat; hosts can attach `fp_temporal` through `StateMachineObserver` without coupling either repository.

## [2026-12-06] decision | Reserve fp_ for algebraic functional packages and use dangular_ for architecture packages

- Context: `fp_` denotes functional-programming algebraic libraries such as `fp_di` and `fp_path`. Applying `fp_` to OOP state machines, view models, routers, and overlays obscures their paradigm.
- Decision: Name the sealed path ADT package `fp_path` and prefix all stateful architecture packages with `dangular_`.
- Consequences: Package names communicate paradigm immediately; `fp_path` can later be published or relocated independently with zero API rename.

## [2026-12-06] decision | Depend dangular_router directly on dangular_state_machine rather than dangular_view_model

- Context: Navigation stack orchestration needs queued command execution, state observation, and cancellation, not UI transition (`busy`/`idle`) or one-shot view notification channels.
- Decision: Build `dangular_router` directly on `fp_path` and `dangular_state_machine`, keeping `dangular_router` independent of `dangular_view_model` and `dangular_overlay`.
- Consequences: Eliminates unnecessary UI-channel boilerplate in the router and lets `dangular_view_model` and `dangular_router` evolve and test in parallel.

## [2026-12-06] decision | Provide optional fp_di and fp_temporal binding packages above the core suite

- Context: Sibling repositories (`fp_di` and `fp_temporal`) remain standalone, but applications combining them with `dangular` need reusable cancellation, lifecycle, widget-scope, and observer adapters.
- Decision: Add four optional binding packages (`dangular_fp_di`, `dangular_fp_di_flutter`, `dangular_temporal`, `dangular_temporal_flutter`) strictly above the six core packages, with mutual isolation between `fp_di` and `fp_temporal` bindings and workspace `dependency_overrides` for local sibling resolution.
- Consequences: The six core packages retain zero dependency on `fp_di` or `fp_temporal`, while consumers get tested first-class bindings without re-implementing integration glue.

## [2026-12-07] decision | Integrate fp_signal/fp_listenable and consolidate ViewModel into dangular_state_machine and Flutter dangular_view_model

- Context: Having `dangular_state_machine` maintain its own `StateCell` and `dangular_view_model_flutter` maintain `Expando` `watchVm`/`selectVm` bindings duplicated the reactive engine already built in `fp_signal` and `fp_listenable`. Meanwhile, pure-Dart `dangular_view_model` (3 files) and `dangular_view_model_flutter` (2 files) were overly fragmented.
- Decision: Depend `dangular_state_machine` on pure-Dart `fp_signal` and host the pure-Dart ViewModel sub-library (`lib/view_model.dart`), promote `dangular_view_model` to the Flutter package depending on `dangular_state_machine` and `fp_listenable`, retire `dangular_view_model_flutter`, and simplify `dangular_fp_di*` and `dangular_temporal*` dependencies accordingly.
- Consequences: Reactive semantics unify on `fp_signal` / `fp_listenable` across `StateMachine`, `ViewModel`, `Router`, and `Overlay`; pure-Dart VM tests continue running on the Dart VM via `dangular_state_machine/view_model.dart`; `dangular_view_model_flutter` package overhead is eliminated.
- Supersedes: The six-package `dangular_view_model_flutter` split in `Keep fp_temporal in its own repository and focus dangular on the core architecture suite` (`2026-12-06`).

## [2026-12-08] decision | Standardize semantic abstract naming and compose single concrete engines over ISP contract facets

- Context: Collapsing parallel concrete ViewModel and state-machine implementations (`Inlineable`, `Transformable`, `Pullable`) risked losing the compile-time architectural blueprint encoded in narrow interfaces, while legacy `-able` suffixes clashed inconsistently with noun-named `abstract interface class` contracts across `fp_*` and `dangular_*`.
- Decision: Standardize semantic `abstract` naming across the workspace (nouns for core role contracts, `-able` adjectives for cross-cutting capability and ISP facets, mechanism-prefixed nouns for `extends` Template Method bases), compose single concrete engines (`CommandStateMachine`, `CommandViewModel`, `StateEmitter`) over narrow ISP blueprint interfaces, and keep library generics unconstrained while allowing host applications to impose domain marker bounds in host subclasses.
- Consequences: Implementation and test maintenance remain unified in one engine per layer, collaborators and fakes can depend on minimal capability facets at zero runtime cost, and naming stays unambiguous across pure-Dart and Flutter packages.

## [2026-12-11] decision | Promote temporal_prop into dangular_state_machine and retire dangular_temporal

- Context: Keeping `temporal_prop` outside `dangular_state_machine` forced duplicate `dangular_temporal` observer wrappers and blocked first-class `TemporalSpec` inheritance and built-in `ModelChecker` / Stateful PBT exploration on `CommandStateMachine` and `CommandViewModel`.
- Decision: Depend `dangular_state_machine` on pure-Dart `temporal_prop` (exposing `TemporalSpecifiable` on runtime barrels and `StateMachineVerifier` in `lib/verification.dart`), retire `packages/dangular_temporal/`, and re-wire `dangular_temporal_flutter` directly onto `dangular_state_machine`.
- Consequences: `dangular_state_machine` carries first-class `TemporalSpec` binding and verification with zero release AOT overhead; `dangular_temporal` is eliminated, and `dangular_temporal_flutter` stays the optional Flutter adapter.
- Supersedes: `dangular_temporal` in `Provide optional fp_di and fp_temporal binding packages above the core suite` (`2026-12-06`).

## [2026-12-11] decision | Consolidate Flutter binding packages into the full-stack dangular umbrella package

- Context: Maintaining separate `dangular_fp_di_flutter` and `dangular_temporal_flutter` packages forced Flutter apps adopting the full `dangular` + `fp_*` + `temporal_prop_flutter` stack to import and coordinate many individual packages.
- Decision: Consolidate `dangular_fp_di_flutter` and `dangular_temporal_flutter` into `packages/dangular/`, re-exporting core runtime APIs through `lib/dangular.dart` (and `lib/contract.dart`) while isolating `StateMachineVerifier`, `ModelChecker`, `FakeViewModel`, `TemporalTestZone`, and Flutter temporal test matchers in `lib/testing.dart`. Keep pure-Dart `dangular_fp_di` independent for non-Flutter targets.
- Consequences: Flutter apps get a single-import full-stack umbrella without losing pure-Dart core isolation or release AOT zero-cost guarantees.
- Supersedes: `dangular_fp_di_flutter` and `dangular_temporal_flutter` in `Provide optional fp_di and fp_temporal binding packages above the core suite` (`2026-12-06`).

## [2026-12-12] decision | Align StateMachine with fp_signal and ViewModel with fp_listenable, moving viewModelComponent to dangular

- Context: Keeping pure-Dart `ViewModel` inside `dangular_state_machine` over `fp_signal` separated `ViewModel` from Flutter's `fp_listenable` value listenables, while `dangular_fp_di` carried `viewModelComponent` solely for that sub-library.
- Decision: Keep `dangular_state_machine` purely for `StateMachine` over `fp_signal`, relocate `ViewModel` into `dangular_view_model` over `fp_listenable` (`lib/contract.dart` + `lib/dangular_view_model.dart`), retire `dangular_state_machine/view_model.dart` and `view_model_contract.dart`, keep `stateMachineComponent` in pure-Dart `dangular_fp_di`, and host `viewModelComponent` in `packages/dangular/`.
- Consequences: Symmetric layer separation between pure-Dart domain state machines (`fp_signal`) and Flutter ViewModels (`fp_listenable`), with cleaner cross-package boundaries.
- Supersedes: `dangular_state_machine/lib/view_model.dart` in `Integrate fp_signal/fp_listenable and consolidate ViewModel into dangular_state_machine and Flutter dangular_view_model` (`2026-12-07`).

## [2026-12-12] decision | Add zero-dependency fp_cancel package below dangular_state_machine

- Context: Algebraic cooperative cancellation primitives (`CancelToken`, `CancelReason`, `CancelledException`, `CancelTokenController`, `CancelArrow`) are general pure-Dart concurrency primitives needed outside state machines, while `fp_signal` remains synchronous zero-dep and `fp_di` remains zero-dep.
- Decision: Extract core cancellation into `packages/fp_cancel/` (`specs/cancel/core/`) as a zero-dependency pure-Dart suite package and have `dangular_state_machine` and `dangular` depend on and re-export it.
- Consequences: Domain/HTTP packages consume `fp_cancel` without pulling `fp_signal` or `temporal_prop`, while `dangular_state_machine` retains `CancelGroup` and `fp_signal` bridges cleanly.
