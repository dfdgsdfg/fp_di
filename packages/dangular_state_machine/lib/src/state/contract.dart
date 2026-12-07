/// Signature for zero-argument callbacks.
typedef VoidCallback = void Function();

/// Read-only observable state container.
abstract interface class StateSource<S> {
  /// Current state value, or `null` if no state has been emitted.
  S? get valueOrNull;

  /// Current state value; throws if no state has been emitted.
  S get value;

  /// Whether a state value has been emitted.
  bool get hasValue;

  /// Broadcast stream of emitted state updates.
  Stream<S> get stream;

  /// Registers a synchronous [listener] and returns its detach callback.
  VoidCallback listen(void Function(S state) listener);
}

/// Mutable [StateSource] contract used by state machines and view models.
abstract interface class MutableStateSource<S> implements StateSource<S> {
  /// Publishes [nextState] and notifies active listeners.
  void emit(S nextState);

  /// Closes this state source and releases any listeners or stream backing.
  void close();
}
