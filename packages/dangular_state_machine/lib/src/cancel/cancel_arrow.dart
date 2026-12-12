import 'dart:async';

import '../state/contract.dart';
import 'cancel_token_controller.dart';
import 'contract.dart';

/// Signature for one cancel-aware step inside a [CancelArrow] pipeline.
typedef CancelArrowFn<In, Out> =
    FutureOr<Out> Function(CancelToken cancelToken, In input);

/// Pure cancel-aware Kleisli Arrow composing synchronous and asynchronous
/// operations against a [CancelToken] without coupling to machine state or
/// events.
final class CancelArrow<In, Out> {
  /// Creates a [CancelArrow] wrapping [run].
  const CancelArrow(this._run);

  final CancelArrowFn<In, Out> _run;

  /// Lifts a token-free transformation [transform] into a [CancelArrow].
  static CancelArrow<In, Out> lift<In, Out>(
    FutureOr<Out> Function(In input) transform,
  ) => CancelArrow<In, Out>((_, input) => transform(input));

  /// Identity arrow forwarding its input unchanged.
  static CancelArrow<In, In> identity<In>() =>
      CancelArrow<In, In>((_, input) => input);

  /// Runs [first] and [second] concurrently against the same input and joins
  /// their outputs.
  ///
  /// When [cancelSiblingOnError] is `true`, the first failing branch cancels
  /// the sibling branch synchronously without cancelling the outer token.
  static CancelArrow<In, (Out1, Out2)> both<In, Out1, Out2>(
    CancelArrow<In, Out1> first,
    CancelArrow<In, Out2> second, {
    bool cancelSiblingOnError = true,
  }) => CancelArrow<In, (Out1, Out2)>((cancelToken, input) {
    final siblingCancel = cancelSiblingOnError ? CancelTokenController() : null;
    final branchToken = siblingCancel == null
        ? cancelToken
        : (cancelToken | siblingCancel.token);

    final FutureOr<Out1> result1;
    try {
      result1 = first.run(branchToken, input);
    } catch (error, stack) {
      siblingCancel?.cancel(ExternalCancelReason(error));
      siblingCancel?.dispose();
      Error.throwWithStackTrace(error, stack);
    }

    final FutureOr<Out2> result2;
    try {
      result2 = second.run(branchToken, input);
    } catch (error, stack) {
      siblingCancel?.cancel(ExternalCancelReason(error));
      if (result1 is Future<Out1>) {
        unawaited(
          result1.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        );
      }
      siblingCancel?.dispose();
      Error.throwWithStackTrace(error, stack);
    }

    if (result1 is! Future<Out1> && result2 is! Future<Out2>) {
      siblingCancel?.dispose();
      return (result1, result2);
    }

    final future1 = result1 is Future<Out1>
        ? result1
        : Future<Out1>.value(result1);
    final future2 = result2 is Future<Out2>
        ? result2
        : Future<Out2>.value(result2);

    final completer = Completer<(Out1, Out2)>();
    Out1? out1;
    Out2? out2;
    var done1 = false;
    var done2 = false;

    void finishIfReady() {
      if (done1 && done2 && !completer.isCompleted) {
        siblingCancel?.dispose();
        completer.complete((out1 as Out1, out2 as Out2));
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

  /// Runs this arrow against [cancelToken] and [input], throwing
  /// [CancelledException] synchronously if [cancelToken] is already cancelled.
  FutureOr<Out> run(CancelToken cancelToken, In input) {
    cancelToken.throwIfCancelled();
    return _run(cancelToken, input);
  }

  /// Transforms this arrow's output with [transform] unless cancelled.
  CancelArrow<In, Next> map<Next>(Next Function(Out value) transform) =>
      andThen<Next>(CancelArrow<Out, Next>((_, value) => transform(value)));

  /// Composes this arrow sequentially with [next], checking cancellation
  /// between stages while preserving synchronous execution.
  CancelArrow<In, Next> andThen<Next>(CancelArrow<Out, Next> next) =>
      CancelArrow<In, Next>((cancelToken, input) {
        final first = run(cancelToken, input);
        if (first is Future<Out>) {
          return first.then((value) => next.run(cancelToken, value));
        }
        return next.run(cancelToken, first);
      });

  /// Composes this arrow sequentially with a token-aware callback [next].
  CancelArrow<In, Next> flatMap<Next>(CancelArrowFn<Out, Next> next) =>
      andThen<Next>(CancelArrow<Out, Next>(next));

  /// Runs side effect [effect] on the output and passes the value through.
  CancelArrow<In, Out> tap(
    FutureOr<void> Function(CancelToken cancelToken, Out value) effect,
  ) => flatMap<Out>((cancelToken, value) {
    final result = effect(cancelToken, value);
    if (result is Future<void>) {
      return result.then<Out>((_) => value);
    }
    return value;
  });

  /// Adapts incoming inputs from [OuterIn] to [In].
  CancelArrow<OuterIn, Out> contramap<OuterIn>(
    In Function(OuterIn input) extract,
  ) => CancelArrow<OuterIn, Out>(
    (cancelToken, outerInput) => run(cancelToken, extract(outerInput)),
  );

  /// Runs this arrow under a narrowed token `cancelToken | buildToken(...)`,
  /// cancelling pending async execution immediately when that token fires.
  CancelArrow<In, Out> localCancel(
    CancelToken Function(CancelToken parent, In input) buildToken,
  ) => CancelArrow<In, Out>((cancelToken, input) {
    final scopedToken = cancelToken | buildToken(cancelToken, input);
    final result = run(scopedToken, input);
    if (result is! Future<Out>) return result;
    if (scopedToken.isCancelled) {
      unawaited(
        result.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      throw CancelledException(
        scopedToken.reason ?? const ExternalCancelReason(),
      );
    }

    final completer = Completer<Out>();
    VoidCallback? detach;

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

  /// Runs this arrow with a fresh per-invocation deadline of [duration].
  CancelArrow<In, Out> withTimeout(Duration duration) =>
      localCancel((_, _) => CancelToken.timeout(duration));

  /// Recovers from local [CancelledException] when the outer [CancelToken] is
  /// not cancelled.
  CancelArrow<In, Out> onCancel(
    FutureOr<Out> Function(CancelToken cancelToken, CancelReason reason)
    recover,
  ) => CancelArrow<In, Out>((cancelToken, input) {
    FutureOr<Out> handleError(Object error, StackTrace stack) {
      if (error is CancelledException && !cancelToken.isCancelled) {
        return recover(cancelToken, error.reason);
      }
      Error.throwWithStackTrace(error, stack);
    }

    try {
      final result = run(cancelToken, input);
      if (result is Future<Out>) {
        return result.then<Out>((value) => value, onError: handleError);
      }
      return result;
    } catch (error, stack) {
      return handleError(error, stack);
    }
  });
}
