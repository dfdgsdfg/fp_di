import 'package:fp_signal/fp_signal.dart';

import 'contract.dart';

/// Signal-backed key source enforcing legal transitions on a [SupervisorPlan].
final class StateMachinePlanKeySource<K> {
  /// Creates a [StateMachinePlanKeySource] governed by [plan], starting at
  /// [initialKey] or `plan.initial`.
  StateMachinePlanKeySource({required this.plan, K? initialKey})
    : _signal = MutableSignal<K>(_validateStart(plan, initialKey));

  static K _validateStart<K>(SupervisorPlan<K> plan, K? initialKey) {
    final start = initialKey ?? plan.initial;
    if (!plan.transitions.containsKey(start)) {
      throw ArgumentError.value(
        start,
        'initialKey',
        'Must be declared in plan',
      );
    }
    return start;
  }

  /// Governing static transition graph.
  final SupervisorPlan<K> plan;

  final MutableSignal<K> _signal;

  /// Read-only reactive signal emitting legal key transitions.
  Signal<K> get keySignal => _signal.readOnly;

  /// Synchronously active key.
  K get currentKey => _signal.value;

  /// Whether [dispose] has been called on this key source.
  bool get isDisposed => _signal.isDisposed;

  /// Whether transitioning from [currentKey] to [target] is permitted.
  bool canTransitionTo(K target) =>
      !isDisposed && plan.canTransition(currentKey, target);

  /// Transitions from [currentKey] to [target], throwing [StateError] when
  /// disposed or forbidden by [plan].
  void transitionTo(K target) {
    if (isDisposed) {
      throw StateError(
        'Cannot transition a disposed StateMachinePlanKeySource.',
      );
    }
    final current = currentKey;
    if (!plan.canTransition(current, target)) {
      throw StateError('Illegal supervisor transition: $current -> $target.');
    }
    _signal.value = target;
  }

  /// Transitions to [target] when allowed by [plan], returning `false`
  /// otherwise.
  bool tryTransitionTo(K target) {
    if (!canTransitionTo(target)) return false;
    _signal.value = target;
    return true;
  }

  /// Disposes the underlying [MutableSignal].
  void dispose() => _signal.dispose();
}
