---
type: spec
title: "Algebraic Cooperative Cancellation — Spec"
description: "Architecture and contracts for the zero-dependency pure-Dart fp_cancel package: CancelToken bounded distributive lattice, extensible CancelReason, CancelSource, CancelScope, and 1-generic CancelTask<T>."
tags: [cancellation, concurrency, async, fp_cancel]
---

# Algebraic Cooperative Cancellation — Spec

[Requirements](requirements.md) · [Decisions](log.md) · [Known gaps](gap.md)

## Overview

`fp_cancel` is a zero-dependency pure-Dart library implementing cooperative
cancellation as a bounded distributive lattice (`CancelToken`) paired with an
extensible `CancelReason` cause hierarchy, `CancelSource`, structured
`CancelScope`, `CancelledException`, and 1-generic `CancelTask<T>` combinators.

This design fulfills [the cancellation requirements](requirements.md) and records
durable choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **pure-Dart isolate (`packages/fp_cancel/`)**.
Runtime code imports only `dart:async` and `dart:collection`.

```mermaid
flowchart LR
  subgraph fpcnl[fp_cancel - Zero-Dep Pure Dart]
    token[CancelToken Lattice + CancelReason + CancelledException]
    source[CancelSource]
    scope[CancelScope]
    task[CancelTask 1-Generic Task]
    source --> token
    scope --> source
    scope --> task
    task --> token
    task --> source
  end
  caller[Repositories, HTTP Adapters, State Machines] -->|imports fp_cancel.dart or contract.dart| fpcnl
```

## Building Blocks

### 0. Contract Barrel (`lib/contract.dart`)

- Exports pure interfaces, reasons, and errors without exposing concrete
  controllers or token base classes: `CancelListener`, `CancelErrorHandler`,
  `CancelReason` (with `DisposedCancelReason`, `TimedOutCancelReason`,
  `ExternalCancelReason`, `CombinedCancelReason`), `CancelledException`,
  `CancelToken`, `CancelTokenAlgebra`, and `CancelController`.
- Pure contract libraries across downstream packages **MAY** import
  `package:fp_cancel/contract.dart` or `package:fp_cancel/fp_cancel.dart`.

### 1. Lattice, Reasons, Checkpoints & Extensible Tokens (`lib/src/cancel_token.dart`)

- `typedef CancelListener = void Function();`
- `typedef CancelErrorHandler = void Function(Object error, StackTrace stackTrace);`
- `abstract base class CancelReason`: extensible value base with `const`
  factories (`disposed`, `timedOut`, `external`, `combined`) and value-equality
  classes (`DisposedCancelReason`, `TimedOutCancelReason`,
  `ExternalCancelReason`, `CombinedCancelReason`). Downstream packages **MAY**
  subclass `CancelReason` with domain causes (such as `SupersededCancelReason`
  in `dangular_state_machine`).
- `final class CancelledException implements Exception`: carries
  `final CancelReason reason`.
- `abstract interface class CancelToken`:
  - `bool get isCancelled;`
  - `CancelReason? get reason;`
  - `Future<CancelReason> get whenCancelled;` (per-`Zone` waiter isolation via `Map<Zone, Completer<CancelReason>>` once `cancel()` or `latch()` triggers, so a dead `Zone` never stalls a live `Zone` after settlement)
  - `CancelListener addListener(CancelListener onCancel);`
  - Static lattice constructors: `CancelToken.never` (bottom),
    `CancelToken.cancelled([CancelReason? reason, CancelErrorHandler? onListenerError])` (top),
    `CancelToken.any(Iterable<CancelToken>, {CancelErrorHandler? onListenerError})` (join),
    `CancelToken.all(Iterable<CancelToken>, {CancelErrorHandler? onListenerError})` (meet),
    `CancelToken.timeout(Duration, {CancelErrorHandler? onListenerError})` (lazy timer bound to the first observing `Zone` for `FakeAsync` compatibility), and
    `CancelToken.fromFuture(Future<void>, {CancelReason? reason, CancelErrorHandler? onListenerError})` (binds its `trigger` continuation to the construction `Zone`). When a join or meet simplifies to one non-cancelled survivor, `any` and `all` return the identical token instance if `onListenerError` is omitted, or wrap it to route listener errors when `onListenerError` is supplied.
- `extension CancelTokenAlgebra on CancelToken`: `operator |`, `operator &`,
  and `void throwIfCancelled()`.
- `abstract base class CancelTokenBase implements CancelToken` (exported from `lib/fp_cancel.dart`, hidden from `lib/contract.dart`):
  - `CancelTokenBase({CancelErrorHandler? onListenerError})`
  - `CancelToken get token` (read-only view delegating to the private latching core so callers cannot downcast to `CancelTokenBase`)
  - `bool get hasListeners`, `bool get hasWaiters`, `bool get hasObservers`
  - Overridable hooks: `CancelReason? pollReason()`, `void onAttach()` (invoked on `0 -> 1` observer transition with atomic rollback if it throws), and `void onDetach({required bool terminal})` (`terminal: false` on reversible `1 -> 0` detach; `terminal: true` once on `completeCancel` if attached).
  - Protected trigger: `void completeCancel(CancelReason reason)`.
  - Factory tokens (`CancelToken.any`, `CancelToken.all`, `CancelToken.timeout`, `CancelToken.fromFuture`) wrap private latching nodes directly and **MUST NOT** inherit `CancelTokenBase`.

### 2. Mutable Cancellation Controllers (`lib/src/cancel_controller.dart`, `lib/src/cancel_source.dart`)

- `abstract interface class CancelController implements CancelToken` (exported from `lib/contract.dart` and `lib/fp_cancel.dart`):
  - `CancelToken get token`
  - `void cancel([CancelReason? reason])`
  - `void dispose()`
- `abstract base class CancelControllerBase implements CancelController` (exported from `lib/fp_cancel.dart`):
  - `CancelControllerBase({CancelToken? parent, CancelErrorHandler? onListenerError})`
  - `CancelToken get token` (read-only view hiding mutation methods)
  - `Future<CancelReason> get whenCancelled` (isolated per `Zone.current` via `Map<Zone, Completer<CancelReason>>`)
  - `void cancel([CancelReason? reason])` (records first reason, detaches parent, invokes error-isolated `onCancel(reason)`, settles per-`Zone` waiters, and dispatches listeners)
  - `void dispose()` (detaches parent subscription without cancelling, then invokes `onDispose()` once)
  - Overridable hooks: `void onCancel(CancelReason reason)` and `void onDispose()`
- `final class CancelSource extends CancelControllerBase`:
  - `CancelSource({super.parent, super.onListenerError})`

### 3. Structured Lifecycle Scope (`lib/src/cancel_scope.dart`)

- `final class CancelScope`:
  - `CancelToken get token`, `bool get isCancelled`, `CancelReason? get reason`
  - `Future<CancelReason> get whenCancelled` (isolated per `Zone.current` via `Map<Zone, Completer<CancelReason>>`)
  - `void cancel([CancelReason? reason])`
  - `FutureOr<R> runTask<R>(CancelTask<R> task)`
  - `FutureOr<R> child<R>(FutureOr<R> Function(CancelScope scope) action, {Duration? timeout, CancelReason? exitReason, CancelErrorHandler? onListenerError})`
  - `static FutureOr<T> run<T>(FutureOr<T> Function(CancelScope scope) action, {CancelToken? parent, Duration? timeout, CancelReason? exitReason, CancelErrorHandler? onListenerError})`
  - `static FutureOr<T> withController<T>(CancelController controller, FutureOr<T> Function(CancelScope scope) action, {CancelReason? exitReason})`
  - `static FutureOr<T> withTimeout<T>(Duration duration, FutureOr<T> Function(CancelToken token) action, {CancelToken? parent, CancelErrorHandler? onListenerError})`

### 4. Structured Concurrency Task (`lib/src/cancel_task.dart`)

- `typedef CancelTaskFn<T> = FutureOr<T> Function(CancelToken cancelToken);`
- `final class CancelTask<T>`:
  - Static factories: `value`, `of`, `zip2(first, second, {bool cancelSiblingOnError = true})`, `all(tasks, {bool cancelSiblingOnError = true})`.
  - Combinators: `run([CancelToken? cancelToken])`, `map`, `flatMap`, `andThen`,
    `tap`, `withCancel`, `withScopedCancel`, `withTimeout`, `onCancel`.

## Algebraic Laws

Define two equivalence relations on `CancelToken`:

- **Boolean trace equivalence (`≡_bool`)**: `a ≡_bool b` holds when `a.isCancelled == b.isCancelled` across all cancellation histories, including synchronous and asynchronous notifications.
- **Reason equivalence (`≡_reason`)**: `a ≡_reason b` holds when `a ≡_bool b` and `a.reason == b.reason` across all histories.

### Bounded Distributive Lattice (`CancelToken` under `≡_bool`)

With join `a | b = CancelToken.any([a, b])`, meet `a & b = CancelToken.all([a, b])`, bottom `CancelToken.never`, and top `CancelToken.cancelled(...)`:

| Law | Equivalence (`≡_bool`) | Scope & Preconditions |
|---|---|---|
| **Associativity** | `(a \| b) \| c ≡_bool a \| (b \| c)`, `(a & b) & c ≡_bool a & (b & c)` | Holds unconditionally under `≡_bool` |
| **Commutativity** | `a \| b ≡_bool b \| a`, `a & b ≡_bool b & a` | Holds under `≡_bool`; see non-law below for `CancelReason` |
| **Idempotence** | `a \| a ≡_bool a`, `a & a ≡_bool a` | Holds unconditionally under `≡_bool` |
| **Absorption** | `a \| (a & b) ≡_bool a`, `a & (a \| b) ≡_bool a` | Holds unconditionally under `≡_bool` |
| **Identity** | `a \| CancelToken.never ≡_bool a`, `a & CancelToken.cancelled() ≡_bool a` | Preserves exact object identity when `onListenerError` is omitted |
| **Annihilation** | `a \| CancelToken.cancelled() ≡_bool CancelToken.cancelled()`, `a & CancelToken.never ≡_bool CancelToken.never` | Holds unconditionally under `≡_bool` |
| **Distributivity** | `a & (b \| c) ≡_bool (a & b) \| (a & c)`, `a \| (b & c) ≡_bool (a \| b) & (a \| c)` | Holds unconditionally under `≡_bool` |
| **Monotonicity** | `isCancelled` transitions `false -> true` at most once | Irreversible latch; `CancelReason` freezes at the first cancellation |
| **Normalization** | `CancelToken.cancelled(r)` **MUST** compose identically to an already-cancelled `CancelSource` token under `CancelToken.all` | Recorded divergence: [`G-FP-CNL-001`](gap.md#g-fp-cnl-001) |

**Explicit non-laws on `CancelReason`:** Join (`|`) is non-commutative under `≡_reason`: when inputs are pre-cancelled, `|` keeps the first cancelled input reason left-to-right; when inputs cancel dynamically, the temporally first cancellation wins. Meet (`&`) produces an ordered `CombinedCancelReason(List<CancelReason>)` and is also non-commutative under `≡_reason`.

### `CancelTask<T>` Algebra

For pure token-respecting computations returning values or throwing domain errors:

| Law | Statement | Conditions & Non-Laws |
|---|---|---|
| **Functor** | `t.map((x) => x) ≡ t`, `t.map(f).map(g) ≡ t.map((x) => g(f(x)))` | Pure `f`, `g`; cancellation checkpoints skip transforms when cancelled |
| **Monad (Left identity & Associativity)** | `CancelTask.value(a).flatMap(f) ≡ f(a)`, `m.flatMap(f).flatMap(g) ≡ m.flatMap((x) => f(x).flatMap(g))` | Both sides evaluate against the same `CancelToken` checkpoints |
| **Monad (Right identity non-law)** | `m.flatMap(CancelTask.value) ≡ m` | Fails if cancellation occurs during an async `m` that resolves without checking `cancelToken`, because `CancelTask.value` runs `throwIfCancelled()` |
| **Reader narrowing** | `t.withCancel(c1).withCancel(c2) ≡ t.withCancel(c1 \| c2)`, `t.withCancel(CancelToken.never) ≡ t` | Under `≡_bool`; `CancelReason` follows the winning token |
| **Scoped recovery (`onCancel`)** | `t.onCancel(r)` catches `CancelledException` only when `!outerToken.isCancelled` | Outer cancellation acts as an absorbing zero for `onCancel` |
| **Concurrent applicative (`zip2` / `all`)** | Joins branches under `outer \| siblingCancel` when `cancelSiblingOnError` is `true` | First failing branch cancels siblings synchronously without cancelling `outer` |

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-fp-cnl-001"></a>V-T-FP-CNL-001 — `[test]` Bounded distributive lattice and lazy leaves

- **Layer:** unit (Dart VM)
- **Target:** `CancelToken`, `CancelTokenAlgebra`, `CancelReason`
- **Files:** `packages/fp_cancel/test/fp_cancel_test.dart`
- **Fakes / Fixtures:** `CancelSource`, `Completer<void>`, multi-minute lazy timers
- **Pass:** lattice identities preserve compound object references; diamond graphs fire once; lazy timeouts cancel internal timers on parent cancel or listener detach; `fromFuture` captures values and errors.
- **Evidence:** present.

#### <a id="v-t-fp-cnl-002"></a>V-T-FP-CNL-002 — `[test]` `CancelSource` propagation and `CancelScope` lifecycle

- **Layer:** unit (Dart VM)
- **Target:** `CancelSource`, `CancelScope`, `CancelledException`, `CancelTokenAlgebra.throwIfCancelled`
- **Files:** `packages/fp_cancel/test/fp_cancel_test.dart`
- **Fakes / Fixtures:** parent/child `CancelSource` instances, `CancelScope.run`, `CancelScope.withTimeout`, throwing listeners, and manual dead-`Zone` harnesses
- **Pass:** parent cancellation propagates synchronously with exact reason; detached sources stay active; throwing listeners do not skip siblings and route every error to `onListenerError` (or `Zone.current.handleUncaughtError`) without rethrowing; exiting `CancelScope.run` detaches timers and cancels `scope.token` even on error; `CancelScope.withTimeout` preserves sync fast paths and rejects expired async actions cleanly; `whenCancelled` waited inside a dead `Zone` never blocks `whenCancelled` completion in a live `Zone` for `CancelSource` or composite `CancelToken`s.
- **Evidence:** present.

#### <a id="v-t-fp-cnl-003"></a>V-T-FP-CNL-003 — `[test]` `CancelTask<T>` fast path, sibling cancel, and recovery

- **Layer:** unit (Dart VM)
- **Target:** `CancelTask`
- **Files:** `packages/fp_cancel/test/fp_cancel_test.dart`
- **Fakes / Fixtures:** sync tasks, timeout gates, failing/hanging concurrent branches
- **Pass:** sync chains execute without `Future` allocation; outer cancel short-circuits stages and bypasses `onCancel`; local timeouts recover via `onCancel`; `zip2` and `all` cancel siblings synchronously on error with zero unhandled zone errors.
- **Evidence:** present.

#### <a id="v-t-fp-cnl-004"></a>V-T-FP-CNL-004 — `[test]` Algebraic lattice and combinator PBT

- **Layer:** property (Dart VM)
- **Target:** `CancelToken`, `CancelTokenAlgebra`, `CancelScope`, `CancelTask`
- **Files:** `packages/fp_cancel/test/fp_cancel_pbt_test.dart`
- **Fakes / Fixtures:** generated lattice ASTs, permutations, error shapes, and `temporal_prop` `forAll` / `forAllAsync` runners
- **Pass:** generated lattice expressions match Boolean reference semantics with zero-listener polling and exactly-once delivery; bounded distributive lattice laws hold; `onListenerError` isolates exceptions across all fast paths and combinators; `CancelTask<T>` preserves functor, monad, and recovery laws.
- **Evidence:** present.

#### <a id="v-t-fp-cnl-005"></a>V-T-FP-CNL-005 — `[test]` Temporal monitor PBT and explicit-state model checking

- **Layer:** property + model-check (Dart VM)
- **Target:** `CancelSource`, `CancelScope`, `CancelToken`
- **Files:** `packages/fp_cancel/test/fp_cancel_temporal_test.dart`
- **Fakes / Fixtures:** `TemporalMonitor`, `AsyncFuzzController`, `TemporalModel`, `ModelChecker`
- **Pass:** stateful temporal PBT satisfies monotonicity, first-reason immutability, parent propagation, error isolation, and scope/future liveness under async interleaving; explicit-state `ModelChecker` proves zero-handle-leak invariants, weak-fair scope liveness, reachability witnesses, and catches an injected detach leak.
- **Evidence:** present.

#### <a id="v-t-fp-cnl-006"></a>V-T-FP-CNL-006 — `[test]` Extensible contracts and custom controllers or lazy tokens

- **Layer:** unit + property (Dart VM)
- **Target:** `contract.dart`, `CancelController`, `CancelControllerBase`, `CancelTokenBase`, `CancelScope.withController`
- **Files:** `packages/fp_cancel/test/fp_cancel_contract_test.dart`
- **Fakes / Fixtures:** custom `implements CancelController`, `extends CancelControllerBase`, `extends CancelTokenBase`, throwing `onCancel` / `onAttach` hooks, dead-`Zone` harnesses, and `forAll` sequences
- **Pass:** `contract.dart` exports only contracts without base classes; `CancelScope.withController` enforces sync fast paths and exit order (`dispose` before `cancel`); `CancelControllerBase` isolates `onCancel` exceptions and runs `onDispose` idempotently; `CancelTokenBase` enforces lazy `0 -> 1` attach, atomic rollback when `onAttach` throws, reversible `1 -> 0` and terminal `onDetach`, per-`Zone` `whenCancelled`, and non-downcastable read-only tokens; PBT sequences preserve observer invariants.
- **Evidence:** present.

#### <a id="v-l-fp-cnl-001"></a>V-L-FP-CNL-001 — `[lint]` Zero-dependency pure-Dart package boundary

- **Layer:** static-analysis
- **Target:** `packages/fp_cancel/`
- **Files:** `agents/scripts/check_boundaries.dart`, `packages/fp_cancel/pubspec.yaml`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/fp_cancel` exit 0 with empty `dependencies:` and zero Flutter imports.
- **Evidence:** present.
