part of 'adapter.dart';

/// Functor and equality-filtering chaining operators on [ValueListenable].
extension ValueListenableAlgebra<T> on ValueListenable<T> {
  /// Constructs a [MapValueListenable] transforming each upstream value.
  SignalValueListenable<R> map<R>(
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
  SignalValueListenable<T> distinct({
    ValueEquals<T>? equals,
    String? debugLabel,
  }) => DistinctValueListenable<T>(
    source: this,
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating chaining operators on [SignalValueListenable] when both
/// `fp_signal` and `fp_listenable` are imported in one library.
extension SignalValueListenableAlgebra<T> on SignalValueListenable<T> {
  /// Constructs a [MapValueListenable] transforming each upstream value.
  SignalValueListenable<R> map<R>(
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
  SignalValueListenable<T> distinct({
    ValueEquals<T>? equals,
    String? debugLabel,
  }) => DistinctValueListenable<T>(
    source: this,
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Combines a 2-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord2<A, B>
    on (ValueListenable<A>, ValueListenable<B>) {
  /// Constructs a [CombiningValueListenable2] yielding `(a, b)`.
  SignalValueListenable<(A, B)> get zip =>
      CombiningValueListenable2<A, B, (A, B)>(
        source1: $1,
        source2: $2,
        combiner: (A a, B b) => (a, b),
      );
}

/// Disambiguating 2-tuple zip when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableRecord2<A, B>
    on (SignalValueListenable<A>, SignalValueListenable<B>) {
  /// Constructs a [CombiningValueListenable2] yielding `(a, b)`.
  SignalValueListenable<(A, B)> get zip =>
      CombiningValueListenable2<A, B, (A, B)>(
        source1: $1,
        source2: $2,
        combiner: (A a, B b) => (a, b),
      );
}

/// Combines a 3-tuple of [ValueListenable] instances into a tuple observable.
extension ValueListenableRecord3<A, B, C>
    on (ValueListenable<A>, ValueListenable<B>, ValueListenable<C>) {
  /// Constructs a [CombiningValueListenable3] yielding `(a, b, c)`.
  SignalValueListenable<(A, B, C)> get zip =>
      CombiningValueListenable3<A, B, C, (A, B, C)>(
        source1: $1,
        source2: $2,
        source3: $3,
        combiner: (A a, B b, C c) => (a, b, c),
      );
}

/// Disambiguating 3-tuple zip when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableRecord3<A, B, C>
    on
        (
          SignalValueListenable<A>,
          SignalValueListenable<B>,
          SignalValueListenable<C>,
        ) {
  /// Constructs a [CombiningValueListenable3] yielding `(a, b, c)`.
  SignalValueListenable<(A, B, C)> get zip =>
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
  SignalValueListenable<(A, B, C, D)> get zip =>
      CombiningValueListenable4<A, B, C, D, (A, B, C, D)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        combiner: (A a, B b, C c, D d) => (a, b, c, d),
      );
}

/// Disambiguating 4-tuple zip when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableRecord4<A, B, C, D>
    on
        (
          SignalValueListenable<A>,
          SignalValueListenable<B>,
          SignalValueListenable<C>,
          SignalValueListenable<D>,
        ) {
  /// Constructs a [CombiningValueListenable4] yielding `(a, b, c, d)`.
  SignalValueListenable<(A, B, C, D)> get zip =>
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
  SignalValueListenable<(A, B, C, D, E)> get zip =>
      CombiningValueListenable5<A, B, C, D, E, (A, B, C, D, E)>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        combiner: (A a, B b, C c, D d, E e) => (a, b, c, d, e),
      );
}

/// Disambiguating 5-tuple zip when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableRecord5<A, B, C, D, E>
    on
        (
          SignalValueListenable<A>,
          SignalValueListenable<B>,
          SignalValueListenable<C>,
          SignalValueListenable<D>,
          SignalValueListenable<E>,
        ) {
  /// Constructs a [CombiningValueListenable5] yielding `(a, b, c, d, e)`.
  SignalValueListenable<(A, B, C, D, E)> get zip =>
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
  SignalValueListenable<(A, B, C, D, E, F)> get zip =>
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

/// Disambiguating 6-tuple zip when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableRecord6<A, B, C, D, E, F>
    on
        (
          SignalValueListenable<A>,
          SignalValueListenable<B>,
          SignalValueListenable<C>,
          SignalValueListenable<D>,
          SignalValueListenable<E>,
          SignalValueListenable<F>,
        ) {
  /// Constructs a [CombiningValueListenable6] yielding `(a, b, c, d, e, f)`.
  SignalValueListenable<(A, B, C, D, E, F)> get zip =>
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
  SignalValueListenable<(A, B, C, D, E, F, G)> get zip =>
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

/// Disambiguating 7-tuple zip when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableRecord7<A, B, C, D, E, F, G>
    on
        (
          SignalValueListenable<A>,
          SignalValueListenable<B>,
          SignalValueListenable<C>,
          SignalValueListenable<D>,
          SignalValueListenable<E>,
          SignalValueListenable<F>,
          SignalValueListenable<G>,
        ) {
  /// Constructs a [CombiningValueListenable7] yielding `(a, b, c, d, e, f, g)`.
  SignalValueListenable<(A, B, C, D, E, F, G)> get zip =>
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
  SignalValueListenable<(A, B, C, D, E, F, G, H)> get zip =>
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

/// Disambiguating 8-tuple zip when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableRecord8<A, B, C, D, E, F, G, H>
    on
        (
          SignalValueListenable<A>,
          SignalValueListenable<B>,
          SignalValueListenable<C>,
          SignalValueListenable<D>,
          SignalValueListenable<E>,
          SignalValueListenable<F>,
          SignalValueListenable<G>,
          SignalValueListenable<H>,
        ) {
  /// Constructs a [CombiningValueListenable8] yielding
  /// `(a, b, c, d, e, f, g, h)`.
  SignalValueListenable<(A, B, C, D, E, F, G, H)> get zip =>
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
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => ValueListenableAlgebra(this).map(
    ((A, B) v) => transform(v.$1, v.$2),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating 2-tuple `mapN` when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableOfRecord2<A, B>
    on SignalValueListenable<(A, B)> {
  /// Spreads the 2-tuple into `(A, B) -> R` via [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => SignalValueListenableAlgebra(this).map(
    ((A, B) v) => transform(v.$1, v.$2),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 3-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord3<A, B, C> on ValueListenable<(A, B, C)> {
  /// Spreads the 3-tuple into `(A, B, C) -> R` via [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => ValueListenableAlgebra(this).map(
    ((A, B, C) v) => transform(v.$1, v.$2, v.$3),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating 3-tuple `mapN` when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableOfRecord3<A, B, C>
    on SignalValueListenable<(A, B, C)> {
  /// Spreads the 3-tuple into `(A, B, C) -> R` via [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => SignalValueListenableAlgebra(this).map(
    ((A, B, C) v) => transform(v.$1, v.$2, v.$3),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 4-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord4<A, B, C, D>
    on ValueListenable<(A, B, C, D)> {
  /// Spreads the 4-tuple into `(A, B, C, D) -> R` via [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => ValueListenableAlgebra(this).map(
    ((A, B, C, D) v) => transform(v.$1, v.$2, v.$3, v.$4),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating 4-tuple `mapN` when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableOfRecord4<A, B, C, D>
    on SignalValueListenable<(A, B, C, D)> {
  /// Spreads the 4-tuple into `(A, B, C, D) -> R` via [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => SignalValueListenableAlgebra(this).map(
    ((A, B, C, D) v) => transform(v.$1, v.$2, v.$3, v.$4),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Spreads a 5-tuple [ValueListenable] into positional arguments.
extension ValueListenableOfRecord5<A, B, C, D, E>
    on ValueListenable<(A, B, C, D, E)> {
  /// Spreads the 5-tuple into `(A, B, C, D, E) -> R` via [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => ValueListenableAlgebra(this).map(
    ((A, B, C, D, E) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating 5-tuple `mapN` when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableOfRecord5<A, B, C, D, E>
    on SignalValueListenable<(A, B, C, D, E)> {
  /// Spreads the 5-tuple into `(A, B, C, D, E) -> R` via [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => SignalValueListenableAlgebra(this).map(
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
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => ValueListenableAlgebra(this).map(
    ((A, B, C, D, E, F) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating 6-tuple `mapN` when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableOfRecord6<A, B, C, D, E, F>
    on SignalValueListenable<(A, B, C, D, E, F)> {
  /// Spreads the 6-tuple into `(A, B, C, D, E, F) -> R` via
  /// [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => SignalValueListenableAlgebra(this).map(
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
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => ValueListenableAlgebra(this).map(
    ((A, B, C, D, E, F, G) v) =>
        transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating 7-tuple `mapN` when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableOfRecord7<A, B, C, D, E, F, G>
    on SignalValueListenable<(A, B, C, D, E, F, G)> {
  /// Spreads the 7-tuple into `(A, B, C, D, E, F, G) -> R` via
  /// [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => SignalValueListenableAlgebra(this).map(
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
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g, H h) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => ValueListenableAlgebra(this).map(
    ((A, B, C, D, E, F, G, H) v) =>
        transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7, v.$8),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating 8-tuple `mapN` when both `fp_signal` and `fp_listenable` are
/// imported.
extension SignalValueListenableOfRecord8<A, B, C, D, E, F, G, H>
    on SignalValueListenable<(A, B, C, D, E, F, G, H)> {
  /// Spreads the 8-tuple into `(A, B, C, D, E, F, G, H) -> R` via
  /// [MapValueListenable].
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g, H h) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  }) => SignalValueListenableAlgebra(this).map(
    ((A, B, C, D, E, F, G, H) v) =>
        transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7, v.$8),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Selective Applicative branching operators over
/// `ValueListenable<SignalChoice<TLeft, TRight>>`.
extension ValueListenableChoiceSelective<TLeft, TRight>
    on ValueListenable<SignalChoice<TLeft, TRight>> {
  /// Constructs a [SelectValueListenable] applying [onLeft] only when
  /// [SignalLeft] is active.
  SignalValueListenable<TRight> select(
    ValueListenable<TRight Function(TLeft value)> onLeft, {
    ValueEquals<TRight>? equals,
    String? debugLabel,
  }) => SelectValueListenable<TLeft, TRight>(
    selector: this,
    onLeft: onLeft,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs a [BranchValueListenable] selecting between [onLeft] and
  /// [onRight].
  SignalValueListenable<TOut> branch<TOut>({
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    required ValueListenable<TOut Function(TRight value)> onRight,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) => BranchValueListenable<TLeft, TRight, TOut>(
    selector: this,
    onLeft: onLeft,
    onRight: onRight,
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating selective choice extensions when both `fp_signal` and
/// `fp_listenable` are imported.
extension SignalValueListenableChoiceSelective<TLeft, TRight>
    on SignalValueListenable<SignalChoice<TLeft, TRight>> {
  /// Constructs a [SelectValueListenable] applying [onLeft] only when
  /// [SignalLeft] is active.
  SignalValueListenable<TRight> select(
    ValueListenable<TRight Function(TLeft value)> onLeft, {
    ValueEquals<TRight>? equals,
    String? debugLabel,
  }) => SelectValueListenable<TLeft, TRight>(
    selector: this,
    onLeft: onLeft,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs a [BranchValueListenable] selecting between [onLeft] and
  /// [onRight].
  SignalValueListenable<TOut> branch<TOut>({
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    required ValueListenable<TOut Function(TRight value)> onRight,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) => BranchValueListenable<TLeft, TRight, TOut>(
    selector: this,
    onLeft: onLeft,
    onRight: onRight,
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Selective Applicative conditional operators over `ValueListenable<bool>`.
extension ValueListenableBoolSelective on ValueListenable<bool> {
  /// Constructs an [IfValueListenable] selecting between [onTrue] and
  /// [onFalse].
  SignalValueListenable<TOut> choose<TOut>({
    required ValueListenable<TOut> onTrue,
    required ValueListenable<TOut> onFalse,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) => IfValueListenable<TOut>(
    condition: this,
    onTrue: onTrue,
    onFalse: onFalse,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs an [IfValueListenable] evaluating [onTrue] only while `true`,
  /// yielding `null` otherwise.
  SignalValueListenable<TOut?> when<TOut>(
    ValueListenable<TOut> onTrue, {
    ValueEquals<TOut?>? equals,
    String? debugLabel,
  }) => IfValueListenable<TOut?>(
    condition: this,
    onTrue: onTrue,
    // Fresh instance per `.when()` so disjoint calls stay separate leaves.
    onFalse: ConstantValueListenable<Null>(null),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating boolean selective extension when both `fp_signal` and
/// `fp_listenable` are imported.
extension SignalValueListenableBoolSelective on SignalValueListenable<bool> {
  /// Constructs an [IfValueListenable] selecting between [onTrue] and
  /// [onFalse].
  SignalValueListenable<TOut> choose<TOut>({
    required ValueListenable<TOut> onTrue,
    required ValueListenable<TOut> onFalse,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) => IfValueListenable<TOut>(
    condition: this,
    onTrue: onTrue,
    onFalse: onFalse,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs an [IfValueListenable] evaluating [onTrue] only while `true`,
  /// yielding `null` otherwise.
  SignalValueListenable<TOut?> when<TOut>(
    ValueListenable<TOut> onTrue, {
    ValueEquals<TOut?>? equals,
    String? debugLabel,
  }) => IfValueListenable<TOut?>(
    condition: this,
    onTrue: onTrue,
    // Fresh instance per `.when()` so disjoint calls stay separate leaves.
    onFalse: ConstantValueListenable<Null>(null),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Selective Applicative fallback operator over nullable `ValueListenable`s.
extension ValueListenableNullableSelective<T extends Object>
    on ValueListenable<T?> {
  /// Constructs an [OrElseValueListenable] yielding `this` when non-null, or
  /// [fallback] otherwise.
  SignalValueListenable<T> orElse(
    ValueListenable<T> fallback, {
    ValueEquals<T>? equals,
    String? debugLabel,
  }) => OrElseValueListenable<T>(
    source: this,
    fallback: fallback,
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Disambiguating nullable selective extension when both `fp_signal` and
/// `fp_listenable` are imported.
extension SignalValueListenableNullableSelective<T extends Object>
    on SignalValueListenable<T?> {
  /// Constructs an [OrElseValueListenable] yielding `this` when non-null, or
  /// [fallback] otherwise.
  SignalValueListenable<T> orElse(
    ValueListenable<T> fallback, {
    ValueEquals<T>? equals,
    String? debugLabel,
  }) => OrElseValueListenable<T>(
    source: this,
    fallback: fallback,
    equals: equals,
    debugLabel: debugLabel,
  );
}
