---
name: fp-cancel-concurrency
description: >-
  Compose algebraic cancellation lattices, structured CancelScope lifecycles,
  zone-isolated CancelSource triggers, and 1-generic CancelTask<T> pipelines
  with fp_cancel. Use when implementing timeouts, parent-child abort links,
  sibling cancellation, or listener error isolation in pure Dart.
---

# `fp_cancel` Cooperative Cancellation & Structured Tasks

Follow the bounded distributive lattice and structured lifecycle rules of
`fp_cancel` to propagate aborts synchronously without dangling timers or
rethrow-induced teardown aborts.

## Bounded Distributive `CancelToken` Lattice

- `CancelToken` forms a bounded distributive lattice:
  - Bottom identity: `CancelToken.never`
  - Top absorber: `CancelToken.cancelled([reason, onListenerError])`
  - First-wins join: `a | b` or `CancelToken.any(tokens, {onListenerError})`
  - All-must-cancel meet: `a & b` or `CancelToken.all(tokens, {onListenerError})`
- Composite nodes attach lazily to upstream tokens on first listener or
  `whenCancelled` wait, and detach automatically once all observers leave or the
  node latches.
- When `any` or `all` simplifies to one non-cancelled survivor with
  `onListenerError == null`, identity is preserved (`identical(t | never, t)`).
- `CancelToken.timeout(duration)` arms its lazy `Timer` in the first
  observing `Zone` (supporting `FakeAsync`) and cancels the timer on early
  detach; non-positive durations settle immediately as `TimedOutCancelReason`.
- Checkpoints use `token.throwIfCancelled()`, throwing
  `CancelledException(reason)`.

## Extensible `CancelReason` & `CancelSource`

- Subclass `abstract base class CancelReason` for domain causes (or use
  `CancelReason.disposed()`, `timedOut(d)`, `external(cause, msg)`,
  `combined(causes)`).
- Expose only `source.token` (`_SourceTokenView`) downstream; never expose a
  mutable `CancelSource` as a public token.
- `source.cancel([reason])` is monotonic and idempotent (first reason stays).
- `source.dispose()` detaches any `parent` subscription **without** cancelling
  `source.token`.
- Synchronous listener dispatch never rethrows into `cancel()`, `latch()`, or
  `CancelScope` exit: route exceptions via `onListenerError` or let them fall
  back to `Zone.current.handleUncaughtError`.
- `whenCancelled` isolates `Completer<CancelReason>` instances per
  `Zone.current` so a dead `Zone` never stalls a live `Zone` once settled.

## Structured `CancelScope` & `CancelTask<T>`

- Prefer `CancelScope.run` / `CancelScope.withTimeout` / `scope.child` over
  manual `CancelSource` teardown: scope exit detaches parent/timer links first
  and cancels `scope.token` with `DisposedCancelReason` (or custom
  `exitReason`).
- `CancelTask<T>` keeps synchronous flows unboxed (`FutureOr<T>`) while adding
  cancellation checkpoints at `map`, `flatMap`, `andThen`, and `tap`.
- Use `CancelTask.zip2` and `CancelTask.all` for concurrent execution; with
  `cancelSiblingOnError: true` (default), first failure cancels siblings
  synchronously without leaking unhandled zone errors.
- Narrow deadlines per task via `.withCancel(t)`, `.withScopedCancel(build)`, or
  `.withTimeout(d)` and recover locally via `.onCancel` (which bypasses
  recovery when the outer `cancelToken.isCancelled` is already `true`).
