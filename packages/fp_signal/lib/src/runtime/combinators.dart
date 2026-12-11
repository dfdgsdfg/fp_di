part of 'engine.dart';

/// Functor projection from one [Signal] to [TOut].
base class MapSignal<TIn, TOut> extends _DerivedSignal<TOut> {
  /// Creates a derived [Signal] applying [transform] to [source].
  MapSignal({
    required Signal<TIn> source,
    required TOut Function(TIn value) transform,
    super.equals,
    super.debugLabel,
  }) : _source = source,
       _transform = transform,
       super(<Signal<Object?>>[source]);

  final Signal<TIn> _source;
  final TOut Function(TIn value) _transform;

  @override
  String get _defaultLabel => 'map<$TIn, $TOut>';

  @override
  TOut _compute() => _transform(_source.value);

  @override
  bool get _supportsSingleParentChain => true;

  @override
  bool _recomputeFromSingleParent(Object? parentValue, int parentVersion) {
    final rt = _runtime!;
    if (rt.hasValue && rt.lastVersions[0] == parentVersion) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }
    final next = _transform(parentValue as TIn);
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);
    rt.lastVersions[0] = parentVersion;
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = -2;
    if (isEqual) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
  }

  @override
  bool _recomputeIfStale() {
    if (_hasExternalInput) return super._recomputeIfStale();
    final rt = _ensureRuntime();
    if (rt.hasValue && rt.lastVersions[0] == _fastVersionOf(_source)) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }
    final next = _transform(_source.value);
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);
    rt.lastVersions[0] = _fastVersionOf(_source);
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = -2;
    if (isEqual) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
  }
}

/// Equality-filtering node suppressing consecutive equal values per [equals].
base class DistinctSignal<T> extends _DerivedSignal<T> {
  /// Creates a deduplicating [Signal] over [source].
  DistinctSignal({required Signal<T> source, super.equals, super.debugLabel})
    : _source = source,
      super(<Signal<Object?>>[source]);

  final Signal<T> _source;

  @override
  String get _defaultLabel => 'distinct<$T>';

  @override
  T _compute() => _source.value;

  @override
  bool get _supportsSingleParentChain => true;

  @override
  bool _recomputeFromSingleParent(Object? parentValue, int parentVersion) {
    final rt = _runtime!;
    if (rt.hasValue && rt.lastVersions[0] == parentVersion) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }
    final next = parentValue as T;
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as T, next);
    rt.lastVersions[0] = parentVersion;
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = -2;
    if (isEqual) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
  }

  @override
  bool _recomputeIfStale() {
    if (_hasExternalInput) return super._recomputeIfStale();
    final rt = _ensureRuntime();
    if (rt.hasValue && rt.lastVersions[0] == _fastVersionOf(_source)) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }
    final next = _source.value;
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as T, next);
    rt.lastVersions[0] = _fastVersionOf(_source);
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = -2;
    if (isEqual) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
  }
}

/// 2-input combinator (`combineLatest` semantics over synchronous [Signal]s).
base class CombiningSignal2<TIn1, TIn2, TOut> extends _DerivedSignal<TOut> {
  /// Creates a 2-input derived [Signal] using [combiner].
  CombiningSignal2({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required TOut Function(TIn1 value1, TIn2 value2) combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _combiner = combiner,
       super(<Signal<Object?>>[source1, source2]);

  final Signal<TIn1> _source1;
  final Signal<TIn2> _source2;
  final TOut Function(TIn1 value1, TIn2 value2) _combiner;

  @override
  String get _defaultLabel => 'combine2<$TOut>';

  @override
  TOut _compute() => _combiner(_source1.value, _source2.value);

  @override
  bool _recomputeIfStale() {
    if (_hasExternalInput) return super._recomputeIfStale();
    final rt = _ensureRuntime();
    final lastVersions = rt.lastVersions;
    if (rt.hasValue &&
        lastVersions[0] == _fastVersionOf(_source1) &&
        lastVersions[1] == _fastVersionOf(_source2)) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }
    final next = _combiner(_source1.value, _source2.value);
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);
    lastVersions[0] = _fastVersionOf(_source1);
    lastVersions[1] = _fastVersionOf(_source2);
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = -2;
    if (isEqual) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
  }
}

/// 3-input combinator (`combineLatest` semantics over synchronous [Signal]s).
base class CombiningSignal3<TIn1, TIn2, TIn3, TOut>
    extends _DerivedSignal<TOut> {
  /// Creates a 3-input derived [Signal] using [combiner].
  CombiningSignal3({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required Signal<TIn3> source3,
    required TOut Function(TIn1 value1, TIn2 value2, TIn3 value3) combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _combiner = combiner,
       super(<Signal<Object?>>[source1, source2, source3]);

  final Signal<TIn1> _source1;
  final Signal<TIn2> _source2;
  final Signal<TIn3> _source3;
  final TOut Function(TIn1 value1, TIn2 value2, TIn3 value3) _combiner;

  @override
  String get _defaultLabel => 'combine3<$TOut>';

  @override
  TOut _compute() => _combiner(_source1.value, _source2.value, _source3.value);
}

/// 4-input combinator (`combineLatest` semantics over synchronous [Signal]s).
base class CombiningSignal4<TIn1, TIn2, TIn3, TIn4, TOut>
    extends _DerivedSignal<TOut> {
  /// Creates a 4-input derived [Signal] using [combiner].
  CombiningSignal4({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required Signal<TIn3> source3,
    required Signal<TIn4> source4,
    required TOut Function(TIn1 value1, TIn2 value2, TIn3 value3, TIn4 value4)
    combiner,
    super.equals,
    super.debugLabel,
  }) : _source1 = source1,
       _source2 = source2,
       _source3 = source3,
       _source4 = source4,
       _combiner = combiner,
       super(<Signal<Object?>>[source1, source2, source3, source4]);

  final Signal<TIn1> _source1;
  final Signal<TIn2> _source2;
  final Signal<TIn3> _source3;
  final Signal<TIn4> _source4;
  final TOut Function(TIn1 value1, TIn2 value2, TIn3 value3, TIn4 value4)
  _combiner;

  @override
  String get _defaultLabel => 'combine4<$TOut>';

  @override
  TOut _compute() =>
      _combiner(_source1.value, _source2.value, _source3.value, _source4.value);
}

/// 5-input combinator (`combineLatest` semantics over synchronous [Signal]s).
base class CombiningSignal5<TIn1, TIn2, TIn3, TIn4, TIn5, TOut>
    extends _DerivedSignal<TOut> {
  /// Creates a 5-input derived [Signal] using [combiner].
  CombiningSignal5({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required Signal<TIn3> source3,
    required Signal<TIn4> source4,
    required Signal<TIn5> source5,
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
       super(<Signal<Object?>>[source1, source2, source3, source4, source5]);

  final Signal<TIn1> _source1;
  final Signal<TIn2> _source2;
  final Signal<TIn3> _source3;
  final Signal<TIn4> _source4;
  final Signal<TIn5> _source5;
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

/// 6-input combinator (`combineLatest` semantics over synchronous [Signal]s).
base class CombiningSignal6<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TOut>
    extends _DerivedSignal<TOut> {
  /// Creates a 6-input derived [Signal] using [combiner].
  CombiningSignal6({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required Signal<TIn3> source3,
    required Signal<TIn4> source4,
    required Signal<TIn5> source5,
    required Signal<TIn6> source6,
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
       super(<Signal<Object?>>[
         source1,
         source2,
         source3,
         source4,
         source5,
         source6,
       ]);

  final Signal<TIn1> _source1;
  final Signal<TIn2> _source2;
  final Signal<TIn3> _source3;
  final Signal<TIn4> _source4;
  final Signal<TIn5> _source5;
  final Signal<TIn6> _source6;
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

/// 7-input combinator (`combineLatest` semantics over synchronous [Signal]s).
base class CombiningSignal7<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7, TOut>
    extends _DerivedSignal<TOut> {
  /// Creates a 7-input derived [Signal] using [combiner].
  CombiningSignal7({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required Signal<TIn3> source3,
    required Signal<TIn4> source4,
    required Signal<TIn5> source5,
    required Signal<TIn6> source6,
    required Signal<TIn7> source7,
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
       super(<Signal<Object?>>[
         source1,
         source2,
         source3,
         source4,
         source5,
         source6,
         source7,
       ]);

  final Signal<TIn1> _source1;
  final Signal<TIn2> _source2;
  final Signal<TIn3> _source3;
  final Signal<TIn4> _source4;
  final Signal<TIn5> _source5;
  final Signal<TIn6> _source6;
  final Signal<TIn7> _source7;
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

/// 8-input combinator (`combineLatest` semantics over synchronous [Signal]s).
base class CombiningSignal8<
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
    extends _DerivedSignal<TOut> {
  /// Creates an 8-input derived [Signal] using [combiner].
  CombiningSignal8({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required Signal<TIn3> source3,
    required Signal<TIn4> source4,
    required Signal<TIn5> source5,
    required Signal<TIn6> source6,
    required Signal<TIn7> source7,
    required Signal<TIn8> source8,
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
       super(<Signal<Object?>>[
         source1,
         source2,
         source3,
         source4,
         source5,
         source6,
         source7,
         source8,
       ]);

  final Signal<TIn1> _source1;
  final Signal<TIn2> _source2;
  final Signal<TIn3> _source3;
  final Signal<TIn4> _source4;
  final Signal<TIn5> _source5;
  final Signal<TIn6> _source6;
  final Signal<TIn7> _source7;
  final Signal<TIn8> _source8;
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

final class _ZipSignal2<TIn1, TIn2>
    extends CombiningSignal2<TIn1, TIn2, (TIn1, TIn2)> {
  _ZipSignal2({required super.source1, required super.source2})
    : super(combiner: _tuple2);

  static (TIn1, TIn2) _tuple2<TIn1, TIn2>(TIn1 a, TIn2 b) => (a, b);
}

final class _ZipSignal3<TIn1, TIn2, TIn3>
    extends CombiningSignal3<TIn1, TIn2, TIn3, (TIn1, TIn2, TIn3)> {
  _ZipSignal3({
    required super.source1,
    required super.source2,
    required super.source3,
  }) : super(combiner: _tuple3);

  static (TIn1, TIn2, TIn3) _tuple3<TIn1, TIn2, TIn3>(TIn1 a, TIn2 b, TIn3 c) =>
      (a, b, c);
}

final class _ZipSignal4<TIn1, TIn2, TIn3, TIn4>
    extends CombiningSignal4<TIn1, TIn2, TIn3, TIn4, (TIn1, TIn2, TIn3, TIn4)> {
  _ZipSignal4({
    required super.source1,
    required super.source2,
    required super.source3,
    required super.source4,
  }) : super(combiner: _tuple4);

  static (TIn1, TIn2, TIn3, TIn4) _tuple4<TIn1, TIn2, TIn3, TIn4>(
    TIn1 a,
    TIn2 b,
    TIn3 c,
    TIn4 d,
  ) => (a, b, c, d);
}

final class _ZipSignal5<TIn1, TIn2, TIn3, TIn4, TIn5>
    extends
        CombiningSignal5<
          TIn1,
          TIn2,
          TIn3,
          TIn4,
          TIn5,
          (TIn1, TIn2, TIn3, TIn4, TIn5)
        > {
  _ZipSignal5({
    required super.source1,
    required super.source2,
    required super.source3,
    required super.source4,
    required super.source5,
  }) : super(combiner: _tuple5);

  static (TIn1, TIn2, TIn3, TIn4, TIn5) _tuple5<TIn1, TIn2, TIn3, TIn4, TIn5>(
    TIn1 a,
    TIn2 b,
    TIn3 c,
    TIn4 d,
    TIn5 e,
  ) => (a, b, c, d, e);
}

final class _ZipSignal6<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6>
    extends
        CombiningSignal6<
          TIn1,
          TIn2,
          TIn3,
          TIn4,
          TIn5,
          TIn6,
          (TIn1, TIn2, TIn3, TIn4, TIn5, TIn6)
        > {
  _ZipSignal6({
    required super.source1,
    required super.source2,
    required super.source3,
    required super.source4,
    required super.source5,
    required super.source6,
  }) : super(combiner: _tuple6);

  static (TIn1, TIn2, TIn3, TIn4, TIn5, TIn6) _tuple6<
    TIn1,
    TIn2,
    TIn3,
    TIn4,
    TIn5,
    TIn6
  >(TIn1 a, TIn2 b, TIn3 c, TIn4 d, TIn5 e, TIn6 f) => (a, b, c, d, e, f);
}

final class _ZipSignal7<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7>
    extends
        CombiningSignal7<
          TIn1,
          TIn2,
          TIn3,
          TIn4,
          TIn5,
          TIn6,
          TIn7,
          (TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7)
        > {
  _ZipSignal7({
    required super.source1,
    required super.source2,
    required super.source3,
    required super.source4,
    required super.source5,
    required super.source6,
    required super.source7,
  }) : super(combiner: _tuple7);

  static (TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7)
  _tuple7<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7>(
    TIn1 a,
    TIn2 b,
    TIn3 c,
    TIn4 d,
    TIn5 e,
    TIn6 f,
    TIn7 g,
  ) => (a, b, c, d, e, f, g);
}

final class _ZipSignal8<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7, TIn8>
    extends
        CombiningSignal8<
          TIn1,
          TIn2,
          TIn3,
          TIn4,
          TIn5,
          TIn6,
          TIn7,
          TIn8,
          (TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7, TIn8)
        > {
  _ZipSignal8({
    required super.source1,
    required super.source2,
    required super.source3,
    required super.source4,
    required super.source5,
    required super.source6,
    required super.source7,
    required super.source8,
  }) : super(combiner: _tuple8);

  static (TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7, TIn8)
  _tuple8<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7, TIn8>(
    TIn1 a,
    TIn2 b,
    TIn3 c,
    TIn4 d,
    TIn5 e,
    TIn6 f,
    TIn7 g,
    TIn8 h,
  ) => (a, b, c, d, e, f, g, h);
}
