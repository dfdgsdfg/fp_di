import '../machine/command_state_machine.dart';
import 'contract.dart';

/// Mixin exposing [ShadowStateAccess] as a state machine capability.
mixin ShadowStateMixin<U, S, E> on CommandStateMachine<S, E>
    implements ShadowStateAccess<U> {
  U? _shadowState;
  bool _hasShadowState = false;
  late final _ShadowStateAdapter<U> _shadowAdapter = _ShadowStateAdapter<U>(
    this,
  );
  late final _ShadowStateAdapter<U> _cleanupShadowAdapter =
      _ShadowStateAdapter<U>(this, allowDuringDisposing: true);

  @override
  U get shadowState {
    if (!_hasShadowState) {
      throw StateError('No shadow state has been assigned.');
    }
    return _shadowState as U;
  }

  @override
  set shadowState(U value) {
    if (isDisposing || isDisposed) return;
    _shadowState = value;
    _hasShadowState = true;
  }

  void _setShadowStateForCleanup(U value) {
    if (isDisposed) return;
    _shadowState = value;
    _hasShadowState = true;
  }

  @override
  T? capability<T extends Object>() {
    if (isCapabilityLookupClosed(this)) return null;
    final registered = super.capability<T>();
    if (registered != null) return registered;
    final adapter = isDisposing ? _cleanupShadowAdapter : _shadowAdapter;
    if (T != Object && adapter is T) {
      return adapter as T;
    }
    return null;
  }
}

final class _ShadowStateAdapter<U> implements ShadowStateAccess<U> {
  _ShadowStateAdapter(this._host, {this.allowDuringDisposing = false});
  final ShadowStateMixin<U, dynamic, dynamic> _host;
  final bool allowDuringDisposing;

  @override
  U get shadowState => _host.shadowState;

  @override
  set shadowState(U value) {
    if (allowDuringDisposing) {
      _host._setShadowStateForCleanup(value);
    } else {
      _host.shadowState = value;
    }
  }
}
