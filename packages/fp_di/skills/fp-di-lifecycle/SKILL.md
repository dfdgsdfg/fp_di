---
name: fp-di-lifecycle
description: >-
  Manage transactional Scope initialization, rollback, concurrent activation
  and release, child scopes, reactive waiting nodes, disposal holds, and state
  diagnostics in fp_di.
---

# `fp_di` Scope Lifecycle & Concurrency

Apply these invariants when initializing, nesting, observing, or disposing a
`Scope`.

## Transactional Setup & Ordered Release

- **Pre-flight validation**: `Scope.initialize()` rejects missing required keys
  and duplicate publishers before running any `create`.
- **Atomic rollback**: If any `create` fails during `initialize`, all already
  completed effects roll back in reverse dependency order, returning the scope
  to `declared` so the caller can retry safely.
- **Reverse-dependency release**: `Scope.dispose()` deactivates transitive
  dependents before their publishers, ensuring each `dispose` runs while values
  its component read remain alive.
- **Automatic concurrency**: Independent nodes (with no read edge between them)
  activate and release concurrently.

## Child Scopes & Reactive Publishers

- Create nested lifetimes with `parent.child(module: childModule)`.
- **Waiting nodes**: A component whose required key is absent at `initialize`
  waits without error, activates when an ancestor publishes that key, and
  deactivates cleanly if the publisher withdraws.
- **Selective gating (`Under`/`Over`)**: When a chosen selective branch needs an
  absent key, the activation rolls back already-completed prefix steps and parks
  without error in `NodePhase.waiting`, waking only when a missing branch key or
  discriminant read changes; unchosen branch mutations never reload or block
  active nodes.

## Disposal Holds & Cancellation

- Use `holdDisposal()` when external async work borrows scope-owned resources
  and must finish before teardown begins.
- **Delays mutation, never prevents it**: Calling `dispose(ignoreHolds: true)`
  proceeds immediately without waiting for active holds, and a hold never keeps
  the value of a withdrawn publisher alive.
- Wire long-running activation or async work with `Dependency.cancellation()`
  (`fp_cancel` `CancelToken`, composable with `CancelSource`, `CancelScope`,
  and `CancelTask`) so an aborted initialization or mid-flight scope teardown
  exits promptly.
- Pass `cancelControllerFactory` to root `Scope(...)` when integrating a custom
  `CancelController` or custom `onListenerError` handling across episodes and
  `Dependency.lazy()` creations.

## Runtime Observation & Diagnostics

- Inspect runtime snapshots safely without mutating state via `ScopeState`,
  `NodeState`, and `Scope.addListener(...)`.
- Diagnose initialization or wiring errors using `describe()`, `missing()`, and
  `whenActive(...)` rather than ad hoc print debugging.
- Declare reusable safety and liveness contracts via `DiTemporalSpecs` in
  `package:fp_di/temporal.dart` and attach `TemporalScope` /
  `TemporalScope.wrap` from `package:fp_di/testing.dart` inside tests or
  debug roots (zero overhead in release AOT builds).
