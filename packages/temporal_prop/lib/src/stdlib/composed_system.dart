import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../model_checker/model_spec.dart';

/// A reusable, composable state-machine module (e.g. `DartAsyncModel`,
/// `FlutterWidgetModel`, `MediationChannelModel`, or a custom VM model).
abstract class TemporalModule<S> {
  /// Unique identifier for this module in a [ComposedState].
  String get name;

  /// Initial local states for this module.
  Iterable<S> initialStates();

  /// Actions defined by this module.
  List<ModelAction<S>> get actions;

  /// Fairness constraints attached to this module's actions.
  List<FairnessConstraint> get fairness => const [];

  /// State invariants checked on this module's local state.
  List<AlwaysProperty<S>> get invariants => const [];

  /// Liveness properties checked on this module's local state.
  List<TemporalProperty<S>> get liveness => const [];

  /// Lifts this module's typed actions, fairness, invariants, and liveness into
  /// a [ComposedState] model while preserving the concrete reified type [S].
  void liftInto({
    required Set<String> suppressedLocalActions,
    required List<ModelAction<ComposedState>> actionsOut,
    required List<FairnessConstraint> fairnessOut,
    required List<AlwaysProperty<ComposedState>> invariantsOut,
    required List<TemporalProperty<ComposedState>> livenessOut,
  }) {
    final prefix = '$name.';

    for (final action in actions) {
      final fullName = '$prefix${action.name}';
      if (suppressedLocalActions.contains(fullName)) continue;

      actionsOut.add(
        ModelAction<ComposedState>(
          name: fullName,
          guard: (cs) => action.isEnabled(cs.stateOf<S>(name)),
          step: (cs) {
            final local = cs.stateOf<S>(name);
            return [
              for (final nextLocal in action.step(local))
                cs.withModule(name, nextLocal),
            ];
          },
        ),
      );
    }

    for (final f in fairness) {
      bool matcher(String actionName) {
        if (!actionName.startsWith(prefix)) return false;
        return f.matchesAction(actionName.substring(prefix.length));
      }

      fairnessOut.add(
        f.kind == FairnessKind.weak
            ? FairnessConstraint.weakFairMatching('$prefix${f.label}', matcher)
            : FairnessConstraint.strongFairMatching(
                '$prefix${f.label}',
                matcher,
              ),
      );
    }

    TemporalExpr<ComposedState> liftExpr(TemporalExpr<S> expr) =>
        prop<ComposedState>(
          (cs) => evaluateStateExpr<S>(expr, cs.stateOf<S>(name)),
          label: '$name(${expr.describe()})',
        );

    for (final inv in invariants) {
      invariantsOut.add(
        AlwaysProperty<ComposedState>(
          '$prefix${inv.name}',
          liftExpr(inv.expr),
          when: inv.when == null ? null : liftExpr(inv.when!),
        ),
      );
    }

    for (final live in liveness) {
      switch (live) {
        case LeadsToProperty<S>(
          :final name,
          :final trigger,
          :final target,
          :final withinSteps,
          :final within,
          :final allowDispose,
        ):
          livenessOut.add(
            LeadsToProperty<ComposedState>(
              '$prefix$name',
              trigger: liftExpr(trigger),
              target: liftExpr(target),
              withinSteps: withinSteps,
              within: within,
              allowDispose: allowDispose,
            ),
          );
        case EventuallyProperty<S>(
          :final name,
          :final target,
          :final withinSteps,
          :final within,
          :final allowDispose,
        ):
          livenessOut.add(
            EventuallyProperty<ComposedState>(
              '$prefix$name',
              target: liftExpr(target),
              withinSteps: withinSteps,
              within: within,
              allowDispose: allowDispose,
            ),
          );
        case AlwaysProperty<S>() || TransitionProperty<S>():
          break;
      }
    }
  }
}

/// Immutable composite state mapping each module's [name] to its local state.
///
/// Implements structural value equality and hashing so [ModelChecker] can
/// deduplicate visited composite states accurately.
final class ComposedState {
  final Map<String, Object?> _states;

  /// Creates a composite state from a map of module names to local states.
  ComposedState(Map<String, Object?> states)
    : _states = Map<String, Object?>.unmodifiable(states);

  /// Returns the local state of [moduleName] cast to [T].
  T stateOf<T>(String moduleName) {
    final value = _states[moduleName];
    if (value is! T) {
      throw StateError(
        'Module "$moduleName" expected state of type $T, '
        'got ${value.runtimeType}',
      );
    }
    return value;
  }

  /// Whether [moduleName] is present in this composite state.
  bool containsModule(String moduleName) => _states.containsKey(moduleName);

  /// Returns a copy with [moduleName] updated to [nextState].
  ComposedState withModule(String moduleName, Object? nextState) {
    final copy = Map<String, Object?>.of(_states);
    copy[moduleName] = nextState;
    return ComposedState(copy);
  }

  /// Returns a copy with all entries in [updates] applied.
  ComposedState withModules(Map<String, Object?> updates) {
    final copy = Map<String, Object?>.of(_states)..addAll(updates);
    return ComposedState(copy);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ComposedState) return false;
    if (_states.length != other._states.length) return false;
    for (final entry in _states.entries) {
      if (!other._states.containsKey(entry.key)) return false;
      if (other._states[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode {
    final keys = _states.keys.toList()..sort();
    return Object.hashAll([for (final k in keys) Object.hash(k, _states[k])]);
  }

  @override
  String toString() {
    final keys = _states.keys.toList()..sort();
    final body = [for (final k in keys) '$k=${_states[k]}'].join(', ');
    return '{$body}';
  }
}

/// Composes multiple [TemporalModule]s into a [TemporalModel<ComposedState>]
/// with:
/// - Interleaving of module-local actions (excluding [suppressedLocalActions])
/// - Synchronized cross-module actions ([syncActions]) that atomically
///   coordinate transitions across 2+ modules
/// - Automatic lifting of each module's built-in invariants, fairness, and
///   liveness alongside cross-boundary properties.
abstract final class ComposedSystem {
  /// Builds a composed [TemporalModel] from [modules] and optional cross-module
  /// [syncActions], [fairness], [invariants], [transitions], and [liveness].
  static TemporalModel<ComposedState> compose({
    required String name,
    required List<TemporalModule<dynamic>> modules,
    List<ModelAction<ComposedState>> syncActions = const [],
    Set<String> suppressedLocalActions = const {},
    List<FairnessConstraint> fairness = const [],
    List<AlwaysProperty<ComposedState>> invariants = const [],
    List<TransitionProperty<ModelStepContext<ComposedState>>> transitions =
        const [],
    List<TemporalProperty<ComposedState>> liveness = const [],
  }) {
    final names = <String>{};
    for (final module in modules) {
      if (!names.add(module.name)) {
        throw ArgumentError('Duplicate module name: ${module.name}');
      }
    }
    // 1. Cartesian product of module initial states.
    var initialStates = <ComposedState>[ComposedState(const {})];
    for (final module in modules) {
      final nextInitials = <ComposedState>[];
      for (final prefix in initialStates) {
        for (final localInit in module.initialStates()) {
          nextInitials.add(prefix.withModule(module.name, localInit));
        }
      }
      initialStates = nextInitials;
    }

    // 2. Lift module-local actions, fairness, invariants, and liveness.
    final liftedActions = <ModelAction<ComposedState>>[];
    final liftedFairness = <FairnessConstraint>[];
    final liftedInvariants = <AlwaysProperty<ComposedState>>[];
    final liftedLiveness = <TemporalProperty<ComposedState>>[];

    for (final module in modules) {
      module.liftInto(
        suppressedLocalActions: suppressedLocalActions,
        actionsOut: liftedActions,
        fairnessOut: liftedFairness,
        invariantsOut: liftedInvariants,
        livenessOut: liftedLiveness,
      );
    }

    liftedActions.addAll(syncActions);
    liftedFairness.addAll(fairness);
    liftedInvariants.addAll(invariants);
    liftedLiveness.addAll(liveness);

    return TemporalModel<ComposedState>(
      name: name,
      initialStates: initialStates,
      actions: liftedActions,
      fairness: liftedFairness,
      invariants: liftedInvariants,
      transitions: transitions,
      liveness: liftedLiveness,
    );
  }
}
