import 'dart:async';

import 'cancel_controller.dart';
import 'cancel_source.dart';
import 'cancel_task.dart';
import 'cancel_token.dart';

/// Structured lifecycle scope that bounds child [CancelToken] propagation and
/// cancels automatically upon exit.
final class CancelScope {
  CancelScope._(this._controller);

  final CancelController _controller;

  /// Read-only [CancelToken] owned by this scope.
  CancelToken get token => _controller.token;

  /// Whether this scope has already been cancelled.
  bool get isCancelled => _controller.isCancelled;

  /// First causal reason for cancellation, or `null` while active.
  CancelReason? get reason => _controller.reason;

  /// Future completing with the winning [CancelReason] once cancelled.
  Future<CancelReason> get whenCancelled => _controller.whenCancelled;

  /// Cancels this scope synchronously with optional [reason].
  void cancel([CancelReason? reason]) => _controller.cancel(reason);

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

    return withController<T>(
      CancelSource(parent: effectiveParent, onListenerError: onListenerError),
      action,
      exitReason: exitReason,
    );
  }

  /// Executes [action] inside a structured [CancelScope] backed by a custom
  /// [controller], invoking `dispose()` then `cancel(exitReason)` upon exit.
  static FutureOr<T> withController<T>(
    CancelController controller,
    FutureOr<T> Function(CancelScope scope) action, {
    CancelReason? exitReason,
  }) {
    final scope = CancelScope._(controller);

    void closeScope() {
      // Detach upstream/timer subscriptions first so cancellation listener errors
      // cannot leave parent links or lazy timers dangling.
      controller.dispose();
      controller.cancel(exitReason ?? const DisposedCancelReason());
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
