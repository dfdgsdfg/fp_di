import '../runtime/temporal_monitor.dart';
import '../trace/temporal_snapshot.dart';
import 'temporal_expr.dart';
import 'temporal_property.dart';

/// Scoped Quint-style formula helpers passed to [TemporalSpecBuilder.always].
final class TemporalFormulaScope<Ctx> {
  /// Creates a scoped helper instance for formula construction.
  const TemporalFormulaScope();

  /// Wraps [predicate] into an atomic [TemporalExpr].
  TemporalExpr<Ctx> prop(
    bool Function(Ctx ctx) predicate, {
    String label = 'predicate',
  }) => AtomExpr<Ctx>(predicate, label: label);

  /// Returns a constant boolean [TemporalExpr].
  TemporalExpr<Ctx> literal(bool value) => ConstExpr<Ctx>(value);

  /// Past-time `once` over [predicate].
  TemporalExpr<Ctx> once(
    bool Function(Ctx ctx) predicate, {
    String label = 'predicate',
  }) => OnceExpr<Ctx>(AtomExpr<Ctx>(predicate, label: label));

  /// Past-time `once` over [expr].
  TemporalExpr<Ctx> onceExpr(TemporalExpr<Ctx> expr) => OnceExpr<Ctx>(expr);

  /// Past-time `historically` over [predicate].
  TemporalExpr<Ctx> historically(
    bool Function(Ctx ctx) predicate, {
    String label = 'predicate',
  }) => HistoricallyExpr<Ctx>(AtomExpr<Ctx>(predicate, label: label));

  /// Past-time `historically` over [expr].
  TemporalExpr<Ctx> historicallyExpr(TemporalExpr<Ctx> expr) =>
      HistoricallyExpr<Ctx>(expr);

  /// Past-time `previously` over [predicate].
  TemporalExpr<Ctx> previously(
    bool Function(Ctx ctx) predicate, {
    String label = 'predicate',
  }) => PreviouslyExpr<Ctx>(AtomExpr<Ctx>(predicate, label: label));

  /// Past-time `previously` over [expr].
  TemporalExpr<Ctx> previouslyExpr(TemporalExpr<Ctx> expr) =>
      PreviouslyExpr<Ctx>(expr);

  /// Past-time `since(ongoing, trigger)`.
  TemporalExpr<Ctx> since(
    TemporalExpr<Ctx> ongoing,
    TemporalExpr<Ctx> trigger,
  ) => SinceExpr<Ctx>(ongoing, trigger);

  /// Conjunction of all expressions in [exprs].
  TemporalExpr<Ctx> all(Iterable<TemporalExpr<Ctx>> exprs) => allHold(exprs);

  /// Disjunction of all expressions in [exprs].
  TemporalExpr<Ctx> any(Iterable<TemporalExpr<Ctx>> exprs) => anyHolds(exprs);
}

/// Fluent builder for declaring a [TemporalSpec] without `build_runner` or
/// string DSLs. Everything is statically typed Dart.
final class TemporalSpecBuilder<S, N, E, ExtE, ExtN> {
  final List<SnapshotProperty<S, N, E, ExtE, ExtN>> _properties = [];
  final Set<String> _names = {};

  void _add(SnapshotProperty<S, N, E, ExtE, ExtN> prop) {
    if (!_names.add(prop.name)) {
      throw ArgumentError.value(
        prop.name,
        'name',
        'Duplicate temporal property name "${prop.name}" in TemporalSpec',
      );
    }
    _properties.add(prop);
  }

  /// Adds an arbitrary [TemporalProperty].
  void property(SnapshotProperty<S, N, E, ExtE, ExtN> prop) => _add(prop);

  /// Includes all properties from another [TemporalSpec].
  void include(TemporalSpec<S, N, E, ExtE, ExtN> other) {
    for (final p in other.properties) {
      _add(p);
    }
  }

  /// Safety invariant (`always(when => holds)` / `□P`).
  void invariant(
    String name, {
    bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s)? when,
    required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) holds,
    String? whenLabel,
    String? label,
  }) {
    final holdsExpr = prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
      holds,
      label: label ?? name,
    );
    final whenExpr = when == null
        ? null
        : prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
            when,
            label: whenLabel ?? 'when($name)',
          );
    _add(
      TemporalProperty.always<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
        name,
        holdsExpr,
        when: whenExpr,
      ),
    );
  }

  /// Safety property asserting [forbidden] never holds (`always(!forbidden)`).
  void never(
    String name,
    bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) forbidden, {
    String? label,
  }) {
    _add(
      TemporalProperty.never<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
        name,
        prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          forbidden,
          label: label ?? name,
        ),
      ),
    );
  }

  /// Action / transition property over non-null `(prev, next)` state pairs
  /// (TLA+ prime notation `x'`).
  void transition(
    String name,
    bool Function(
      S prev,
      S next,
      TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot,
    )
    holds, {
    String? label,
  }) {
    _add(
      TemporalProperty.transition<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
        name,
        prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          (s) => holds(s.prevState as S, s.state as S, s),
          label: label ?? name,
        ),
      ),
    );
  }

  /// Quint-style general `always(expr)` with past-time combinators
  /// (`once`, `historically`, `previously`, `since`, `.implies`).
  void always(
    String name,
    TemporalExpr<TemporalSnapshot<S, N, E, ExtE, ExtN>> Function(
      TemporalFormulaScope<TemporalSnapshot<S, N, E, ExtE, ExtN>> t,
    )
    build,
  ) {
    final scope = TemporalFormulaScope<TemporalSnapshot<S, N, E, ExtE, ExtN>>();
    _add(
      TemporalProperty.always<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
        name,
        build(scope),
      ),
    );
  }

  /// Liveness response property (`trigger ~> target`).
  void leadsTo(
    String name, {
    required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) trigger,
    required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) target,
    String? triggerLabel,
    String? targetLabel,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
  }) {
    _add(
      TemporalProperty.leadsTo<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
        name,
        prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          trigger,
          label: triggerLabel ?? 'trigger($name)',
        ),
        prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          target,
          label: targetLabel ?? 'target($name)',
        ),
        withinSteps: withinSteps,
        within: within,
        allowDispose: allowDispose,
      ),
    );
  }

  /// Eventuality property (`eventually(target)`).
  void eventually(
    String name,
    bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) target, {
    String? label,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
  }) {
    _add(
      TemporalProperty.eventually<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
        name,
        prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          target,
          label: label ?? name,
        ),
        withinSteps: withinSteps,
        within: within,
        allowDispose: allowDispose,
      ),
    );
  }

  List<SnapshotProperty<S, N, E, ExtE, ExtN>> _build() =>
      List<SnapshotProperty<S, N, E, ExtE, ExtN>>.unmodifiable(_properties);
}

/// First-class immutable algebraic temporal specification value (inspired by
/// `fp_di`'s `Module`).
///
/// Specs compose with `+` / [TemporalSpec.all], edit with [without] /
/// [overriddenBy] / [where], and can be inspected via
/// `package:temporal_prop/tooling.dart` without running a VM.
final class TemporalSpec<S, N, E, ExtE, ExtN> {
  /// Optional label used for monitor naming and diagnostics.
  final String? debugLabel;

  /// Unmodifiable list of properties belonging to this spec.
  final List<SnapshotProperty<S, N, E, ExtE, ExtN>> properties;

  /// Maximum number of trace snapshots retained by created monitors.
  final int maxTraceHistory;
  final bool _hasExplicitHistory;

  /// Creates an immutable [TemporalSpec] with unique property names.
  TemporalSpec({
    required List<SnapshotProperty<S, N, E, ExtE, ExtN>> properties,
    this.debugLabel,
    int? maxTraceHistory,
  }) : assert(
         maxTraceHistory == null || maxTraceHistory > 0,
         'maxTraceHistory must be positive',
       ),
       maxTraceHistory = maxTraceHistory ?? 64,
       _hasExplicitHistory = maxTraceHistory != null,
       properties = _validateUnique(properties);

  /// Creates an empty [TemporalSpec] with no properties.
  const TemporalSpec.empty({this.debugLabel, int? maxTraceHistory})
    : assert(
        maxTraceHistory == null || maxTraceHistory > 0,
        'maxTraceHistory must be positive',
      ),
      maxTraceHistory = maxTraceHistory ?? 64,
      _hasExplicitHistory = maxTraceHistory != null,
      properties = const [];

  /// Builds a [TemporalSpec] using a [TemporalSpecBuilder] callback.
  factory TemporalSpec.build(
    void Function(TemporalSpecBuilder<S, N, E, ExtE, ExtN> spec) build, {
    String? debugLabel,
    int? maxTraceHistory,
  }) {
    final builder = TemporalSpecBuilder<S, N, E, ExtE, ExtN>();
    build(builder);
    return TemporalSpec<S, N, E, ExtE, ExtN>(
      properties: builder._build(),
      debugLabel: debugLabel,
      maxTraceHistory: maxTraceHistory,
    );
  }

  /// Combines multiple specs in order. Throws [ArgumentError] on duplicate
  /// property names so accidental shadowing fails early.
  factory TemporalSpec.all(
    Iterable<TemporalSpec<S, N, E, ExtE, ExtN>> specs, {
    String? debugLabel,
    int? maxTraceHistory,
  }) {
    final combined = <SnapshotProperty<S, N, E, ExtE, ExtN>>[];
    int? history = maxTraceHistory;
    for (final spec in specs) {
      combined.addAll(spec.properties);
      if (maxTraceHistory == null &&
          (spec.properties.isNotEmpty || spec._hasExplicitHistory)) {
        if (history == null || spec.maxTraceHistory > history) {
          history = spec.maxTraceHistory;
        }
      }
    }
    return TemporalSpec<S, N, E, ExtE, ExtN>(
      properties: combined,
      debugLabel: debugLabel,
      maxTraceHistory: history,
    );
  }

  /// Whether this spec contains no properties.
  bool get isEmpty => properties.isEmpty;

  /// Number of properties in this spec.
  int get length => properties.length;

  /// Unmodifiable set of property names declared in this spec.
  Set<String> get propertyNames =>
      Set<String>.unmodifiable({for (final p in properties) p.name});

  /// Algebraic composition: combines [this] and [other], rejecting duplicate
  /// property names.
  TemporalSpec<S, N, E, ExtE, ExtN> operator +(
    TemporalSpec<S, N, E, ExtE, ExtN> other,
  ) => TemporalSpec<S, N, E, ExtE, ExtN>.all([
    this,
    other,
  ], debugLabel: debugLabel ?? other.debugLabel);

  /// Returns a new spec with properties named in [names] removed, preserving
  /// the order of remaining properties.
  TemporalSpec<S, N, E, ExtE, ExtN> without(Set<String> names) =>
      TemporalSpec<S, N, E, ExtE, ExtN>(
        properties: [
          for (final p in properties)
            if (!names.contains(p.name)) p,
        ],
        debugLabel: debugLabel,
        maxTraceHistory: _hasExplicitHistory || properties.isNotEmpty
            ? maxTraceHistory
            : null,
      );

  /// Returns a new spec keeping only properties matching [predicate].
  TemporalSpec<S, N, E, ExtE, ExtN> where(
    bool Function(SnapshotProperty<S, N, E, ExtE, ExtN> property) predicate,
  ) => TemporalSpec<S, N, E, ExtE, ExtN>(
    properties: [
      for (final p in properties)
        if (predicate(p)) p,
    ],
    debugLabel: debugLabel,
    maxTraceHistory: _hasExplicitHistory || properties.isNotEmpty
        ? maxTraceHistory
        : null,
  );

  /// Replaces existing properties whose names appear in [overrides] in-place.
  ///
  /// Throws [ArgumentError] if [overrides] contains a property name not present
  /// in [this], catching typos or renamed properties early (matching `fp_di`'s
  /// `Module.overriddenBy` law).
  TemporalSpec<S, N, E, ExtE, ExtN> overriddenBy(
    TemporalSpec<S, N, E, ExtE, ExtN> overrides,
  ) {
    final existingNames = propertyNames;
    final overrideMap = <String, SnapshotProperty<S, N, E, ExtE, ExtN>>{};
    for (final p in overrides.properties) {
      if (!existingNames.contains(p.name)) {
        throw ArgumentError.value(
          p.name,
          'overrides',
          'Cannot override unknown temporal property "${p.name}". '
              'Known properties: ${existingNames.join(', ')}',
        );
      }
      overrideMap[p.name] = p;
    }

    return TemporalSpec<S, N, E, ExtE, ExtN>(
      properties: [for (final p in properties) overrideMap[p.name] ?? p],
      debugLabel: debugLabel,
      maxTraceHistory: _hasExplicitHistory || properties.isNotEmpty
          ? maxTraceHistory
          : null,
    );
  }

  /// Creates a live [TemporalMonitor] from this spec value.
  TemporalMonitor<S, N, E, ExtE, ExtN> createMonitor({String? name}) =>
      TemporalMonitor<S, N, E, ExtE, ExtN>(
        name: name ?? debugLabel ?? 'TemporalMonitor',
        properties: properties,
        maxTraceHistory: maxTraceHistory,
      );

  static List<SnapshotProperty<S, N, E, ExtE, ExtN>> _validateUnique<
    S,
    N,
    E,
    ExtE,
    ExtN
  >(List<SnapshotProperty<S, N, E, ExtE, ExtN>> input) {
    final seen = <String>{};
    for (final p in input) {
      if (!seen.add(p.name)) {
        throw ArgumentError.value(
          p.name,
          'properties',
          'Duplicate temporal property name "${p.name}"',
        );
      }
    }
    return List<SnapshotProperty<S, N, E, ExtE, ExtN>>.unmodifiable(input);
  }
}
