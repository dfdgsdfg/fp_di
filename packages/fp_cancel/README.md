# fp_cancel - Algebraic cooperative cancellation for Dart

**Bounded distributive lattice. Structured scopes. Zero-dependency pure Dart.**

`fp_cancel` models cooperative cancellation as a bounded distributive
`CancelToken` lattice paired with extensible `CancelReason` diagnostics,
`CancelSource` triggers, structured `CancelScope` lifecycles, and 1-generic
`CancelTask<T>` combinators matching `Dependency<A>` and `Signal<T>`.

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

## Primitives

| Construct | Role |
|---|---|
| `CancelToken` | Read-only bounded distributive lattice (`never`, `cancelled`, `any`/`\|`, `all`/`&`, `timeout`, `fromFuture`) |
| `CancelReason` | Extensible `abstract base class` (`disposed`, `timedOut`, `external`, `combined`) |
| `CancelledException` | Exception thrown by `throwIfCancelled()` and raced wrappers carrying the winning `CancelReason` |
| `CancelSource` | Mutable trigger (`extends CancelControllerBase`) exposing a read-only `.token`, idempotent `cancel()`, and non-cancelling `dispose()` |
| `CancelController` | Write contract (`package:fp_cancel/contract.dart`) with `CancelControllerBase` and lazy ref-counted `CancelTokenBase` for custom adapters |
| `CancelScope` | Structured scope (`run`, `withController`, `withTimeout`, `child`, `runTask`) cancelling automatically on exit |
| `CancelTask<T>` | 1-generic cancel-aware computation (`value`, `of`, `map`, `flatMap`, `andThen`, `tap`, `zip2`, `all`, `withCancel`, `withTimeout`, `onCancel`) |

## Key guarantees

- **Lazy auto-detaching lattice.** `|`, `&`, and `CancelToken.timeout` arm
  upstream subscriptions and timers only while observed, releasing on
  settlement or `1 -> 0` detach.
- **Per-`Zone` `whenCancelled` isolation.** Waiters are keyed by
  `Zone.current`, so a dead `Zone` never stalls completion in a live `Zone`.
- **Non-throwing listener dispatch.** Synchronous listener exceptions route to
  optional `onListenerError` callbacks or `Zone.current.handleUncaughtError`
  without aborting siblings or scope cleanup.
- **Unboxed sync fast path & sibling cancellation.** Synchronous `CancelTask<T>`
  chains execute without `Future` allocation, while `zip2` and `all` cancel
  siblings synchronously on first failure.

## Examples

Each script in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_cancel/example)
runs standalone on the Dart VM:

| Example | Shows |
|---|---|
| [`cancel_basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/example/cancel_basic.dart) | `CancelScope.run`, `CancelScope.withTimeout`, `CancelTask.zip2`, and `onCancel` |
| [`cancel_lattice.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/example/cancel_lattice.dart) | Custom `CancelReason`, diamond deduplication, lazy timer cleanup, `dispose()`, and `onListenerError` |

```sh
dart run --enable-asserts example/cancel_basic.dart
dart run --enable-asserts example/cancel_lattice.dart
```

## Learn more

- **With `fpdart`**: [`doc/fpdart_interop.md`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/doc/fpdart_interop.md)
  covers `CancelTask<T>` ↔ `TaskEither`/`ReaderTaskEither` adapters, immediate
  `Future` racing, and sibling cancellation on `Left`.
- **Contracts & verification**: import pure contracts from
  `package:fp_cancel/contract.dart` (or extend `CancelControllerBase` /
  `CancelTokenBase` from `package:fp_cancel/fp_cancel.dart`), and see the
  [cancellation specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/cancel/core/spec.md)
  covering unit tests, algebraic PBT, and `TemporalMonitor` / `ModelChecker`
  proofs via `temporal_prop` (`dev_dependencies`).

## Agent Skills

`fp_cancel` ships a Dart `package:skills`-compliant Agent Skill under
`skills/`:

- [`fp-cancel-concurrency`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_cancel/skills/fp-cancel-concurrency/SKILL.md) — lattice rules, structured `CancelScope`, error isolation, and `CancelTask<T>` combinators

```sh
dart run skills@ get
```

## Installation

```sh
dart pub add fp_cancel
```
