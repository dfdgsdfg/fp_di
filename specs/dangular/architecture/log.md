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
