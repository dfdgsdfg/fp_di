---
type: log
title: "fp_di Binding — Decision Log"
description: "Accepted design decisions for dangular_fp_di and dangular_fp_di_flutter."
tags: [fp-di, binding, log]
---

# fp_di Binding — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Isolate fp_di integration into pure-Dart and Flutter binding packages

- Context: Core `dangular` packages must remain container-agnostic, while `fp_di` users need ergonomic cancellation bridging, `init()`/`dispose()` lifecycle wiring, `ScopeProvider` to `ViewModelScope` integration, and safe session teardown ordering.
- Decision: Add `dangular_fp_di` (pure Dart) and `dangular_fp_di_flutter` (Flutter) as optional binding packages above the core suite, using workspace `dependency_overrides` for sibling local development while keeping package `pubspec.yaml` constraints publish-ready.
- Consequences: Core six packages stay completely free of `fp_di`; `fp_di` users get zero-boilerplate lifecycle safety and `DisposedScopeError`-free session swaps.

## [2026-12-11] decision | Fold dangular_fp_di_flutter into the dangular umbrella package

- Context: Having separate `dangular_fp_di_flutter` and `dangular_temporal_flutter` packages fragmented Flutter app imports across multiple binding packages.
- Decision: Move `DiViewModelScope`, `SessionRouterController`, and `FpDiSessionRouterController` into `packages/dangular/` and retire `packages/dangular_fp_di_flutter/`, while keeping pure-Dart `dangular_fp_di` separate.
- Consequences: Flutter callers import `package:dangular/dangular.dart` for DI, routing, overlays, ViewModels, and temporal scopes in one place, while core packages remain `fp_di`-free.
- Supersedes: `dangular_fp_di_flutter` in `Isolate fp_di integration into pure-Dart and Flutter binding packages` (`2026-12-06`).

## [2026-12-12] decision | Move viewModelComponent from pure-Dart dangular_fp_di into Flutter dangular umbrella

- Context: Relocating `ViewModel` into Flutter `dangular_view_model` left pure-Dart `dangular_fp_di` without `ViewModel` types.
- Decision: Keep `withStateMachineLifecycle` and `stateMachineComponent` in pure-Dart `dangular_fp_di` and move `viewModelComponent` into `packages/dangular/`.
- Consequences: `dangular_fp_di` remains pure Dart with zero Flutter dependency, while `package:dangular/dangular.dart` continues exporting `viewModelComponent`.

## [2026-12-12] decision | Simplify cancelTokenFromFpDi onto algebraic CancelToken.fromFuture

- Context: `dangular_state_machine` introduced an algebraic `CancelToken` lattice with `CancelToken.fromFuture` and `ExternalCancelReason`.
- Decision: Implement `cancelTokenFromFpDi` directly with `CancelToken.cancelled` and `CancelToken.fromFuture(..., reason: ExternalCancelReason(...))` while retaining `FpDiCancelTokenAdapter` for explicit early `dispose()` detach.
- Consequences: `cancelTokenFromFpDi` allocates zero `CancelTokenController` wrapper for standard DI wiring and exposes `ExternalCancelReason` uniformly.

## [2026-12-14] decision | Retire cancel_token_bridge after fp_di adopts fp_cancel directly

- Context: `fp_di` adopted `fp_cancel: ^0.1.0` directly so `Dependency.cancellation()` now yields `CancelToken` natively without an adapter layer.
- Decision: Remove `packages/dangular_fp_di/lib/src/cancel_token_bridge.dart` and `cancel_token_bridge_test.dart`, and wire `CommandStateMachine(parentCancelToken:)` directly with `Dependency.cancellation()`.
- Consequences: `dangular_fp_di` drops redundant bridge wrappers and 1-microtask forwarding delay while preserving pure-Dart `StateMachine` lifecycle and `ScopeKeyStateSource` helpers.
- Supersedes: `Simplify cancelTokenFromFpDi onto algebraic CancelToken.fromFuture` (`2026-12-12`).
