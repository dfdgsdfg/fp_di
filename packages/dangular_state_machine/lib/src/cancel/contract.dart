import 'dart:async';
import 'dart:collection';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:fp_signal/fp_signal.dart';

export 'package:fp_cancel/fp_cancel.dart';

/// Immutable identity grouping related commands for cross-command cancellation.
final class CancelGroup {
  /// Creates a cancellation group with an optional [debugLabel].
  const CancelGroup([this.debugLabel]);

  /// Optional label shown in diagnostics and string representations.
  final String? debugLabel;

  @override
  String toString() =>
      debugLabel == null ? 'CancelGroup()' : 'CancelGroup($debugLabel)';
}

/// Cancellation when a `restartable` command supersedes an active run.
final class SupersededCancelReason extends CancelReason {
  /// Creates a supersession cancellation reason with optional [byEvent].
  const SupersededCancelReason([this.byEvent]);

  /// Incoming event that superseded the cancelled execution.
  final Object? byEvent;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SupersededCancelReason && other.byEvent == byEvent;

  @override
  int get hashCode => Object.hash(SupersededCancelReason, byEvent);

  @override
  String toString() => 'SupersededCancelReason($byEvent)';
}

/// Cancellation propagated to every command subscribed to [group].
final class GroupCancelReason extends CancelReason {
  /// Creates a group cancellation reason for [group] and optional [byEvent].
  const GroupCancelReason(this.group, [this.byEvent]);

  /// Group whose generation was cancelled.
  final CancelGroup group;

  /// Optional triggering event that initiated group cancellation.
  final Object? byEvent;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GroupCancelReason &&
          other.group == group &&
          other.byEvent == byEvent;

  @override
  int get hashCode => Object.hash(GroupCancelReason, group, byEvent);

  @override
  String toString() => 'GroupCancelReason($group, $byEvent)';
}

/// Cancellation triggered when an observed `Signal<bool>` transitioned `true`.
final class SignalCancelReason extends CancelReason {
  /// Creates a signal cancellation reason with an optional [label].
  const SignalCancelReason([this.label]);

  /// Optional debug label of the triggering signal.
  final String? label;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SignalCancelReason && other.label == label;

  @override
  int get hashCode => Object.hash(SignalCancelReason, label);

  @override
  String toString() => 'SignalCancelReason($label)';
}

/// Creates a first-hitting-time [CancelToken] that cancels synchronously when
/// [predicate] becomes `true`.
CancelToken cancelTokenWhen(Signal<bool> predicate, {CancelReason? reason}) {
  final resolvedReason =
      reason ?? SignalCancelReason(_signalDebugLabel(predicate));
  if (predicate.value) return CancelToken.cancelled(resolvedReason);
  return _SignalCancelToken(predicate, resolvedReason);
}

/// Bridges a boolean [Signal] into a cooperative [CancelToken].
extension SignalCancelBridge on Signal<bool> {
  /// Returns a [CancelToken] that latches on the first `true` value of this
  /// signal.
  CancelToken toCancelToken({CancelReason? reason}) =>
      cancelTokenWhen(this, reason: reason);
}

/// Exposes [CancelToken] transitions as synchronous reactive `fp_signal` nodes.
extension CancelTokenSignalBridge on CancelToken {
  /// Exposes cancellation state as a synchronous reactive `Signal<bool>`.
  Signal<bool> asSignal({String? debugLabel}) {
    if (identical(this, CancelToken.never)) {
      return debugLabel == null
          ? const ConstantSignal<bool>(false)
          : ConstantSignal<bool>(false, debugLabel: debugLabel);
    }
    if (isCancelled) {
      return debugLabel == null
          ? const ConstantSignal<bool>(true)
          : ConstantSignal<bool>(true, debugLabel: debugLabel);
    }
    return _CancelTokenSignal<bool>(this, _readBool, debugLabel: debugLabel);
  }

  /// Exposes the winning [CancelReason] as a reactive `Signal<CancelReason?>`.
  Signal<CancelReason?> asReasonSignal({String? debugLabel}) {
    if (identical(this, CancelToken.never)) {
      return debugLabel == null
          ? const ConstantSignal<CancelReason?>(null)
          : ConstantSignal<CancelReason?>(null, debugLabel: debugLabel);
    }
    final current = reason;
    if (current != null) {
      return ConstantSignal<CancelReason?>(current, debugLabel: debugLabel);
    }
    return _CancelTokenSignal<CancelReason?>(
      this,
      _readReason,
      debugLabel: debugLabel,
    );
  }
}

bool _readBool(CancelToken token) => token.isCancelled;
CancelReason? _readReason(CancelToken token) => token.reason;

String? _signalDebugLabel(Signal<bool> predicate) => switch (predicate) {
  final BatchSignalNotifiable<bool> signal => signal.debugLabel,
  final SignalBridge<bool> bridge => bridge.debugLabel,
  final ConstantSignal<bool> constant => constant.debugLabel,
  _ => null,
};

void _noop() {}

void _dispatchListeners(LinkedHashSet<CancelListener> listeners) {
  if (listeners.isEmpty) return;
  final snapshot = List<CancelListener>.of(listeners);
  listeners.clear();
  Object? firstError;
  StackTrace? firstStack;
  for (final listener in snapshot) {
    try {
      listener();
    } catch (error, stack) {
      firstError ??= error;
      firstStack ??= stack;
    }
  }
  if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
}

final class _SignalCancelToken implements CancelToken {
  _SignalCancelToken(Signal<bool> predicate, this._signalReason)
    : _predicate = predicate;

  Signal<bool>? _predicate;
  final CancelReason _signalReason;
  final _listeners = LinkedHashSet<CancelListener>.identity();
  Completer<CancelReason>? _whenCancelledCompleter;
  CancelReason? _latchedReason;
  bool _attached = false;

  @override
  bool get isCancelled => reason != null;

  @override
  CancelReason? get reason {
    if (_latchedReason != null) return _latchedReason;
    final predicate = _predicate;
    if (predicate != null && predicate.value) {
      _latch(_signalReason);
      return _latchedReason;
    }
    return null;
  }

  @override
  Future<CancelReason> get whenCancelled {
    final current = reason;
    if (current != null) return Future<CancelReason>.value(current);
    _whenCancelledCompleter ??= Completer<CancelReason>();
    _ensureAttached();
    return _whenCancelledCompleter!.future;
  }

  @override
  CancelListener addListener(CancelListener onCancel) {
    if (reason != null) {
      onCancel();
      return _noop;
    }
    void wrapper() => onCancel();
    _listeners.add(wrapper);
    _ensureAttached();
    if (_latchedReason != null && _listeners.remove(wrapper)) {
      onCancel();
      return _noop;
    }
    return () {
      if (_listeners.remove(wrapper) && _listeners.isEmpty) {
        _maybeDetach();
      }
    };
  }

  void _onSignalChanged() {
    if (_latchedReason != null) return;
    final predicate = _predicate;
    if (predicate != null && predicate.value) {
      _latch(_signalReason);
    }
  }

  void _ensureAttached() {
    if (_latchedReason != null || _attached) return;
    final predicate = _predicate;
    if (predicate == null) return;
    _attached = true;
    predicate.addListener(_onSignalChanged);
    if (predicate.value) {
      _latch(_signalReason);
    }
  }

  void _maybeDetach() {
    if (_latchedReason != null ||
        _listeners.isNotEmpty ||
        _whenCancelledCompleter != null ||
        !_attached) {
      return;
    }
    _predicate?.removeListener(_onSignalChanged);
    _attached = false;
  }

  void _latch(CancelReason cancelReason) {
    if (_latchedReason != null) return;
    _latchedReason = cancelReason;
    if (_attached) {
      _predicate?.removeListener(_onSignalChanged);
      _attached = false;
    }
    _predicate = null;
    final completer = _whenCancelledCompleter;
    _whenCancelledCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(cancelReason);
    }
    _dispatchListeners(_listeners);
  }
}

final class _CancelTokenSignal<T> implements SignalBridge<T> {
  _CancelTokenSignal(this._token, this._select, {this.debugLabel});

  final CancelToken _token;
  final T Function(CancelToken token) _select;
  final _listeners = <SignalListener>[];
  CancelListener? _detach;

  @override
  final String? debugLabel;

  @override
  Object get sourceIdentity => _token;

  @override
  T get value => _select(_token);

  @override
  void addListener(SignalListener listener) {
    if (_token.isCancelled) return;
    _listeners.add(listener);
    _detach ??= _token.addListener(_onCancelled);
  }

  void _onCancelled() {
    _detach = null;
    if (_listeners.isEmpty) return;
    final snapshot = List<SignalListener>.of(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  @override
  void removeListener(SignalListener listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty && _detach != null) {
      final detach = _detach!;
      _detach = null;
      detach();
    }
  }
}
