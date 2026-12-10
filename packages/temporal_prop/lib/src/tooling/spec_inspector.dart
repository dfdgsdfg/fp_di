import 'dart:collection';
import 'dart:convert';

import '../formula/temporal_property.dart';
import '../formula/temporal_spec.dart';
import '../model_checker/model_spec.dart';
import '../stdlib/pack_descriptor.dart';

/// Inspects a [TemporalSpec] as a structured map without running any VM.
Map<String, Object?> inspectTemporalSpec<S, N, E, ExtE, ExtN>(
  TemporalSpec<S, N, E, ExtE, ExtN> spec,
) {
  return <String, Object?>{
    'label': spec.debugLabel ?? 'TemporalSpec',
    'maxTraceHistory': spec.maxTraceHistory,
    'propertyCount': spec.length,
    'properties': [
      for (final p in spec.properties)
        switch (p) {
          LeadsToProperty() => <String, Object?>{
            'name': p.name,
            'kind': p.kindLabel,
            'formula': p.describe(),
            'allowDispose': p.allowDispose,
            if (p.withinSteps != null) 'withinSteps': p.withinSteps,
            if (p.within != null) 'withinMs': p.within!.inMilliseconds,
          },
          EventuallyProperty() => <String, Object?>{
            'name': p.name,
            'kind': p.kindLabel,
            'formula': p.describe(),
            'allowDispose': p.allowDispose,
            if (p.withinSteps != null) 'withinSteps': p.withinSteps,
            if (p.within != null) 'withinMs': p.within!.inMilliseconds,
          },
          AlwaysProperty() || TransitionProperty() => <String, Object?>{
            'name': p.name,
            'kind': p.kindLabel,
            'formula': p.describe(),
          },
        },
    ],
  };
}

/// Exports a [TemporalSpec] to pretty-printed JSON for docs, CI diffs, or
/// tooling scripts (mirrors `package:fp_di/tooling.dart`).
String temporalSpecToJson<S, N, E, ExtE, ExtN>(
  TemporalSpec<S, N, E, ExtE, ExtN> spec,
) => const JsonEncoder.withIndent('  ').convert(inspectTemporalSpec(spec));

/// Exports a [TemporalSpec] as a Mermaid flowchart summarizing its safety,
/// transition, and liveness contracts.
String temporalSpecToMermaid<S, N, E, ExtE, ExtN>(
  TemporalSpec<S, N, E, ExtE, ExtN> spec,
) {
  final buf = StringBuffer()
    ..writeln('flowchart TD')
    ..writeln('  Spec["${_escapeMermaid(spec.debugLabel ?? 'TemporalSpec')}"]');

  for (var i = 0; i < spec.properties.length; i++) {
    final p = spec.properties[i];
    final nodeId = 'P$i';
    final label = '${p.kindLabel}: ${p.name}\\n${p.describe()}';
    buf
      ..writeln('  $nodeId["${_escapeMermaid(label)}"]')
      ..writeln('  Spec --> $nodeId');
  }
  return buf.toString();
}

/// Explores up to [maxStates] reachable states of a [TemporalModel] and exports
/// the transition graph as a Mermaid `stateDiagram-v2`.
String temporalModelToMermaid<S>(
  TemporalModel<S> model, {
  int maxStates = 32,
  String Function(S state)? stateLabel,
}) {
  final stateToId = <S, int>{};
  final idToState = <S>[];
  final edges = <(int, String, int)>[];
  final queue = Queue<int>();
  final initialIds = <int>[];
  var truncated = false;

  for (final init in model.initialStates) {
    if (stateToId.containsKey(init)) continue;
    if (idToState.length >= maxStates) {
      truncated = true;
      continue;
    }
    final id = idToState.length;
    stateToId[init] = id;
    idToState.add(init);
    initialIds.add(id);
    queue.add(id);
  }

  while (queue.isNotEmpty) {
    final u = queue.removeFirst();
    final state = idToState[u];
    for (final action in model.actions) {
      if (!action.isEnabled(state)) continue;
      for (final next in action.step(state)) {
        var v = stateToId[next];
        if (v == null) {
          if (idToState.length >= maxStates) {
            truncated = true;
            continue;
          }
          v = idToState.length;
          stateToId[next] = v;
          idToState.add(next);
          queue.add(v);
        }
        edges.add((u, action.name, v));
      }
    }
  }

  final buf = StringBuffer()..writeln('stateDiagram-v2');
  for (var i = 0; i < idToState.length; i++) {
    final raw = stateLabel?.call(idToState[i]) ?? idToState[i].toString();
    buf.writeln('  S$i : ${_escapeStateDiagram(raw)}');
  }
  for (final initId in initialIds) {
    buf.writeln('  [*] --> S$initId');
  }
  for (final (u, act, v) in edges) {
    buf.writeln('  S$u --> S$v : ${_escapeStateDiagram(act)}');
  }
  if (truncated) {
    buf.writeln('  %% truncated at maxStates=$maxStates');
  }
  return buf.toString();
}

/// Inspects a [TemporalPackDescriptor] as a structured map without running any
/// target application or Flutter binding.
Map<String, Object?> inspectTemporalPack(TemporalPackDescriptor pack) =>
    <String, Object?>{
      'id': pack.id,
      'targetPackage': pack.targetPackage,
      'targetVersionConstraint': pack.targetVersionConstraint,
      'tier': pack.tier.name,
      'modules': [
        for (final m in pack.modules)
          <String, Object?>{
            'moduleName': m.moduleName,
            'stateTypeName': m.stateTypeName,
            'profiles': m.profiles,
            'invariantNames': m.invariantNames,
            'livenessNames': m.livenessNames,
          },
      ],
    };

/// Exports a [TemporalPackDescriptor] to pretty-printed JSON.
String temporalPackToJson(TemporalPackDescriptor pack) =>
    const JsonEncoder.withIndent('  ').convert(inspectTemporalPack(pack));

/// Exports a catalog of [TemporalPackDescriptor] entries as a Mermaid
/// flowchart grouping modules by pack.
String temporalPacksToMermaid(List<TemporalPackDescriptor> packs) {
  final buf = StringBuffer()..writeln('flowchart LR');
  for (var pIdx = 0; pIdx < packs.length; pIdx++) {
    final pack = packs[pIdx];
    final packNode = 'Pack$pIdx';
    buf.writeln(
      '  $packNode["${_escapeMermaid('${pack.id} (${pack.tier.name})')}"]',
    );
    for (var mIdx = 0; mIdx < pack.modules.length; mIdx++) {
      final mod = pack.modules[mIdx];
      final modNode = 'Pack${pIdx}_Mod$mIdx';
      final profiles = mod.profiles.isEmpty
          ? 'default'
          : mod.profiles.join(', ');
      final modLabel = '${mod.moduleName}\\nprofiles: $profiles';
      buf
        ..writeln('  $modNode["${_escapeMermaid(modLabel)}"]')
        ..writeln('  $packNode --> $modNode');
    }
  }
  return buf.toString();
}

String _escapeMermaid(String value) => value
    .replaceAll('"', "'")
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('#', '&#35;');

String _escapeStateDiagram(String value) =>
    value.replaceAll('\n', ' ').replaceAll(':', ' -');
