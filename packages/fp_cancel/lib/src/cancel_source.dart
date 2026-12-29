import 'dart:async';
import 'dart:collection';

import 'cancel_controller.dart';
import 'cancel_token.dart';

/// Reusable base class for mutable [CancelController] implementations with
/// parent-token linking, per-`Zone` [whenCancelled] waiter isolation, and
/// error-isolated listener dispatch.
abstract base class CancelControllerBase implements CancelController {
  /// Creates a controller optionally linked to a [parent] token and reporting
  /// synchronous listener or [onCancel] errors to [onListenerError].
  CancelControllerBase({
    CancelToken? parent,
    CancelErrorHandler? onListenerError,
  }) : _onListenerError = onListenerError {
    _detach = parent?.addListener(
      () => cancel(parent.reason ?? const ExternalCancelReason()),
    );
  }

  final CancelErrorHandler? _onListenerError;
  LinkedHashSet<CancelListener>? _listeners;
  // One completer per awaiting Zone keeps a dead Zone from stalling live Zones.
  Map<Zone, Completer<CancelReason>>? _waiters;
  CancelListener? _detach;
  CancelReason? _reason;
  bool _disposed = false;

  @override
  late final CancelToken token = _ControllerTokenView(this);

  @override
  bool get isCancelled => _reason != null;

  @override
  CancelReason? get reason => _reason;

  @override
  Future<CancelReason> get whenCancelled {
    final current = _reason;
    if (current != null) return Future<CancelReason>.value(current);
    return (_waiters ??= <Zone, Completer<CancelReason>>{})
        .putIfAbsent(Zone.current, Completer<CancelReason>.new)
        .future;
  }

  @override
  CancelListener addListener(CancelListener onCancel) {
    if (_reason != null) {
      invokeCancelListener(onCancel, _onListenerError);
      return () {};
    }
    // A wrapper gives each registration an independent identity.
    void listener() => onCancel();
    (_listeners ??= LinkedHashSet<CancelListener>.identity()).add(listener);
    return () {
      final current = _listeners;
      if (current != null && current.remove(listener) && current.isEmpty) {
        _listeners = null;
      }
    };
  }

  /// Invoked synchronously once when cancellation triggers, after detaching any
  /// parent link and before settling waiters and listeners. Errors thrown here
  /// are isolated through `onListenerError` or `Zone.current`.
  void onCancel(CancelReason reason) {}

  /// Invoked at most once when [dispose] detaches upstream links. Errors thrown
  /// here are isolated through `onListenerError` or `Zone.current`.
  void onDispose() {}

  @override
  void cancel([CancelReason? reason]) {
    if (_reason != null) return;
    final resolved = reason ?? const ExternalCancelReason();
    _reason = resolved;
    _detach?.call();
    _detach = null;
    try {
      onCancel(resolved);
    } on Object catch (error, stackTrace) {
      reportCancelListenerError(error, stackTrace, _onListenerError);
    }
    final waiters = _waiters?.values.toList(growable: false);
    _waiters = null;
    if (waiters != null) {
      for (final waiter in waiters) {
        if (!waiter.isCompleted) {
          waiter.complete(resolved);
        }
      }
    }
    final listeners = _listeners;
    _listeners = null;
    if (listeners != null && listeners.isNotEmpty) {
      dispatchCancelListeners(listeners, _onListenerError);
    }
  }

  @override
  void dispose() {
    _detach?.call();
    _detach = null;
    if (_disposed) return;
    _disposed = true;
    try {
      onDispose();
    } on Object catch (error, stackTrace) {
      reportCancelListenerError(error, stackTrace, _onListenerError);
    }
  }
}

/// Mutable trigger that owns and cancels a read-only [CancelToken].
final class CancelSource extends CancelControllerBase {
  /// Creates a source optionally linked to a [parent] token and reporting any
  /// synchronous listener errors to [onListenerError].
  CancelSource({super.parent, super.onListenerError});
}

final class _ControllerTokenView implements CancelToken {
  const _ControllerTokenView(this._controller);
  final CancelController _controller;

  @override
  bool get isCancelled => _controller.isCancelled;

  @override
  CancelReason? get reason => _controller.reason;

  @override
  Future<CancelReason> get whenCancelled => _controller.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) =>
      _controller.addListener(onCancel);
}
