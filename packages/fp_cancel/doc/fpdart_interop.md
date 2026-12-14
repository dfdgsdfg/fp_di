# Interoperability with `fpdart`

`fp_cancel` keeps zero runtime dependencies so pure-Dart code and libraries
remain lightweight. When your application uses
[`fpdart`](https://pub.dev/packages/fpdart) (`TaskEither`,
`ReaderTaskEither`, `Either`), a small application-level adapter bridges the
two cleanly without tying `fp_cancel` to `fpdart`.

## How `fp_cancel` maps onto `fpdart`

| `fp_cancel` | `fpdart` equivalent | Relationship |
|---|---|---|
| `CancelTask<T>` | `ReaderTaskEither<CancelToken, CancelReason, T>` (plus immediate `Future` racing and sync `FutureOr` fast path) | `CancelTask<T>` passes a read-only `CancelToken` down the call chain and shorts out on cancellation |
| `CancelToken` | Environment `Env` in `ReaderTaskEither<CancelToken, L, T>` | Read-only lattice (`\|` join, `&` meet) composes cleanly with `ReaderTaskEither.local` |
| `CancelledException` | `Either<L, T>` `Left` branch | Catch `CancelledException` at the boundary and map `e.reason` into your failure type `L` |
| `CancelScope.run` | Scoped lifecycle boundary | Detaches upstream links and timers and cancels the scope token on exit (`Left`, `Right`, or throw) |

## 1. Bridging `CancelTask<T>` and `TaskEither<L, T>`

Catch `CancelledException` once when lifting a `CancelTask<T>` into a
`TaskEither<L, T>` (or `ReaderTaskEither<CancelToken, L, T>`), while forwarding
all non-cancellation errors to `onError`. Conversely, any `TaskEither<L, T>` can
be wrapped in `CancelTask` to run inside a `CancelScope`:

```dart
import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:fpdart/fpdart.dart';

extension CancelTaskFpDart<T> on CancelTask<T> {
  /// Lifts this task into a [TaskEither], mapping [CancelledException] via
  /// [onCancelled] and unexpected throws via [onError].
  TaskEither<L, T> toTaskEither<L>(
    CancelToken token, {
    required L Function(CancelReason reason) onCancelled,
    required L Function(Object error, StackTrace stack) onError,
  }) => TaskEither<L, T>(() async {
    try {
      return Either<L, T>.right(await run(token));
    } on CancelledException catch (e) {
      return Either<L, T>.left(onCancelled(e.reason));
    } on Object catch (error, stack) {
      return Either<L, T>.left(onError(error, stack));
    }
  });

  /// Lifts this task into a [ReaderTaskEither] keyed by [CancelToken].
  ReaderTaskEither<CancelToken, L, T> toReaderTaskEither<L>({
    required L Function(CancelReason reason) onCancelled,
    required L Function(Object error, StackTrace stack) onError,
  }) => ReaderTaskEither<CancelToken, L, T>(
    (token) => toTaskEither(
      token,
      onCancelled: onCancelled,
      onError: onError,
    ).run(),
  );
}

extension TaskEitherFpCancel<L, T> on TaskEither<L, T> {
  /// Wraps a [TaskEither] as a cooperative checkpointed [CancelTask].
  CancelTask<Either<L, T>> toCancelTask() => CancelTask<Either<L, T>>((token) {
    token.throwIfCancelled();
    return run();
  });
}
```

## 2. Using `CancelToken` as the `ReaderTaskEither` environment

Because `CancelToken` is read-only and forms a lattice under `|`, you can pass a
token as the environment of `ReaderTaskEither<CancelToken, AppFailure, T>` and
narrow deadlines locally using `.local`:

```dart
ReaderTaskEither<CancelToken, AppFailure, Profile> loadProfile(
  UserId id,
) => ReaderTaskEither<CancelToken, AppFailure, Profile>.Do(($) async {
  final token = await $(ReaderTaskEither.ask<CancelToken, AppFailure>());
  token.throwIfCancelled(); // Or check token.isCancelled inside Do.
  return await $(fetchProfileFromNetwork(id));
}).local((parentToken) => parentToken | CancelToken.timeout(const Duration(seconds: 5)));
```

When `CancelScope.run` drives the call, the temporary `CancelToken.timeout(...)`
detaches its timer as soon as observers leave or `parentToken` cancels.

## 3. Racing pending `TaskEither` futures immediately (`raceWith`)

`fpdart`'s `TaskEither.flatMap` runs checkpoints only between binds: it does not
interrupt an already-in-flight `Future` if a `CancelSource` fires mid-request.
Compose `CancelTask.withCancel` (or `token.addListener`) to fail promptly once
the token cancels:

```dart
extension TaskEitherCancelRace<L, T> on TaskEither<L, T> {
  /// Races this [TaskEither] against [token], settling with `Left(onCancelled(reason))`
  /// as soon as [token] cancels even if the underlying `Future` is still pending.
  TaskEither<L, T> raceWith(
    CancelToken token, {
    required L Function(CancelReason reason) onCancelled,
  }) => TaskEither<L, T>(() async {
    try {
      return await CancelTask<Either<L, T>>(
        (_) => run(),
      ).withCancel(token).run();
    } on CancelledException catch (e) {
      return Either<L, T>.left(onCancelled(e.reason));
    }
  });

  /// Applies a structured deadline [duration] paired with [token].
  TaskEither<L, T> withCancelTimeout(
    Duration duration,
    CancelToken token, {
    required L Function(CancelReason reason) onCancelled,
  }) => raceWith(
    token | CancelToken.timeout(duration),
    onCancelled: onCancelled,
  );
}
```

## 4. Scoped cleanup and sibling cancellation on `Left`

`CancelTask.zip2` and `CancelTask.all` cancel sibling branches automatically
when a branch **throws** (controlled by `cancelSiblingOnError: true`). Because
`TaskEither<L, T>` returns `Left` as a value rather than throwing, use a local
`CancelSource` when running two `TaskEither` branches in parallel so a domain
`Left` cancels its sibling synchronously:

```dart
Future<Either<L, (A, B)>> parZip2Cancelled<L, A, B>(
  CancelToken parent,
  TaskEither<L, A> Function(CancelToken token) first,
  TaskEither<L, B> Function(CancelToken token) second, {
  required L Function(CancelReason reason) onCancelled,
}) async {
  final siblingCancel = CancelSource();
  final branchToken = parent | siblingCancel.token;

  Future<Either<L, X>> runBranch<X>(
    TaskEither<L, X> Function(CancelToken) build,
  ) async {
    final result = await build(branchToken)
        .raceWith(branchToken, onCancelled: onCancelled)
        .run();
    if (result.isLeft()) {
      siblingCancel.cancel(const ExternalCancelReason('sibling-failed'));
    }
    return result;
  }

  try {
    final (leftOrA, leftOrB) = await (
      runBranch(first),
      runBranch(second),
    ).wait;
    return leftOrA.flatMap((a) => leftOrB.map((b) => (a, b)));
  } finally {
    siblingCancel.dispose();
  }
}
```

## 5. End-to-end scoped workflow

Wrap top-level flows in `CancelScope.run` so exiting normally, returning `Left`,
or throwing cleans up every child subscription and deadline timer
deterministically:

```dart
sealed class AppFailure {
  const AppFailure();
}

final class CancelledFailure extends AppFailure {
  const CancelledFailure(this.reason);
  final CancelReason reason;
}

final class NetworkFailure extends AppFailure {
  const NetworkFailure(this.cause);
  final Object cause;
}

Future<Either<AppFailure, String>> fetchGreeting({
  required CancelToken outerAbort,
}) async => CancelScope.run<Either<AppFailure, String>>(
  (scope) async {
    final load = CancelTask<String>((token) async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.throwIfCancelled();
      return 'Hello from fp_cancel + fpdart';
    }).withTimeout(const Duration(milliseconds: 100));

    return load
        .toTaskEither<AppFailure>(
          scope.token,
          onCancelled: CancelledFailure.new,
          onError: (err, _) => NetworkFailure(err),
        )
        .run();
  },
  parent: outerAbort,
);
```
