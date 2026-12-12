import 'dart:async';

import 'cancel_source.dart';
import 'cancel_task.dart';
import 'cancel_token.dart';

/// Structured lifecycle scope that bounds child [CancelToken] propagation and
/// cancels automatically upon exit.
final class CancelScope {
  CancelScope._(this._source);

  final CancelSource _source;

  /// Read-only [CancelToken] owned by this scope.
  CancelToken get token => _source.token;

  /// Whether this scope has already been cancelled.
  bool get isCancelled => _source.isCancelled;

  /// First causal reason for cancellation, or `null` while active.
  CancelReason? get reason => _source.reason;

  /// Future completing with the winning [CancelReason] once cancelled.
  Future<CancelReason> get whenCancelled => _source.whenCancelled;

  /// Cancels this scope synchronously with optional [reason].
  void cancel([CancelReason? reason]) => _source.cancel(reason);

  /// Runs [task] within this scope's [token].
  FutureOr<R> runTask<R>(CancelTask<R> task) => task.run(token);

  /// Runs [action] inside a child scope linked to [token].
  FutureOr<R> child<R>(
    FutureOr<R> Function(CancelScope scope) action, {
    Duration? timeout,
    CancelReason? exitReason,
    CancelErrorHandler? onListenerError,
  }) => CancelScope.run<R>(
    action,
    parent: token,
    timeout: timeout,
    exitReason: exitReason,
    onListenerError: onListenerError,
  );

  /// Executes [action] with a structured [CancelScope] that detaches parent
  /// and timeout links and cancels [scope.token] when execution exits.
  static FutureOr<T> run<T>(
    FutureOr<T> Function(CancelScope scope) action, {
    CancelToken? parent,
    Duration? timeout,
    CancelReason? exitReason,
    CancelErrorHandler? onListenerError,
  }) {
    final CancelToken? effectiveParent;
    if (parent != null && timeout != null) {
      effectiveParent = parent | CancelToken.timeout(timeout);
    } else if (timeout != null) {
      effectiveParent = CancelToken.timeout(timeout);
    } else {
      effectiveParent = parent;
    }

    final source = CancelSource(
      parent: effectiveParent,
      onListenerError: onListenerError,
    );
    final scope = CancelScope._(source);

    void closeScope() {
      // Detach upstream/timer subscriptions first so cancellation listener errors
      // cannot leave parent links or lazy timers dangling.
      source.dispose();
      source.cancel(exitReason ?? const DisposedCancelReason());
    }

    try {
      final result = action(scope);
      if (result is Future<T>) {
        return result.whenComplete(closeScope);
      }
      closeScope();
      return result;
    } catch (_) {
      closeScope();
      rethrow;
    }
  }

  /// Runs [action] under a structured [CancelScope] enforcing a synchronous and
  /// asynchronous deadline of [duration].
  static FutureOr<T> withTimeout<T>(
    Duration duration,
    FutureOr<T> Function(CancelToken token) action, {
    CancelToken? parent,
    CancelErrorHandler? onListenerError,
  }) => CancelScope.run<T>(
    (scope) => CancelTask<T>(
      action,
    ).withScopedCancel((_) => CancelToken.never).run(scope.token),
    parent: parent,
    timeout: duration,
    onListenerError: onListenerError,
  );
}
