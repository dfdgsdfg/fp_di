import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Captures a PNG image of the widget subtree anchored at [boundaryKey]
/// (`RepaintBoundary`).
///
/// Inside `testWidgets` (`FakeAsync`), invoke this helper inside
/// `tester.runAsync(() => captureRepaintBoundaryPng(key))` because
/// `ui.Image.toByteData` uses async engine codecs. Returns `null` when
/// [boundaryKey] is not attached to a laid-out [RenderRepaintBoundary].
Future<Uint8List?> captureRepaintBoundaryPng(
  GlobalKey boundaryKey, {
  double pixelRatio = 1.0,
}) async {
  final renderObject = boundaryKey.currentContext?.findRenderObject();
  if (renderObject is! RenderRepaintBoundary || !renderObject.hasSize) {
    return null;
  }
  final image = await renderObject.toImage(pixelRatio: pixelRatio);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Aggregated transition edge observed across stateful UI PBT runs.
final class ObservedStateTransition {
  /// Source abstract state label.
  final String from;

  /// Action or step label triggering this edge.
  final String action;

  /// Destination abstract state label.
  final String to;

  /// Number of times this `(from, action, to)` edge was observed.
  final int count;

  /// Creates an [ObservedStateTransition].
  const ObservedStateTransition({
    required this.from,
    required this.action,
    required this.to,
    required this.count,
  });

  /// Serializes this edge to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'from': from,
    'action': action,
    'to': to,
    'count': count,
  };
}

/// Captured visual and state frame along a replay or counterexample trace.
final class ObservedFilmstripFrame {
  /// Zero-based step index (`0` is the initial state after `setup`).
  final int stepIndex;

  /// Human-readable label of the step or action (`<Init>` for step `0`).
  final String label;

  /// Observed abstract state key after this step, if any.
  final String? stateKey;

  /// Encoded PNG screenshot bytes captured after this step, if available.
  final Uint8List? pngBytes;

  /// Whether a `TemporalViolation` fired on this step.
  final bool isViolation;

  /// Creates an [ObservedFilmstripFrame].
  const ObservedFilmstripFrame({
    required this.stepIndex,
    required this.label,
    this.stateKey,
    this.pngBytes,
    this.isViolation = false,
  });

  /// Serializes frame metadata to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'stepIndex': stepIndex,
    'label': label,
    if (stateKey != null) 'stateKey': stateKey,
    'hasPng': pngBytes != null,
    if (pngBytes != null) 'pngBytesLength': pngBytes!.length,
    'isViolation': isViolation,
  };
}

/// Immutable graph of abstract UI states, transition edges, shortest
/// reachability traces, and optional per-state PNG screenshots from
/// `widgetPropertyTest`.
final class ObservedStateGraph {
  /// Distinct visited state labels in first-discovery order.
  final List<String> states;

  /// Distinct `(from, action, to)` transitions ordered deterministically.
  final List<ObservedStateTransition> transitions;

  /// Shortest observed action sequence reaching each discovered state.
  final Map<String, List<String>> shortestTraces;

  /// Optional PNG screenshots captured on first visit to each state.
  final Map<String, Uint8List> stateScreenshots;

  /// Creates an [ObservedStateGraph].
  ObservedStateGraph({
    required List<String> states,
    required List<ObservedStateTransition> transitions,
    required Map<String, List<String>> shortestTraces,
    Map<String, Uint8List> stateScreenshots = const {},
  }) : states = List<String>.unmodifiable(states),
       transitions = List<ObservedStateTransition>.unmodifiable(transitions),
       shortestTraces = Map<String, List<String>>.unmodifiable({
         for (final entry in shortestTraces.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       stateScreenshots = Map<String, Uint8List>.unmodifiable(stateScreenshots);

  /// Renders a deterministic Mermaid `stateDiagram-v2` graph of visited UI
  /// states and transition counts.
  String toMermaid() {
    final ids = <String, String>{};
    for (var i = 0; i < states.length; i++) {
      ids[states[i]] = 'S$i';
    }
    final buf = StringBuffer()..writeln('stateDiagram-v2');
    for (final s in states) {
      final id = ids[s]!;
      final escaped = _escapeMermaidLabel(s);
      buf.writeln('  state "$escaped" as $id');
    }
    if (states.isNotEmpty) {
      buf.writeln('  [*] --> ${ids[states.first]}');
    }
    for (final edge in transitions) {
      final fromId = ids[edge.from];
      final toId = ids[edge.to];
      if (fromId == null || toId == null) continue;
      final label = _escapeMermaidLabel('${edge.action} (x${edge.count})');
      buf.writeln('  $fromId --> $toId : $label');
    }
    return buf.toString();
  }

  /// Serializes this state graph to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'stateCount': states.length,
    'transitionCount': transitions.length,
    'states': states,
    'transitions': [for (final t in transitions) t.toJson()],
    'shortestTraces': shortestTraces,
    'screenshotStates': stateScreenshots.keys.toList()..sort(),
  };

  /// Formats this state graph as indented JSON.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());
}

String _escapeMermaidLabel(String raw) =>
    raw.replaceAll('"', "'").replaceAll('\n', ' ');
