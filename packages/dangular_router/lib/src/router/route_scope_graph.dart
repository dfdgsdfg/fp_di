import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';
import 'switching_router.dart';

/// Immutable value combining a target [router] with its scope [id] and
/// optional [pageDecorator] so [SwitchingRouter.fromSignal] commits transitions
/// atomically without torn metadata.
final class RouteScope {
  /// Creates a [RouteScope] targeting [router].
  const RouteScope({required this.router, this.id, this.pageDecorator});

  /// Delegate router active while this scope is selected.
  final AppRouter router;

  /// Optional scope identifier mirrored into [RouterState.scopeId].
  final String? id;

  /// Optional page decorator active while this scope is selected.
  final RoutePageDecorator? pageDecorator;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RouteScope &&
          identical(router, other.router) &&
          id == other.id &&
          identical(pageDecorator, other.pageDecorator);

  @override
  int get hashCode => Object.hash(
    identityHashCode(router),
    id,
    identityHashCode(pageDecorator),
  );
}

/// Statically validated directed graph governing legal transitions across
/// route-scope keys of type [K].
typedef RouteScopeGraph<K> = SupervisorPlan<K>;

/// Signal-backed controller enforcing legal transitions on a [RouteScopeGraph].
final class RouteScopeController<K> {
  /// Creates a [RouteScopeController] governed by [graph], starting at
  /// [initialKey] or `graph.initial`.
  RouteScopeController({required this.graph, K? initialKey})
    : _signal = MutableSignal<K>(_validateStart(graph, initialKey));

  static K _validateStart<K>(RouteScopeGraph<K> graph, K? initialKey) {
    final start = initialKey ?? graph.initial;
    if (!graph.transitions.containsKey(start)) {
      throw ArgumentError.value(
        start,
        'initialKey',
        'Must be declared in graph',
      );
    }
    return start;
  }

  /// Governing static transition graph.
  final RouteScopeGraph<K> graph;

  final MutableSignal<K> _signal;

  /// Read-only reactive signal emitting legal key transitions.
  Signal<K> get keySignal => _signal.readOnly;

  /// Synchronously active scope key.
  K get currentKey => _signal.value;

  /// Whether [dispose] has been called on this controller.
  bool get isDisposed => _signal.isDisposed;

  /// Whether transitioning from [currentKey] to [target] is permitted.
  bool canTransitionTo(K target) =>
      !isDisposed && graph.canTransition(currentKey, target);

  /// Transitions from [currentKey] to [target], throwing [StateError] when
  /// disposed or forbidden by [graph].
  void transitionTo(K target) {
    if (isDisposed) {
      throw StateError('Cannot transition a disposed RouteScopeController.');
    }
    final current = currentKey;
    if (!graph.canTransition(current, target)) {
      throw StateError('Illegal route scope transition: $current -> $target.');
    }
    _signal.value = target;
  }

  /// Transitions to [target] when allowed by [graph], returning `false`
  /// otherwise.
  bool tryTransitionTo(K target) {
    if (!canTransitionTo(target)) return false;
    _signal.value = target;
    return true;
  }

  /// Disposes the underlying [MutableSignal].
  void dispose() => _signal.dispose();
}
