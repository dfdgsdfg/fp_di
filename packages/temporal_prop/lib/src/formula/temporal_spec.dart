import '../runtime/temporal_monitor.dart';
import '../trace/temporal_snapshot.dart';
import 'temporal_expr.dart';
import 'temporal_property.dart';

/// Scoped Quint-style formula helpers passed to [TemporalSpec.always].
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

SnapshotProperty<S, N, E, ExtE, ExtN>
_buildInvariantProperty<S, N, E, ExtE, ExtN>(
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
  return TemporalProperty.always<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
    name,
    holdsExpr,
    when: whenExpr,
  );
}

SnapshotProperty<S, N, E, ExtE, ExtN> _buildNeverProperty<S, N, E, ExtE, ExtN>(
  String name,
  bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) forbidden, {
  String? label,
}) => TemporalProperty.never<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
  name,
  prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(forbidden, label: label ?? name),
);

SnapshotProperty<S, N, E, ExtE, ExtN>
_buildTransitionProperty<S, N, E, ExtE, ExtN>(
  String name,
  bool Function(S prev, S next, TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot)
  holds, {
  String? label,
}) => TemporalProperty.transition<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
  name,
  prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
    (s) => !s.isStateTransition || holds(s.prevState as S, s.state as S, s),
    label: label ?? name,
  ),
);

SnapshotProperty<S, N, E, ExtE, ExtN> _buildAlwaysProperty<S, N, E, ExtE, ExtN>(
  String name,
  TemporalExpr<TemporalSnapshot<S, N, E, ExtE, ExtN>> Function(
    TemporalFormulaScope<TemporalSnapshot<S, N, E, ExtE, ExtN>> t,
  )
  build,
) {
  final scope = TemporalFormulaScope<TemporalSnapshot<S, N, E, ExtE, ExtN>>();
  return TemporalProperty.always<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
    name,
    build(scope),
  );
}

SnapshotProperty<S, N, E, ExtE, ExtN>
_buildLeadsToProperty<S, N, E, ExtE, ExtN>(
  String name, {
  required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) trigger,
  required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) target,
  String? triggerLabel,
  String? targetLabel,
  int? withinSteps,
  Duration? within,
  bool allowDispose = false,
}) => TemporalProperty.leadsTo<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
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
);

SnapshotProperty<S, N, E, ExtE, ExtN>
_buildEventuallyProperty<S, N, E, ExtE, ExtN>(
  String name,
  bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) target, {
  String? label,
  int? withinSteps,
  Duration? within,
  bool allowDispose = false,
}) => TemporalProperty.eventually<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
  name,
  prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(target, label: label ?? name),
  withinSteps: withinSteps,
  within: within,
  allowDispose: allowDispose,
);

/// First-class immutable algebraic temporal specification value (inspired by
/// `fp_di`'s `Module`).
///
/// Atomic specifications can be built directly via [TemporalSpec.invariant],
/// [TemporalSpec.never], [TemporalSpec.transition], [TemporalSpec.always],
/// [TemporalSpec.leadsTo], [TemporalSpec.eventually], or
/// [TemporalSpec.property]. Specs compose with `+` / [TemporalSpec.all], project contravariantly across
/// channels via [contramap], [contramapState], [contramapEvent],
/// [contramapNotification], and [contramapSnapshot], namespace via [prefixed],
/// scope via [when] / [whenExpr], edit with [without] / [overriddenBy] /
/// [where], and inspect via `package:temporal_prop/tooling.dart` without
/// running a VM.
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

  /// Builds a single-property [TemporalSpec] wrapping [prop].
  factory TemporalSpec.property(
    SnapshotProperty<S, N, E, ExtE, ExtN> prop, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>(
    properties: [prop],
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an atomic safety-invariant [TemporalSpec]
  /// (`always(when => holds)`).
  factory TemporalSpec.invariant(
    String name, {
    bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s)? when,
    required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) holds,
    String? whenLabel,
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.property(
    _buildInvariantProperty<S, N, E, ExtE, ExtN>(
      name,
      when: when,
      holds: holds,
      whenLabel: whenLabel,
      label: label,
    ),
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an atomic safety [TemporalSpec] asserting [forbidden] never holds.
  factory TemporalSpec.never(
    String name,
    bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) forbidden, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.property(
    _buildNeverProperty<S, N, E, ExtE, ExtN>(name, forbidden, label: label),
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an atomic transition [TemporalSpec] over non-null `(prev, next)`
  /// state pairs.
  factory TemporalSpec.transition(
    String name,
    bool Function(
      S prev,
      S next,
      TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot,
    )
    holds, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.property(
    _buildTransitionProperty<S, N, E, ExtE, ExtN>(name, holds, label: label),
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an atomic Quint-style `always(expr)` [TemporalSpec] with past-time
  /// combinators.
  factory TemporalSpec.always(
    String name,
    TemporalExpr<TemporalSnapshot<S, N, E, ExtE, ExtN>> Function(
      TemporalFormulaScope<TemporalSnapshot<S, N, E, ExtE, ExtN>> t,
    )
    build, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.property(
    _buildAlwaysProperty<S, N, E, ExtE, ExtN>(name, build),
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an atomic liveness-response [TemporalSpec] (`trigger ~> target`).
  factory TemporalSpec.leadsTo(
    String name, {
    required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) trigger,
    required bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) target,
    String? triggerLabel,
    String? targetLabel,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.property(
    _buildLeadsToProperty<S, N, E, ExtE, ExtN>(
      name,
      trigger: trigger,
      target: target,
      triggerLabel: triggerLabel,
      targetLabel: targetLabel,
      withinSteps: withinSteps,
      within: within,
      allowDispose: allowDispose,
    ),
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an atomic eventuality [TemporalSpec] (`eventually(target)`).
  factory TemporalSpec.eventually(
    String name,
    bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) target, {
    String? label,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.property(
    _buildEventuallyProperty<S, N, E, ExtE, ExtN>(
      name,
      target,
      label: label,
      withinSteps: withinSteps,
      within: within,
      allowDispose: allowDispose,
    ),
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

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

  int? _preservedHistoryFor(int count) =>
      _hasExplicitHistory || count > 0 ? maxTraceHistory : null;

  int? get _preservedHistory => _preservedHistoryFor(properties.length);

  /// Algebraic composition: combines [this] and [other], rejecting duplicate
  /// property names.
  TemporalSpec<S, N, E, ExtE, ExtN> operator +(
    TemporalSpec<S, N, E, ExtE, ExtN> other,
  ) => TemporalSpec<S, N, E, ExtE, ExtN>.all([
    this,
    other,
  ], debugLabel: debugLabel ?? other.debugLabel);

  /// Returns a new spec with every property name prefixed by [prefix].
  ///
  /// When [debugLabel] is omitted and `this.debugLabel` is non-null, prefixes
  /// `this.debugLabel` as well. Returns `this` unchanged when [prefix] is empty
  /// and [debugLabel] is omitted.
  TemporalSpec<S, N, E, ExtE, ExtN> prefixed(
    String prefix, {
    String? debugLabel,
  }) {
    if (prefix.isEmpty && debugLabel == null) return this;
    final nextLabel =
        debugLabel ??
        (this.debugLabel == null
            ? null
            : (prefix.isEmpty ? this.debugLabel : '$prefix${this.debugLabel}'));
    return TemporalSpec<S, N, E, ExtE, ExtN>(
      properties: [for (final p in properties) p.prefixed(prefix)],
      debugLabel: nextLabel,
      maxTraceHistory: _preservedHistory,
    );
  }

  /// Scopes every property in this spec under a snapshot predicate [guard].
  ///
  /// See [TemporalProperty.guardedBy] for how each property kind composes with
  /// [guard].
  TemporalSpec<S, N, E, ExtE, ExtN> when(
    bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> s) guard, {
    String label = 'guard',
    String? debugLabel,
  }) => whenExpr(
    prop<TemporalSnapshot<S, N, E, ExtE, ExtN>>(guard, label: label),
    debugLabel: debugLabel,
  );

  /// Scopes every property in this spec under a [TemporalExpr] [guard].
  TemporalSpec<S, N, E, ExtE, ExtN> whenExpr(
    TemporalExpr<TemporalSnapshot<S, N, E, ExtE, ExtN>> guard, {
    String? debugLabel,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>(
    properties: [for (final p in properties) p.guardedBy(guard)],
    debugLabel: debugLabel ?? this.debugLabel,
    maxTraceHistory: _preservedHistory,
  );

  /// Contravariantly projects this spec onto larger/different channel types by
  /// mapping each outer snapshot via [project].
  TemporalSpec<S2, N2, E2, ExtE2, ExtN2>
  contramapSnapshot<S2, N2, E2, ExtE2, ExtN2>(
    TemporalSnapshot<S, N, E, ExtE, ExtN> Function(
      TemporalSnapshot<S2, N2, E2, ExtE2, ExtN2> snapshot,
    )
    project, {
    String? debugLabel,
  }) => TemporalSpec<S2, N2, E2, ExtE2, ExtN2>(
    properties: [
      for (final p in properties)
        switch (p.contramap(project)) {
          TransitionProperty<TemporalSnapshot<S2, N2, E2, ExtE2, ExtN2>>(
            :final name,
            :final expr,
          ) =>
            () {
              final innerPred =
                  p is TransitionProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>
                  ? p.isTransition
                  : null;
              return TransitionProperty<
                TemporalSnapshot<S2, N2, E2, ExtE2, ExtN2>
              >(
                name,
                expr,
                isTransition: (outer) {
                  final inner = project(outer);
                  return innerPred != null
                      ? innerPred(inner)
                      : inner.isStateTransition;
                },
              );
            }(),
          final projected => projected,
        },
    ],
    debugLabel: debugLabel ?? this.debugLabel,
    maxTraceHistory: _preservedHistory,
  );

  /// Contravariantly projects one or more typed channels onto parent/host
  /// channel types while preserving timeline metadata, `status`, `failure`,
  /// `disposed`, `widget`, and `asyncEnv`.
  ///
  /// Omitted channel mappers default to ignoring that channel (`null`). Use
  /// [contramapState], [contramapEvent], or [contramapNotification] when
  /// lifting only a single channel.
  TemporalSpec<S2, N2, E2, ExtE2, ExtN2> contramap<S2, N2, E2, ExtE2, ExtN2>({
    S? Function(S2 state)? state,
    N? Function(N2 notification)? notification,
    E? Function(E2 event)? event,
    ExtE? Function(ExtE2 externalEvent)? externalEvent,
    ExtN? Function(ExtN2 externalNotification)? externalNotification,
    String? debugLabel,
  }) => contramapSnapshot<S2, N2, E2, ExtE2, ExtN2>(
    (s) => s.mapChannels<S, N, E, ExtE, ExtN>(
      state: state,
      notification: notification,
      event: event,
      externalEvent: externalEvent,
      externalNotification: externalNotification,
    ),
    debugLabel: debugLabel,
  );

  /// Contravariantly projects only the state channel (`S` <- `S2`), preserving
  /// all other channels (`N`, `E`, `ExtE`, `ExtN`, `widget`, `asyncEnv`).
  TemporalSpec<S2, N, E, ExtE, ExtN> contramapState<S2>(
    S? Function(S2 state) project, {
    String? debugLabel,
  }) => contramapSnapshot<S2, N, E, ExtE, ExtN>(
    (s) => s.mapChannels<S, N, E, ExtE, ExtN>(
      state: project,
      notification: (n) => n,
      event: (e) => e,
      externalEvent: (e) => e,
      externalNotification: (n) => n,
    ),
    debugLabel: debugLabel,
  );

  /// Contravariantly projects only the internal event channel (`E` <- `E2`),
  /// preserving all other channels.
  TemporalSpec<S, N, E2, ExtE, ExtN> contramapEvent<E2>(
    E? Function(E2 event) project, {
    String? debugLabel,
  }) => contramapSnapshot<S, N, E2, ExtE, ExtN>(
    (s) => s.mapChannels<S, N, E, ExtE, ExtN>(
      state: (x) => x,
      notification: (n) => n,
      event: project,
      externalEvent: (e) => e,
      externalNotification: (n) => n,
    ),
    debugLabel: debugLabel,
  );

  /// Contravariantly projects only the internal notification channel
  /// (`N` <- `N2`), preserving all other channels.
  TemporalSpec<S, N2, E, ExtE, ExtN> contramapNotification<N2>(
    N? Function(N2 notification) project, {
    String? debugLabel,
  }) => contramapSnapshot<S, N2, E, ExtE, ExtN>(
    (s) => s.mapChannels<S, N, E, ExtE, ExtN>(
      state: (x) => x,
      notification: project,
      event: (e) => e,
      externalEvent: (e) => e,
      externalNotification: (n) => n,
    ),
    debugLabel: debugLabel,
  );

  /// Returns a new spec with properties named in [names] removed, preserving
  /// the order of remaining properties.
  TemporalSpec<S, N, E, ExtE, ExtN> without(Set<String> names) {
    final kept = [
      for (final p in properties)
        if (!names.contains(p.name)) p,
    ];
    return TemporalSpec<S, N, E, ExtE, ExtN>(
      properties: kept,
      debugLabel: debugLabel,
      maxTraceHistory: _preservedHistoryFor(kept.length),
    );
  }

  /// Returns a new spec keeping only properties matching [predicate].
  TemporalSpec<S, N, E, ExtE, ExtN> where(
    bool Function(SnapshotProperty<S, N, E, ExtE, ExtN> property) predicate,
  ) {
    final kept = [
      for (final p in properties)
        if (predicate(p)) p,
    ];
    return TemporalSpec<S, N, E, ExtE, ExtN>(
      properties: kept,
      debugLabel: debugLabel,
      maxTraceHistory: _preservedHistoryFor(kept.length),
    );
  }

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
      maxTraceHistory: _preservedHistory,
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
