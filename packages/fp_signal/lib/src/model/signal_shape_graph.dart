import 'dart:collection';
import 'dart:convert';

import 'package:fp_key/contract.dart';

import 'signal.dart';
import 'signal_identity.dart';

/// Static inspection metadata returned by a registered runtime probe.
/// Not part of the public API.
typedef SignalShapeProbe =
    ({
      Object backing,
      List<Signal<Object?>> inputs,
      int rank,
      String label,
      bool isDerived,
      bool isSelective,
    })?
    Function(Signal<Object?> node);

SignalShapeProbe? _runtimeProbe;

/// Registers runtime node inspection for [SignalShapeGraph]. Not public API.
void registerSignalShapeProbe(SignalShapeProbe probe) {
  _runtimeProbe = probe;
}

/// Immutable static descriptor of one node in a composed [Signal] DAG.
final class SignalShapeNode {
  /// Creates a static node descriptor.
  const SignalShapeNode({
    required this.label,
    required this.rank,
    required this.inputs,
    this.identityKey,
  }) : _isSelective = false;

  const SignalShapeNode._internal({
    required this.label,
    required this.rank,
    required this.inputs,
    required bool isSelective,
    this.identityKey,
  }) : _isSelective = isSelective;

  /// Display label for this node.
  final String label;

  /// Topological rank (`0` for sources).
  final int rank;

  /// Direct upstream input descriptors in declaration order.
  final List<SignalShapeNode> inputs;

  /// Optional opaque nominal [UniqueIdentityKey] identifying this node.
  final UniqueIdentityKey? identityKey;

  final bool _isSelective;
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
    final rootInfo = _probeOf(root);

    // Iterative post-order DFS: inputs in declaration order, so the node
    // order (and the JSON and Mermaid ids) match a recursive walk.
    final frames = <_ShapeFrame>[];

    SignalShapeNode? enter(
      Signal<Object?> current,
      ({
        Object backing,
        List<Signal<Object?>> inputs,
        int rank,
        String label,
        bool isDerived,
        bool isSelective,
      })
      info,
    ) {
      final cached = visited[info.backing];
      if (cached != null) return cached;

      if (!info.isDerived) {
        leaves.add(current);
        if (current is! ConstantSignal<Object?>) {
          leafBackings.add(info.backing);
        }
      }
      rawInputsByBacking[info.backing] = info.inputs;
      frames.add(
        _ShapeFrame(
          current,
          info.backing,
          info.label,
          info.rank,
          info.inputs,
          info.isSelective,
        ),
      );
      return null;
    }

    SignalShapeNode? rootNode = enter(root, rootInfo);
    while (frames.isNotEmpty) {
      final frame = frames.last;
      if (frame.cursor < frame.inputs.length) {
        final input = frame.inputs[frame.cursor++];
        final cached = enter(input, _probeOf(input));
        if (cached != null) {
          frame.children.add(cached);
        }
        continue;
      }
      frames.removeLast();
      final graphNode = SignalShapeNode._internal(
        label: frame.label,
        rank: frame.rank,
        inputs: List<SignalShapeNode>.unmodifiable(frame.children),
        isSelective: frame.isSelective,
        identityKey: signalIdentityKeyOf(frame.node),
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
    pathCounts[rootInfo.backing] = 1;
    for (var i = postOrder.length - 1; i >= 0; i--) {
      final backing = postOrder[i];
      final count = pathCounts[backing] ?? 0;
      if (count == 0) continue;
      final inputs = rawInputsByBacking[backing]!;
      for (final input in inputs) {
        final target = _probeOf(input).backing;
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

  static ({
    Object backing,
    List<Signal<Object?>> inputs,
    int rank,
    String label,
    bool isDerived,
    bool isSelective,
  })
  _probeOf(Signal<Object?> node) {
    final probed = _runtimeProbe?.call(node);
    if (probed != null) return probed;
    // Label the type only: the value may hold private data, be large, or
    // throw from `toString`.
    return switch (node) {
      final ConstantSignal<Object?> c => (
        backing: c,
        inputs: const <Signal<Object?>>[],
        rank: 0,
        label: c.debugLabel ?? 'constant<${c.value.runtimeType}>',
        isDerived: false,
        isSelective: false,
      ),
      final SignalBridge<Object?> bridge => (
        backing: bridge.sourceIdentity,
        inputs: const <Signal<Object?>>[],
        rank: 0,
        label: bridge.debugLabel ?? '${bridge.runtimeType}',
        isDerived: false,
        isSelective: false,
      ),
      final BatchSignalNotifiable<Object?> b => (
        backing: b,
        inputs: const <Signal<Object?>>[],
        rank: 0,
        label: b.debugLabel ?? '${b.runtimeType}',
        isDerived: false,
        isSelective: false,
      ),
      _ => (
        backing: node,
        inputs: const <Signal<Object?>>[],
        rank: 0,
        label: '${node.runtimeType}',
        isDerived: false,
        isSelective: false,
      ),
    };
  }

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
      for (var i = 0; i < node.inputs.length; i++) {
        final fromId = ids[node.inputs[i]]!;
        final arrow = (node._isSelective && i > 0) ? '-.->' : '-->';
        lines.add('  $fromId $arrow $toId');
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
            <String, Object?>{'from': ids[input], 'to': i},
      ],
    };
  }

  /// Exports indented JSON text for tests and diagnostics.
  String toJson() => const JsonEncoder.withIndent('  ').convert(toJsonObject());
}

final class _ShapeFrame {
  _ShapeFrame(
    this.node,
    this.backing,
    this.label,
    this.rank,
    this.inputs,
    this.isSelective,
  );

  final Signal<Object?> node;
  final Object backing;
  final String label;
  final int rank;
  final List<Signal<Object?>> inputs;
  final bool isSelective;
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
