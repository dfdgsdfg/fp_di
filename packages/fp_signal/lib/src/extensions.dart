part of 'engine.dart';

/// Functor and equality-filtering chaining operators on [Signal].
extension SignalAlgebra<T> on Signal<T> {
  /// Constructs a [MapSignal] transforming each upstream value.
  Signal<R> map<R>(
    R Function(T value) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => MapSignal<T, R>(
    source: this,
    transform: transform,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs a [DistinctSignal] suppressing equal emissions.
  Signal<T> distinct({SignalEquals<T>? equals, String? debugLabel}) =>
      DistinctSignal<T>(source: this, equals: equals, debugLabel: debugLabel);
}

/// Combines a 2-tuple of [Signal] instances into a tuple signal.
extension SignalRecord2<A, B> on (Signal<A>, Signal<B>) {
  /// Constructs a [CombiningSignal2] yielding `(a, b)`.
  Signal<(A, B)> get zip => CombiningSignal2<A, B, (A, B)>(
    source1: $1,
    source2: $2,
    combiner: (A a, B b) => (a, b),
  );
}

/// Combines a 3-tuple of [Signal] instances into a tuple signal.
extension SignalRecord3<A, B, C> on (Signal<A>, Signal<B>, Signal<C>) {
  /// Constructs a [CombiningSignal3] yielding `(a, b, c)`.
  Signal<(A, B, C)> get zip => CombiningSignal3<A, B, C, (A, B, C)>(
    source1: $1,
    source2: $2,
    source3: $3,
    combiner: (A a, B b, C c) => (a, b, c),
  );
}

/// Combines a 4-tuple of [Signal] instances into a tuple signal.
extension SignalRecord4<A, B, C, D>
    on (Signal<A>, Signal<B>, Signal<C>, Signal<D>) {
  /// Constructs a [CombiningSignal4] yielding `(a, b, c, d)`.
  Signal<(A, B, C, D)> get zip => CombiningSignal4<A, B, C, D, (A, B, C, D)>(
    source1: $1,
    source2: $2,
    source3: $3,
    source4: $4,
    combiner: (A a, B b, C c, D d) => (a, b, c, d),
  );
}

/// Combines a 5-tuple of [Signal] instances into a tuple signal.
extension SignalRecord5<A, B, C, D, E>
    on (Signal<A>, Signal<B>, Signal<C>, Signal<D>, Signal<E>) {
  /// Constructs a [CombiningSignal5] yielding `(a, b, c, d, e)`.
  Signal<(A, B, C, D, E)> get zip =>
      CombiningSignal5<A, B, C, D, E, (A, B, C, D, E)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        combiner: (A a, B b, C c, D d, E e) => (a, b, c, d, e),
      );
}

/// Combines a 6-tuple of [Signal] instances into a tuple signal.
extension SignalRecord6<A, B, C, D, E, F>
    on (Signal<A>, Signal<B>, Signal<C>, Signal<D>, Signal<E>, Signal<F>) {
  /// Constructs a [CombiningSignal6] yielding `(a, b, c, d, e, f)`.
  Signal<(A, B, C, D, E, F)> get zip =>
      CombiningSignal6<A, B, C, D, E, F, (A, B, C, D, E, F)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        source6: $6,
        combiner: (A a, B b, C c, D d, E e, F f) => (a, b, c, d, e, f),
      );
}

/// Combines a 7-tuple of [Signal] instances into a tuple signal.
extension SignalRecord7<A, B, C, D, E, F, G>
    on
        (
          Signal<A>,
          Signal<B>,
          Signal<C>,
          Signal<D>,
          Signal<E>,
          Signal<F>,
          Signal<G>,
        ) {
  /// Constructs a [CombiningSignal7] yielding `(a, b, c, d, e, f, g)`.
  Signal<(A, B, C, D, E, F, G)> get zip =>
      CombiningSignal7<A, B, C, D, E, F, G, (A, B, C, D, E, F, G)>(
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

/// Combines an 8-tuple of [Signal] instances into a tuple signal.
extension SignalRecord8<A, B, C, D, E, F, G, H>
    on
        (
          Signal<A>,
          Signal<B>,
          Signal<C>,
          Signal<D>,
          Signal<E>,
          Signal<F>,
          Signal<G>,
          Signal<H>,
        ) {
  /// Constructs a [CombiningSignal8] yielding `(a, b, c, d, e, f, g, h)`.
  Signal<(A, B, C, D, E, F, G, H)> get zip =>
      CombiningSignal8<A, B, C, D, E, F, G, H, (A, B, C, D, E, F, G, H)>(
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

/// Spreads a 2-tuple [Signal] into positional arguments.
extension SignalOfRecord2<A, B> on Signal<(A, B)> {
  /// Spreads the 2-tuple into `(A, B) -> R` via [MapSignal].
  Signal<R> mapN<R>(
    R Function(A a, B b) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B) v) => transform(v.$1, v.$2),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 3-tuple [Signal] into positional arguments.
extension SignalOfRecord3<A, B, C> on Signal<(A, B, C)> {
  /// Spreads the 3-tuple into `(A, B, C) -> R` via [MapSignal].
  Signal<R> mapN<R>(
    R Function(A a, B b, C c) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C) v) => transform(v.$1, v.$2, v.$3),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 4-tuple [Signal] into positional arguments.
extension SignalOfRecord4<A, B, C, D> on Signal<(A, B, C, D)> {
  /// Spreads the 4-tuple into `(A, B, C, D) -> R` via [MapSignal].
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D) v) => transform(v.$1, v.$2, v.$3, v.$4),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 5-tuple [Signal] into positional arguments.
extension SignalOfRecord5<A, B, C, D, E> on Signal<(A, B, C, D, E)> {
  /// Spreads the 5-tuple into `(A, B, C, D, E) -> R` via [MapSignal].
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 6-tuple [Signal] into positional arguments.
extension SignalOfRecord6<A, B, C, D, E, F> on Signal<(A, B, C, D, E, F)> {
  /// Spreads the 6-tuple into `(A, B, C, D, E, F) -> R` via [MapSignal].
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E, F) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 7-tuple [Signal] into positional arguments.
extension SignalOfRecord7<A, B, C, D, E, F, G>
    on Signal<(A, B, C, D, E, F, G)> {
  /// Spreads the 7-tuple into `(A, B, C, D, E, F, G) -> R` via [MapSignal].
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E, F, G) v) =>
        transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads an 8-tuple [Signal] into positional arguments.
extension SignalOfRecord8<A, B, C, D, E, F, G, H>
    on Signal<(A, B, C, D, E, F, G, H)> {
  /// Spreads the 8-tuple into `(A, B, C, D, E, F, G, H) -> R` via [MapSignal].
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g, H h) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) => map(
    ((A, B, C, D, E, F, G, H) v) =>
        transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7, v.$8),
    equals: equals,
    debugLabel: debugLabel,
  );
}
