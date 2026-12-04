part of 'engine.dart';

/// Immutable static descriptor of one node in a composed [ValueListenable] DAG.
final class ValueGraphNode {
  /// Creates a static node descriptor.
  const ValueGraphNode({
    required this.label,
    required this.rank,
    required this.inputs,
  });

  /// Display label for this node.
  final String label;

  /// Topological rank (`0` for sources).
  final int rank;

  /// Direct upstream input descriptors in declaration order.
  final List<ValueGraphNode> inputs;
}

/// Static dependency-graph analysis for an algebraic [ValueListenable] root.
///
/// Inspects structure only: zero listeners attach and zero transforms execute.
final class ValueGraphShape {
  ValueGraphShape._({
    required this.root,
    required this.sources,
    required this.depth,
    required this.nodeCount,
    required this.hasDiamond,
    required List<ValueGraphNode> orderedNodes,
  }) : _orderedNodes = orderedNodes;

  /// Format identifier for [toJsonObject].
  static const String format = 'fp_listenable.shape';

  /// Schema version for [toJsonObject].
  static const int version = 1;

  /// Analyzes the static DAG reachable from [root] without attaching listeners
  /// or invoking transforms.
  factory ValueGraphShape.of(ValueListenable<Object?> root) {
    final visited = LinkedHashMap<Object, ValueGraphNode>.identity();
    final ordered = <ValueGraphNode>[];
    final leaves = LinkedHashSet<ValueListenable<Object?>>.identity();
    final rawInputsByBacking =
        LinkedHashMap<Object, List<ValueListenable<Object?>>>.identity();
    final leafBackings = Set<Object>.identity();
    final postOrder = <Object>[];

    ValueGraphNode visit(ValueListenable<Object?> current) {
      final backing = _backingIdentity(current);
      final cached = visited[backing];
      if (cached != null) return cached;

      final List<ValueListenable<Object?>> directInputs;
      if (current is _DerivedValueListenable<Object?>) {
        directInputs = current._inputs;
      } else {
        directInputs = const <ValueListenable<Object?>>[];
        leaves.add(current);
        leafBackings.add(backing);
      }

      rawInputsByBacking[backing] = directInputs;

      final childNodes = <ValueGraphNode>[
        for (final input in directInputs) visit(input),
      ];

      final graphNode = ValueGraphNode(
        label: _labelOf(current),
        rank: _staticRankOf(current),
        inputs: List<ValueGraphNode>.unmodifiable(childNodes),
      );
      visited[backing] = graphNode;
      ordered.add(graphNode);
      postOrder.add(backing);
      return graphNode;
    }

    final rootNode = visit(root);

    // Count distinct paths from [root] to each backing identity (capped at 2)
    // in reverse post-order (top-down topological order).
    final pathCounts = LinkedHashMap<Object, int>.identity();
    pathCounts[_backingIdentity(root)] = 1;
    for (var i = postOrder.length - 1; i >= 0; i--) {
      final backing = postOrder[i];
      final count = pathCounts[backing] ?? 0;
      if (count == 0) continue;
      final inputs = rawInputsByBacking[backing]!;
      for (final input in inputs) {
        final target = _backingIdentity(input);
        final nextCount = (pathCounts[target] ?? 0) + count;
        pathCounts[target] = nextCount >= 2 ? 2 : nextCount;
      }
    }

    var diamond = false;
    for (final leafBacking in leafBackings) {
      if ((pathCounts[leafBacking] ?? 0) >= 2) {
        diamond = true;
        break;
      }
    }

    return ValueGraphShape._(
      root: rootNode,
      sources: Set<ValueListenable<Object?>>.unmodifiable(leaves),
      depth: rootNode.rank,
      nodeCount: ordered.length,
      hasDiamond: diamond,
      orderedNodes: List<ValueGraphNode>.unmodifiable(ordered),
    );
  }

  /// Root descriptor corresponding to the analyzed [ValueListenable].
  final ValueGraphNode root;

  /// Leaf source nodes (`ConstantValueListenable`, `BatchValueNotifier`,
  /// `BatchValueNotifier.readOnly`, `BatchValueNotifiable`, or external
  /// [ValueListenable]).
  ///
  /// Preserves read-only encapsulation and never unwraps `readOnly` views into
  /// their underlying writable notifier.
  final Set<ValueListenable<Object?>> sources;

  /// Topological depth (`0` for leaves/sources).
  final int depth;

  /// Total distinct nodes in the reachable DAG.
  final int nodeCount;

  /// Whether any underlying source (including a shared backing notifier of a
  /// `readOnly` view) reaches [root] through two or more distinct paths.
  final bool hasDiamond;

  final List<ValueGraphNode> _orderedNodes;

  static String _labelOf(ValueListenable<Object?> node) => switch (node) {
    final ConstantValueListenable<Object?> c =>
      c.debugLabel ?? 'constant(${c.value})',
    final BatchValueNotifier<Object?> n => n.debugLabel ?? '${n.runtimeType}',
    final _ReadOnlyValueListenable<Object?> r =>
      r._notifier.debugLabel ?? 'ReadOnlyValueListenable',
    final BatchValueNotifiable<Object?> b => b.debugLabel ?? '${b.runtimeType}',
    final _DerivedValueListenable<Object?> d => d._effectiveLabel,
    _ => '${node.runtimeType}',
  };

  /// Exports the DAG as a Mermaid `flowchart TD` graph.
  String toMermaid() {
    final ids = LinkedHashMap<ValueGraphNode, String>.identity();
    for (var i = 0; i < _orderedNodes.length; i++) {
      ids[_orderedNodes[i]] = 'n$i';
    }
    final lines = <String>['flowchart TD'];
    for (final node in _orderedNodes) {
      final id = ids[node]!;
      lines.add('  $id["${_escapeMermaid(node.label)}"]');
    }
    for (final node in _orderedNodes) {
      final toId = ids[node]!;
      for (final input in node.inputs) {
        final fromId = ids[input]!;
        lines.add('  $fromId --> $toId');
      }
    }
    return lines.join('\n');
  }

  /// Exports a deterministic JSON object for tests and diagnostics.
  Map<String, Object?> toJsonObject() {
    final ids = LinkedHashMap<ValueGraphNode, int>.identity();
    for (var i = 0; i < _orderedNodes.length; i++) {
      ids[_orderedNodes[i]] = i;
    }
    return <String, Object?>{
      'format': format,
      'version': version,
      'depth': depth,
      'nodeCount': nodeCount,
      'hasDiamond': hasDiamond,
      'nodes': <Map<String, Object?>>[
        for (var i = 0; i < _orderedNodes.length; i++)
          <String, Object?>{
            'id': i,
            'label': _orderedNodes[i].label,
            'rank': _orderedNodes[i].rank,
            'inputs': <int>[
              for (final input in _orderedNodes[i].inputs) ids[input]!,
            ],
          },
      ],
      'edges': <Map<String, Object?>>[
        for (var i = 0; i < _orderedNodes.length; i++)
          for (final input in _orderedNodes[i].inputs)
            <String, Object?>{'from': ids[input]!, 'to': i},
      ],
    };
  }

  /// Exports indented JSON text for tests and diagnostics.
  String toJson() => const JsonEncoder.withIndent('  ').convert(toJsonObject());
}

String _escapeMermaid(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    buffer.write(switch (rune) {
      0x22 => '#quot;',
      0x23 => '#35;',
      0x26 => '#amp;',
      0x3C => '#lt;',
      0x3E => '#gt;',
      0x60 => '#96;',
      0x0A => '<br/>',
      0x0D => '',
      _ => String.fromCharCode(rune),
    });
  }
  return buffer.toString();
}
