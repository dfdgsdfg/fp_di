import 'dart:async';

import 'cancel_source.dart';
import 'cancel_token.dart';

/// Signature for one cancel-aware computation returning [FutureOr].
typedef CancelTaskFn<T> = FutureOr<T> Function(CancelToken cancelToken);

/// Pure cancel-aware computation returning [T] against a [CancelToken].
final class CancelTask<T> {
  /// Creates a [CancelTask] wrapping [run].
  const CancelTask(this._run);

  final CancelTaskFn<T> _run;

  /// Creates a synchronous [CancelTask] producing constant [value].
  static CancelTask<T> value<T>(T value) => CancelTask<T>((_) => value);

  /// Lifts a token-free [compute] callback into a [CancelTask].
  static CancelTask<T> of<T>(FutureOr<T> Function() compute) =>
      CancelTask<T>((_) => compute());

  /// Runs [first] and [second] concurrently and joins their results.
  ///
  /// When [cancelSiblingOnError] is `true`, the first failing branch cancels
  /// the sibling branch synchronously without cancelling the outer token.
  static CancelTask<(A, B)> zip2<A, B>(
    CancelTask<A> first,
    CancelTask<B> second, {
    bool cancelSiblingOnError = true,
  }) => CancelTask<(A, B)>((cancelToken) {
    final siblingCancel = cancelSiblingOnError ? CancelSource() : null;
    final branchToken = siblingCancel == null
        ? cancelToken
        : (cancelToken | siblingCancel.token);

    final FutureOr<A> result1;
    try {
      result1 = first.run(branchToken);
    } catch (error, stack) {
      siblingCancel?.cancel(ExternalCancelReason(error));
      siblingCancel?.dispose();
      Error.throwWithStackTrace(error, stack);
    }

    final FutureOr<B> result2;
    try {
      result2 = second.run(branchToken);
    } catch (error, stack) {
      siblingCancel?.cancel(ExternalCancelReason(error));
      if (result1 is Future<A>) {
        unawaited(
          result1.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        );
      }
      siblingCancel?.dispose();
      Error.throwWithStackTrace(error, stack);
    }

    if (result1 is! Future<A> && result2 is! Future<B>) {
      siblingCancel?.dispose();
      return (result1, result2);
    }

    final future1 = result1 is Future<A> ? result1 : Future<A>.value(result1);
    final future2 = result2 is Future<B> ? result2 : Future<B>.value(result2);

    final completer = Completer<(A, B)>();
    A? out1;
    B? out2;
    var done1 = false;
    var done2 = false;

    void finishIfReady() {
      if (done1 && done2 && !completer.isCompleted) {
        siblingCancel?.dispose();
        completer.complete((out1 as A, out2 as B));
      }
    }

    void fail(Object error, StackTrace stack) {
      if (!completer.isCompleted) {
        if (cancelSiblingOnError) {
          siblingCancel?.cancel(ExternalCancelReason(error));
        }
        siblingCancel?.dispose();
        completer.completeError(error, stack);
      }
    }

    unawaited(
      future1.then((value) {
        out1 = value;
        done1 = true;
        finishIfReady();
      }, onError: fail),
    );
    unawaited(
      future2.then((value) {
        out2 = value;
        done2 = true;
        finishIfReady();
      }, onError: fail),
    );
    return completer.future;
  });

  /// Runs all [tasks] concurrently and collects results in input order.
  ///
  /// When [cancelSiblingOnError] is `true`, the first failing task cancels
  /// active siblings synchronously without cancelling the outer token.
  static CancelTask<List<T>> all<T>(
    Iterable<CancelTask<T>> tasks, {
    bool cancelSiblingOnError = true,
  }) => CancelTask<List<T>>((cancelToken) {
    final taskList = tasks.toList(growable: false);
    if (taskList.isEmpty) return <T>[];

    final siblingCancel = cancelSiblingOnError ? CancelSource() : null;
    final branchToken = siblingCancel == null
        ? cancelToken
        : (cancelToken | siblingCancel.token);

    final results = List<Object?>.filled(taskList.length, null);
    var hasAsync = false;

    for (var i = 0; i < taskList.length; i++) {
      try {
        final value = taskList[i].run(branchToken);
        results[i] = value;
        if (value is Future<T>) hasAsync = true;
      } catch (error, stack) {
        siblingCancel?.cancel(ExternalCancelReason(error));
        for (var j = 0; j < i; j++) {
          final started = results[j];
          if (started is Future<T>) {
            unawaited(
              started.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
            );
          }
        }
        siblingCancel?.dispose();
        Error.throwWithStackTrace(error, stack);
      }
    }

    if (!hasAsync) {
      siblingCancel?.dispose();
      return List<T>.generate(taskList.length, (i) => results[i] as T);
    }

    final completer = Completer<List<T>>();
    final values = List<T?>.filled(taskList.length, null);
    var remaining = taskList.length;

    void finishOne(int index, T value) {
      values[index] = value;
      remaining--;
      if (remaining == 0 && !completer.isCompleted) {
        siblingCancel?.dispose();
        completer.complete(
          List<T>.generate(taskList.length, (i) => values[i] as T),
        );
      }
    }

    void fail(Object error, StackTrace stack) {
      if (!completer.isCompleted) {
        if (cancelSiblingOnError) {
          siblingCancel?.cancel(ExternalCancelReason(error));
        }
        siblingCancel?.dispose();
        completer.completeError(error, stack);
      }
    }

    for (var i = 0; i < taskList.length; i++) {
      final entry = results[i];
      if (entry is Future<T>) {
        final index = i;
        unawaited(
          entry.then((value) => finishOne(index, value), onError: fail),
        );
      } else {
        finishOne(i, entry as T);
      }
    }
    return completer.future;
  });

  /// Runs this task against [cancelToken] (defaulting to [CancelToken.never]),
  /// throwing [CancelledException] synchronously if already cancelled.
  FutureOr<T> run([CancelToken? cancelToken]) {
    final token = cancelToken ?? CancelToken.never;
    token.throwIfCancelled();
    return _run(token);
  }

  /// Transforms this task's output with [transform] unless cancelled.
  CancelTask<R> map<R>(R Function(T value) transform) => CancelTask<R>((token) {
    final first = run(token);
    if (first is Future<T>) {
      return first.then((value) {
        token.throwIfCancelled();
        return transform(value);
      });
    }
    token.throwIfCancelled();
    return transform(first);
  });

  /// Composes this task sequentially with a dependent [next] task.
  CancelTask<R> flatMap<R>(CancelTask<R> Function(T value) next) =>
      CancelTask<R>((token) {
        final first = run(token);
        if (first is Future<T>) {
          return first.then((value) => next(value).run(token));
        }
        return next(first).run(token);
      });

  /// Composes this task sequentially with a token-aware callback [next].
  CancelTask<R> andThen<R>(
    FutureOr<R> Function(CancelToken cancelToken, T value) next,
  ) => flatMap<R>((value) => CancelTask<R>((token) => next(token, value)));

  /// Runs side effect [effect] on the output and passes the value through.
  CancelTask<T> tap(
    FutureOr<void> Function(CancelToken cancelToken, T value) effect,
  ) => andThen<T>((token, value) {
    final result = effect(token, value);
    if (result is Future<void>) {
      return result.then<T>((_) => value);
    }
    return value;
  });

  /// Narrows execution with `cancelToken | token`.
  CancelTask<T> withCancel(CancelToken token) =>
      identical(token, CancelToken.never)
      ? this
      : withScopedCancel((_) => token);

  /// Narrows execution with `cancelToken | buildToken(cancelToken)`, cancelling
  /// pending async execution immediately when the scoped token fires.
  CancelTask<T> withScopedCancel(
    CancelToken Function(CancelToken parent) buildToken,
  ) => CancelTask<T>((cancelToken) {
    final scopedToken = cancelToken | buildToken(cancelToken);
    final result = run(scopedToken);
    if (result is! Future<T>) return result;
    if (scopedToken.isCancelled) {
      unawaited(
        result.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      throw CancelledException(
        scopedToken.reason ?? const ExternalCancelReason(),
      );
    }

    final completer = Completer<T>();
    CancelListener? detach;

    void finishError(Object error, StackTrace stack) {
      detach?.call();
      detach = null;
      if (!completer.isCompleted) {
        completer.completeError(error, stack);
      }
    }

    detach = scopedToken.addListener(() {
      final reason = scopedToken.reason ?? const ExternalCancelReason();
      finishError(CancelledException(reason), StackTrace.current);
    });

    unawaited(
      result.then((value) {
        detach?.call();
        detach = null;
        if (!completer.isCompleted) {
          completer.complete(value);
        }
      }, onError: finishError),
    );
    return completer.future;
  });

  /// Attaches a fresh per-run deadline of [duration].
  CancelTask<T> withTimeout(Duration duration) =>
      withScopedCancel((_) => CancelToken.timeout(duration));

  /// Recovers from local [CancelledException] when the outer [CancelToken] is
  /// not cancelled.
  CancelTask<T> onCancel(
    FutureOr<T> Function(CancelToken cancelToken, CancelReason reason) recover,
  ) => CancelTask<T>((cancelToken) {
    FutureOr<T> handleError(Object error, StackTrace stack) {
      if (error is CancelledException && !cancelToken.isCancelled) {
        return recover(cancelToken, error.reason);
      }
      Error.throwWithStackTrace(error, stack);
    }

    try {
      final result = run(cancelToken);
      if (result is Future<T>) {
        return result.then<T>((value) => value, onError: handleError);
      }
      return result;
    } catch (error, stack) {
      return handleError(error, stack);
    }
  });
}
