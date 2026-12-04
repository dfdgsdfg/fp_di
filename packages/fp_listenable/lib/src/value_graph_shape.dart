part of 'adapter.dart';

/// Immutable static descriptor of one node in a composed [ValueListenable] DAG.
typedef ValueGraphNode = SignalGraphNode;

/// Static dependency-graph analysis for an algebraic [ValueListenable] root,
/// delegating DAG traversal to [SignalGraphShape] without attaching listeners
/// invoking transforms.
final class ValueGraphShape {
  ValueGraphShape._({
    required this.root,
    required this.sources,
    required this.depth,
    required this.nodeCount,
    required this.hasDiamond,
    SignalGraphShape? signalShape,
  }) : _signalShape = signalShape;

  /// Format identifier for [toJsonObject].
  static const String format = 'fp_listenable.shape';

  /// Schema version for [toJsonObject].
  static const int version = 1;

  /// Analyzes the static DAG reachable from [root] without attaching listeners
  /// or invoking transforms.
  factory ValueGraphShape.of(ValueListenable<Object?> root) {
    // Plain external leaves stay un-adapted in ValueGraphShape.of so
    // non-Signal roots do not allocate an adapter just for metadata.
    if (root is! Signal<Object?> &&
        root is! _SignalAsValueListenable<Object?>) {
      final leaf = ValueGraphNode(
        label: '${root.runtimeType}',
        rank: 0,
        inputs: const <ValueGraphNode>[],
      );
      final leaves = LinkedHashSet<ValueListenable<Object?>>.identity()
        ..add(root);
      return ValueGraphShape._(
        root: leaf,
        sources: Set<ValueListenable<Object?>>.unmodifiable(leaves),
        depth: 0,
        nodeCount: 1,
        hasDiamond: false,
      );
    }

    final signalShape = SignalGraphShape.of(root.asSignal());
    final mappedSources = LinkedHashSet<ValueListenable<Object?>>.identity();
    for (final src in signalShape.sources) {
      mappedSources.add(src.asValueListenable());
    }
    return ValueGraphShape._(
      root: signalShape.root,
      sources: Set<ValueListenable<Object?>>.unmodifiable(mappedSources),
      depth: signalShape.depth,
      nodeCount: signalShape.nodeCount,
      hasDiamond: signalShape.hasDiamond,
      signalShape: signalShape,
    );
  }

  /// Root descriptor corresponding to the analyzed [ValueListenable].
  final ValueGraphNode root;

  /// Leaf source nodes (`ConstantValueListenable`, `BatchValueNotifier`,
  /// `BatchValueNotifier.readOnly`, `BatchValueNotifiable`, bridged `Signal`,
  /// or external [ValueListenable]).
  ///
  /// Preserves read-only encapsulation and never unwraps `readOnly` views into
  /// their underlying writable notifier or signal.
  final Set<ValueListenable<Object?>> sources;

  /// Topological depth (`0` for leaves/sources).
  final int depth;

  /// Total distinct nodes in the reachable DAG.
  final int nodeCount;

  /// Whether any underlying source (including a shared backing notifier of a
  /// `readOnly` view) reaches [root] through two or more distinct paths.
  final bool hasDiamond;

  final SignalGraphShape? _signalShape;

  /// Exports the DAG as a Mermaid `flowchart TD` graph.
  String toMermaid() {
    final delegate = _signalShape;
    if (delegate != null) {
      return delegate.toMermaid();
    }
    return 'flowchart TD\n  n0["${_escapeMermaid(root.label)}"]';
  }

  /// Exports a deterministic JSON object for tests and diagnostics.
  Map<String, Object?> toJsonObject() {
    final delegate = _signalShape;
    if (delegate != null) {
      return <String, Object?>{
        ...delegate.toJsonObject(),
        'format': format,
        'version': version,
      };
    }
    return <String, Object?>{
      'format': format,
      'version': version,
      'depth': 0,
      'nodeCount': 1,
      'hasDiamond': false,
      'nodes': <Map<String, Object?>>[
        <String, Object?>{
          'id': 0,
          'label': root.label,
          'rank': 0,
          'inputs': const <int>[],
        },
      ],
      'edges': const <Map<String, Object?>>[],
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
