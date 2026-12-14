# fp_cancel - Algebraic cooperative cancellation for Dart

**Bounded distributive lattice. Structured scopes. Zero-dependency pure Dart.**

`fp_cancel` models cooperative cancellation as an algebraic bounded
distributive lattice (`CancelToken`) paired with extensible `CancelReason`
diagnostics, mutable `CancelSource` triggers, structured `CancelScope`
boundaries, and 1-generic `CancelTask<T>` combinators matching `Dependency<A>`
and `Signal<T>`.

```dart
import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';

Future<void> main() async {
  final result = await CancelScope.run<int>((scope) async {
    final load = CancelTask<int>((token) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      token.throwIfCancelled();
      return 21;
    }).withTimeout(const Duration(milliseconds: 50)).onCancel((_, _) => -1);

    return scope.runTask(load.map((n) => n * 2));
  });

  print('result=$result'); // result=42
}
```

The package has zero runtime dependencies (`dependencies: {}`) and does not
import Flutter.

## Why `fp_cancel`

- **Algebraic lattice combinators.** Compose parent abort signals, timeouts,
  and futures using `|` (`CancelToken.any`) and `&` (`CancelToken.all`) with
  diamond deduplication and first-wins reason stability.
- **Zero-leak lazy attachment.** Composite tokens and `CancelToken.timeout`
  subscribe to upstream links and arm timers only while observed, detaching
  automatically on settlement or `1 -> 0` listener removal.
- **Per-`Zone` `whenCancelled` isolation.** Waiters are keyed by `Zone.current`,
  so a stalled or finished `Zone` (such as an ended `testWidgets` body) never
  blocks completion in another live `Zone`.
- **Non-throwing listener isolation.** Synchronous listener exceptions never
  abort cancellation propagation or scope teardown, routing through optional
  `onListenerError` callbacks or `Zone.current.handleUncaughtError`.
- **Structured `CancelScope` lifecycles.** `CancelScope.run`,
  `CancelScope.withTimeout`, and `scope.child` detach upstream links and cancel
  the scope token cleanly on sync return, async settlement, or thrown error.
- **Synchronous fast-path `CancelTask<T>`.** Synchronous stages execute as direct
  values without `Future` allocation, while concurrent `zip2`/`all` branches
  cancel siblings synchronously on first failure.

## Core primitives

| Construct | Role |
|---|---|
| `CancelToken` | Read-only bounded distributive lattice (`never`, `cancelled`, `any`/`\|`, `all`/`&`, `timeout`, `fromFuture`) |
| `CancelReason` | Extensible `abstract base class` with `disposed`, `timedOut`, `external`, and `combined` value-equality causes |
| `CancelledException` | Exception thrown by `throwIfCancelled()` and raced task wrappers with the winning `CancelReason` |
| `CancelSource` | Mutable trigger exposing a read-only `.token`, idempotent `cancel()`, and non-cancelling `dispose()` |
| `CancelScope` | Structured scope (`run`, `withTimeout`, `child`, `runTask`) cancelling automatically on exit |
| `CancelTask<T>` | 1-generic cancel-aware task (`value`, `of`, `map`, `flatMap`, `andThen`, `tap`, `zip2`, `all`, `withCancel`, `withTimeout`, `onCancel`) |

## Bounded distributive lattice

`CancelToken` satisfies bounded distributive lattice laws with identity-preserving
single-survivor shortcuts (when `onListenerError` is omitted):

```dart
final a = CancelSource();
final b = CancelSource();
final c = CancelSource();
final d = CancelSource();

assert(identical(a.token | CancelToken.never, a.token));
assert(identical(a.token & CancelToken.cancelled(), a.token));
assert(identical(a.token & CancelToken.never, CancelToken.never));

// Diamond deduplication: firing `c` notifies `diamond` once with CombinedCancelReason.
final diamond = (c.token | b.token) & (c.token | d.token);

// Poll without listeners or arm lazy timers that clean up on early exit.
final guarded = a.token | CancelToken.timeout(const Duration(minutes: 5));
```

Deadline timers bind to the first observing `Zone` (so `FakeAsync` advances
timers deterministically), while `CancelToken.fromFuture` binds its trigger
continuation to the construction `Zone`.

## Structured scopes, `Zone` isolation, and error routing

```dart
final reported = <Object>[];

final out = CancelScope.withTimeout<int>(
  const Duration(seconds: 1),
  (token) {
    token.addListener(() => throw StateError('cleanup failure'));
    return 7;
  },
  onListenerError: (error, _) => reported.add(error),
);
// out == 7, scope token is cancelled with DisposedCancelReason, reported.length == 1
```

- Calling `source.dispose()` unsubscribes from any `parent` token **without**
  cancelling `source.token`.
- Supplying `onListenerError` to `CancelSource`, `CancelScope.run`,
  `CancelScope.withTimeout`, or `CancelToken` factories routes listener
  exceptions centrally rather than falling back to `Zone.current`.

## `CancelTask<T>` composition and concurrency

```dart
final pipeline = CancelTask.zip2(
  CancelTask.value('fp_cancel').map((s) => s.length),
  CancelTask.of(() => 2),
).andThen((_, pair) => pair.$1 + pair.$2);

// Synchronous fast path returns int directly without Future boxing.
assert(pipeline.run() == 11);

// Concurrent failure cancels active siblings when cancelSiblingOnError is true.
final guarded = CancelTask.all([taskA, taskB])
    .withTimeout(const Duration(milliseconds: 50))
    .onCancel((_, reason) => const <String>[]);
```

- Outer cancellation short-circuits sequential stages and bypasses local
  `.onCancel` recovery.
- `.tap` preserves the sync fast path for synchronous effects and passes the
  value through unchanged.

## Interoperability

- **With `fpdart` (`TaskEither`, `ReaderTaskEither`)**: see
  [`doc/fpdart_interop.md`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/doc/fpdart_interop.md)
  for copy-paste adapters bridging `CancelTask<T>` and `TaskEither<L, T>`,
  using `CancelToken` as the `ReaderTaskEither` environment with `.local`,
  racing pending `Future`s immediately (`raceWith`), and cancelling siblings on
  `Left`.
- **With `package:http` `AbortableRequest`**: pass `token.whenCancelled` as the
  abort trigger future; per-`Zone` waiter isolation keeps live callers immune to
  dead zones.

## Examples

Each script in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_cancel/example)
runs standalone on the Dart VM:

| Example | Shows |
|---|---|
| [`cancel_basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/example/cancel_basic.dart) | `CancelScope.run`, `CancelScope.withTimeout`, `CancelTask.zip2`, `withTimeout`, and `onCancel` |
| [`cancel_lattice.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/example/cancel_lattice.dart) | Custom `CancelReason`, diamond deduplication, lazy timeout cleanup, `dispose()`, and `onListenerError` isolation |

```sh
dart run --enable-asserts packages/fp_cancel/example/cancel_basic.dart
dart run --enable-asserts packages/fp_cancel/example/cancel_lattice.dart
```

## Verification

- **Unit suite ([`test/fp_cancel_test.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/test/fp_cancel_test.dart))**:
  lattice identities, lazy timer cancellation, dead-`Zone` isolation, error
  routing across fast paths, and `CancelTask` concurrency.
- **Stateless algebraic PBT ([`test/fp_cancel_pbt_test.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/test/fp_cancel_pbt_test.dart))**:
  generated lattice AST soundness, distributive lattice laws, error-isolation
  fuzzing, and functor/monad laws via `temporal_prop` (`dev_dependencies`).
- **Temporal monitor & explicit-state model checking ([`test/fp_cancel_temporal_test.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/test/fp_cancel_temporal_test.dart))**:
  online `TemporalMonitor` under async interleaving plus exhaustive BFS /
  Tarjan-SCC `ModelChecker` proofs for zero-handle leaks, weak-fair scope
  liveness, and reachability witnesses.

## Learn more

- The [cancellation specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/cancel/core/spec.md)
  documents the contracts, failure boundaries, and verification criteria.

## Agent Skills

`fp_cancel` ships a Dart `package:skills`-compliant Agent Skill under
`skills/`:

- [`fp-cancel-concurrency`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/skills/fp-cancel-concurrency/SKILL.md) — lattice rules, structured `CancelScope`, error isolation, and `CancelTask<T>` combinators

Install bundled skills into your workspace with:

```sh
dart run skills@ get
```

## Installation

```sh
dart pub add fp_cancel
```
