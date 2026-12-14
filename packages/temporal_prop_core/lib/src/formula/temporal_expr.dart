/// Quint-style Temporal Logic expression AST adapted to Dart conventions.
///
/// Expressions are parameterized by an evaluation context [Ctx] (such as a
/// `TemporalSnapshot` at runtime/PBT or a state object in the model checker).
sealed class TemporalExpr<Ctx> {
  const TemporalExpr();

  /// Human-readable representation used in counterexample reports.
  String describe();

  /// Whether this expression contains any past-time temporal operators
  /// (`once`, `historically`, `previously`, `since`).
  bool get hasPastOperators;

  /// Logical conjunction (`this && other`).
  TemporalExpr<Ctx> and(TemporalExpr<Ctx> other) => AndExpr<Ctx>(this, other);

  /// Logical disjunction (`this || other`).
  TemporalExpr<Ctx> or(TemporalExpr<Ctx> other) => OrExpr<Ctx>(this, other);

  /// Logical implication (`this => other`, Quint `implies`).
  TemporalExpr<Ctx> implies(TemporalExpr<Ctx> other) =>
      ImpliesExpr<Ctx>(this, other);

  /// Logical equivalence (`this <=> other`).
  TemporalExpr<Ctx> iff(TemporalExpr<Ctx> other) => IffExpr<Ctx>(this, other);

  /// Logical negation (`!this`).
  TemporalExpr<Ctx> not() => NotExpr<Ctx>(this);

  /// Past-time `since` (`this S other`): [other] held at some point in the past
  /// (or now), and [this] has held continuously ever since.
  TemporalExpr<Ctx> since(TemporalExpr<Ctx> other) =>
      SinceExpr<Ctx>(this, other);

  /// Contravariantly projects this expression onto context [Ctx2] by
  /// evaluating every atomic predicate against `project(ctx2)`.
  ///
  /// Preserves AST structure, labels, [describe], and [hasPastOperators].
  TemporalExpr<Ctx2> contramap<Ctx2>(Ctx Function(Ctx2 ctx) project) =>
      switch (this) {
        ConstExpr<Ctx>(:final value) => ConstExpr<Ctx2>(value),
        AtomExpr<Ctx>(:final predicate, :final label) => AtomExpr<Ctx2>(
          (ctx2) => predicate(project(ctx2)),
          label: label,
        ),
        NotExpr<Ctx>(:final inner) => NotExpr<Ctx2>(inner.contramap(project)),
        AndExpr<Ctx>(:final left, :final right) => AndExpr<Ctx2>(
          left.contramap(project),
          right.contramap(project),
        ),
        OrExpr<Ctx>(:final left, :final right) => OrExpr<Ctx2>(
          left.contramap(project),
          right.contramap(project),
        ),
        ImpliesExpr<Ctx>(:final antecedent, :final consequent) =>
          ImpliesExpr<Ctx2>(
            antecedent.contramap(project),
            consequent.contramap(project),
          ),
        IffExpr<Ctx>(:final left, :final right) => IffExpr<Ctx2>(
          left.contramap(project),
          right.contramap(project),
        ),
        OnceExpr<Ctx>(:final inner) => OnceExpr<Ctx2>(inner.contramap(project)),
        HistoricallyExpr<Ctx>(:final inner) => HistoricallyExpr<Ctx2>(
          inner.contramap(project),
        ),
        PreviouslyExpr<Ctx>(:final inner) => PreviouslyExpr<Ctx2>(
          inner.contramap(project),
        ),
        SinceExpr<Ctx>(:final ongoing, :final trigger) => SinceExpr<Ctx2>(
          ongoing.contramap(project),
          trigger.contramap(project),
        ),
      };

  /// Logical conjunction operator (`this && other`).
  TemporalExpr<Ctx> operator &(TemporalExpr<Ctx> other) => and(other);

  /// Logical disjunction operator (`this || other`).
  TemporalExpr<Ctx> operator |(TemporalExpr<Ctx> other) => or(other);

  /// Logical negation operator (`!this`).
  TemporalExpr<Ctx> operator ~() => not();

  @override
  String toString() => describe();
}

/// Constant boolean [TemporalExpr].
final class ConstExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Constant boolean truth value.
  final bool value;

  /// Creates a constant boolean expression.
  const ConstExpr(this.value);

  @override
  bool get hasPastOperators => false;

  @override
  String describe() => value ? 'true' : 'false';
}

/// Atomic predicate [TemporalExpr].
final class AtomExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Predicate evaluated against the context.
  final bool Function(Ctx ctx) predicate;

  /// Human-readable label shown in counterexamples.
  final String label;

  /// Creates an atomic predicate expression.
  const AtomExpr(this.predicate, {required this.label});

  @override
  bool get hasPastOperators => false;

  @override
  String describe() => label;
}

/// Logical negation (`!inner`) [TemporalExpr].
final class NotExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Operand expression being negated.
  final TemporalExpr<Ctx> inner;

  /// Creates a negation expression.
  const NotExpr(this.inner);

  @override
  bool get hasPastOperators => inner.hasPastOperators;

  @override
  String describe() => '!${_wrap(inner)}';
}

/// Logical conjunction (`left && right`) [TemporalExpr].
final class AndExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Left-hand operand expression.
  final TemporalExpr<Ctx> left;

  /// Right-hand operand expression.
  final TemporalExpr<Ctx> right;

  /// Creates a conjunction expression.
  const AndExpr(this.left, this.right);

  @override
  bool get hasPastOperators => left.hasPastOperators || right.hasPastOperators;

  @override
  String describe() => '(${left.describe()} && ${right.describe()})';
}

/// Logical disjunction (`left || right`) [TemporalExpr].
final class OrExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Left-hand operand expression.
  final TemporalExpr<Ctx> left;

  /// Right-hand operand expression.
  final TemporalExpr<Ctx> right;

  /// Creates a disjunction expression.
  const OrExpr(this.left, this.right);

  @override
  bool get hasPastOperators => left.hasPastOperators || right.hasPastOperators;

  @override
  String describe() => '(${left.describe()} || ${right.describe()})';
}

/// Logical implication (`antecedent => consequent`) [TemporalExpr].
final class ImpliesExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Condition expression on the left side of the implication.
  final TemporalExpr<Ctx> antecedent;

  /// Required expression when [antecedent] holds.
  final TemporalExpr<Ctx> consequent;

  /// Creates an implication expression.
  const ImpliesExpr(this.antecedent, this.consequent);

  @override
  bool get hasPastOperators =>
      antecedent.hasPastOperators || consequent.hasPastOperators;

  @override
  String describe() => '(${antecedent.describe()} => ${consequent.describe()})';
}

/// Logical equivalence (`left <=> right`) [TemporalExpr].
final class IffExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Left-hand operand expression.
  final TemporalExpr<Ctx> left;

  /// Right-hand operand expression.
  final TemporalExpr<Ctx> right;

  /// Creates a biconditional equivalence expression.
  const IffExpr(this.left, this.right);

  @override
  bool get hasPastOperators => left.hasPastOperators || right.hasPastOperators;

  @override
  String describe() => '(${left.describe()} <=> ${right.describe()})';
}

/// Past-time `once(P)` (◇⁻ P): `P` held at the current step or some past step.
final class OnceExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Subformula checked at the current or past steps.
  final TemporalExpr<Ctx> inner;

  /// Creates a past-time `once` expression.
  const OnceExpr(this.inner);

  @override
  bool get hasPastOperators => true;

  @override
  String describe() => 'once(${inner.describe()})';
}

/// Past-time `historically(P)` (□⁻ P): `P` held at the current step and all
/// past steps.
final class HistoricallyExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Subformula required at the current and all past steps.
  final TemporalExpr<Ctx> inner;

  /// Creates a past-time `historically` expression.
  const HistoricallyExpr(this.inner);

  @override
  bool get hasPastOperators => true;

  @override
  String describe() => 'historically(${inner.describe()})';
}

/// Past-time `previously(P)` (⊖ P): `P` held at the immediately preceding step.
/// Evaluates to `false` at step 0.
final class PreviouslyExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Subformula evaluated at the previous step.
  final TemporalExpr<Ctx> inner;

  /// Creates a past-time `previously` expression.
  const PreviouslyExpr(this.inner);

  @override
  bool get hasPastOperators => true;

  @override
  String describe() => 'previously(${inner.describe()})';
}

/// Past-time `since(P, Q)` (P S Q): `Q` held at some step `j <= i`, and `P`
/// held for every step `k` with `j < k <= i`.
final class SinceExpr<Ctx> extends TemporalExpr<Ctx> {
  /// Expression that must hold after [trigger] occurred.
  final TemporalExpr<Ctx> ongoing;

  /// Expression whose occurrence starts the `since` interval.
  final TemporalExpr<Ctx> trigger;

  /// Creates a past-time `since` expression.
  const SinceExpr(this.ongoing, this.trigger);

  @override
  bool get hasPastOperators => true;

  @override
  String describe() => 'since(${ongoing.describe()}, ${trigger.describe()})';
}

String _wrap<Ctx>(TemporalExpr<Ctx> expr) {
  return switch (expr) {
    AtomExpr<Ctx>() ||
    ConstExpr<Ctx>() ||
    OnceExpr<Ctx>() ||
    HistoricallyExpr<Ctx>() ||
    PreviouslyExpr<Ctx>() ||
    SinceExpr<Ctx>() => expr.describe(),
    _ => '(${expr.describe()})',
  };
}

// ---------------------------------------------------------------------------
// Quint-style top-level builders (Dart conventions)
// ---------------------------------------------------------------------------

/// Wraps a Dart predicate into a [TemporalExpr].
TemporalExpr<Ctx> prop<Ctx>(
  bool Function(Ctx ctx) predicate, {
  String label = 'predicate',
}) => AtomExpr<Ctx>(predicate, label: label);

/// Constant boolean expression.
TemporalExpr<Ctx> literal<Ctx>(bool value) => ConstExpr<Ctx>(value);

/// Past-time `once(expr)`.
TemporalExpr<Ctx> once<Ctx>(TemporalExpr<Ctx> expr) => OnceExpr<Ctx>(expr);

/// Past-time `historically(expr)`.
TemporalExpr<Ctx> historically<Ctx>(TemporalExpr<Ctx> expr) =>
    HistoricallyExpr<Ctx>(expr);

/// Past-time `previously(expr)`.
TemporalExpr<Ctx> previously<Ctx>(TemporalExpr<Ctx> expr) =>
    PreviouslyExpr<Ctx>(expr);

/// Past-time `since(ongoing, trigger)`.
TemporalExpr<Ctx> since<Ctx>(
  TemporalExpr<Ctx> ongoing,
  TemporalExpr<Ctx> trigger,
) => SinceExpr<Ctx>(ongoing, trigger);

/// Quint `all { ... }` conjunction over multiple expressions.
TemporalExpr<Ctx> allHold<Ctx>(Iterable<TemporalExpr<Ctx>> exprs) {
  final list = exprs.toList(growable: false);
  if (list.isEmpty) return ConstExpr<Ctx>(true);
  return list.reduce((a, b) => a.and(b));
}

/// Quint `any { ... }` disjunction over multiple expressions.
TemporalExpr<Ctx> anyHolds<Ctx>(Iterable<TemporalExpr<Ctx>> exprs) {
  final list = exprs.toList(growable: false);
  if (list.isEmpty) return ConstExpr<Ctx>(false);
  return list.reduce((a, b) => a.or(b));
}
