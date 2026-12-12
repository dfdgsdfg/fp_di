/// A zero-dependency tagged sum value for conditional [Dependency] branching.
///
/// {@category Dependency}
sealed class DiChoice<L, R> {
  /// Creates a choice value. Use [DiChoice.left] or [DiChoice.right].
  const DiChoice();

  /// Creates the left branch variant holding [value].
  const factory DiChoice.left(L value) = DiLeft<L, R>;

  /// Creates the right branch variant holding [value].
  const factory DiChoice.right(R value) = DiRight<L, R>;
}

/// The left variant of [DiChoice], carrying [value].
///
/// {@category Dependency}
final class DiLeft<L, R> extends DiChoice<L, R> {
  /// Creates a left variant with [value].
  const DiLeft(this.value);

  /// Payload carried when the left branch runs.
  final L value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DiLeft<Object?, Object?> && other.value == value);

  @override
  int get hashCode => Object.hash(DiLeft, value);

  @override
  String toString() => 'DiLeft($value)';
}

/// The right variant of [DiChoice], carrying [value].
///
/// {@category Dependency}
final class DiRight<L, R> extends DiChoice<L, R> {
  /// Creates a right variant with [value].
  const DiRight(this.value);

  /// Payload carried when the right branch runs or short-circuits.
  final R value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DiRight<Object?, Object?> && other.value == value);

  @override
  int get hashCode => Object.hash(DiRight, value);

  @override
  String toString() => 'DiRight($value)';
}
