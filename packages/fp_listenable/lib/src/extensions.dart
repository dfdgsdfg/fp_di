part of 'engine.dart';

/// Functor and equality-filtering chaining operators on [ValueListenable].
extension ValueListenableAlgebra<T> on ValueListenable<T> {
  /// Constructs a [MapValueListenable] transforming each upstream value.
  ValueListenable<R> map<R>(
    R Function(T value) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => MapValueListenable<T, R>(
    source: this,
    transform: transform,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs a [DistinctValueListenable] suppressing equal emissions.
  ValueListenable<T> distinct({ValueEquals<T>? equals, String? debugLabel}) =>
      DistinctValueListenable<T>(
        source: this,
        equals: equals,
        debugLabel: debugLabel,
      );
}

/// Combines a 2-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord2<A, B>
    on (ValueListenable<A>, ValueListenable<B>) {
  /// Constructs a [CombiningValueListenable2] yielding `(a, b)`.
  ValueListenable<(A, B)> get zip => CombiningValueListenable2<A, B, (A, B)>(
    source1: $1,
    source2: $2,
    combiner: (A a, B b) => (a, b),
  );
}

/// Combines a 3-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord3<A, B, C>
    on (ValueListenable<A>, ValueListenable<B>, ValueListenable<C>) {
  /// Constructs a [CombiningValueListenable3] yielding `(a, b, c)`.
  ValueListenable<(A, B, C)> get zip =>
      CombiningValueListenable3<A, B, C, (A, B, C)>(
        source1: $1,
        source2: $2,
        source3: $3,
        combiner: (A a, B b, C c) => (a, b, c),
      );
}

/// Combines a 4-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord4<A, B, C, D>
    on
        (
          ValueListenable<A>,
          ValueListenable<B>,
          ValueListenable<C>,
          ValueListenable<D>,
        ) {
  /// Constructs a [CombiningValueListenable4] yielding `(a, b, c, d)`.
  ValueListenable<(A, B, C, D)> get zip =>
      CombiningValueListenable4<A, B, C, D, (A, B, C, D)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        combiner: (A a, B b, C c, D d) => (a, b, c, d),
      );
}

/// Combines a 5-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord5<A, B, C, D, E>
    on
        (
          ValueListenable<A>,
          ValueListenable<B>,
          ValueListenable<C>,
          ValueListenable<D>,
          ValueListenable<E>,
        ) {
  /// Constructs a [CombiningValueListenable5] yielding `(a, b, c, d, e)`.
  ValueListenable<(A, B, C, D, E)> get zip =>
      CombiningValueListenable5<A, B, C, D, E, (A, B, C, D, E)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        combiner: (A a, B b, C c, D d, E e) => (a, b, c, d, e),
      );
}

/// Combines a 6-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord6<A, B, C, D, E, F>
    on
        (
          ValueListenable<A>,
          ValueListenable<B>,
          ValueListenable<C>,
          ValueListenable<D>,
          ValueListenable<E>,
          ValueListenable<F>,
        ) {
  /// Constructs a [CombiningValueListenable6] yielding `(a, b, c, d, e, f)`.
  ValueListenable<(A, B, C, D, E, F)> get zip =>
      CombiningValueListenable6<A, B, C, D, E, F, (A, B, C, D, E, F)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        source6: $6,
        combiner: (A a, B b, C c, D d, E e, F f) => (a, b, c, d, e, f),
      );
}

/// Combines a 7-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord7<A, B, C, D, E, F, G>
    on
        (
          ValueListenable<A>,
          ValueListenable<B>,
          ValueListenable<C>,
          ValueListenable<D>,
          ValueListenable<E>,
          ValueListenable<F>,
          ValueListenable<G>,
        ) {
  /// Constructs a [CombiningValueListenable7] yielding `(a, b, c, d, e, f, g)`.
  ValueListenable<(A, B, C, D, E, F, G)> get zip =>
      CombiningValueListenable7<A, B, C, D, E, F, G, (A, B, C, D, E, F, G)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        source6: $6,
        source7: $7,
        combiner: (A a, B b, C c, D d, E e, F f, G g) => (a, b, c, d, e, f, g),
      );
}

/// Combines an 8-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord8<A, B, C, D, E, F, G, H>
    on
        (
          ValueListenable<A>,
          ValueListenable<B>,
          ValueListenable<C>,
          ValueListenable<D>,
          ValueListenable<E>,
          ValueListenable<F>,
          ValueListenable<G>,
          ValueListenable<H>,
        ) {
  /// Constructs a [CombiningValueListenable8] yielding
  /// `(a, b, c, d, e, f, g, h)`.
  ValueListenable<(A, B, C, D, E, F, G, H)> get zip =>
      CombiningValueListenable8<
        A,
        B,
        C,
        D,
        E,
        F,
        G,
        H,
        (A, B, C, D, E, F, G, H)
      >(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        source6: $6,
        source7: $7,
        source8: $8,
        combiner: (A a, B b, C c, D d, E e, F f, G g, H h) =>
            (a, b, c, d, e, f, g, h),
      );
}

/// Spreads a 2-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord2<A, B> on ValueListenable<(A, B)> {
  /// Spreads the 2-tuple into `(A, B) -> R` via [MapValueListenable].
  ValueListenable<R> mapN<R>(
    R Function(A a, B b) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B) v) => transform(v.$1, v.$2),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 3-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord3<A, B, C> on ValueListenable<(A, B, C)> {
  /// Spreads the 3-tuple into `(A, B, C) -> R` via [MapValueListenable].
  ValueListenable<R> mapN<R>(
    R Function(A a, B b, C c) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C) v) => transform(v.$1, v.$2, v.$3),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 4-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord4<A, B, C, D>
    on ValueListenable<(A, B, C, D)> {
  /// Spreads the 4-tuple into `(A, B, C, D) -> R` via [MapValueListenable].
  ValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D) v) => transform(v.$1, v.$2, v.$3, v.$4),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 5-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord5<A, B, C, D, E>
    on ValueListenable<(A, B, C, D, E)> {
  /// Spreads the 5-tuple into `(A, B, C, D, E) -> R` via [MapValueListenable].
  ValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 6-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord6<A, B, C, D, E, F>
    on ValueListenable<(A, B, C, D, E, F)> {
  /// Spreads the 6-tuple into `(A, B, C, D, E, F) -> R` via
  /// [MapValueListenable].
  ValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E, F) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 7-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord7<A, B, C, D, E, F, G>
    on ValueListenable<(A, B, C, D, E, F, G)> {
  /// Spreads the 7-tuple into `(A, B, C, D, E, F, G) -> R` via
  /// [MapValueListenable].
  ValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E, F, G) v) =>
        transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads an 8-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord8<A, B, C, D, E, F, G, H>
    on ValueListenable<(A, B, C, D, E, F, G, H)> {
  /// Spreads the 8-tuple into `(A, B, C, D, E, F, G, H) -> R` via
  /// [MapValueListenable].
  ValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g, H h) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E, F, G, H) v) =>
        transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7, v.$8),
    equals: equals,
    debugLabel: debugLabel,
  );
}
