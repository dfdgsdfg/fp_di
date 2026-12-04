part of 'engine.dart';

/// Synchronous listener callback invoked when a [Signal] notifies dependents.
typedef SignalListener = void Function();

/// Custom equality predicate for filtering redundant updates.
typedef SignalEquals<T> = bool Function(T previous, T next);

/// Synchronous time-varying value (`Time -> T`) supporting direct lookup and
/// push invalidation callbacks.
abstract interface class Signal<T> {
  /// Current value at the caller's observation point.
  T get value;

  /// Registers [listener] to be notified when the signal changes.
  void addListener(SignalListener listener);

  /// Unregisters a previously added [listener].
  void removeListener(SignalListener listener);
}

/// Pure immutable constant signal (identity unit for algebraic laws).
base class ConstantSignal<T> implements Signal<T> {
  /// Creates a constant signal holding [value].
  const ConstantSignal(this.value, {this.debugLabel});

  @override
  final T value;

  /// Optional label used by static graph diagnostics.
  final String? debugLabel;

  @override
  void addListener(SignalListener listener) {}

  @override
  void removeListener(SignalListener listener) {}
}

/// Entry-point constructors for constant [Signal] instances.
abstract final class Signals {
  /// Creates a [ConstantSignal] holding [value].
  static Signal<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantSignal<T>(value, debugLabel: debugLabel);
}
