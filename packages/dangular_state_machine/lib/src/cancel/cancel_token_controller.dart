import 'dart:async';
import 'dart:collection';

import '../state/contract.dart';
import 'contract.dart';

/// Controller that triggers and propagates [CancelToken] cancellation.
final class CancelTokenController implements CancelToken {
  /// Creates a controller optionally linked to a [parent] token.
  CancelTokenController({CancelToken? parent}) {
    _detach = parent?.addListener(
      () => cancel(parent.reason ?? const ExternalCancelReason()),
    );
  }

  final _listeners = LinkedHashSet<VoidCallback>.identity();
  Completer<CancelReason>? _whenCancelledCompleter;
  VoidCallback? _detach;
  CancelReason? _reason;

  /// Read-only [CancelToken] view backed by this controller.
  late final CancelToken token = _TokenView(this);

  @override
  bool get isCancelled => _reason != null;

  @override
  CancelReason? get reason => _reason;

  @override
  Future<CancelReason> get whenCancelled {
    final current = _reason;
    if (current != null) return Future<CancelReason>.value(current);
    return (_whenCancelledCompleter ??= Completer<CancelReason>()).future;
  }

  @override
  VoidCallback addListener(VoidCallback onCancel) {
    if (_reason != null) {
      onCancel();
      return () {};
    }
    // A wrapper gives each registration an independent identity.
    void listener() => onCancel();
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// Cancels this token with optional [reason] and notifies listeners.
  void cancel([CancelReason? reason]) {
    if (_reason != null) return;
    final resolved = reason ?? const ExternalCancelReason();
    _reason = resolved;
    _detach?.call();
    _detach = null;
    final completer = _whenCancelledCompleter;
    _whenCancelledCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(resolved);
    }
    final listeners = List<VoidCallback>.of(_listeners);
    _listeners.clear();
    Object? firstError;
    StackTrace? firstStack;
    for (final listener in listeners) {
      try {
        listener();
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
  }

  /// Detaches from any parent [CancelToken] without triggering cancellation.
  void dispose() {
    _detach?.call();
    _detach = null;
  }
}

final class _TokenView implements CancelToken {
  const _TokenView(this._controller);
  final CancelTokenController _controller;

  @override
  bool get isCancelled => _controller.isCancelled;

  @override
  CancelReason? get reason => _controller.reason;

  @override
  Future<CancelReason> get whenCancelled => _controller.whenCancelled;

  @override
  VoidCallback addListener(VoidCallback onCancel) =>
      _controller.addListener(onCancel);
}
