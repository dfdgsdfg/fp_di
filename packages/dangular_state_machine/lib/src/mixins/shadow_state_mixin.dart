import '../state_machine_base.dart';

/// Capability interface exposing mutable shadow state of type [U].
abstract interface class ShadowStateAccess<U> {
  /// Current shadow state value.
  U get shadowState;

  /// Updates the shadow state to [value].
  set shadowState(U value);
}

/// Mixin exposing [ShadowStateAccess] as a state machine capability.
mixin ShadowStateMixin<U, S, E> on StateMachineBase<S, E>
    implements ShadowStateAccess<U> {
  U? _shadowState;
  bool _hasShadowState = false;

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
    registerCapability<ShadowStateAccess<U>>(this);
  }

  @override
  T? capability<T extends Object>() {
    if (T == ShadowStateAccess<U>) return this as T;
    return super.capability<T>();
  }
}
