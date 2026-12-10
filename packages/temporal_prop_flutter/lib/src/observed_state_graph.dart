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

  /// Renders a self-contained HTML report with the state transition Mermaid
  /// diagram, state screenshot gallery, and counterexample filmstrip.
  String toHtmlReport({
    String title = 'Temporal UI State Map',
    List<ObservedFilmstripFrame> counterexampleFilmstrip = const [],
    String? violationSummary,
  }) {
    final buf = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="en">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8" />')
      ..writeln('<title>${_escapeHtml(title)}</title>')
      ..writeln('<style>')
      ..writeln(
        'body { font-family: system-ui, -apple-system, sans-serif; '
        'margin: 24px; color: #1f2937; background: #f9fafb; }',
      )
      ..writeln('h1, h2 { color: #111827; }')
      ..writeln(
        '.grid { display: flex; flex-wrap: wrap; gap: 16px; '
        'margin: 16px 0 32px; }',
      )
      ..writeln(
        '.card { background: #fff; border: 1px solid #d1d5db; '
        'border-radius: 8px; padding: 12px; width: 280px; }',
      )
      ..writeln(
        '.card.violation { border: 2px solid #dc2626; background: #fef2f2; }',
      )
      ..writeln('.card img { max-width: 100%; border: 1px solid #e5e7eb; }')
      ..writeln(
        '.trace { font-size: 12px; color: #4b5563; word-break: break-word; }',
      )
      ..writeln(
        '.alert { background: #fef2f2; border: 1px solid #dc2626; '
        'padding: 12px; border-radius: 8px; white-space: pre-wrap; }',
      )
      ..writeln(
        'pre { background: #111827; color: #f3f4f6; padding: 12px; '
        'border-radius: 8px; overflow-x: auto; }',
      )
      ..writeln('</style>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<h1>${_escapeHtml(title)}</h1>')
      ..writeln(
        '<p>States: <strong>${states.length}</strong> | '
        'Transitions: <strong>${transitions.length}</strong> | '
        'Screenshots: <strong>${stateScreenshots.length}</strong></p>',
      );

    if (violationSummary != null && violationSummary.isNotEmpty) {
      buf.writeln('<h2>Counterexample Violation</h2>');
      buf.writeln('<pre class="alert">${_escapeHtml(violationSummary)}</pre>');
    }

    if (counterexampleFilmstrip.isNotEmpty) {
      buf.writeln('<h2>Shrunk Counterexample Filmstrip</h2>');
      buf.writeln('<div class="grid">');
      for (final frame in counterexampleFilmstrip) {
        final cls = frame.isViolation ? 'card violation' : 'card';
        buf.writeln('<div class="$cls">');
        buf.writeln(
          '<strong>#${frame.stepIndex} ${_escapeHtml(frame.label)}</strong>',
        );
        if (frame.stateKey != null) {
          buf.writeln(
            '<p class="trace">State: ${_escapeHtml(frame.stateKey!)}</p>',
          );
        }
        if (frame.pngBytes != null) {
          final b64 = base64Encode(frame.pngBytes!);
          buf.writeln(
            '<img src="data:image/png;base64,$b64" '
            'alt="step ${frame.stepIndex}" />',
          );
        }
        buf.writeln('</div>');
      }
      buf.writeln('</div>');
    }

    buf.writeln('<h2>Discovered State Gallery</h2>');
    buf.writeln('<div class="grid">');
    for (final state in states) {
      final trace = shortestTraces[state] ?? const <String>[];
      final traceLabel = trace.isEmpty ? '<Init>' : trace.join(' -> ');
      final png = stateScreenshots[state];
      buf.writeln('<div class="card">');
      buf.writeln('<strong>${_escapeHtml(state)}</strong>');
      buf.writeln('<p class="trace">${_escapeHtml(traceLabel)}</p>');
      if (png != null) {
        final b64 = base64Encode(png);
        buf.writeln(
          '<img src="data:image/png;base64,$b64" alt="${_escapeHtml(state)}" />',
        );
      }
      buf.writeln('</div>');
    }
    buf.writeln('</div>');

    buf.writeln('<h2>State Graph (Mermaid)</h2>');
    buf.writeln('<pre>${_escapeHtml(toMermaid())}</pre>');
    buf.writeln('</body></html>');
    return buf.toString();
  }
}

String _escapeMermaidLabel(String raw) =>
    raw.replaceAll('"', "'").replaceAll('\n', ' ');

String _escapeHtml(String raw) => raw
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
