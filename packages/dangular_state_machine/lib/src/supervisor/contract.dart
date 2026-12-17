import 'dart:collection';

import '../cancel/contract.dart';

/// Factory creating a single-use child machine bound to key [key] and child
/// lifetime [cancelToken].
typedef SupervisedMachineFactory<K, M> =
    M Function(K key, CancelToken cancelToken);

/// Statically validated directed transition graph governing legal external
/// lifecycle keys of type [K].
final class SupervisorPlan<K> {
  /// Creates a [SupervisorPlan] starting at [initial] with allowed edges
  /// [transitions].
  ///
  /// Throws [ArgumentError] if [initial] is absent from [transitions], or
  /// [StateError] if any transition target is undeclared or unreachable from
  /// [initial].
  SupervisorPlan({required this.initial, required Map<K, Set<K>> transitions})
    : transitions = _normalizeAndValidate(initial, transitions);

  /// Creates a single-node [SupervisorPlan] starting at [initial] with no
  /// outgoing transitions.
  factory SupervisorPlan.single(K initial) =>
      SupervisorPlan<K>(initial: initial, transitions: {initial: <K>{}});

  /// Creates a complete directed graph over [nodes] starting at [initial].
  ///
  /// When [allowSelfLoops] is `false` (default), self-edges `k -> k` are
  /// omitted; callers use `reboot()` on supervisors for explicit regeneration.
  factory SupervisorPlan.complete(
    Iterable<K> nodes, {
    required K initial,
    bool allowSelfLoops = false,
  }) {
    final nodeSet = Set<K>.of(nodes);
    if (!nodeSet.contains(initial)) {
      throw ArgumentError.value(
        initial,
        'initial',
        'Must be included in nodes.',
      );
    }
    return SupervisorPlan<K>(
      initial: initial,
      transitions: {
        for (final from in nodeSet)
          from: {
            for (final to in nodeSet)
              if (allowSelfLoops || to != from) to,
          },
      },
    );
  }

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
        'Unreachable supervisor plan nodes from $initial: $unreachable.',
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

  /// Join-semilattice union combining two plans sharing [initial].
  SupervisorPlan<K> union(SupervisorPlan<K> other) {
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
    return SupervisorPlan<K>(initial: initial, transitions: merged);
  }

  /// Returns a sub-plan retaining only edges satisfying [predicate] and nodes
  /// remaining reachable from [initial].
  SupervisorPlan<K> restrict(bool Function(K from, K to) predicate) {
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
    return SupervisorPlan<K>(initial: initial, transitions: pruned);
  }

  /// Asynchronous Cartesian product combining `this` axis with [other].
  SupervisorPlan<(K, L)> product<L>(SupervisorPlan<L> other) {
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
    return SupervisorPlan<(K, L)>(initial: start, transitions: result);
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
    if (other is! SupervisorPlan<K>) return false;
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
