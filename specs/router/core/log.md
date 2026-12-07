---
type: log
title: "Router — Decision Log"
description: "Accepted design decisions for dangular_router."
tags: [router, log]
---

# Router — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Consolidate route spec and factory into a single RouteDefinition value

- Context: Splitting every route across separate Spec VO, Factory class, path constant, and DI registry list created repetitive boilerplate and silent registration omissions.
- Decision: Represent each route declaration as one `RouteDefinition(pattern:, name:, builder:)` value registered into `RouteParser`.
- Consequences: Eliminates multi-file boilerplate per route while keeping `Parse -> Resolve -> Apply` and `fp_path` type safety intact.

## [2026-12-06] decision | Keep SystemBackHandleable generic and forbid overlay imports in dangular_router

- Context: Modal overlays need to intercept Android system back before the page router pops, yet importing overlay types into the router creates a circular dependency.
- Decision: Expose a generic `Future<bool> Function()? onSystemBack` slot via `SystemBackHandleable` on `RouterStateMachine` and let `dangular_overlay`'s mediator install and clear its handler at lifecycle boundaries.
- Consequences: `dangular_router` stays completely standalone and testable without `dangular_overlay`.

## [2026-12-06] decision | Keep RouterEvent and RouterStateMachine open for external extension

- Context: `RouterStateMachine` accepts `extraCommands` for custom application navigation events, but declaring `RouterEvent` as `sealed` prevented external packages from defining top-level custom `RouterEvent` subclasses, and `base class RouterStateMachine` forced modifier propagation.
- Decision: Declare `RouterEvent` as an open `abstract class` and `RouterStateMachine` as an open `class`.
- Consequences: Applications can define first-class custom `RouterEvent` types handled via `extraCommands` and subclass `RouterStateMachine` without modifier friction.
