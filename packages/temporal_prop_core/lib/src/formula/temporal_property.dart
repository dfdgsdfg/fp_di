import '../trace/temporal_snapshot.dart';
import 'temporal_expr.dart';

/// Type alias for a temporal property evaluated on a 6+2 channel snapshot.
typedef SnapshotProperty<S, N, E, ExtE, ExtN> =
    TemporalProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>;

/// Top-level temporal specification property checked at runtime, in PBT, or by
/// the explicit-state model checker.
sealed class TemporalProperty<Ctx> {
  /// Unique name identifying this property within a spec or model.
  final String name;

  const TemporalProperty(this.name);

  /// Short category label for this property (e.g. `Always`, `LeadsTo`).
  String get kindLabel;

  /// Human-readable representation of this property formula.
  String describe();

  /// Safety invariant (`always(expr)` / `□P`).
  static AlwaysProperty<Ctx> always<Ctx>(
    String name,
    TemporalExpr<Ctx> expr, {
    TemporalExpr<Ctx>? when,
  }) => AlwaysProperty<Ctx>(name, expr, when: when);

  /// Alias for [always], matching Quint/TLA+ terminology.
  static AlwaysProperty<Ctx> invariant<Ctx>(
    String name,
    bool Function(Ctx ctx) predicate, {
    String? label,
    TemporalExpr<Ctx>? when,
  }) => AlwaysProperty<Ctx>(
    name,
    prop<Ctx>(predicate, label: label ?? name),
    when: when,
  );

  /// Safety property asserting `expr` is never true (`always(!expr)`).
  static AlwaysProperty<Ctx> never<Ctx>(String name, TemporalExpr<Ctx> expr) =>
      AlwaysProperty<Ctx>(name, expr.not());

  /// Transition / action property evaluated only when a state transition occurs
  /// (i.e. both previous and next state are available).
  static TransitionProperty<Ctx> transition<Ctx>(
    String name,
    TemporalExpr<Ctx> expr, {
    bool Function(Ctx ctx)? isTransition,
  }) => TransitionProperty<Ctx>(name, expr, isTransition: isTransition);

  /// Liveness response property (`trigger ~> target` / `□(trigger => ◇target)`).
  static LeadsToProperty<Ctx> leadsTo<Ctx>(
    String name,
    TemporalExpr<Ctx> trigger,
    TemporalExpr<Ctx> target, {
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
  }) => LeadsToProperty<Ctx>(
    name,
    trigger: trigger,
    target: target,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
  );

  /// Eventuality property (`eventually(target)` / `◇target`).
  static EventuallyProperty<Ctx> eventually<Ctx>(
    String name,
    TemporalExpr<Ctx> target, {
    TemporalExpr<Ctx>? when,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
  }) => EventuallyProperty<Ctx>(
    name,
    target: target,
    when: when,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
  );

  /// Returns a copy of this property with [newName], preserving all formulas
  /// and bounds.
  TemporalProperty<Ctx> renamed(String newName) => switch (this) {
    AlwaysProperty<Ctx>(:final expr, when: final guard) => AlwaysProperty<Ctx>(
      newName,
      expr,
      when: guard,
    ),
    TransitionProperty<Ctx>(:final expr, :final isTransition) =>
      TransitionProperty<Ctx>(newName, expr, isTransition: isTransition),
    LeadsToProperty<Ctx>(
      :final trigger,
      :final target,
      :final withinSteps,
      :final within,
      :final allowDispose,
    ) =>
      LeadsToProperty<Ctx>(
        newName,
        trigger: trigger,
        target: target,
        withinSteps: withinSteps,
        within: within,
        allowDispose: allowDispose,
      ),
    EventuallyProperty<Ctx>(
      :final target,
      when: final guard,
      :final withinSteps,
      :final within,
      :final allowDispose,
    ) =>
      EventuallyProperty<Ctx>(
        newName,
        target: target,
        when: guard,
        withinSteps: withinSteps,
        within: within,
        allowDispose: allowDispose,
      ),
  };

  /// Returns a copy of this property whose name is prefixed by [prefix].
  ///
  /// Returns `this` unchanged when [prefix] is empty.
  TemporalProperty<Ctx> prefixed(String prefix) =>
      prefix.isEmpty ? this : renamed('$prefix$name');

  /// Contravariantly projects this property onto context [Ctx2] by
  /// projecting every constituent [TemporalExpr] with [project].
  TemporalProperty<Ctx2> contramap<Ctx2>(Ctx Function(Ctx2 ctx) project) =>
      switch (this) {
        AlwaysProperty<Ctx>(:final name, :final expr, when: final guard) =>
          AlwaysProperty<Ctx2>(
            name,
            expr.contramap(project),
            when: guard?.contramap(project),
          ),
        TransitionProperty<Ctx>(
          :final name,
          :final expr,
          :final isTransition,
        ) =>
          TransitionProperty<Ctx2>(
            name,
            expr.contramap(project),
            isTransition: isTransition == null
                ? null
                : (ctx) => isTransition(project(ctx)),
          ),
        LeadsToProperty<Ctx>(
          :final name,
          :final trigger,
          :final target,
          :final withinSteps,
          :final within,
          :final allowDispose,
        ) =>
          LeadsToProperty<Ctx2>(
            name,
            trigger: trigger.contramap(project),
            target: target.contramap(project),
            withinSteps: withinSteps,
            within: within,
            allowDispose: allowDispose,
          ),
        EventuallyProperty<Ctx>(
          :final name,
          :final target,
          when: final guard,
          :final withinSteps,
          :final within,
          :final allowDispose,
        ) =>
          EventuallyProperty<Ctx2>(
            name,
            target: target.contramap(project),
            when: guard?.contramap(project),
            withinSteps: withinSteps,
            within: within,
            allowDispose: allowDispose,
          ),
      };

  /// Scopes this property by requiring [guard] to hold.
  ///
  /// - [AlwaysProperty] conjoins [guard] onto `when` (`guard && when`).
  /// - [TransitionProperty] weakens to `guard => expr` (or combines
  ///   `(guard && antecedent) => consequent` when already an implication).
  /// - [LeadsToProperty] restricts `trigger` to `guard && trigger`.
  /// - [EventuallyProperty] conjoins [guard] onto `when` (`guard && when`),
  ///   delaying one-shot activation until the first step where the combined
  ///   guard holds.
  TemporalProperty<Ctx> guardedBy(TemporalExpr<Ctx> guard) => switch (this) {
    AlwaysProperty<Ctx>(:final name, :final expr, when: final existingGuard) =>
      AlwaysProperty<Ctx>(
        name,
        expr,
        when: existingGuard == null ? guard : guard.and(existingGuard),
      ),
    TransitionProperty<Ctx>(:final name, :final expr, :final isTransition) =>
      switch (expr) {
        ImpliesExpr<Ctx>(:final antecedent, :final consequent) =>
          TransitionProperty<Ctx>(
            name,
            guard.and(antecedent).implies(consequent),
            isTransition: isTransition,
          ),
        _ => TransitionProperty<Ctx>(
          name,
          guard.implies(expr),
          isTransition: isTransition,
        ),
      },
    LeadsToProperty<Ctx>(
      :final name,
      :final trigger,
      :final target,
      :final withinSteps,
      :final within,
      :final allowDispose,
    ) =>
      LeadsToProperty<Ctx>(
        name,
        trigger: guard.and(trigger),
        target: target,
        withinSteps: withinSteps,
        within: within,
        allowDispose: allowDispose,
      ),
    EventuallyProperty<Ctx>(
      :final name,
      :final target,
      when: final existingGuard,
      :final withinSteps,
      :final within,
      :final allowDispose,
    ) =>
      EventuallyProperty<Ctx>(
        name,
        target: target,
        when: existingGuard == null ? guard : guard.and(existingGuard),
        withinSteps: withinSteps,
        within: within,
        allowDispose: allowDispose,
      ),
  };
}

/// Safety property `always(expr)`.
final class AlwaysProperty<Ctx> extends TemporalProperty<Ctx> {
  /// Invariant formula evaluated on each step.
  final TemporalExpr<Ctx> expr;

  /// Optional guard expression; when provided, this property behaves as
  /// `always(when => expr)` and tracks how often [when] triggered for vacuity
  /// analysis.
  final TemporalExpr<Ctx>? when;

  /// Creates a safety invariant property.
  const AlwaysProperty(super.name, this.expr, {this.when});

  @override
  String get kindLabel => 'Always';

  @override
  String describe() {
    if (when != null) {
      return 'always(${when!.describe()} => ${expr.describe()})';
    }
    return 'always(${expr.describe()})';
  }
}

/// Action/Transition property over `(prev, next)` transitions.
final class TransitionProperty<Ctx> extends TemporalProperty<Ctx> {
  /// Formula evaluated on each state transition step.
  final TemporalExpr<Ctx> expr;

  /// Optional predicate deciding whether a step is an applicable state
  /// transition. When `null`, callers check whether the step has `prevState`
  /// and `state` on a state-changing or transition step.
  final bool Function(Ctx ctx)? isTransition;

  /// Creates a transition property.
  const TransitionProperty(super.name, this.expr, {this.isTransition});

  @override
  String get kindLabel => 'Transition';

  @override
  String describe() => 'transition(${expr.describe()})';
}

/// Liveness response property `trigger ~> target`.
final class LeadsToProperty<Ctx> extends TemporalProperty<Ctx> {
  /// Formula whose satisfaction opens a liveness obligation.
  final TemporalExpr<Ctx> trigger;

  /// Formula that must eventually hold to fulfill the obligation.
  final TemporalExpr<Ctx> target;

  /// Optional maximum number of steps allowed before [target] holds.
  final int? withinSteps;

  /// Optional wall-clock deadline allowed before [target] holds.
  final Duration? within;

  /// Whether disposing the subject satisfies or clears open obligations.
  final bool allowDispose;

  /// Creates a `trigger ~> target` liveness response property.
  const LeadsToProperty(
    super.name, {
    required this.trigger,
    required this.target,
    this.withinSteps,
    this.within,
    this.allowDispose = false,
  });

  @override
  String get kindLabel => 'LeadsTo';

  @override
  String describe() {
    final bounds = <String>[
      if (withinSteps != null) 'withinSteps: $withinSteps',
      if (within != null) 'within: ${within!.inMilliseconds}ms',
      if (allowDispose) 'allowDispose: true',
    ];
    final suffix = bounds.isEmpty ? '' : ' [${bounds.join(', ')}]';
    return '${trigger.describe()} ~> ${target.describe()}$suffix';
  }
}

/// Eventuality property `eventually(target)`.
final class EventuallyProperty<Ctx> extends TemporalProperty<Ctx> {
  /// Formula that must eventually hold along the trace.
  final TemporalExpr<Ctx> target;

  /// Optional guard delaying obligation activation until the first step where
  /// [when] holds.
  final TemporalExpr<Ctx>? when;

  /// Optional maximum number of steps allowed before [target] holds.
  final int? withinSteps;

  /// Optional wall-clock deadline allowed before [target] holds.
  final Duration? within;

  /// Whether disposing the subject satisfies or clears open obligations.
  final bool allowDispose;

  /// Creates an `eventually(target)` property.
  const EventuallyProperty(
    super.name, {
    required this.target,
    this.when,
    this.withinSteps,
    this.within,
    this.allowDispose = false,
  });

  @override
  String get kindLabel => 'Eventually';

  @override
  String describe() {
    final bounds = <String>[
      if (when != null) 'when: ${when!.describe()}',
      if (withinSteps != null) 'withinSteps: $withinSteps',
      if (within != null) 'within: ${within!.inMilliseconds}ms',
      if (allowDispose) 'allowDispose: true',
    ];
    final suffix = bounds.isEmpty ? '' : ' [${bounds.join(', ')}]';
    return 'eventually(${target.describe()})$suffix';
  }
}
