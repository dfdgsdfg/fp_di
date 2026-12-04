part of 'engine.dart';

/// Functor projection from one [ValueListenable] to [TOut].
final class MapValueListenable<TIn, TOut>
    extends _DerivedValueListenable<TOut> {
  /// Creates a derived [ValueListenable] applying [transform] to [source].
  MapValueListenable({
    required ValueListenable<TIn> source,
    required TOut Function(TIn value) transform,
    super.equals,
    super.debugLabel,
  }) : _source = source,
       _transform = transform,
       super(<ValueListenable<Object?>>[source]);

  final ValueListenable<TIn> _source;
  final TOut Function(TIn value) _transform;

  @override
  String get _defaultLabel => 'map<$TIn, $TOut>';

  @override
  TOut _compute() => _transform(_source.value);
}

/// Equality-filtering node suppressing consecutive equal values per [equals].
final class DistinctValueListenable<T> extends _DerivedValueListenable<T> {
  /// Creates a deduplicating [ValueListenable] over [source].
  DistinctValueListenable({
    required ValueListenable<T> source,
    super.equals,
    super.debugLabel,
  }) : _source = source,
       super(<ValueListenable<Object?>>[source]);

  final ValueListenable<T> _source;

  @override
  String get _defaultLabel => 'distinct<$T>';

  @override
  T _compute() => _source.value;
}

/// 2-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s).
final class CombiningValueListenable2<TIn1, TIn2, TOut>
    extends _DerivedValueListenable<TOut> {
  /// Creates a 2-input derived [ValueListenable] using [combiner].
  CombiningValueListenable2({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required TOut Function(TIn1 value1, TIn2 value2) combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _combiner = combiner,
       super(<ValueListenable<Object?>>[source1, source2]);

  final ValueListenable<TIn1> _source1;
  final ValueListenable<TIn2> _source2;
  final TOut Function(TIn1 value1, TIn2 value2) _combiner;

  @override
  String get _defaultLabel => 'combine2<$TOut>';

  @override
  TOut _compute() => _combiner(_source1.value, _source2.value);
}

/// 3-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s).
final class CombiningValueListenable3<TIn1, TIn2, TIn3, TOut>
    extends _DerivedValueListenable<TOut> {
  /// Creates a 3-input derived [ValueListenable] using [combiner].
  CombiningValueListenable3({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required TOut Function(TIn1 value1, TIn2 value2, TIn3 value3) combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _combiner = combiner,
       super(<ValueListenable<Object?>>[source1, source2, source3]);

  final ValueListenable<TIn1> _source1;
  final ValueListenable<TIn2> _source2;
  final ValueListenable<TIn3> _source3;
  final TOut Function(TIn1 value1, TIn2 value2, TIn3 value3) _combiner;

  @override
  String get _defaultLabel => 'combine3<$TOut>';

  @override
  TOut _compute() => _combiner(_source1.value, _source2.value, _source3.value);
}

/// 4-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s).
final class CombiningValueListenable4<TIn1, TIn2, TIn3, TIn4, TOut>
    extends _DerivedValueListenable<TOut> {
  /// Creates a 4-input derived [ValueListenable] using [combiner].
  CombiningValueListenable4({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required TOut Function(TIn1 value1, TIn2 value2, TIn3 value3, TIn4 value4)
    combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _source4 = source4,
       _combiner = combiner,
       super(<ValueListenable<Object?>>[source1, source2, source3, source4]);

  final ValueListenable<TIn1> _source1;
  final ValueListenable<TIn2> _source2;
  final ValueListenable<TIn3> _source3;
  final ValueListenable<TIn4> _source4;
  final TOut Function(TIn1 value1, TIn2 value2, TIn3 value3, TIn4 value4)
  _combiner;

  @override
  String get _defaultLabel => 'combine4<$TOut>';

  @override
  TOut _compute() =>
      _combiner(_source1.value, _source2.value, _source3.value, _source4.value);
}

/// 5-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s).
final class CombiningValueListenable5<TIn1, TIn2, TIn3, TIn4, TIn5, TOut>
    extends _DerivedValueListenable<TOut> {
  /// Creates a 5-input derived [ValueListenable] using [combiner].
  CombiningValueListenable5({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required ValueListenable<TIn5> source5,
    required TOut Function(
      TIn1 value1,
      TIn2 value2,
      TIn3 value3,
      TIn4 value4,
      TIn5 value5,
    )
    combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _source4 = source4,
       _source5 = source5,
       _combiner = combiner,
       super(<ValueListenable<Object?>>[
         source1,
         source2,
         source3,
         source4,
         source5,
       ]);

  final ValueListenable<TIn1> _source1;
  final ValueListenable<TIn2> _source2;
  final ValueListenable<TIn3> _source3;
  final ValueListenable<TIn4> _source4;
  final ValueListenable<TIn5> _source5;
  final TOut Function(
    TIn1 value1,
    TIn2 value2,
    TIn3 value3,
    TIn4 value4,
    TIn5 value5,
  )
  _combiner;

  @override
  String get _defaultLabel => 'combine5<$TOut>';

  @override
  TOut _compute() => _combiner(
    _source1.value,
    _source2.value,
    _source3.value,
    _source4.value,
    _source5.value,
  );
}

/// 6-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s).
final class CombiningValueListenable6<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TOut>
    extends _DerivedValueListenable<TOut> {
  /// Creates a 6-input derived [ValueListenable] using [combiner].
  CombiningValueListenable6({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required ValueListenable<TIn5> source5,
    required ValueListenable<TIn6> source6,
    required TOut Function(
      TIn1 value1,
      TIn2 value2,
      TIn3 value3,
      TIn4 value4,
      TIn5 value5,
      TIn6 value6,
    )
    combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _source4 = source4,
       _source5 = source5,
       _source6 = source6,
       _combiner = combiner,
       super(<ValueListenable<Object?>>[
         source1,
         source2,
         source3,
         source4,
         source5,
         source6,
       ]);

  final ValueListenable<TIn1> _source1;
  final ValueListenable<TIn2> _source2;
  final ValueListenable<TIn3> _source3;
  final ValueListenable<TIn4> _source4;
  final ValueListenable<TIn5> _source5;
  final ValueListenable<TIn6> _source6;
  final TOut Function(
    TIn1 value1,
    TIn2 value2,
    TIn3 value3,
    TIn4 value4,
    TIn5 value5,
    TIn6 value6,
  )
  _combiner;

  @override
  String get _defaultLabel => 'combine6<$TOut>';

  @override
  TOut _compute() => _combiner(
    _source1.value,
    _source2.value,
    _source3.value,
    _source4.value,
    _source5.value,
    _source6.value,
  );
}

/// 7-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s).
final class CombiningValueListenable7<
  TIn1,
  TIn2,
  TIn3,
  TIn4,
  TIn5,
  TIn6,
  TIn7,
  TOut
>
    extends _DerivedValueListenable<TOut> {
  /// Creates a 7-input derived [ValueListenable] using [combiner].
  CombiningValueListenable7({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required ValueListenable<TIn5> source5,
    required ValueListenable<TIn6> source6,
    required ValueListenable<TIn7> source7,
    required TOut Function(
      TIn1 value1,
      TIn2 value2,
      TIn3 value3,
      TIn4 value4,
      TIn5 value5,
      TIn6 value6,
      TIn7 value7,
    )
    combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _source4 = source4,
       _source5 = source5,
       _source6 = source6,
       _source7 = source7,
       _combiner = combiner,
       super(<ValueListenable<Object?>>[
         source1,
         source2,
         source3,
         source4,
         source5,
         source6,
         source7,
       ]);

  final ValueListenable<TIn1> _source1;
  final ValueListenable<TIn2> _source2;
  final ValueListenable<TIn3> _source3;
  final ValueListenable<TIn4> _source4;
  final ValueListenable<TIn5> _source5;
  final ValueListenable<TIn6> _source6;
  final ValueListenable<TIn7> _source7;
  final TOut Function(
    TIn1 value1,
    TIn2 value2,
    TIn3 value3,
    TIn4 value4,
    TIn5 value5,
    TIn6 value6,
    TIn7 value7,
  )
  _combiner;

  @override
  String get _defaultLabel => 'combine7<$TOut>';

  @override
  TOut _compute() => _combiner(
    _source1.value,
    _source2.value,
    _source3.value,
    _source4.value,
    _source5.value,
    _source6.value,
    _source7.value,
  );
}

/// 8-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s).
final class CombiningValueListenable8<
  TIn1,
  TIn2,
  TIn3,
  TIn4,
  TIn5,
  TIn6,
  TIn7,
  TIn8,
  TOut
>
    extends _DerivedValueListenable<TOut> {
  /// Creates an 8-input derived [ValueListenable] using [combiner].
  CombiningValueListenable8({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required ValueListenable<TIn5> source5,
    required ValueListenable<TIn6> source6,
    required ValueListenable<TIn7> source7,
    required ValueListenable<TIn8> source8,
    required TOut Function(
      TIn1 value1,
      TIn2 value2,
      TIn3 value3,
      TIn4 value4,
      TIn5 value5,
      TIn6 value6,
      TIn7 value7,
      TIn8 value8,
    )
    combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _source4 = source4,
       _source5 = source5,
       _source6 = source6,
       _source7 = source7,
       _source8 = source8,
       _combiner = combiner,
       super(<ValueListenable<Object?>>[
         source1,
         source2,
         source3,
         source4,
         source5,
         source6,
         source7,
         source8,
       ]);

  final ValueListenable<TIn1> _source1;
  final ValueListenable<TIn2> _source2;
  final ValueListenable<TIn3> _source3;
  final ValueListenable<TIn4> _source4;
  final ValueListenable<TIn5> _source5;
  final ValueListenable<TIn6> _source6;
  final ValueListenable<TIn7> _source7;
  final ValueListenable<TIn8> _source8;
  final TOut Function(
    TIn1 value1,
    TIn2 value2,
    TIn3 value3,
    TIn4 value4,
    TIn5 value5,
    TIn6 value6,
    TIn7 value7,
    TIn8 value8,
  )
  _combiner;

  @override
  String get _defaultLabel => 'combine8<$TOut>';

  @override
  TOut _compute() => _combiner(
    _source1.value,
    _source2.value,
    _source3.value,
    _source4.value,
    _source5.value,
    _source6.value,
    _source7.value,
    _source8.value,
  );
}
