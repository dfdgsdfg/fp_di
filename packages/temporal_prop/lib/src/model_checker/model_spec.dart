import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';

/// Quint-style non-deterministic choice helper.
Iterable<T> oneOf<T>(Iterable<T> values) => values;

/// A named state-machine action supporting Quint-style non-determinism.
final class ModelAction<S> {
  /// Action name reported in traces and fairness constraints.
  final String name;

  /// Optional precondition determining whether this action is enabled.
  final bool Function(S state)? guard;

  /// Transition function returning zero or more successor states.
  final Iterable<S> Function(S state) step;

  /// Creates a model action with [name], [step], and optional [guard].
  const ModelAction({required this.name, required this.step, this.guard});

  /// Deterministic single-successor action.
  factory ModelAction.deterministic({
    required String name,
    bool Function(S state)? guard,
    required S Function(S state) step,
  }) => ModelAction<S>(name: name, guard: guard, step: (s) => <S>[step(s)]);

  /// Quint `nondet x = oneOf(choices(state))` action.
  static ModelAction<S> nondet<S, T>({
    required String name,
    bool Function(S state)? guard,
    required Iterable<T> Function(S state) choices,
    required S Function(S state, T choice) step,
  }) => ModelAction<S>(
    name: name,
    guard: (s) {
      if (guard != null && !guard(s)) return false;
      return choices(s).isNotEmpty;
    },
    step: (s) => [for (final c in choices(s)) step(s, c)],
  );

  /// Returns whether this action is enabled in [state].
  bool isEnabled(S state) => guard?.call(state) ?? true;
}

/// Kind of TLA+/Quint fairness assumption for liveness checking.
enum FairnessKind {
  /// Weak Fairness (`WF_vars(A)`): if `A` stays continuously enabled, it must
  /// eventually be taken.
  weak,

  /// Strong Fairness (`SF_vars(A)`): if `A` is repeatedly enabled, it must
  /// eventually be taken.
  strong,
}

/// Fairness assumption attached to a [TemporalModel].
final class FairnessConstraint {
  /// Whether this constraint specifies weak or strong fairness.
  final FairnessKind kind;

  /// Display label for this constraint (for example `'WF(step)'`).
  final String label;

  /// Predicate matching action names governed by this constraint.
  final bool Function(String actionName) matchesAction;

  const FairnessConstraint._({
    required this.kind,
    required this.label,
    required this.matchesAction,
  });

  /// Weak fairness on an exact action name (`WF_vars(actionName)`).
  factory FairnessConstraint.weakFair(String actionName) =>
      FairnessConstraint._(
        kind: FairnessKind.weak,
        label: 'WF($actionName)',
        matchesAction: (name) => name == actionName,
      );

  /// Strong fairness on an exact action name (`SF_vars(actionName)`).
  factory FairnessConstraint.strongFair(String actionName) =>
      FairnessConstraint._(
        kind: FairnessKind.strong,
        label: 'SF($actionName)',
        matchesAction: (name) => name == actionName,
      );

  /// Weak fairness matching a family of actions (e.g. `prefix` for
  /// parameterized actions like `async.completeFuture`).
  factory FairnessConstraint.weakFairMatching(
    String label,
    bool Function(String actionName) matcher,
  ) => FairnessConstraint._(
    kind: FairnessKind.weak,
    label: 'WF($label)',
    matchesAction: matcher,
  );

  /// Strong fairness matching a family of actions.
  factory FairnessConstraint.strongFairMatching(
    String label,
    bool Function(String actionName) matcher,
  ) => FairnessConstraint._(
    kind: FairnessKind.strong,
    label: 'SF($label)',
    matchesAction: matcher,
  );
}

/// Transition context passed to [TransitionProperty] during model checking.
final class ModelStepContext<S> {
  /// State before the transition.
  final S prevState;

  /// State after the transition.
  final S state;

  /// Name of the action that produced this transition.
  final String actionName;

  /// Creates a transition step context.
  const ModelStepContext({
    required this.prevState,
    required this.state,
    required this.actionName,
  });
}

/// Path context passed to [TemporalModel.pathInvariants] at every explored
/// step, including the initial step.
///
/// At an initial state, [prevState] and [actionName] are `null`.
final class ModelPathContext<S> {
  /// Current state at this step.
  final S state;

  /// Previous state, or `null` at an initial state.
  final S? prevState;

  /// Action name taken to reach [state], or `null` at an initial state.
  final String? actionName;

  /// Creates a path context for [state], optional [prevState], and
  /// [actionName].
  const ModelPathContext({
    required this.state,
    this.prevState,
    this.actionName,
  });

  /// Whether this context represents an initial state.
  bool get isInitial => actionName == null;

  @override
  String toString() =>
      'ModelPathContext(${actionName ?? '<Init>'}: $prevState -> $state)';
}

/// First-class reachability witness checked during [ModelChecker.verify] BFS.
///
/// Captures the shortest trace reaching a state where [predicate] holds,
/// without requiring an inverted safety invariant.
final class ModelWitness<S> {
  /// Unique name identifying this witness on [ModelCheckResult.witnesses].
  final String name;

  /// Target state predicate satisfied by the witness trace endpoint.
  final bool Function(S state) predicate;

  /// Optional human-readable description of the target condition.
  final String? description;

  /// Creates a [ModelWitness] target.
  const ModelWitness({
    required this.name,
    required this.predicate,
    this.description,
  });
}

/// Complete Quint-style state-machine model checked by [ModelChecker].
///
/// [invariants] may use past-time operators (`once`, `historically`,
/// `previously`, `since`) over the visited state sequence. [pathInvariants]
/// additionally see the previous state and the action name of each step.
/// [ModelChecker.verify] explores the finite product of `S` and the
/// past-time history bits only when such invariants exist.
final class TemporalModel<S> {
  /// Display name of this model.
  final String name;

  /// Initial states from which exploration begins.
  final Iterable<S> initialStates;

  /// Actions that define the transition relation.
  final List<ModelAction<S>> actions;

  /// Fairness assumptions used when checking [liveness].
  final List<FairnessConstraint> fairness;

  /// State invariants checked across reachable states.
  final List<AlwaysProperty<S>> invariants;

  /// Transition properties checked on every explored step.
  final List<TransitionProperty<ModelStepContext<S>>> transitions;

  /// Liveness properties checked against fair cycles.
  final List<TemporalProperty<S>> liveness;

  /// Safety invariants evaluated on every explored step with its
  /// [ModelPathContext] (`state`, `prevState`, `actionName`).
  ///
  /// The checker evaluates them on every explored edge, not only on newly
  /// discovered states, because their verdict can depend on the edge.
  final List<AlwaysProperty<ModelPathContext<S>>> pathInvariants;

  /// Whether unintended zero-successor states fail with a `Deadlock`
  /// violation (mirroring TLA+/TLC `CHECK_DEADLOCK`).
  final bool checkDeadlock;

  /// Optional predicate exempting legitimate terminal states from
  /// [checkDeadlock].
  final bool Function(S state)? isTerminalState;

  /// Optional state constraint pruning states outside the bounded domain
  /// (mirroring TLA+/TLC `CONSTRAINT`).
  final bool Function(S state)? stateConstraint;

  /// Optional action constraint pruning disallowed transitions
  /// (mirroring TLA+/TLC `ACTION_CONSTRAINT`).
  final bool Function(ModelStepContext<S> step)? actionConstraint;

  /// Optional deduplication projection key for visited states
  /// (mirroring TLA+/TLC `VIEW`).
  final Object Function(S state)? stateView;

  /// Optional symmetry canonicalization mapping equivalent states to one
  /// representative (mirroring TLA+/TLC `SYMMETRY`).
  ///
  /// Sound only for safety, witness, and deadlock checks; rejected when paired
  /// with [liveness] or [stateView].
  final S Function(S state)? canonicalize;

  /// Reachability witnesses recorded as shortest BFS traces on
  /// `ModelCheckResult.witnesses`.
  final List<ModelWitness<S>> witnesses;

  /// Creates a [TemporalModel].
  const TemporalModel({
    required this.name,
    required this.initialStates,
    required this.actions,
    this.fairness = const [],
    this.invariants = const [],
    this.transitions = const [],
    this.liveness = const [],
    this.pathInvariants = const [],
    this.checkDeadlock = false,
    this.isTerminalState,
    this.stateConstraint,
    this.actionConstraint,
    this.stateView,
    this.canonicalize,
    this.witnesses = const [],
  });

  /// Names of all properties declared on this model, in declaration order.
  List<String> get propertyNames => List<String>.unmodifiable([
    for (final p in invariants) p.name,
    for (final p in pathInvariants) p.name,
    for (final p in transitions) p.name,
    for (final p in liveness) p.name,
  ]);

  /// Returns a copy with the given fields replaced.
  TemporalModel<S> copyWith({
    String? name,
    Iterable<S>? initialStates,
    List<ModelAction<S>>? actions,
    List<FairnessConstraint>? fairness,
    List<AlwaysProperty<S>>? invariants,
    List<TransitionProperty<ModelStepContext<S>>>? transitions,
    List<TemporalProperty<S>>? liveness,
    List<AlwaysProperty<ModelPathContext<S>>>? pathInvariants,
    bool? checkDeadlock,
    bool Function(S state)? isTerminalState,
    bool Function(S state)? stateConstraint,
    bool Function(ModelStepContext<S> step)? actionConstraint,
    Object Function(S state)? stateView,
    S Function(S state)? canonicalize,
    List<ModelWitness<S>>? witnesses,
  }) => TemporalModel<S>(
    name: name ?? this.name,
    initialStates: initialStates ?? this.initialStates,
    actions: actions ?? this.actions,
    fairness: fairness ?? this.fairness,
    invariants: invariants ?? this.invariants,
    transitions: transitions ?? this.transitions,
    liveness: liveness ?? this.liveness,
    pathInvariants: pathInvariants ?? this.pathInvariants,
    checkDeadlock: checkDeadlock ?? this.checkDeadlock,
    isTerminalState: isTerminalState ?? this.isTerminalState,
    stateConstraint: stateConstraint ?? this.stateConstraint,
    actionConstraint: actionConstraint ?? this.actionConstraint,
    stateView: stateView ?? this.stateView,
    canonicalize: canonicalize ?? this.canonicalize,
    witnesses: witnesses ?? this.witnesses,
  );
}

/// Evaluates a pure propositional [TemporalExpr] on a single state [S].
bool evaluateStateExpr<S>(TemporalExpr<S> expr, S state) {
  return switch (expr) {
    ConstExpr<S>(:final value) => value,
    AtomExpr<S>(:final predicate) => predicate(state),
    NotExpr<S>(:final inner) => !evaluateStateExpr(inner, state),
    AndExpr<S>(:final left, :final right) =>
      evaluateStateExpr(left, state) && evaluateStateExpr(right, state),
    OrExpr<S>(:final left, :final right) =>
      evaluateStateExpr(left, state) || evaluateStateExpr(right, state),
    ImpliesExpr<S>(:final antecedent, :final consequent) =>
      !evaluateStateExpr(antecedent, state) ||
          evaluateStateExpr(consequent, state),
    IffExpr<S>(:final left, :final right) =>
      evaluateStateExpr(left, state) == evaluateStateExpr(right, state),
    OnceExpr<S>() ||
    HistoricallyExpr<S>() ||
    PreviouslyExpr<S>() ||
    SinceExpr<S>() => throw UnsupportedError(
      'Past-time operators inside static state invariants require trace '
      'expansion; use runtime/PBT monitoring or encode history bit in state.',
    ),
  };
}
