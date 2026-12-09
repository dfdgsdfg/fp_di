/// Lazy Rose tree pairing a generated [value] with lazily evaluated shrunk
/// [children] so `map`, `flatMap`, and `where` preserve generator invariants.
final class ShrinkTree<T> {
  /// Value at this node of the shrink tree.
  final T value;

  /// Lazily evaluated smaller or simpler candidate subtrees.
  final Iterable<ShrinkTree<T>> children;

  /// Creates a [ShrinkTree] node with [value] and optional [children].
  const ShrinkTree(this.value, [this.children = const []]);

  /// Creates a leaf [ShrinkTree] with no [children].
  const ShrinkTree.singleton(this.value) : children = const [];

  /// Unfolds a lazy [ShrinkTree] from [root] using a stateless [shrinkStep]
  /// function that produces strictly simpler candidate values.
  static ShrinkTree<T> expand<T>(
    T root,
    Iterable<T> Function(T value) shrinkStep,
  ) => ShrinkTree<T>(
    root,
    _LazyIterable<ShrinkTree<T>>(() sync* {
      for (final next in shrinkStep(root)) {
        yield ShrinkTree.expand<T>(next, shrinkStep);
      }
    }),
  );

  /// Transforms this tree lazily by applying [transform] to [value] and all
  /// descendant [children].
  ShrinkTree<R> map<R>(R Function(T value) transform) => ShrinkTree<R>(
    transform(value),
    _LazyIterable<ShrinkTree<R>>(() sync* {
      for (final child in children) {
        yield child.map<R>(transform);
      }
    }),
  );

  /// Monadic bind over [ShrinkTree], shrinking the outer [T] choice before
  /// shrinking the inner [R] tree so dependent invariants stay intact.
  ShrinkTree<R> flatMap<R>(ShrinkTree<R> Function(T value) next) {
    final inner = next(value);
    return ShrinkTree<R>(
      inner.value,
      _LazyIterable<ShrinkTree<R>>(() sync* {
        for (final outerChild in children) {
          yield outerChild.flatMap<R>(next);
        }
        for (final innerChild in inner.children) {
          yield innerChild;
        }
      }),
    );
  }

  /// Returns a filtered view of this tree containing only nodes satisfying
  /// [predicate], or `null` if [value] itself fails [predicate].
  ShrinkTree<T>? where(bool Function(T value) predicate) {
    if (!predicate(value)) return null;
    return ShrinkTree<T>(
      value,
      _LazyIterable<ShrinkTree<T>>(() sync* {
        for (final child in children) {
          final filtered = child.where(predicate);
          if (filtered != null) yield filtered;
        }
      }),
    );
  }
}

final class _LazyIterable<T> extends Iterable<T> {
  final Iterable<T> Function() _factory;

  const _LazyIterable(this._factory);

  @override
  Iterator<T> get iterator => _factory().iterator;
}
