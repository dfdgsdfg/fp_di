import 'dart:collection';

import 'contracts.dart';

/// Cooperative cancellation token observed by running commands.
abstract interface class CancelToken {
  /// Whether cancellation has been triggered.
  bool get isCancelled;

  /// Registers [onCancel] and returns a callback that detaches it.
  VoidCallback addListener(VoidCallback onCancel);
}

/// Controller that triggers and propagates [CancelToken] cancellation.
final class CancelTokenController implements CancelToken {
  /// Creates a controller optionally linked to a [parent] token.
  CancelTokenController({CancelToken? parent}) {
    _detach = parent?.addListener(cancel);
  }

  final _listeners = LinkedHashSet<VoidCallback>.identity();
  VoidCallback? _detach;
  bool _cancelled = false;

  /// Read-only [CancelToken] view backed by this controller.
  CancelToken get token => _TokenView(this);

  @override
  bool get isCancelled => _cancelled;

  @override
  VoidCallback addListener(VoidCallback onCancel) {
    if (_cancelled) {
      onCancel();
      return () {};
    }
    // A wrapper gives each registration an independent identity.
    void listener() => onCancel();
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// Cancels this token and invokes all registered listeners.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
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
  VoidCallback addListener(VoidCallback onCancel) =>
      _controller.addListener(onCancel);
}
