import 'dart:collection';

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
final class RouteScopeGraph<K> {
  /// Creates a [RouteScopeGraph] starting at [initial] with allowed edges
  /// [transitions].
  ///
  /// Throws [ArgumentError] if [initial] is not declared in [transitions], or
  /// [StateError] if any transition target is undeclared or any declared node
  /// is unreachable from [initial].
  RouteScopeGraph({required this.initial, required Map<K, Set<K>> transitions})
    : transitions = _normalizeAndValidate(initial, transitions);

  /// Initial key at startup or reset.
  final K initial;

  /// Unmodifiable adjacency map of legal transitions (`from -> {to}`).
  final Map<K, Set<K>> transitions;

  static Map<K, Set<K>> _normalizeAndValidate<K>(
    K initial,
    Map<K, Set<K>> raw,
  ) {
    if (!raw.containsKey(initial)) {
      throw ArgumentError.value(
        initial,
        'initial',
        'Must be declared in transitions',
      );
    }
    final normalized = <K, Set<K>>{
      for (final entry in raw.entries)
        entry.key: Set<K>.unmodifiable(Set<K>.of(entry.value)),
    };
    for (final entry in normalized.entries) {
      for (final target in entry.value) {
        if (!normalized.containsKey(target)) {
          throw StateError(
            'Transition target $target from ${entry.key} is not declared '
            'in transitions.',
          );
        }
      }
    }
    final reachable = _computeReachable(initial, normalized);
    if (reachable.length != normalized.length) {
      final unreachable = normalized.keys
          .where((key) => !reachable.contains(key))
          .toList(growable: false);
      throw StateError(
        'Unreachable route scope nodes from $initial: $unreachable.',
      );
    }
    return Map<K, Set<K>>.unmodifiable(normalized);
  }

  static Set<K> _computeReachable<K>(K initial, Map<K, Set<K>> graph) {
    final visited = <K>{initial};
    final queue = Queue<K>()..add(initial);
    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      final nexts = graph[current];
      if (nexts == null) continue;
      for (final next in nexts) {
        if (visited.add(next)) {
          queue.addLast(next);
        }
      }
    }
    return visited;
  }

  /// All declared nodes in this graph.
  Set<K> get nodes => Set<K>.unmodifiable(transitions.keys);

  /// Legal target keys directly reachable from [from].
  Set<K> targetsOf(K from) =>
      transitions[from] ?? Set<K>.unmodifiable(const {});

  /// Whether a direct edge `from -> to` is permitted.
  bool canTransition(K from, K to) => transitions[from]?.contains(to) ?? false;

  /// BFS-reachable closure starting from [initial].
  Set<K> get reachableNodes =>
      Set<K>.unmodifiable(_computeReachable(initial, transitions));

  /// Declared nodes with no outgoing edges.
  Set<K> get terminalNodes => Set<K>.unmodifiable({
    for (final entry in transitions.entries)
      if (entry.value.isEmpty) entry.key,
  });

  /// Join-semilattice union combining two graphs with the same [initial].
  RouteScopeGraph<K> union(RouteScopeGraph<K> other) {
    if (initial != other.initial) {
      throw ArgumentError.value(
        other.initial,
        'other.initial',
        'Union requires matching initial node ($initial)',
      );
    }
    final merged = <K, Set<K>>{};
    for (final key in {...transitions.keys, ...other.transitions.keys}) {
      merged[key] = {...targetsOf(key), ...other.targetsOf(key)};
    }
    return RouteScopeGraph<K>(initial: initial, transitions: merged);
  }

  /// Returns a sub-graph retaining only edges satisfying [predicate] and nodes
  /// remaining reachable from [initial].
  RouteScopeGraph<K> restrict(bool Function(K from, K to) predicate) {
    final filtered = <K, Set<K>>{
      for (final entry in transitions.entries)
        entry.key: {
          for (final target in entry.value)
            if (predicate(entry.key, target)) target,
        },
    };
    final reachable = _computeReachable(initial, filtered);
    final pruned = <K, Set<K>>{
      for (final node in reachable)
        node: filtered[node]!.where(reachable.contains).toSet(),
    };
    return RouteScopeGraph<K>(initial: initial, transitions: pruned);
  }

  /// Asynchronous Cartesian product combining `this` axis with [other].
  RouteScopeGraph<(K, L)> product<L>(RouteScopeGraph<L> other) {
    final start = (initial, other.initial);
    final result = <(K, L), Set<(K, L)>>{};
    final queue = Queue<(K, L)>()..add(start);
    final seen = <(K, L)>{start};

    while (queue.isNotEmpty) {
      final pair = queue.removeFirst();
      final edges = <(K, L)>{
        for (final nextK in targetsOf(pair.$1)) (nextK, pair.$2),
        for (final nextL in other.targetsOf(pair.$2)) (pair.$1, nextL),
      };
      result[pair] = edges;
      for (final next in edges) {
        if (seen.add(next)) {
          queue.addLast(next);
        }
      }
    }
    return RouteScopeGraph<(K, L)>(initial: start, transitions: result);
  }

  /// Renders this graph as a deterministic Mermaid `stateDiagram-v2` string.
  String toMermaid() {
    final buffer = StringBuffer('stateDiagram-v2\n  [*] --> $initial\n');
    final sortedKeys = transitions.keys.toList()
      ..sort((a, b) => '$a'.compareTo('$b'));
    for (final from in sortedKeys) {
      final targets = transitions[from]!.toList()
        ..sort((a, b) => '$a'.compareTo('$b'));
      for (final to in targets) {
        buffer.writeln('  $from --> $to');
      }
    }
    return buffer.toString();
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! RouteScopeGraph<K>) return false;
    if (initial != other.initial ||
        transitions.length != other.transitions.length) {
      return false;
    }
    for (final entry in transitions.entries) {
      final rhs = other.transitions[entry.key];
      if (rhs == null ||
          rhs.length != entry.value.length ||
          !rhs.containsAll(entry.value)) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    initial,
    Object.hashAllUnordered([
      for (final entry in transitions.entries)
        Object.hash(entry.key, Object.hashAllUnordered(entry.value)),
    ]),
  );
}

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
