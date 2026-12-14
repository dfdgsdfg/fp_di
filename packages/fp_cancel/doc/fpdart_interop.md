# Interoperability with `fpdart`

`fp_cancel` keeps zero runtime dependencies so pure-Dart code and libraries
remain lightweight. When your application uses
[`fpdart`](https://pub.dev/packages/fpdart) (`TaskEither`,
`ReaderTaskEither`, `Either`), a small application-level adapter bridges the
two cleanly without tying `fp_cancel` to `fpdart`.

## How `fp_cancel` maps onto `fpdart`

| `fp_cancel` | `fpdart` equivalent | Relationship |
|---|---|---|
| `package:fp_cancel/contract.dart` | Pure domain interfaces | Exposes `CancelToken`, `CancelController`, `CancelReason`, and `CancelledException` for repository / use-case signatures |
| `CancelTask<T>` | `ReaderTaskEither<CancelToken, CancelReason, T>` (plus immediate `Future` racing and sync `FutureOr` fast path) | `CancelTask<T>` passes a read-only `CancelToken` down the call chain and shorts out on cancellation |
| `CancelToken` | Environment `Env` in `ReaderTaskEither<CancelToken, L, T>` | Read-only lattice (`\|` join, `&` meet) composes cleanly with `ReaderTaskEither.local` |
| `CancelTokenBase` | Lazy external abort adapter | Bridges external `Stream` or SDK tokens into `ReaderTaskEither` with `0 -> 1` / `1 -> 0` attach/detach and per-`Zone` waiters |
| `CancelledException` | `Either<L, T>` `Left` branch | Catch `CancelledException` at the boundary and map `e.reason` into your failure type `L` |
| `CancelScope.run` / `withController` | Scoped lifecycle boundary | Detaches upstream links and timers and cancels the scope token on exit (`Left`, `Right`, or throw) |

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

## 6. Separating domain contracts (`contract.dart`) and custom adapters

Since `fp_cancel 0.2.0`, domain/repository packages can import only
`package:fp_cancel/contract.dart` so signatures depend exclusively on
`CancelToken` / `CancelController` / `CancelReason` without exposing runtime
classes:

```dart
// domain_port.dart — pure contracts only
import 'package:fp_cancel/contract.dart';
import 'package:fpdart/fpdart.dart';

abstract interface class ProfileRepository {
  ReaderTaskEither<CancelToken, AppFailure, String> fetchName(String userId);
}
```

At the infrastructure boundary, extend `CancelTokenBase` to adapt an external
abort stream (or third-party HTTP/SDK cancellation signal) lazily into a
read-only `CancelToken` suitable for `ReaderTaskEither`, and extend
`CancelControllerBase` to drive custom lifecycle hooks through
`CancelScope.withController`:

```dart
import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:fpdart/fpdart.dart';

/// Lazy adapter subscribing to [abortEvents] only while observed (`0 -> 1`).
final class StreamAbortToken extends CancelTokenBase {
  StreamAbortToken(this.abortEvents, {super.onListenerError});

  final Stream<CancelReason> abortEvents;
  StreamSubscription<CancelReason>? _sub;

  @override
  void onAttach() {
    _sub = abortEvents.listen(
      completeCancel,
      onError: (Object error, StackTrace _) =>
          completeCancel(ExternalCancelReason(error)),
      cancelOnError: true,
    );
  }

  @override
  void onDetach({required bool terminal}) {
    unawaited(_sub?.cancel());
    _sub = null;
  }
}

/// Custom controller recording scope exits while cancelling active branches.
final class AuditedCancelController extends CancelControllerBase {
  AuditedCancelController({super.parent, super.onListenerError});

  @override
  void onCancel(CancelReason reason) {
    // Emit telemetry or cancel external handles before listeners fire.
  }

  @override
  void onDispose() {
    // Detach external resources even if the scope finished without cancellation.
  }
}

Future<Either<AppFailure, String>> runWithContracts({
  required Stream<CancelReason> abortStream,
  required ProfileRepository repo,
}) async {
  final externalAbort = StreamAbortToken(abortStream);
  final controller = AuditedCancelController(parent: externalAbort.token);

  final result = await CancelScope.withController<Either<AppFailure, String>>(
    controller,
    (scope) => repo.fetchName('u-1').run(scope.token),
  );
  return result;
}
```

