import 'dart:async';
import 'dart:collection';

import 'contracts.dart';

/// Mutable [StateSource] holding the latest state and notifying listeners.
final class StateCell<S> implements StateSource<S> {
  /// Creates a [StateCell] with an optional [initialState].
  StateCell({S? initialState})
    : _value = initialState,
      _hasValue = initialState != null;

  S? _value;
  bool _hasValue;
  bool _closed = false;
  final _listeners = LinkedHashSet<void Function(S)>.identity();
  StreamController<S>? _controller;

  @override
  S? get valueOrNull => _value;
  @override
  bool get hasValue => _hasValue;
  @override
  S get value {
    if (!_hasValue) throw StateError('No state has been emitted.');
    return _value as S;
  }

  @override
  Stream<S> get stream {
    final existing = _controller;
    if (existing != null) return existing.stream;
    final controller = _controller = StreamController<S>.broadcast();
    if (_closed) unawaited(controller.close());
    return controller.stream;
  }

  @override
  VoidCallback listen(void Function(S state) listener) {
    if (_closed) return () {};
    void registered(S state) => listener(state);
    _listeners.add(registered);
    return () => _listeners.remove(registered);
  }

  /// Updates the stored state to [nextState] and notifies all listeners.
  void emit(S nextState) {
    if (_closed) return;
    _value = nextState;
    _hasValue = true;
    _controller?.add(nextState);
    for (final listener in List<void Function(S)>.of(_listeners)) {
      if (_closed) break;
      if (_listeners.contains(listener)) listener(nextState);
    }
  }

  /// Closes this cell, clears listeners, and closes the broadcast stream.
  void close() {
    if (_closed) return;
    _closed = true;
    _listeners.clear();
    final controller = _controller;
    if (controller != null) unawaited(controller.close());
  }
}
