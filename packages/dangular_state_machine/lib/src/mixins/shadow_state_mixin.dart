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

  @override
  T? capability<T extends Object>() {
    if (isCapabilityLookupClosed(this)) return null;
    final registered = super.capability<T>();
    if (registered != null) return registered;
    if (T != Object && _shadowAdapter is T) {
      return _shadowAdapter as T;
    }
    return null;
  }
}

final class _ShadowStateAdapter<U> implements ShadowStateAccess<U> {
  _ShadowStateAdapter(this._host);
  final ShadowStateAccess<U> _host;

  @override
  U get shadowState => _host.shadowState;

  @override
  set shadowState(U value) => _host.shadowState = value;
}
