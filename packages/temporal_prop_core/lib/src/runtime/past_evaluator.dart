import '../formula/temporal_expr.dart';

/// Online O(1)-memory evaluator for [TemporalExpr], supporting propositional
/// logic and past-time LTL (`once`, `historically`, `previously`, `since`).
///
/// Short-circuiting policy:
/// - When the right-hand branch contains past-time operators
///   (`hasPastOperators == true`), both branches are always evaluated so nested
///   past-time state bits stay synchronized.
/// - When the right-hand branch is purely propositional
///   (`hasPastOperators == false`), standard Dart short-circuiting applies so
///   null/type-guarded implications like `(x is Foo) => (x as Foo).ok` work
///   safely without throwing.
abstract class PastEvaluator<Ctx> {
  /// Advances the evaluator by one step over [ctx] and returns the result.
  bool step(Ctx ctx);

  /// Advances past-time operator state over [ctx] without evaluating
  /// standalone leaf atoms when a branch is short-circuited or skipped by a
  /// property guard.
  void observe(Ctx ctx);

  /// Resets all past-time operator state back to step 0.
  void reset();

  int? _cachedBitCount;

  /// Number of boolean history bits held by the past-time nodes
  /// (`once`, `historically`, `previously`, `since`) of this evaluator.
  ///
  /// Purely propositional evaluators hold zero bits.
  int get stateBitCount => _cachedBitCount ??= _countBits();

  /// Captures the current history bits as an immutable, value-equal
  /// [PastStateKey].
  ///
  /// The key excludes step-local telemetry (such as the last implication
  /// antecedent), so two evaluators with equal keys produce equal verdicts for
  /// every future input sequence.
  PastStateKey captureState() => captureAll<Ctx>([this]);

  /// Restores history bits previously produced by [captureState] on an
  /// evaluator compiled from the same expression.
  ///
  /// Throws [ArgumentError] if [key] has a different bit count.
  void restoreState(PastStateKey key) => restoreAll<Ctx>([this], key);

  /// Captures the concatenated history bits of all [evaluators] in order.
  static PastStateKey captureAll<Ctx>(Iterable<PastEvaluator<Ctx>> evaluators) {
    final writer = _BitWriter();
    for (final e in evaluators) {
      e._save(writer);
    }
    return writer.build();
  }

  /// Restores the concatenated history bits produced by [captureAll] on the
  /// same ordered list of [evaluators].
  static void restoreAll<Ctx>(
    Iterable<PastEvaluator<Ctx>> evaluators,
    PastStateKey key,
  ) {
    final list = evaluators.toList(growable: false);
    var expected = 0;
    for (final e in list) {
      expected += e.stateBitCount;
    }
    if (expected != key.bitCount) {
      throw ArgumentError.value(
        key,
        'key',
        'PastStateKey holds ${key.bitCount} bits but the evaluators hold '
            '$expected bits',
      );
    }
    final reader = _BitReader(key);
    for (final e in list) {
      e._load(reader);
    }
  }

  int _countBits();

  void _save(_BitWriter out);

  void _load(_BitReader input);

  /// Compiles [expr] into an online [PastEvaluator].
  static PastEvaluator<Ctx> compile<Ctx>(TemporalExpr<Ctx> expr) {
    return switch (expr) {
      ConstExpr<Ctx>(:final value) => _ConstEval<Ctx>(value),
      AtomExpr<Ctx>(:final predicate) => _AtomEval<Ctx>(predicate),
      NotExpr<Ctx>(:final inner) => _NotEval<Ctx>(compile(inner)),
      AndExpr<Ctx>(:final left, :final right) => _AndEval<Ctx>(
        compile(left),
        compile(right),
        eagerRight: right.hasPastOperators,
      ),
      OrExpr<Ctx>(:final left, :final right) => _OrEval<Ctx>(
        compile(left),
        compile(right),
        eagerRight: right.hasPastOperators,
      ),
      ImpliesExpr<Ctx>(:final antecedent, :final consequent) =>
        _ImpliesEval<Ctx>(
          compile(antecedent),
          compile(consequent),
          eagerConsequent: consequent.hasPastOperators,
        ),
      IffExpr<Ctx>(:final left, :final right) => _IffEval<Ctx>(
        compile(left),
        compile(right),
      ),
      OnceExpr<Ctx>(:final inner) => _OnceEval<Ctx>(compile(inner)),
      HistoricallyExpr<Ctx>(:final inner) => _HistoricallyEval<Ctx>(
        compile(inner),
      ),
      PreviouslyExpr<Ctx>(:final inner) => _PreviouslyEval<Ctx>(compile(inner)),
      SinceExpr<Ctx>(:final ongoing, :final trigger) => _SinceEval<Ctx>(
        compile(ongoing),
        compile(trigger),
      ),
    };
  }
}

final class _ConstEval<Ctx> extends PastEvaluator<Ctx> {
  final bool value;
  _ConstEval(this.value);

  @override
  @pragma('vm:prefer-inline')
  bool step(Ctx ctx) => value;

  @override
  void observe(Ctx ctx) {}

  @override
  void reset() {}

  @override
  int _countBits() => 0;

  @override
  void _save(_BitWriter out) {}

  @override
  void _load(_BitReader input) {}
}

final class _AtomEval<Ctx> extends PastEvaluator<Ctx> {
  final bool Function(Ctx ctx) predicate;
  _AtomEval(this.predicate);

  @override
  @pragma('vm:prefer-inline')
  bool step(Ctx ctx) => predicate(ctx);

  @override
  void observe(Ctx ctx) {}

  @override
  void reset() {}

  @override
  int _countBits() => 0;

  @override
  void _save(_BitWriter out) {}

  @override
  void _load(_BitReader input) {}
}

final class _NotEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> inner;
  _NotEval(this.inner);

  @override
  bool step(Ctx ctx) => !inner.step(ctx);

  @override
  void observe(Ctx ctx) => inner.observe(ctx);

  @override
  void reset() => inner.reset();

  @override
  int _countBits() => inner.stateBitCount;

  @override
  void _save(_BitWriter out) {
    inner._save(out);
  }

  @override
  void _load(_BitReader input) {
    inner._load(input);
  }
}

final class _AndEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> left;
  final PastEvaluator<Ctx> right;
  final bool eagerRight;
  _AndEval(this.left, this.right, {required this.eagerRight});

  @override
  bool step(Ctx ctx) {
    final l = left.step(ctx);
    if (!l) {
      if (eagerRight) right.observe(ctx);
      return false;
    }
    return right.step(ctx);
  }

  @override
  void observe(Ctx ctx) {
    left.observe(ctx);
    if (eagerRight) right.observe(ctx);
  }

  @override
  void reset() {
    left.reset();
    right.reset();
  }

  @override
  int _countBits() => left.stateBitCount + right.stateBitCount;

  @override
  void _save(_BitWriter out) {
    left._save(out);
    right._save(out);
  }

  @override
  void _load(_BitReader input) {
    left._load(input);
    right._load(input);
  }
}

final class _OrEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> left;
  final PastEvaluator<Ctx> right;
  final bool eagerRight;
  _OrEval(this.left, this.right, {required this.eagerRight});

  @override
  bool step(Ctx ctx) {
    final l = left.step(ctx);
    if (l) {
      if (eagerRight) right.observe(ctx);
      return true;
    }
    return right.step(ctx);
  }

  @override
  void observe(Ctx ctx) {
    left.observe(ctx);
    if (eagerRight) right.observe(ctx);
  }

  @override
  void reset() {
    left.reset();
    right.reset();
  }

  @override
  int _countBits() => left.stateBitCount + right.stateBitCount;

  @override
  void _save(_BitWriter out) {
    left._save(out);
    right._save(out);
  }

  @override
  void _load(_BitReader input) {
    left._load(input);
    right._load(input);
  }
}

final class _ImpliesEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> antecedent;
  final PastEvaluator<Ctx> consequent;
  final bool eagerConsequent;
  bool lastAntecedent = false;

  _ImpliesEval(
    this.antecedent,
    this.consequent, {
    required this.eagerConsequent,
  });

  @override
  bool step(Ctx ctx) {
    final a = antecedent.step(ctx);
    lastAntecedent = a;
    if (!a) {
      if (eagerConsequent) consequent.observe(ctx);
      return true;
    }
    return consequent.step(ctx);
  }

  @override
  void observe(Ctx ctx) {
    lastAntecedent = false;
    antecedent.observe(ctx);
    if (eagerConsequent) consequent.observe(ctx);
  }

  @override
  void reset() {
    lastAntecedent = false;
    antecedent.reset();
    consequent.reset();
  }

  @override
  int _countBits() => antecedent.stateBitCount + consequent.stateBitCount;

  @override
  void _save(_BitWriter out) {
    antecedent._save(out);
    consequent._save(out);
  }

  @override
  void _load(_BitReader input) {
    antecedent._load(input);
    consequent._load(input);
  }
}

final class _IffEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> left;
  final PastEvaluator<Ctx> right;
  _IffEval(this.left, this.right);

  @override
  bool step(Ctx ctx) {
    final l = left.step(ctx);
    final r = right.step(ctx);
    return l == r;
  }

  @override
  void observe(Ctx ctx) {
    left.observe(ctx);
    right.observe(ctx);
  }

  @override
  void reset() {
    left.reset();
    right.reset();
  }

  @override
  int _countBits() => left.stateBitCount + right.stateBitCount;

  @override
  void _save(_BitWriter out) {
    left._save(out);
    right._save(out);
  }

  @override
  void _load(_BitReader input) {
    left._load(input);
    right._load(input);
  }
}

final class _OnceEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> inner;
  bool _seen = false;
  _OnceEval(this.inner);

  @override
  bool step(Ctx ctx) {
    final now = inner.step(ctx);
    _seen = _seen || now;
    return _seen;
  }

  @override
  void observe(Ctx ctx) {
    step(ctx);
  }

  @override
  void reset() {
    _seen = false;
    inner.reset();
  }

  @override
  int _countBits() => 1 + inner.stateBitCount;

  @override
  void _save(_BitWriter out) {
    out.add(_seen);
    inner._save(out);
  }

  @override
  void _load(_BitReader input) {
    _seen = input.next();
    inner._load(input);
  }
}

final class _HistoricallyEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> inner;
  bool _all = true;
  _HistoricallyEval(this.inner);

  @override
  bool step(Ctx ctx) {
    final now = inner.step(ctx);
    _all = _all && now;
    return _all;
  }

  @override
  void observe(Ctx ctx) {
    step(ctx);
  }

  @override
  void reset() {
    _all = true;
    inner.reset();
  }

  @override
  int _countBits() => 1 + inner.stateBitCount;

  @override
  void _save(_BitWriter out) {
    out.add(_all);
    inner._save(out);
  }

  @override
  void _load(_BitReader input) {
    _all = input.next();
    inner._load(input);
  }
}

final class _PreviouslyEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> inner;
  bool _prev = false;
  _PreviouslyEval(this.inner);

  @override
  bool step(Ctx ctx) {
    final result = _prev;
    _prev = inner.step(ctx);
    return result;
  }

  @override
  void observe(Ctx ctx) {
    step(ctx);
  }

  @override
  void reset() {
    _prev = false;
    inner.reset();
  }

  @override
  int _countBits() => 1 + inner.stateBitCount;

  @override
  void _save(_BitWriter out) {
    out.add(_prev);
    inner._save(out);
  }

  @override
  void _load(_BitReader input) {
    _prev = input.next();
    inner._load(input);
  }
}

final class _SinceEval<Ctx> extends PastEvaluator<Ctx> {
  final PastEvaluator<Ctx> ongoing;
  final PastEvaluator<Ctx> trigger;
  bool _holding = false;
  _SinceEval(this.ongoing, this.trigger);

  @override
  bool step(Ctx ctx) {
    final p = ongoing.step(ctx);
    final q = trigger.step(ctx);
    _holding = q || (p && _holding);
    return _holding;
  }

  @override
  void observe(Ctx ctx) {
    step(ctx);
  }

  @override
  void reset() {
    _holding = false;
    ongoing.reset();
    trigger.reset();
  }

  @override
  int _countBits() => 1 + ongoing.stateBitCount + trigger.stateBitCount;

  @override
  void _save(_BitWriter out) {
    out.add(_holding);
    ongoing._save(out);
    trigger._save(out);
  }

  @override
  void _load(_BitReader input) {
    _holding = input.next();
    ongoing._load(input);
    trigger._load(input);
  }
}

/// Exposes whether the top-level antecedent of an implication triggered on the
/// most recent step (used for vacuity coverage tracking).
@pragma('vm:prefer-inline')
bool impliesAntecedentTriggered<Ctx>(PastEvaluator<Ctx> evaluator) {
  if (evaluator is _ImpliesEval<Ctx>) {
    return evaluator.lastAntecedent;
  }
  return false;
}

/// Immutable, value-equal snapshot of the boolean history bits of one or more
/// [PastEvaluator]s.
///
/// Bits are packed into 30-bit words, so keys of any length stay exact on
/// both the Dart VM and the web.
final class PastStateKey {
  static const int _wordBits = 30;

  /// Number of history bits in this key.
  final int bitCount;
  final List<int> _words;
  final int _hash;

  PastStateKey._(this.bitCount, List<int> words)
    : _words = List<int>.unmodifiable(words),
      _hash = Object.hash(bitCount, Object.hashAll(words));

  /// Key without history bits (purely propositional evaluators).
  static final PastStateKey empty = PastStateKey._(0, const <int>[]);

  /// Builds a key from explicit bit values (index 0 first).
  factory PastStateKey.fromBits(Iterable<bool> bits) {
    final writer = _BitWriter();
    for (final b in bits) {
      writer.add(b);
    }
    return writer.build();
  }

  /// Returns the bit at [index].
  @pragma('vm:prefer-inline')
  bool operator [](int index) {
    RangeError.checkValidIndex(index, this, 'index', bitCount);
    return (_words[index ~/ _wordBits] >> (index % _wordBits)) & 1 == 1;
  }

  /// All bits in order.
  List<bool> toBits() =>
      List<bool>.unmodifiable([for (var i = 0; i < bitCount; i++) this[i]]);

  @override
  @pragma('vm:prefer-inline')
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! PastStateKey ||
        other.bitCount != bitCount ||
        other._hash != _hash) {
      return false;
    }
    for (var i = 0; i < _words.length; i++) {
      if (_words[i] != other._words[i]) return false;
    }
    return true;
  }

  @override
  @pragma('vm:prefer-inline')
  int get hashCode => _hash;

  @override
  @pragma('vm:never-inline')
  String toString() {
    final buf = StringBuffer('PastStateKey(');
    for (var i = 0; i < bitCount; i++) {
      buf.write(this[i] ? '1' : '0');
    }
    buf.write(')');
    return buf.toString();
  }
}

final class _BitWriter {
  final List<int> _words = <int>[];
  int _count = 0;

  @pragma('vm:prefer-inline')
  void add(bool bit) {
    final offset = _count % PastStateKey._wordBits;
    if (offset == 0) _words.add(0);
    if (bit) _words[_words.length - 1] |= 1 << offset;
    _count++;
  }

  PastStateKey build() =>
      _count == 0 ? PastStateKey.empty : PastStateKey._(_count, _words);
}

final class _BitReader {
  final PastStateKey _key;
  int _index = 0;

  _BitReader(this._key);

  @pragma('vm:prefer-inline')
  bool next() {
    final index = _index++;
    return (_key._words[index ~/ PastStateKey._wordBits] >>
                (index % PastStateKey._wordBits)) &
            1 ==
        1;
  }
}
