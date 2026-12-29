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
  /// Constructs a tuple [Signal] yielding `(a, b)`.
  Signal<(A, B)> get zip => _ZipSignal2<A, B>(source1: $1, source2: $2);
}

/// Combines a 3-tuple of [Signal] instances into a tuple signal.
extension SignalRecord3<A, B, C> on (Signal<A>, Signal<B>, Signal<C>) {
  /// Constructs a tuple [Signal] yielding `(a, b, c)`.
  Signal<(A, B, C)> get zip =>
      _ZipSignal3<A, B, C>(source1: $1, source2: $2, source3: $3);
}

/// Combines a 4-tuple of [Signal] instances into a tuple signal.
extension SignalRecord4<A, B, C, D>
    on (Signal<A>, Signal<B>, Signal<C>, Signal<D>) {
  /// Constructs a tuple [Signal] yielding `(a, b, c, d)`.
  Signal<(A, B, C, D)> get zip => _ZipSignal4<A, B, C, D>(
    source1: $1,
    source2: $2,
    source3: $3,
    source4: $4,
  );
}

/// Combines a 5-tuple of [Signal] instances into a tuple signal.
extension SignalRecord5<A, B, C, D, E>
    on (Signal<A>, Signal<B>, Signal<C>, Signal<D>, Signal<E>) {
  /// Constructs a tuple [Signal] yielding `(a, b, c, d, e)`.
  Signal<(A, B, C, D, E)> get zip => _ZipSignal5<A, B, C, D, E>(
    source1: $1,
    source2: $2,
    source3: $3,
    source4: $4,
    source5: $5,
  );
}

/// Combines a 6-tuple of [Signal] instances into a tuple signal.
extension SignalRecord6<A, B, C, D, E, F>
    on (Signal<A>, Signal<B>, Signal<C>, Signal<D>, Signal<E>, Signal<F>) {
  /// Constructs a tuple [Signal] yielding `(a, b, c, d, e, f)`.
  Signal<(A, B, C, D, E, F)> get zip => _ZipSignal6<A, B, C, D, E, F>(
    source1: $1,
    source2: $2,
    source3: $3,
    source4: $4,
    source5: $5,
    source6: $6,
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
  /// Constructs a tuple [Signal] yielding `(a, b, c, d, e, f, g)`.
  Signal<(A, B, C, D, E, F, G)> get zip => _ZipSignal7<A, B, C, D, E, F, G>(
    source1: $1,
    source2: $2,
    source3: $3,
    source4: $4,
    source5: $5,
    source6: $6,
    source7: $7,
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
  /// Constructs a tuple [Signal] yielding `(a, b, c, d, e, f, g, h)`.
  Signal<(A, B, C, D, E, F, G, H)> get zip =>
      _ZipSignal8<A, B, C, D, E, F, G, H>(
        source1: $1,
        source2: $2,
        source3: $3,
        source4: $4,
        source5: $5,
        source6: $6,
        source7: $7,
        source8: $8,
      );
}

/// Spreads a 2-tuple [Signal] into positional arguments.
extension SignalOfRecord2<A, B> on Signal<(A, B)> {
  /// Spreads the 2-tuple into `(A, B) -> R`.
  ///
  /// When applied directly to `(a, b).zip`, fuses into a single
  /// [CombiningSignal2] with zero intermediate tuple allocation.
  Signal<R> mapN<R>(
    R Function(A a, B b) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) {
    final self = this;
    if (self is _ZipSignal2<A, B>) {
      return CombiningSignal2<A, B, R>(
        source1: self._source1,
        source2: self._source2,
        combiner: transform,
        equals: equals,
        debugLabel: debugLabel,
      );
    }
    return map(
      ((A, B) v) => transform(v.$1, v.$2),
      equals: equals,
      debugLabel: debugLabel,
    );
  }
}

/// Spreads a 3-tuple [Signal] into positional arguments.
extension SignalOfRecord3<A, B, C> on Signal<(A, B, C)> {
  /// Spreads the 3-tuple into `(A, B, C) -> R`.
  ///
  /// When applied directly to `(a, b, c).zip`, fuses into a single
  /// [CombiningSignal3] with zero intermediate tuple allocation.
  Signal<R> mapN<R>(
    R Function(A a, B b, C c) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) {
    final self = this;
    if (self is _ZipSignal3<A, B, C>) {
      return CombiningSignal3<A, B, C, R>(
        source1: self._source1,
        source2: self._source2,
        source3: self._source3,
        combiner: transform,
        equals: equals,
        debugLabel: debugLabel,
      );
    }
    return map(
      ((A, B, C) v) => transform(v.$1, v.$2, v.$3),
      equals: equals,
      debugLabel: debugLabel,
    );
  }
}

/// Spreads a 4-tuple [Signal] into positional arguments.
extension SignalOfRecord4<A, B, C, D> on Signal<(A, B, C, D)> {
  /// Spreads the 4-tuple into `(A, B, C, D) -> R`.
  ///
  /// When applied directly to `(a, b, c, d).zip`, fuses into a single
  /// [CombiningSignal4] with zero intermediate tuple allocation.
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) {
    final self = this;
    if (self is _ZipSignal4<A, B, C, D>) {
      return CombiningSignal4<A, B, C, D, R>(
        source1: self._source1,
        source2: self._source2,
        source3: self._source3,
        source4: self._source4,
        combiner: transform,
        equals: equals,
        debugLabel: debugLabel,
      );
    }
    return map(
      ((A, B, C, D) v) => transform(v.$1, v.$2, v.$3, v.$4),
      equals: equals,
      debugLabel: debugLabel,
    );
  }
}

/// Spreads a 5-tuple [Signal] into positional arguments.
extension SignalOfRecord5<A, B, C, D, E> on Signal<(A, B, C, D, E)> {
  /// Spreads the 5-tuple into `(A, B, C, D, E) -> R`.
  ///
  /// When applied directly to `(a, b, c, d, e).zip`, fuses into a single
  /// [CombiningSignal5] with zero intermediate tuple allocation.
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) {
    final self = this;
    if (self is _ZipSignal5<A, B, C, D, E>) {
      return CombiningSignal5<A, B, C, D, E, R>(
        source1: self._source1,
        source2: self._source2,
        source3: self._source3,
        source4: self._source4,
        source5: self._source5,
        combiner: transform,
        equals: equals,
        debugLabel: debugLabel,
      );
    }
    return map(
      ((A, B, C, D, E) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5),
      equals: equals,
      debugLabel: debugLabel,
    );
  }
}

/// Spreads a 6-tuple [Signal] into positional arguments.
extension SignalOfRecord6<A, B, C, D, E, F> on Signal<(A, B, C, D, E, F)> {
  /// Spreads the 6-tuple into `(A, B, C, D, E, F) -> R`.
  ///
  /// When applied directly to `(a, b, c, d, e, f).zip`, fuses into a single
  /// [CombiningSignal6] with zero intermediate tuple allocation.
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) {
    final self = this;
    if (self is _ZipSignal6<A, B, C, D, E, F>) {
      return CombiningSignal6<A, B, C, D, E, F, R>(
        source1: self._source1,
        source2: self._source2,
        source3: self._source3,
        source4: self._source4,
        source5: self._source5,
        source6: self._source6,
        combiner: transform,
        equals: equals,
        debugLabel: debugLabel,
      );
    }
    return map(
      ((A, B, C, D, E, F) v) => transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6),
      equals: equals,
      debugLabel: debugLabel,
    );
  }
}

/// Spreads a 7-tuple [Signal] into positional arguments.
extension SignalOfRecord7<A, B, C, D, E, F, G>
    on Signal<(A, B, C, D, E, F, G)> {
  /// Spreads the 7-tuple into `(A, B, C, D, E, F, G) -> R`.
  ///
  /// When applied directly to `(a, b, c, d, e, f, g).zip`, fuses into a single
  /// [CombiningSignal7] with zero intermediate tuple allocation.
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) {
    final self = this;
    if (self is _ZipSignal7<A, B, C, D, E, F, G>) {
      return CombiningSignal7<A, B, C, D, E, F, G, R>(
        source1: self._source1,
        source2: self._source2,
        source3: self._source3,
        source4: self._source4,
        source5: self._source5,
        source6: self._source6,
        source7: self._source7,
        combiner: transform,
        equals: equals,
        debugLabel: debugLabel,
      );
    }
    return map(
      ((A, B, C, D, E, F, G) v) =>
          transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7),
      equals: equals,
      debugLabel: debugLabel,
    );
  }
}

/// Spreads an 8-tuple [Signal] into positional arguments.
extension SignalOfRecord8<A, B, C, D, E, F, G, H>
    on Signal<(A, B, C, D, E, F, G, H)> {
  /// Spreads the 8-tuple into `(A, B, C, D, E, F, G, H) -> R`.
  ///
  /// When applied directly to `(a, b, c, d, e, f, g, h).zip`, fuses into a
  /// single [CombiningSignal8] with zero intermediate tuple allocation.
  Signal<R> mapN<R>(
    R Function(A a, B b, C c, D d, E e, F f, G g, H h) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  }) {
    final self = this;
    if (self is _ZipSignal8<A, B, C, D, E, F, G, H>) {
      return CombiningSignal8<A, B, C, D, E, F, G, H, R>(
        source1: self._source1,
        source2: self._source2,
        source3: self._source3,
        source4: self._source4,
        source5: self._source5,
        source6: self._source6,
        source7: self._source7,
        source8: self._source8,
        combiner: transform,
        equals: equals,
        debugLabel: debugLabel,
      );
    }
    return map(
      ((A, B, C, D, E, F, G, H) v) =>
          transform(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7, v.$8),
      equals: equals,
      debugLabel: debugLabel,
    );
  }
}

/// Selective Applicative branching operators over [Signal<SignalChoice>].
extension SignalChoiceSelective<TLeft, TRight>
    on Signal<SignalChoice<TLeft, TRight>> {
  /// Constructs a [SelectSignal] applying [onLeft] only when [SignalLeft] is
  /// active.
  Signal<TRight> select(
    Signal<TRight Function(TLeft value)> onLeft, {
    SignalEquals<TRight>? equals,
    String? debugLabel,
  }) => SelectSignal<TLeft, TRight>(
    selector: this,
    onLeft: onLeft,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs a [BranchSignal] selecting between [onLeft] and [onRight].
  Signal<TOut> branch<TOut>({
    required Signal<TOut Function(TLeft value)> onLeft,
    required Signal<TOut Function(TRight value)> onRight,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  }) => BranchSignal<TLeft, TRight, TOut>(
    selector: this,
    onLeft: onLeft,
    onRight: onRight,
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Selective Applicative conditional operators over `Signal<bool>`.
extension SignalBoolSelective on Signal<bool> {
  /// Constructs an [IfSignal] selecting between [onTrue] and [onFalse].
  Signal<TOut> choose<TOut>({
    required Signal<TOut> onTrue,
    required Signal<TOut> onFalse,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  }) => IfSignal<TOut>(
    condition: this,
    onTrue: onTrue,
    onFalse: onFalse,
    equals: equals,
    debugLabel: debugLabel,
  );

  /// Constructs an [IfSignal] evaluating [onTrue] only while `true`, yielding
  /// `null` otherwise.
  Signal<TOut?> when<TOut>(
    Signal<TOut> onTrue, {
    SignalEquals<TOut?>? equals,
    String? debugLabel,
  }) => IfSignal<TOut?>(
    condition: this,
    onTrue: onTrue,
    // Fresh instance per `.when()` so disjoint calls stay separate leaves.
    onFalse: ConstantSignal<Null>(null),
    equals: equals,
    debugLabel: debugLabel,
  );
}

/// Selective Applicative fallback operator over nullable signals.
extension SignalNullableSelective<T extends Object> on Signal<T?> {
  /// Constructs an [OrElseSignal] yielding `this` when non-null, or
  /// [fallback] otherwise.
  Signal<T> orElse(
    Signal<T> fallback, {
    SignalEquals<T>? equals,
    String? debugLabel,
  }) => OrElseSignal<T>(
    source: this,
    fallback: fallback,
    equals: equals,
    debugLabel: debugLabel,
  );
}
