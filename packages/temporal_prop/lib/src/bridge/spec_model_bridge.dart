import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../formula/temporal_spec.dart';
import '../model_checker/model_checker.dart';
import '../model_checker/model_spec.dart';
import '../trace/temporal_snapshot.dart';

/// Pure projection from an abstract model state [M] to the 6+2 channel
/// [TemporalSnapshot] that a [TemporalSpec] evaluates.
///
/// The bridge passes [prevState] and [actionName] on transition steps and on
/// past-time invariant steps. At initial states, and for purely
/// propositional state invariants and liveness properties, both are `null`.
typedef SnapshotProjector<M, S, N, E, ExtE, ExtN> =
    TemporalSnapshot<S, N, E, ExtE, ExtN> Function(
      M state, {
      M? prevState,
      String? actionName,
    });

/// Projects [TemporalSpec] properties onto a [TemporalModel] so that one spec
/// is the single source of truth for runtime monitoring, PBT, and
/// [ModelChecker] exploration.
///
/// Lifting rules:
/// - Every [AlwaysProperty] (propositional or past-time) becomes a
///   [TemporalModel.pathInvariants] entry evaluated on
///   `project(state, prevState: prev, actionName: action)` at initial states
///   and on every explored edge. That way invariants referencing transient
///   channels (`event`, `notification`, `externalNotification`, `failure`,
///   `prevState`, `kind`) are checked on every edge rather than passing
///   vacuously. When no lifted invariant contains past-time operators, the
///   history key holds zero bits and the explored state space does not grow.
/// - A [TransitionProperty] becomes a `TransitionProperty<ModelStepContext<M>>`
///   evaluated on `project(next, prevState: prev, actionName: action)`. As in
///   `TemporalMonitor`, the property holds when the projected snapshot is not
///   a state transition (`isStateTransition == false`).
/// - [LeadsToProperty] and [EventuallyProperty] become untimed liveness
///   properties evaluated on `project(state)`. Properties with
///   `allowDispose: true` treat `disposed == true` as satisfying the target
///   (`target || disposed`). The checker ignores runtime-only `within` and
///   `withinSteps` bounds.
abstract final class TemporalSpecBridge {
  /// Returns a copy of [model] that also carries every property of [spec].
  ///
  /// Throws [ArgumentError] when a spec property name equals the name of an
  /// existing model property. Throws [UnsupportedError] when a transition or
  /// liveness property uses past-time operators.
  static TemporalModel<M> lift<M, S, N, E, ExtE, ExtN>(
    TemporalModel<M> model,
    TemporalSpec<S, N, E, ExtE, ExtN> spec, {
    required SnapshotProjector<M, S, N, E, ExtE, ExtN> project,
  }) {
    final existing = model.propertyNames.toSet();
    for (final p in spec.properties) {
      if (existing.contains(p.name)) {
        throw ArgumentError.value(
          p.name,
          'spec',
          'Duplicate property name "${p.name}": the model already declares '
              'a property with this name',
        );
      }
    }

    final stateView = _MemoView<M, TemporalSnapshot<S, N, E, ExtE, ExtN>>(
      (m) => project(m),
    );
    final pathView =
        _MemoView<ModelPathContext<M>, TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          (c) => project(
            c.state,
            prevState: c.prevState,
            actionName: c.actionName,
          ),
        );
    final stepView =
        _MemoView<ModelStepContext<M>, TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          (c) => project(
            c.state,
            prevState: c.prevState,
            actionName: c.actionName,
          ),
        );

    final invariants = <AlwaysProperty<M>>[];
    final pathInvariants = <AlwaysProperty<ModelPathContext<M>>>[];
    final transitions = <TransitionProperty<ModelStepContext<M>>>[];
    final liveness = <TemporalProperty<M>>[];

    for (final p in spec.properties) {
      switch (p) {
        case AlwaysProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          :final expr,
          when: final guard,
        ):
          // Evaluate every lifted AlwaysProperty on the edge-aware path
          // projection so propositional invariants over transient channels
          // (event, notification, externalNotification, failure, kind) are
          // checked on every transition without growing the state space when
          // no past-time operators are present.
          pathInvariants.add(
            AlwaysProperty<ModelPathContext<M>>(
              p.name,
              mapExpr(expr, pathView.call),
              when: guard == null ? null : mapExpr(guard, pathView.call),
            ),
          );
        case TransitionProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          :final expr,
          :final isTransition,
        ):
          _rejectPast(p.name, 'Transition', expr);
          transitions.add(
            TransitionProperty<ModelStepContext<M>>(
              p.name,
              ImpliesExpr<ModelStepContext<M>>(
                AtomExpr<ModelStepContext<M>>(
                  (c) {
                    final snapshot = stepView(c);
                    return isTransition != null
                        ? isTransition(snapshot)
                        : snapshot.isStateTransition;
                  },
                  label: isTransition != null
                      ? 'isTransition'
                      : 'isStateTransition',
                ),
                mapExpr(expr, stepView.call),
              ),
            ),
          );
        case LeadsToProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          :final trigger,
          :final target,
          :final allowDispose,
        ):
          _rejectPast(p.name, 'LeadsTo', trigger);
          _rejectPast(p.name, 'LeadsTo', target);
          final effectiveTarget = allowDispose
              ? target.or(
                  AtomExpr<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
                    (snap) => snap.disposed,
                    label: 'disposed',
                  ),
                )
              : target;
          liveness.add(
            LeadsToProperty<M>(
              p.name,
              trigger: mapExpr(trigger, stateView.call),
              target: mapExpr(effectiveTarget, stateView.call),
            ),
          );
        case EventuallyProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
          :final target,
          when: final guard,
          :final allowDispose,
        ):
          _rejectPast(p.name, 'Eventually', target);
          if (guard != null) {
            _rejectPast(p.name, 'Eventually', guard);
          }
          final effectiveTarget = allowDispose
              ? target.or(
                  AtomExpr<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
                    (snap) => snap.disposed,
                    label: 'disposed',
                  ),
                )
              : target;
          liveness.add(
            EventuallyProperty<M>(
              p.name,
              target: mapExpr(effectiveTarget, stateView.call),
              when: guard == null ? null : mapExpr(guard, stateView.call),
            ),
          );
      }
    }

    return model.copyWith(
      invariants: List<AlwaysProperty<M>>.unmodifiable([
        ...model.invariants,
        ...invariants,
      ]),
      pathInvariants: List<AlwaysProperty<ModelPathContext<M>>>.unmodifiable([
        ...model.pathInvariants,
        ...pathInvariants,
      ]),
      transitions: List<TransitionProperty<ModelStepContext<M>>>.unmodifiable([
        ...model.transitions,
        ...transitions,
      ]),
      liveness: List<TemporalProperty<M>>.unmodifiable([
        ...model.liveness,
        ...liveness,
      ]),
    );
  }

  /// Maps [expr] over context [A] to the same formula over context [B].
  ///
  /// Every atom evaluates its predicate on `view(b)`. The structure, the
  /// labels, `describe()`, and `hasPastOperators` stay the same.
  static TemporalExpr<B> mapExpr<A, B>(
    TemporalExpr<A> expr,
    A Function(B ctx) view,
  ) => expr.contramap(view);

  static void _rejectPast<Ctx>(
    String name,
    String kind,
    TemporalExpr<Ctx> expr,
  ) {
    if (expr.hasPastOperators) {
      throw UnsupportedError(
        'Cannot lift $kind property "$name" onto a TemporalModel: past-time '
        'operators are supported only in Always properties',
      );
    }
  }
}

/// `TemporalModel.withSpec` ergonomics for [TemporalSpecBridge.lift].
extension TemporalModelSpecBridge<M> on TemporalModel<M> {
  /// Returns a copy of this model that also carries every property of [spec].
  ///
  /// The result keeps the state type `M`, so `ModelChecker.verify` returns a
  /// `ModelCheckResult<M>` with plain `M` counterexample states. See
  /// [TemporalSpecBridge] for the lifting rules.
  TemporalModel<M> withSpec<S, N, E, ExtE, ExtN>(
    TemporalSpec<S, N, E, ExtE, ExtN> spec, {
    required SnapshotProjector<M, S, N, E, ExtE, ExtN> project,
  }) => TemporalSpecBridge.lift<M, S, N, E, ExtE, ExtN>(
    this,
    spec,
    project: project,
  );
}

/// `ModelChecker.verifyWithSpec` convenience for
/// `verify(model.withSpec(spec, project: project))`.
extension ModelCheckerSpecBridge on ModelChecker {
  /// Verifies [model] extended with all lifted properties of [spec].
  ModelCheckResult<M> verifyWithSpec<M, S, N, E, ExtE, ExtN>(
    TemporalModel<M> model,
    TemporalSpec<S, N, E, ExtE, ExtN> spec, {
    required SnapshotProjector<M, S, N, E, ExtE, ExtN> project,
  }) => verify<M>(model.withSpec(spec, project: project));
}

/// Single-entry identity cache, so that all atoms of all lifted properties
/// project a given context only once per evaluation step.
final class _MemoView<A, B> {
  final B Function(A input) _compute;
  Object? _lastInput;
  B? _lastOutput;
  bool _hasValue = false;

  _MemoView(this._compute);

  B call(A input) {
    if (_hasValue && identical(_lastInput, input)) return _lastOutput as B;
    final out = _compute(input);
    _lastInput = input;
    _lastOutput = out;
    _hasValue = true;
    return out;
  }
}
