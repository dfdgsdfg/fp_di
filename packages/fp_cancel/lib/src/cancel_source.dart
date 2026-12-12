import 'dart:async';
import 'dart:collection';

import 'cancel_token.dart';

/// Mutable trigger that owns and cancels a read-only [CancelToken].
final class CancelSource implements CancelToken {
  /// Creates a source optionally linked to a [parent] token.
  CancelSource({CancelToken? parent}) {
    _detach = parent?.addListener(
      () => cancel(parent.reason ?? const ExternalCancelReason()),
    );
  }

  final _listeners = LinkedHashSet<CancelListener>.identity();
  Completer<CancelReason>? _whenCancelledCompleter;
  CancelListener? _detach;
  CancelReason? _reason;

  /// Read-only [CancelToken] view backed by this source.
  late final CancelToken token = _SourceTokenView(this);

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
  CancelListener addListener(CancelListener onCancel) {
    if (_reason != null) {
      onCancel();
      return () {};
    }
    // A wrapper gives each registration an independent identity.
    void listener() => onCancel();
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// Cancels [token] with optional [reason] and notifies listeners.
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
    final listeners = List<CancelListener>.of(_listeners);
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

final class _SourceTokenView implements CancelToken {
  const _SourceTokenView(this._source);
  final CancelSource _source;

  @override
  bool get isCancelled => _source.isCancelled;

  @override
  CancelReason? get reason => _source.reason;

  @override
  Future<CancelReason> get whenCancelled => _source.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) =>
      _source.addListener(onCancel);
}
