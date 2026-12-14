---
type: log
title: "Algebraic Cooperative Cancellation — Decision Log"
description: "Accepted design decisions for fp_cancel."
tags: [cancellation, log]
---

# Algebraic Cooperative Cancellation — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-12] decision | Extract zero-dependency fp_cancel package with extensible CancelReason base

- Context: Hosting the algebraic `CancelToken` lattice, `CancelReason`, `CancelledException`, and 2-generic `CancelArrow` inside `dangular_state_machine` forced non-SM consumers (repositories, HTTP clients, CLI utilities) to pull in `fp_signal` and `temporal_prop`. Meanwhile, `fp_signal` stays strictly zero-dep synchronous `Time -> T`, and `fp_di` keeps its zero-dep pub.dev boundary.
- Decision: Extract core cancellation (`CancelToken`, `CancelTokenAlgebra`, `CancelReason`, `CancelledException`, `CancelTokenController`, `CancelArrow`, `CancelListener`) into a standalone zero-dependency pure-Dart package `packages/fp_cancel/`, change `CancelReason` from `sealed` to `abstract base class` so downstream packages (`dangular_state_machine`) add domain reasons cleanly, and rename callback typedef to `CancelListener` to avoid Flutter `VoidCallback` collisions.
- Consequences: Any Dart package can adopt algebraic cancellation and `CancelArrow` at zero dependency cost, `dangular_state_machine` keeps only SM-specific `CancelGroup` and `fp_signal` bridges (`cancelTokenWhen`, `SignalCancelBridge`, `CancelTokenSignalBridge`), and `fp_di` stays zero-dependency untouched.

## [2026-12-12] decision | Align fp_cancel naming with fp_di and fp_signal using CancelSource, CancelScope, and 1-generic CancelTask<T>

- Context: `CancelTokenController` sounded like an imperative Flutter controller rather than an immutable-token source paired with scoped execution, while 2-generic `CancelArrow<In, Out>` exposed category-theory terminology (`Arrow`, `lift`, `contramap`) that clashed with domain-named 1-generic core types (`Dependency<A>` in `fp_di`, `Signal<T>` in `fp_signal`).
- Decision: Rename `CancelTokenController` to `CancelSource` (matching `fp_di`'s internal `CancellationSource`), add structured `CancelScope` (`run`, `withTimeout`, `child`, `runTask`, modeled after `SignalBatch.run`), and replace `CancelArrow<In, Out>` with 1-generic `CancelTask<T>` (`value`, `of`, `zip2`, `all`, `run`, `map`, `flatMap`, `andThen`, `tap`, `withCancel`, `withScopedCancel`, `withTimeout`, `onCancel`).
- Consequences: Public cancellation APIs follow the uniform `fp_*` domain-noun 1-generic convention (`Dependency<A>`, `Signal<T>`, `CancelTask<T>`), callers default to structured `CancelScope.run` / `CancelScope.withTimeout` without manual `dispose()` leaks, and explicit manual triggers move cleanly under `CancelSource`.

## [2026-12-12] decision | Isolate whenCancelled waiters per Zone in CancelSource and composite CancelTokens

- Context: Sharing a single `Completer<CancelReason>` across callers of `whenCancelled` binds completion microtasks to whichever `Zone` called `whenCancelled` first; if that `Zone` stops draining microtasks (for example, a finished `testWidgets` body or dead background zone), a later caller in a live `Zone` can hang on the same future, as tracked in `fp_di`'s `CancellationSource`.
- Decision: Replace single-completer storage with `Map<Zone, Completer<CancelReason>>? _waiters` keyed by `Zone.current` in both `CancelSource` and `_LatchingCancelToken` (covering `_AnyCancelToken`, `_AllCancelToken`, `_TimeoutCancelToken`, and `_FutureCancelToken`).
- Consequences: Each `Zone` receives an independent future settled in its own microtask queue, preventing dead-`Zone` starvation without breaking zero-allocation lazy attachment (`hasWaiters`).

## [2026-12-12] decision | Make cancellation listener dispatch non-throwing with onListenerError or Zone.current.handleUncaughtError

- Context: Rethrowing the first listener exception from `CancelSource.cancel()` or `_LatchingCancelToken.latch()` threatens teardown and rollback loops (`fp_di` `requestScopeDisposal` / `_beginRelease`, `CancelScope.run` exit cleanup, `CommandStateMachine` group/dispose cancellation) and drops subsequent listener errors.
- Decision: Isolate every cancellation listener in `fp_cancel` without rethrowing from `cancel()`, `latch()`, or late `addListener()`, routing every thrown listener error through optional `CancelErrorHandler? onListenerError` or falling back to `Zone.current.handleUncaughtError`.
- Consequences: `fp_cancel` teardown and propagation never abort mid-loop (aligning with `ChangeNotifier`, `Stream`, `AbortController`, and .NET `CancellationTokenSource`), and hosts (`dangular_state_machine`, future `fp_di` integration) route listener errors centrally to their error reporters.

## [2026-12-14] decision | Expose package:fp_cancel/contract.dart, CancelController, CancelControllerBase, and CancelTokenBase

- Context: External adapters (HTTP clients, custom cancellation controllers, test harnesses, and clean-architecture contract layers) needed a write-side interface symmetric to `CancelToken`, a pure contract entrypoint mirroring `temporal_prop_core/contract.dart`, and a safe way to reuse the Zone-isolated waiter and lazy ref-counted latch machinery of `fp_cancel` without reimplementing `_LatchingCancelToken`.
- Decision: Add `package:fp_cancel/contract.dart` exporting pure read/write contracts (`CancelToken`, `CancelTokenAlgebra`, `CancelController`, `CancelReason`, `CancelledException`, `CancelListener`, `CancelErrorHandler`), introduce `abstract interface class CancelController implements CancelToken`, extract reusable `abstract base class CancelControllerBase` (with `CancelSource extends CancelControllerBase`) and `abstract base class CancelTokenBase` (backed by a private latching core so factory tokens remain non-downcastable), and add `CancelScope.withController`.
- Consequences: Callers can inject custom `CancelController` instances into `CancelScope.withController` or build lazy zero-leak `CancelTokenBase` adapters with atomic `0 -> 1` rollback while keeping concrete runtime types isolated from pure `contract.dart` layers.

## [2026-12-14] decision | Integrate published fp_cancel directly into fp_di and retire dangular_fp_di's cancel bridge

- Context: After `fp_cancel` `0.1.0` isolated `whenCancelled` per `Zone`, lazily allocated `_listeners` / `_token`, and shielded synchronous listener dispatch, `fp_di`'s internal `CancellationToken` / `CancellationController` duplicated `CancelToken` / `CancelSource` and forced `dangular_fp_di` to add a 1-microtask `whenCanceled` bridge (`cancel_token_bridge.dart`).
- Decision: Depend on `fp_cancel: ^0.1.0` from `fp_di`, re-export `package:fp_cancel/fp_cancel.dart`, change `Dependency.cancellation()` to return `Dependency<CancelToken>`, replace `CancellationToken` and `CancellationController` with `CancelToken` (`CancelToken.never`) and `CancelSource`, map `fp_di` internal runtime reasons to `DisposedCancelReason` / `ExternalCancelReason`, and remove `dangular_fp_di`'s `cancel_token_bridge.dart`.
- Consequences: All `fp_*` and `dangular_*` libraries share one algebraic `CancelToken` without bridge delay, `Dependency.lazy()` detaches child `CancelSource` links via `dispose()`, and `fp_di` depends only on zero-dependency pure-Dart `fp_cancel`.
