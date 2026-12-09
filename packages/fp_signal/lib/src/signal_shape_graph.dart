part of 'engine.dart';

/// Immutable static descriptor of one node in a composed [Signal] DAG.
final class SignalShapeNode {
  /// Creates a static node descriptor.
  const SignalShapeNode({
    required this.label,
    required this.rank,
    required this.inputs,
  });

  /// Display label for this node.
  final String label;

  /// Topological rank (`0` for sources).
  final int rank;

  /// Direct upstream input descriptors in declaration order.
  final List<SignalShapeNode> inputs;
}

/// Static dependency-graph analysis for an algebraic [Signal] root.
///
/// Inspects structure only: zero listeners attach and zero transforms execute.
final class SignalShapeGraph {
  SignalShapeGraph._({
    required this.root,
    required this.sources,
    required this.depth,
    required this.nodeCount,
    required this.hasDiamond,
    required List<SignalShapeNode> orderedNodes,
  }) : nodes = orderedNodes;

  /// Format identifier for [toJsonObject].
  static const String format = 'fp_signal.shape';

  /// Schema version for [toJsonObject].
  static const int version = 1;

  /// Analyzes the static DAG reachable from [root] without attaching listeners
  /// or invoking transforms.
  factory SignalShapeGraph.of(Signal<Object?> root) {
    final visited = LinkedHashMap<Object, SignalShapeNode>.identity();
    final ordered = <SignalShapeNode>[];
    final leaves = LinkedHashSet<Signal<Object?>>.identity();
    final rawInputsByBacking =
        LinkedHashMap<Object, List<Signal<Object?>>>.identity();
    final leafBackings = Set<Object>.identity();
    final postOrder = <Object>[];

    // Iterative post-order DFS: inputs in declaration order, so the node
    // order (and the JSON and Mermaid ids) match a recursive walk.
    final frames = <_ShapeFrame>[];

    SignalShapeNode? enter(Signal<Object?> current) {
      final backing = _backingIdentity(current);
      final cached = visited[backing];
      if (cached != null) return cached;

      final List<Signal<Object?>> directInputs;
      if (current is _DerivedSignal<Object?>) {
        directInputs = current._inputs;
      } else {
        directInputs = const <Signal<Object?>>[];
        leaves.add(current);
        leafBackings.add(backing);
      }
      rawInputsByBacking[backing] = directInputs;
      frames.add(_ShapeFrame(current, backing, directInputs));
      return null;
    }

    SignalShapeNode? rootNode = enter(root);
    while (frames.isNotEmpty) {
      final frame = frames.last;
      if (frame.cursor < frame.inputs.length) {
        final input = frame.inputs[frame.cursor++];
        final cached = enter(input);
        if (cached != null) {
          frame.children.add(cached);
        }
        continue;
      }
      frames.removeLast();
      final graphNode = SignalShapeNode(
        label: _labelOf(frame.signal),
        rank: _staticRankOf(frame.signal),
        inputs: List<SignalShapeNode>.unmodifiable(frame.children),
      );
      visited[frame.backing] = graphNode;
      ordered.add(graphNode);
      postOrder.add(frame.backing);
      if (frames.isEmpty) {
        rootNode = graphNode;
      } else {
        frames.last.children.add(graphNode);
      }
    }
    final rootGraphNode = rootNode!;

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

    return SignalShapeGraph._(
      root: rootGraphNode,
      sources: Set<Signal<Object?>>.unmodifiable(leaves),
      depth: rootGraphNode.rank,
      nodeCount: ordered.length,
      hasDiamond: diamond,
      orderedNodes: List<SignalShapeNode>.unmodifiable(ordered),
    );
  }

  /// Root descriptor corresponding to the analyzed [Signal].
  final SignalShapeNode root;

  /// Leaf source nodes (`ConstantSignal`, `MutableSignal`,
  /// `MutableSignal.readOnly`, `BatchSignalNotifiable`, [SignalBridge], or
  /// external [Signal]).
  ///
  /// Preserves read-only encapsulation and never unwraps `readOnly` views into
  /// their underlying writable signal. Holds one entry for each backing
  /// identity: the first covariant [SignalBridge] view that the walk reaches.
  final Set<Signal<Object?>> sources;

  /// Topological depth (`0` for leaves/sources).
  final int depth;

  /// Total distinct nodes in the reachable DAG.
  final int nodeCount;

  /// Whether any underlying source (including a shared backing signal of a
  /// `readOnly` view) reaches [root] through two or more distinct paths.
  final bool hasDiamond;

  /// Distinct reachable nodes in deterministic post-order (inputs before
  /// dependents), matching the order and IDs of [toJsonObject].
  final List<SignalShapeNode> nodes;

  static String _labelOf(Signal<Object?> node) => switch (node) {
    // Label the type only: the value may hold private data, be large, or
    // throw from `toString`.
    final ConstantSignal<Object?> c =>
      c.debugLabel ?? 'constant<${c.value.runtimeType}>',
    final MutableSignal<Object?> n => n.debugLabel ?? '${n.runtimeType}',
    final ReadOnlySignal<Object?> r =>
      r._source.debugLabel ?? '${r._source.runtimeType}.readOnly',
    final BatchSignalNotifiable<Object?> b =>
      b.debugLabel ?? '${b.runtimeType}',
    final _DerivedSignal<Object?> d => d._effectiveLabel,
    final SignalBridge<Object?> bridge =>
      bridge.debugLabel ?? '${bridge.runtimeType}',
    _ => '${node.runtimeType}',
  };

  /// Exports the DAG as a Mermaid `flowchart TD` graph.
  ///
  /// The text is a view for human readers, not a versioned format. A tool
  /// reads [toJson] or [toJsonObject].
  String toMermaid() {
    final ids = LinkedHashMap<SignalShapeNode, String>.identity();
    for (var i = 0; i < nodes.length; i++) {
      ids[nodes[i]] = 'n$i';
    }
    final lines = <String>['flowchart TD'];
    for (final node in nodes) {
      final id = ids[node]!;
      lines.add('  $id["${_escapeMermaid(node.label)}"]');
    }
    for (final node in nodes) {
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
    final ids = LinkedHashMap<SignalShapeNode, int>.identity();
    for (var i = 0; i < nodes.length; i++) {
      ids[nodes[i]] = i;
    }
    return <String, Object?>{
      'format': format,
      'version': version,
      'depth': depth,
      'nodeCount': nodeCount,
      'hasDiamond': hasDiamond,
      'nodes': <Map<String, Object?>>[
        for (var i = 0; i < nodes.length; i++)
          <String, Object?>{
            'id': i,
            'label': nodes[i].label,
            'rank': nodes[i].rank,
            'inputs': <int>[for (final input in nodes[i].inputs) ids[input]!],
          },
      ],
      'edges': <Map<String, Object?>>[
        for (var i = 0; i < nodes.length; i++)
          for (final input in nodes[i].inputs)
            <String, Object?>{'from': ids[input]!, 'to': i},
      ],
    };
  }

  /// Exports indented JSON text for tests and diagnostics.
  String toJson() => const JsonEncoder.withIndent('  ').convert(toJsonObject());
}

final class _ShapeFrame {
  _ShapeFrame(this.signal, this.backing, this.inputs);

  final Signal<Object?> signal;
  final Object backing;
  final List<Signal<Object?>> inputs;
  final List<SignalShapeNode> children = <SignalShapeNode>[];
  int cursor = 0;
}

String _escapeMermaid(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    buffer.write(switch (rune) {
      0x22 => '#quot;',
      0x23 => '#35;',
      0x3C => '#lt;',
      0x26 => '#amp;',
      0x3E => '#gt;',
      0x60 => '#96;',
      0x0A => '<br/>',
      0x0D => '',
      _ => String.fromCharCode(rune),
    });
  }
  return buffer.toString();
}
