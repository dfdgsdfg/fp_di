---
type: requirement
title: "Algebraic Cooperative Cancellation — Requirements"
description: "Requirements for the zero-dependency pure-Dart cancellation package (fp_cancel) providing CancelToken, extensible CancelReason, CancelledException, CancelSource, CancelScope, and 1-generic CancelTask<T>."
tags: [cancellation, concurrency, async, fp_cancel]
id_prefix: "FP-CNL"
---

# Algebraic Cooperative Cancellation — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

Coupling cooperative cancellation to a state-machine or DI runtime prevents
repositories, HTTP clients, and CLI tools from composing deadlines and external
abort signals without heavy dependencies. Manual callback controllers also force
boilerplate cleanup and lack structured lifecycle scopes.

Applications need a zero-dependency pure-Dart cancellation library that pairs a
bounded distributive `CancelToken` lattice (`never`, `cancelled`, `any`/`|`,
`all`/`&`, `timeout`, `fromFuture`) with `CancelSource`, structured
`CancelScope`, extensible `CancelReason`, `CancelledException`, and 1-generic
`CancelTask<T>` matching `Dependency<A>` and `Signal<T>`.

## Scope

- Bounded distributive `CancelToken` lattice (`never` bottom identity,
  `cancelled` top absorber, `|`/`any` first-wins join, `&`/`all` meet) with
  single-survivor identity preservation and lazy auto-detaching upstream
  subscriptions.
- Lazy `CancelToken.timeout(Duration)` (arms timers only while observed and
  cancels timers when observers detach) and `CancelToken.fromFuture(Future)`.
- Extensible `abstract base class CancelReason` with built-in value-equality
  causes (`DisposedCancelReason`, `TimedOutCancelReason`,
  `ExternalCancelReason`, `CombinedCancelReason`), plus `CancelledException` and
  `CancelTokenAlgebra.throwIfCancelled`.
- Contract barrel (`package:fp_cancel/contract.dart`), write contract
  `CancelController`, reusable `CancelControllerBase`, lazy token
  `CancelTokenBase`, and `CancelScope.withController`.
- Mutable trigger `CancelSource` (`extends CancelControllerBase`) with optional
  parent link, read-only `.token`, idempotent `cancel([CancelReason?])`,
  mutation-safe error-isolated listener dispatch, `whenCancelled`, and
  `dispose()`.
- Structured `CancelScope` (`CancelScope.run`, `CancelScope.withController`,
  `CancelScope.withTimeout`, `scope.child`, `scope.runTask`) that detaches
  parent and timeout links and cancels the scope token automatically upon exit.
- Pure 1-generic `CancelTask<T>` (`value`, `of`, `zip2`, `all`, `run`, `map`,
  `flatMap`, `andThen`, `tap`, `withCancel`, `withScopedCancel`, `withTimeout`,
  `onCancel`) with synchronous fast paths and sibling failure cancellation.

## Out of Scope

- State-machine command registration groups (`CancelGroup`, owned by
  [state machine requirements](../../state_machine/core/requirements.md)).
- Reactive signal bridges (`asSignal`, `cancelTokenWhen`, owned by
  [state machine requirements](../../state_machine/core/requirements.md)) and
  Flutter UI bindings.
- Dependency injection containers (`fp_di`) or `rxdart`.

## User Stories

- <a id="r-us-fp-cnl-001"></a>**R-US-FP-CNL-001** — As a Dart developer, I want a zero-dependency algebraic `CancelToken` lattice with lazy auto-detaching combinators, `CancelSource`, and structured `CancelScope`, so that parent abort signals, deadlines, and scoped operations clean up deterministically without manual `dispose()` leaks.
- <a id="r-us-fp-cnl-002"></a>**R-US-FP-CNL-002** — As an async workflow author, I want a 1-generic `CancelTask<T>` matching `Dependency<A>` and `Signal<T>`, so that sequential and concurrent tasks short-circuit cleanly on cancellation or timeout without unhandled sibling errors.

## Use Cases

- <a id="r-uc-fp-cnl-001"></a>**R-UC-FP-CNL-001** — Compose `CancelToken` lattice combinators and lazy leaves
  - Actor: caller or async library
  - Trigger: combining tokens with `|`, `&`, `any`, `all`, `timeout`, or `fromFuture`
  - Preconditions: none
  - Main flow: `CancelToken.any` and `CancelToken.all` **MUST** preserve bounded distributive lattice identities (`never` bottom and `cancelled` top, preserving `identical` references for single surviving compound tokens), deduplicate repeated branches, preserve first-wins reasons on join, and produce `CombinedCancelReason` on meet. Composite nodes **MUST** subscribe upstream lazily only while observed and release all upstream handles and timers when cancelled or detached to zero listeners.
  - Alternative flows: Polling `isCancelled` or `reason` with zero listeners **MUST** reflect upstream cancellation and settle `TimedOutCancelReason` immediately for non-positive durations. `whenCancelled` **MUST** isolate pending `Completer<CancelReason>` waiters per `Zone.current` so a dead `Zone` waiter never stalls another live `Zone` once `cancel()` or `latch()` triggers. `CancelToken.timeout` intentionally binds its lazy `Timer` to the first observing `Zone` (preserving `FakeAsync` compatibility), and `CancelToken.fromFuture` binds its `trigger` continuation to the construction `Zone`.
  - Postcondition: Derived `CancelToken` expressions require zero manual disposal and leave zero dangling timers.

- <a id="r-uc-fp-cnl-002"></a>**R-UC-FP-CNL-002** — Manage `CancelSource` triggers and structured `CancelScope` lifecycles
  - Actor: resource owner or async operation
  - Trigger: using `CancelSource`, `CancelScope.run`, `CancelScope.withTimeout`, `scope.child`, or `scope.runTask`
  - Preconditions: valid optional parent token or timeout duration
  - Main flow: `CancelSource.cancel` **MUST** be idempotent, retain the first `CancelReason`, detach from any parent token, record cancellation before invoking listeners, snapshot listeners for mutation safety, isolate every throwing listener without rethrowing into `cancel()`, `latch()`, or `CancelScope` exit (routing all listener errors to `onListenerError` when supplied or `Zone.current.handleUncaughtError` otherwise), and complete `whenCancelled` across per-`Zone` waiters (`Map<Zone, Completer<CancelReason>>`) so a dead `Zone` never stalls a live `Zone`. `CancelSource.dispose()` **MUST** detach parent links without cancelling its token. `CancelScope.run` and `CancelScope.withTimeout` **MUST** preserve synchronous fast paths, propagate parent cancellation and optional deadlines, detach internal links and timers before cancelling on scope exit with `DisposedCancelReason` (or custom `exitReason`), and cancel the scope even when the action throws.
  - Alternative flows: Attaching `addListener` after cancellation **MUST** invoke the callback immediately synchronously. `throwIfCancelled()` **MUST** throw `CancelledException(reason!)` synchronously once cancelled.
  - Postcondition: Exit from any `CancelScope` leaves zero dangling timers or active child tokens.

- <a id="r-uc-fp-cnl-003"></a>**R-UC-FP-CNL-003** — Compose synchronous and concurrent `CancelTask<T>` pipelines
  - Actor: domain service or command executor
  - Trigger: running a composed `CancelTask<T>` against a `CancelToken`
  - Preconditions: optional `CancelToken` (defaults to `CancelToken.never`)
  - Main flow: Synchronous steps **MUST** remain synchronous without `Future` boxing. Sequential boundaries (`map`, `flatMap`, `andThen`, `tap`) **MUST** fail fast with `CancelledException` once cancelled. `withCancel`, `withScopedCancel`, and `withTimeout` **MUST** race pending async futures against the narrowed token and detach timers on completion. `onCancel` **MUST** recover only when the outer `cancelToken.isCancelled` is `false`.
  - Alternative flows: `CancelTask.zip2` and `CancelTask.all` **MUST** cancel sibling branches synchronously on first failure when `cancelSiblingOnError` is true without leaking unhandled async errors.
  - Postcondition: Tasks abort promptly upon local timeout or outer cancellation with clean resource settlement.

- <a id="r-uc-fp-cnl-004"></a>**R-UC-FP-CNL-004** — Implement custom cancellation controllers and lazy tokens via exposed contracts
  - Actor: library author or test writer
  - Trigger: importing `package:fp_cancel/contract.dart` or extending `CancelControllerBase` or `CancelTokenBase`, or calling `CancelScope.withController`
  - Preconditions: valid optional parent token or `onListenerError` handler
  - Main flow: `package:fp_cancel/contract.dart` **MUST** expose the pure contracts (`CancelToken`, `CancelTokenAlgebra`, `CancelController`, `CancelReason`, `CancelledException`, `CancelListener`, `CancelErrorHandler`) without concrete runtime implementation classes. Custom subclasses of `CancelControllerBase` **MUST** preserve read-only `.token`, isolate `onCancel` exceptions through `onListenerError`, and invoke `onDispose` at most once after parent detachment. Custom subclasses of `CancelTokenBase` **MUST** fire `onAttach` once on the `0 -> 1` observer transition, fire `onDetach(terminal: false)` on reversible `1 -> 0` detach, fire `onDetach(terminal: true)` once when attached work settles via `completeCancel`, and preserve per-`Zone` `whenCancelled` isolation. `CancelScope.withController` **MUST** execute synchronous fast paths without boxing and call `dispose()` before `cancel(exitReason)` on scope exit.
  - Alternative flows: When `onAttach` throws on the `0 -> 1` observer transition, `CancelTokenBase` **MUST** roll back the failed listener or waiter registration atomically and leave `hasObservers` `false`. Lattice factory tokens **MUST NOT** expose `CancelTokenBase` for downcasting.
  - Postcondition: Custom controllers and external abort adapters interoperate seamlessly with `|`, `&`, `CancelScope`, and `CancelTask<T>`.

## Verification

- <a id="v-t-fp-cnl-001"></a>**V-T-FP-CNL-001** `[test]` Given `CancelToken.never`, `CancelToken.cancelled`, `|`/`any`, `&`/`all`, `timeout`, and `fromFuture`, when evaluated, polled, detached early, and triggered across diamond graphs, then lattice identities, single-survivor identity preservation, diamond deduplication, lazy timer cancellation, and future error capture hold cleanly. Covers: R-US-FP-CNL-001, R-UC-FP-CNL-001.
- <a id="v-t-fp-cnl-002"></a>**V-T-FP-CNL-002** `[test]` Given parent and child `CancelSource` instances, `CancelScope.run`, `CancelScope.withTimeout`, `scope.child`, dead-`Zone` `whenCancelled` waiters on `CancelSource` and composite `CancelToken`s, reentrant mutations, throwing listeners (with and without `onListenerError`), and `throwIfCancelled()`, when scopes exit normally or by error, parents cancel, children detach, or timeouts fire, then notifications fire synchronously once, `cancel()`/`latch()` never rethrow while routing every listener error to `onListenerError` or `Zone.current.handleUncaughtError`, sibling listeners run despite exceptions, detached sources stay active, exited scopes cancel with exact exit reason without dangling timers, `whenCancelled` completes in live zones even after a dead-`Zone` wait, and `CancelledException` carries the exact reason. Covers: R-US-FP-CNL-001, R-UC-FP-CNL-001, R-UC-FP-CNL-002.
- <a id="v-t-fp-cnl-003"></a>**V-T-FP-CNL-003** `[test]` Given `CancelTask<T>` compositions (`value`, `of`, `map`, `flatMap`, `andThen`, `tap`, `zip2`, `all`, `withCancel`, `withScopedCancel`, `withTimeout`, `onCancel`), when executed synchronously, cancelled mid-flight, timed out locally, or failing in `zip2` or `all`, then synchronous flows unbox cleanly, outer cancels bypass `onCancel`, local timeouts recover or propagate cleanly, and `zip2`/`all` cancel siblings with zero unhandled errors. Covers: R-US-FP-CNL-002, R-UC-FP-CNL-003.
- <a id="v-t-fp-cnl-004"></a>**V-T-FP-CNL-004** `[test]` Given generated lattice expressions, fast-path error configurations, and `CancelTask<T>` chains, when `forAll` and `forAllAsync` evaluate cancellation steps and error routing, then bounded distributive lattice laws hold, polling matches listener semantics, all listener errors reach `onListenerError`, and functor/monad laws hold. Covers: R-US-FP-CNL-001, R-US-FP-CNL-002, R-UC-FP-CNL-001, R-UC-FP-CNL-003.
- <a id="v-t-fp-cnl-005"></a>**V-T-FP-CNL-005** `[test]` Given a live temporal harness and a finite-state model, when `temporalPropertyTest` interleaves async scopes and `ModelChecker` explores all reachable states, then cancellation stays monotonic with immutable first reasons, detached children survive parent cancellation, zero-observer lattices release upstream handles, weak-fair scopes cancel on exit, and an injected leak triggers a counterexample. Covers: R-US-FP-CNL-001, R-UC-FP-CNL-001, R-UC-FP-CNL-002.
- <a id="v-t-fp-cnl-006"></a>**V-T-FP-CNL-006** `[test]` Given `package:fp_cancel/contract.dart`, custom `CancelController` implementations, `CancelControllerBase` subclasses, `CancelTokenBase` subclasses, and `CancelScope.withController`, when scopes exit, `onCancel` throws, `onAttach` throws or completes synchronously, observers attach and detach, `pollReason` inspects external state, or `completeCancel` settles waiters across zones, then hooks preserve exact `0 -> 1` and `1 -> 0` ref-count invariants with atomic rollback, read-only tokens prevent downcasting, and custom controllers work across all lattice and task combinators. Covers: R-US-FP-CNL-001, R-US-FP-CNL-002, R-UC-FP-CNL-004.
- <a id="v-l-fp-cnl-001"></a>**V-L-FP-CNL-001** `[lint]` Given `packages/fp_cancel`, when boundary checks and `dart analyze` run, then `fp_cancel` declares zero runtime dependencies, imports no Flutter library, and passes analysis cleanly. Covers: R-US-FP-CNL-001.
