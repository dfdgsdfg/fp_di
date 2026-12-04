part of 'engine.dart';

/// Custom equality predicate for filtering redundant updates.
typedef ValueEquals<T> = bool Function(T previous, T next);

/// Pure immutable constant observable (identity unit for algebraic laws).
final class ConstantValueListenable<T> implements ValueListenable<T> {
  /// Creates a constant observable holding [value].
  const ConstantValueListenable(this.value, {this.debugLabel});

  @override
  final T value;

  /// Optional label used by static graph diagnostics.
  final String? debugLabel;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Entry-point constructors for constant [ValueListenable] instances.
abstract final class ValueListenables {
  /// Creates a [ConstantValueListenable] holding [value].
  static ValueListenable<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantValueListenable<T>(value, debugLabel: debugLabel);
}
