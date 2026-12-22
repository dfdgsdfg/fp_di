---
name: fp-signal-reactive
description: >-
  Compose pure-Dart synchronous reactive graphs with fp_signal: MutableSignal,
  readOnly views, map/distinct/zip.mapN and Selective combinators, glitch-free
  SignalBatch, ref-counted lifecycle, static SignalShapeGraph inspection, and
  contract-only temporal.dart / testing.dart verification.
---

# `fp_signal` Reactive Composition

Use these patterns to build leak-free, diamond-glitch-free synchronous signals
in pure Dart.

## Core API & Encapsulation

- **Pure contract boundary**: Import `package:fp_signal/contract.dart` in
  interfaces and domain contracts (`Signal<T>`, `WritableSignal<T>`,
  `SignalBridge<T>`, `BatchSignalNotifiable<T>`, `SignalChoice`, and
  re-exported `package:fp_key/contract.dart` keys `UniqueIdentityKey` and
  `IdentityKey`). Custom direct implementations are treated as rank-0 sources;
  never wrap derived signals in custom `Signal<T>` decorators so topological
  ranks stay intact.
- **`.identityKey` (`SignalIdentityKeyBridge`)**: Project any `Signal<T>` onto
  an opaque nominal `UniqueIdentityKey` shared across a `MutableSignal`, its
  `.readOnly` view, covariant `SignalBridge` views, and
  `SignalShapeNode.identityKey` without exposing writable handles.
- **`MutableSignal<T>`**: Rank-0 writable source. Always expose `.readOnly`
  (`ReadOnlySignal<T>`) across module boundaries instead of passing mutable
  references.
- **`ConstantSignal<T>` / `Signals.constant`**: Immutable identity signals that
  retain zero listeners.
- **Combinators**: `.map((v) => ..., equals: ...)`, `.distinct(equals: ...)`,
  `(s1, s2).zip.mapN(...)` (`CombiningSignal2`..`CombiningSignal8`), and
  selective combinators (`.choose`, `.when`, `.orElse`, `.select`, `.branch`).

## Selective Branching

- Model two-way choice with sealed `SignalChoice<TLeft, TRight>`
  (`SignalLeft`, `SignalRight`), nullable fallback with `.orElse(fallback)`,
  or boolean branching with `.choose(onTrue: ..., onFalse: ...)` / `.when(...)`.
- Only the selector/condition and active branch attach or evaluate (`0` upstream
  listeners and `0` evaluations on inactive branches).
- Switching attaches the new branch before detaching the old branch, preserving
  shared ancestors without transient drops and isolating exceptions.
- `SignalShapeGraph.of` over-approximates all declared branches and renders
  branch edges as dashed `-.->` links in `toMermaid()`.
- **Custom sources & bridges**: Implement `BatchSignalNotifiable<T>` for custom
  rank-0 batch participants or `SignalBridge<T>` when adapting external sources
  so covariant views share one `UniqueIdentityKey` `sourceIdentity`.

## Automatic Ref-Counted Lifecycle

- Derived signals allocate **zero upstream listeners** on construction.
- On the first listener (`0 -> 1`), attachment cascades upward and rolls back if
  an initial attach throws.
- On the last listener removal (`1 -> 0`), listeners cascade-detach cleanly.
- Detached `.value` reads validate upstream versions once per epoch and
  memoize without leaking subscriptions (safe inside and outside batches).
- Internal attach, detach, read, and inspection traversals are iterative and
  safe past 10,000-hop chains.

## `SignalBatch.run` Rules

- **Synchronous callbacks only**: Passing an `async` callback or returning a
  `Future` throws `ArgumentError` and discards pending staged writes from the
  outermost batch.
- **Coalescing, not transactional rollback**: Throwing inside `SignalBatch.run`
  propagates the exception without rolling back already staged writes; queued
  notifications still flush on batch exit.
- **Two-phase topological flush**: Phase 1a commits all scheduled rank-0
  sources, Phase 1b fires direct source listeners, and Phase 2 updates dirty
  derived nodes in ascending rank order so diamonds never tear.

## Disposal & Tooling

- Call `dispose()` on `MutableSignal` when its owner tears down to freeze its
  committed value and drop batch/direct listeners (`removeListener` afterward is
  a safe no-op).
- Inspect static DAGs without attaching listeners using `package:fp_signal/tooling.dart`:
  `SignalShapeGraph.of(signal)` (`depth`, `nodeCount`, `hasDiamond`,
  `toMermaid()`, `toJson()`).

## Temporal Contracts & Testing

- **Contract-only barrel**: Import `package:fp_signal/temporal.dart` in
  production interfaces for `SignalTemporalSpec<T>`,
  `SignalTemporalSpecifiable<T>`, `SignalTemporalSpecs`, and `.projectState` /
  `.liftTo` (types-only re-export; zero `runtime.dart` imports, zero hot-path
  overhead).
- **Test observer**: Import `package:fp_signal/testing.dart` in tests to
  attach `SignalTemporalObserver<T>` (`attach`, `attachHost`, `recordDispose`,
  `checkQuiescence`, idempotent `dispose`, and `TemporalGenerator` PBT).
