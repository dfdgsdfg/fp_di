import 'package:fp_cancel/fp_cancel.dart';
import 'package:fp_signal/fp_signal.dart';

export 'package:fp_cancel/fp_cancel.dart';

/// Unique identity grouping related commands for cross-command cancellation.
final class CancelGroup extends UniqueIdentityKey {
  /// Creates a unique cancellation group with an optional [debugLabel].
  CancelGroup([super.debugLabel]);

  @override
  String toString() => debugLabel == null
      ? 'CancelGroup#${identityHashCode(this)}'
      : 'CancelGroup($debugLabel)';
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

/// Creates a lazy [CancelToken] that cancels synchronously when [predicate]
/// becomes `true` while observed by an active listener or when polled.
///
/// Unobserved `true -> false` pulses are intentionally not retained so the
/// token holds no listener on [predicate] without an active consumer.
CancelToken cancelTokenWhen(Signal<bool> predicate, {CancelReason? reason}) {
  final resolvedReason =
      reason ?? SignalCancelReason(_signalDebugLabel(predicate));
  if (predicate.value) return CancelToken.cancelled(resolvedReason);
  return _SignalCancelToken(predicate, resolvedReason).token;
}

/// Bridges a boolean [Signal] into a cooperative [CancelToken].
extension SignalCancelBridge on Signal<bool> {
  /// Returns a [CancelToken] that latches on the first observed `true` value
  /// while a listener is attached or when polled via `isCancelled`/`reason`.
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
    return _CancelTokenSignal<bool>(
      this,
      _readBool,
      _cancelTokenBoolIdentityCache,
      'CancelToken.isCancelled',
      debugLabel: debugLabel,
    );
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
      _cancelTokenReasonIdentityCache,
      'CancelToken.reason',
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

final class _SignalCancelToken extends CancelTokenBase {
  _SignalCancelToken(Signal<bool> predicate, this._signalReason)
    : _predicate = predicate;

  Signal<bool>? _predicate;
  final CancelReason _signalReason;

  @override
  CancelReason? pollReason() {
    final predicate = _predicate;
    if (predicate != null && predicate.value) {
      _predicate = null;
      return _signalReason;
    }
    return null;
  }

  @override
  void onAttach() {
    final predicate = _predicate;
    if (predicate == null) return;
    predicate.addListener(_onSignalChanged);
    if (predicate.value) {
      completeCancel(_signalReason);
    }
  }

  @override
  void onDetach({required bool terminal}) {
    _predicate?.removeListener(_onSignalChanged);
    if (terminal) {
      _predicate = null;
    }
  }

  void _onSignalChanged() {
    final predicate = _predicate;
    if (predicate != null && predicate.value) {
      completeCancel(_signalReason);
    }
  }
}

final Expando<UniqueIdentityKey> _cancelTokenBoolIdentityCache =
    Expando<UniqueIdentityKey>(
      'dangular_state_machine.cancelTokenBoolIdentity',
    );

final Expando<UniqueIdentityKey> _cancelTokenReasonIdentityCache =
    Expando<UniqueIdentityKey>(
      'dangular_state_machine.cancelTokenReasonIdentity',
    );

final class _CancelTokenSignal<T> implements SignalBridge<T> {
  _CancelTokenSignal(
    this._token,
    this._select,
    this._identityCache,
    this._defaultIdentityLabel, {
    this.debugLabel,
  });

  final CancelToken _token;
  final T Function(CancelToken token) _select;
  final Expando<UniqueIdentityKey> _identityCache;
  final String _defaultIdentityLabel;
  final _listeners = <SignalListener>[];
  CancelListener? _detach;

  @override
  final String? debugLabel;

  @override
  UniqueIdentityKey get sourceIdentity =>
      _identityCache[_token] ??= UniqueIdentityKey(_defaultIdentityLabel);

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
