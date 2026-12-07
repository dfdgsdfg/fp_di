import 'temporal_expr.dart';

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
    TemporalExpr<Ctx> expr,
  ) => TransitionProperty<Ctx>(name, expr);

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
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
  }) => EventuallyProperty<Ctx>(
    name,
    target: target,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
  );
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

  /// Creates a transition property.
  const TransitionProperty(super.name, this.expr);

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
    this.withinSteps,
    this.within,
    this.allowDispose = false,
  });

  @override
  String get kindLabel => 'Eventually';

  @override
  String describe() {
    final bounds = <String>[
      if (withinSteps != null) 'withinSteps: $withinSteps',
      if (within != null) 'within: ${within!.inMilliseconds}ms',
      if (allowDispose) 'allowDispose: true',
    ];
    final suffix = bounds.isEmpty ? '' : ' [${bounds.join(', ')}]';
    return 'eventually(${target.describe()})$suffix';
  }
}
