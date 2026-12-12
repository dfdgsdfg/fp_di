part of 'adapter.dart';

/// Functor projection from one [ValueListenable] to [TOut] backed by
/// [MapSignal].
final class MapValueListenable<TIn, TOut> extends MapSignal<TIn, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a derived [ValueListenable] applying [transform] to [source].
  MapValueListenable({
    required ValueListenable<TIn> source,
    required super.transform,
    super.equals,
    super.debugLabel,
  }) : super(source: source.asSignal());
}

/// Equality-filtering node suppressing consecutive equal values per [equals],
/// backed by [DistinctSignal].
final class DistinctValueListenable<T> extends DistinctSignal<T>
    implements SignalValueListenable<T> {
  /// Creates a deduplicating [ValueListenable] over [source].
  DistinctValueListenable({
    required ValueListenable<T> source,
    super.equals,
    super.debugLabel,
  }) : super(source: source.asSignal());
}

/// 2-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s) backed by [CombiningSignal2].
final class CombiningValueListenable2<TIn1, TIn2, TOut>
    extends CombiningSignal2<TIn1, TIn2, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a 2-input derived [ValueListenable] using [combiner].
  CombiningValueListenable2({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required super.combiner,
    super.equals,
    super.debugLabel,
  }) : super(source1: source1.asSignal(), source2: source2.asSignal());
}

/// 3-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s) backed by [CombiningSignal3].
final class CombiningValueListenable3<TIn1, TIn2, TIn3, TOut>
    extends CombiningSignal3<TIn1, TIn2, TIn3, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a 3-input derived [ValueListenable] using [combiner].
  CombiningValueListenable3({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required super.combiner,
    super.equals,
    super.debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         source3: source3.asSignal(),
       );
}

/// 4-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s) backed by [CombiningSignal4].
final class CombiningValueListenable4<TIn1, TIn2, TIn3, TIn4, TOut>
    extends CombiningSignal4<TIn1, TIn2, TIn3, TIn4, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a 4-input derived [ValueListenable] using [combiner].
  CombiningValueListenable4({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required super.combiner,
    super.equals,
    super.debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         source3: source3.asSignal(),
         source4: source4.asSignal(),
       );
}

/// 5-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s) backed by [CombiningSignal5].
final class CombiningValueListenable5<TIn1, TIn2, TIn3, TIn4, TIn5, TOut>
    extends CombiningSignal5<TIn1, TIn2, TIn3, TIn4, TIn5, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a 5-input derived [ValueListenable] using [combiner].
  CombiningValueListenable5({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required ValueListenable<TIn5> source5,
    required super.combiner,
    super.equals,
    super.debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         source3: source3.asSignal(),
         source4: source4.asSignal(),
         source5: source5.asSignal(),
       );
}

/// 6-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s) backed by [CombiningSignal6].
final class CombiningValueListenable6<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TOut>
    extends CombiningSignal6<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a 6-input derived [ValueListenable] using [combiner].
  CombiningValueListenable6({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required ValueListenable<TIn5> source5,
    required ValueListenable<TIn6> source6,
    required super.combiner,
    super.equals,
    super.debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         source3: source3.asSignal(),
         source4: source4.asSignal(),
         source5: source5.asSignal(),
         source6: source6.asSignal(),
       );
}

/// 7-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s) backed by [CombiningSignal7].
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
    extends CombiningSignal7<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a 7-input derived [ValueListenable] using [combiner].
  CombiningValueListenable7({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required ValueListenable<TIn4> source4,
    required ValueListenable<TIn5> source5,
    required ValueListenable<TIn6> source6,
    required ValueListenable<TIn7> source7,
    required super.combiner,
    super.equals,
    super.debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         source3: source3.asSignal(),
         source4: source4.asSignal(),
         source5: source5.asSignal(),
         source6: source6.asSignal(),
         source7: source7.asSignal(),
       );
}

/// 8-input combinator (`combineLatest` semantics over synchronous
/// [ValueListenable]s) backed by [CombiningSignal8].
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
    extends
        CombiningSignal8<TIn1, TIn2, TIn3, TIn4, TIn5, TIn6, TIn7, TIn8, TOut>
    implements SignalValueListenable<TOut> {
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
    required super.combiner,
    super.equals,
    super.debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         source3: source3.asSignal(),
         source4: source4.asSignal(),
         source5: source5.asSignal(),
         source6: source6.asSignal(),
         source7: source7.asSignal(),
         source8: source8.asSignal(),
       );
}

/// Selective choice combinator extending [SelectSignal] and implementing
/// [SignalValueListenable].
final class SelectValueListenable<TLeft, TOut> extends SelectSignal<TLeft, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a selective choice [ValueListenable] from [selector] and
  /// [onLeft].
  SelectValueListenable({
    required ValueListenable<SignalChoice<TLeft, TOut>> selector,
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    super.equals,
    super.debugLabel,
  }) : super(selector: selector.asSignal(), onLeft: onLeft.asSignal());
}

/// Two-way selective branch extending [BranchSignal] and implementing
/// [SignalValueListenable].
final class BranchValueListenable<TLeft, TRight, TOut>
    extends BranchSignal<TLeft, TRight, TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a two-way selective branch [ValueListenable].
  BranchValueListenable({
    required ValueListenable<SignalChoice<TLeft, TRight>> selector,
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    required ValueListenable<TOut Function(TRight value)> onRight,
    super.equals,
    super.debugLabel,
  }) : super(
         selector: selector.asSignal(),
         onLeft: onLeft.asSignal(),
         onRight: onRight.asSignal(),
       );
}

/// Boolean conditional listenable extending [IfSignal] and implementing
/// [SignalValueListenable].
final class IfValueListenable<TOut> extends IfSignal<TOut>
    implements SignalValueListenable<TOut> {
  /// Creates a boolean conditional [ValueListenable] choosing between
  /// [onTrue] and [onFalse].
  IfValueListenable({
    required ValueListenable<bool> condition,
    required ValueListenable<TOut> onTrue,
    required ValueListenable<TOut> onFalse,
    super.equals,
    super.debugLabel,
  }) : super(
         condition: condition.asSignal(),
         onTrue: onTrue.asSignal(),
         onFalse: onFalse.asSignal(),
       );
}

/// Nullable fallback listenable extending [OrElseSignal] and implementing
/// [SignalValueListenable].
final class OrElseValueListenable<T extends Object> extends OrElseSignal<T>
    implements SignalValueListenable<T> {
  /// Creates a nullable fallback [ValueListenable] yielding [source] when
  /// non-null or [fallback] otherwise.
  OrElseValueListenable({
    required ValueListenable<T?> source,
    required ValueListenable<T> fallback,
    super.equals,
    super.debugLabel,
  }) : super(source: source.asSignal(), fallback: fallback.asSignal());
}
