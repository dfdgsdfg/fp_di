import 'dart:convert';
import 'dart:typed_data';

/// Default gitignored root directory for generated temporal verification
/// artifact bundles.
const String defaultTemporalArtifactRoot = 'build/temporal_prop';

/// Returns a deterministic output directory path for [name] under [root].
///
/// The default root (`build/temporal_prop`) sits inside `build/` so generated
/// evidence stays untracked in Git by default.
String temporalArtifactPathFor(
  String name, {
  String root = defaultTemporalArtifactRoot,
}) {
  final slug = _sanitizeSlug(name);
  final trimmedRoot = root.endsWith('/')
      ? root.substring(0, root.length - 1)
      : root;
  return '$trimmedRoot/$slug';
}

/// Versioned provenance and inventory manifest for a generated
/// [TemporalArtifactBundle].
final class TemporalArtifactManifest {
  /// Current schema version for serialized `manifest.json` files.
  static const int currentSchemaVersion = 1;

  /// Manifest schema version (`1`).
  final int schemaVersion;

  /// Suite or generator name for this run.
  final String name;

  /// Run status (`passed`, `violation`, `vacuous`, `failed`, or `incomplete`).
  final String status;

  /// Master PRNG seed used by the run, if any.
  final int? seed;

  /// UTC timestamp recorded when execution started.
  final DateTime startedAt;

  /// UTC timestamp recorded when execution completed.
  final DateTime completedAt;

  /// Toolchain, environment, or source attribution metadata.
  final Map<String, Object?> provenance;

  /// Sorted relative paths of all files contained in the bundle.
  final List<String> files;

  /// Creates a [TemporalArtifactManifest].
  TemporalArtifactManifest({
    this.schemaVersion = currentSchemaVersion,
    required this.name,
    required this.status,
    this.seed,
    required DateTime startedAt,
    required DateTime completedAt,
    Map<String, Object?> provenance = const {},
    required List<String> files,
  }) : startedAt = startedAt.toUtc(),
       completedAt = completedAt.toUtc(),
       provenance = Map<String, Object?>.unmodifiable(provenance),
       files = List<String>.unmodifiable(files);

  /// Serializes this manifest to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'name': name,
    'status': status,
    if (seed != null) 'seed': seed,
    'startedAt': startedAt.toIso8601String(),
    'completedAt': completedAt.toIso8601String(),
    'provenance': provenance,
    'files': files,
  };

  /// Formats [toJson] as indented JSON.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// Standard self-contained artifact bundle emitted by `temporal_prop`,
/// `temporal_prop_flutter`, and `temporal_hunt`.
///
/// Always includes `manifest.json`, `report.json`, `report.md`, and
/// `properties.csv`; conditionally includes `transitions.csv`,
/// `counterexample.json`, and `screenshots/*.png`.
final class TemporalArtifactBundle {
  /// Versioned run manifest (`manifest.json`).
  final TemporalArtifactManifest manifest;

  /// Full indented JSON report (`report.json`).
  final String reportJson;

  /// Human- and agent-readable Markdown summary (`report.md`).
  final String reportMarkdown;

  /// RFC 4180 CSV table of per-property coverage metrics (`properties.csv`).
  final String propertiesCsv;

  /// RFC 4180 CSV table of observed UI state transitions (`transitions.csv`),
  /// present when `stateGraph` is included.
  final String? transitionsCsv;

  /// Indented JSON counterexample record (`counterexample.json`), present when
  /// a property violation occurred.
  final String? counterexampleJson;

  /// Binary files to write (for example `screenshots/state_idle.png`).
  final Map<String, Uint8List> binaryFiles;

  /// Relative paths of state screenshots referenced by `report.md`.
  final Map<String, String> stateScreenshotFiles;

  /// Relative paths of counterexample filmstrip screenshots referenced by
  /// `report.md`.
  final Map<int, String> filmstripFiles;

  /// Creates a [TemporalArtifactBundle].
  TemporalArtifactBundle({
    required this.manifest,
    required this.reportJson,
    required this.reportMarkdown,
    required this.propertiesCsv,
    this.transitionsCsv,
    this.counterexampleJson,
    Map<String, Uint8List> binaryFiles = const {},
    Map<String, String> stateScreenshotFiles = const {},
    Map<int, String> filmstripFiles = const {},
  }) : binaryFiles = Map<String, Uint8List>.unmodifiable(binaryFiles),
       stateScreenshotFiles = Map<String, String>.unmodifiable(
         stateScreenshotFiles,
       ),
       filmstripFiles = Map<int, String>.unmodifiable(filmstripFiles);

  /// Returns all text files in this bundle keyed by bundle-relative path.
  Map<String, String> textFiles() => Map<String, String>.unmodifiable({
    'manifest.json': '${manifest.toJsonString()}\n',
    'report.json': '$reportJson\n',
    'report.md': '$reportMarkdown\n',
    'properties.csv': propertiesCsv,
    'transitions.csv': ?transitionsCsv,
    if (counterexampleJson != null)
      'counterexample.json': '$counterexampleJson\n',
  });

  /// Constructs a [TemporalArtifactBundle] from a `TemporalPbtDiff`-compatible
  /// [report] JSON map and optional UI state-graph / screenshot payloads.
  factory TemporalArtifactBundle.fromReportJson(
    Map<String, Object?> report, {
    String? name,
    DateTime? startedAt,
    DateTime? completedAt,
    Map<String, Object?> provenance = const {},
    String? stateGraphMermaid,
    Map<String, Uint8List> stateScreenshots = const {},
    Map<String, String> existingScreenshotPaths = const {},
    List<Map<String, Object?>> filmstripFrames = const [],
    Map<int, Uint8List> filmstripPngs = const {},
    Map<int, String> existingFilmstripPaths = const {},
  }) {
    final completedUtc = (completedAt ?? DateTime.now()).toUtc();
    final startedUtc = (startedAt ?? completedUtc).toUtc();
    final runName =
        name ?? (report['generatorName'] as String?) ?? 'TemporalRun';
    final status = (report['status'] as String?) ?? 'passed';
    final seed = (report['seed'] as num?)?.toInt();

    final binaryOut = <String, Uint8List>{};
    final usedPaths = <String>{};
    final resolvedStateFiles = <String, String>{...existingScreenshotPaths};

    final sortedStates = stateScreenshots.keys.toList()..sort();
    for (final state in sortedStates) {
      final relPath = _allocateScreenshotPath(
        'state_${_sanitizeSlug(state)}',
        usedPaths,
      );
      binaryOut[relPath] = stateScreenshots[state]!;
      resolvedStateFiles[state] = relPath;
    }

    final resolvedFilmstripFiles = <int, String>{...existingFilmstripPaths};
    final framesOut = filmstripFrames.isNotEmpty
        ? filmstripFrames
        : _readCounterexampleFilmstrip(report);

    final sortedSteps = filmstripPngs.keys.toList()..sort();
    for (final stepIndex in sortedSteps) {
      String label = 'step';
      for (final f in framesOut) {
        if ((f['stepIndex'] as num?)?.toInt() == stepIndex) {
          label = (f['label'] as String?) ?? 'step';
          break;
        }
      }
      final padded = stepIndex.toString().padLeft(2, '0');
      final relPath = _allocateScreenshotPath(
        'step_${padded}_${_sanitizeSlug(label)}',
        usedPaths,
      );
      binaryOut[relPath] = filmstripPngs[stepIndex]!;
      resolvedFilmstripFiles[stepIndex] = relPath;
    }

    final rawCoverage = _asMap(report['temporalCoverage']);
    final propertiesCsv = _buildPropertiesCsv(rawCoverage);

    final stateGraphMap = _asMap(
      report['stateGraph'] ?? report['observedStateGraph'],
    );
    final transitionsList = _asMapList(stateGraphMap['transitions']);
    final transitionsCsv = stateGraphMap.isEmpty
        ? null
        : _buildTransitionsCsv(transitionsList);

    final counterexampleMap = _asMap(report['counterexample']);
    final counterexampleJson = counterexampleMap.isEmpty
        ? null
        : const JsonEncoder.withIndent('  ').convert(counterexampleMap);

    final mermaid =
        stateGraphMermaid ??
        (stateGraphMap.isNotEmpty
            ? _buildMermaidFromStateGraphMap(stateGraphMap)
            : null);

    final reportMd = _buildReportMarkdown(
      name: runName,
      status: status,
      seed: seed,
      startedAt: startedUtc,
      completedAt: completedUtc,
      report: report,
      temporalCoverage: rawCoverage,
      stateGraphMap: stateGraphMap,
      stateGraphMermaid: mermaid,
      stateScreenshotFiles: resolvedStateFiles,
      counterexampleMap: counterexampleMap,
      filmstripFrames: framesOut,
      filmstripFiles: resolvedFilmstripFiles,
    );

    const encoder = JsonEncoder.withIndent('  ');
    final reportJson = encoder.convert(report);

    final fileList = <String>[
      'manifest.json',
      'properties.csv',
      'report.json',
      'report.md',
      if (transitionsCsv != null) 'transitions.csv',
      if (counterexampleJson != null) 'counterexample.json',
      ...binaryOut.keys,
    ]..sort();

    final manifest = TemporalArtifactManifest(
      name: runName,
      status: status,
      seed: seed,
      startedAt: startedUtc,
      completedAt: completedUtc,
      provenance: provenance,
      files: fileList,
    );

    return TemporalArtifactBundle(
      manifest: manifest,
      reportJson: reportJson,
      reportMarkdown: reportMd,
      propertiesCsv: propertiesCsv,
      transitionsCsv: transitionsCsv,
      counterexampleJson: counterexampleJson,
      binaryFiles: binaryOut,
      stateScreenshotFiles: resolvedStateFiles,
      filmstripFiles: resolvedFilmstripFiles,
    );
  }
}

String _allocateScreenshotPath(String stem, Set<String> usedPaths) {
  var candidate = 'screenshots/$stem.png';
  var suffix = 2;
  while (!usedPaths.add(candidate)) {
    candidate = 'screenshots/${stem}_$suffix.png';
    suffix++;
  }
  return candidate;
}

String _sanitizeSlug(String raw) {
  final lower = raw.toLowerCase();
  final buf = StringBuffer();
  var lastWasUnderscore = false;
  for (final code in lower.codeUnits) {
    final isAlnum =
        (code >= 0x61 && code <= 0x7a) || (code >= 0x30 && code <= 0x39);
    if (isAlnum || code == 0x2d) {
      buf.writeCharCode(code);
      lastWasUnderscore = false;
    } else if (!lastWasUnderscore && buf.isNotEmpty) {
      buf.write('_');
      lastWasUnderscore = true;
    }
  }
  var result = buf.toString();
  while (result.endsWith('_')) {
    result = result.substring(0, result.length - 1);
  }
  return result.isEmpty ? 'run' : result;
}

String _csvCell(Object? value) {
  final str = '${value ?? ''}';
  final needsQuoting =
      str.contains(',') ||
      str.contains('"') ||
      str.contains('\n') ||
      str.contains('\r');
  if (!needsQuoting) return str;
  return '"${str.replaceAll('"', '""')}"';
}

String _csvRow(List<Object?> cells) => '${cells.map(_csvCell).join(',')}\n';

String _buildPropertiesCsv(Map<String, Object?> coverage) {
  final buf = StringBuffer()
    ..write(
      _csvRow(const [
        'property',
        'evaluations',
        'triggers',
        'resolutions',
        'violations',
        'vacuous',
      ]),
    );
  final names = coverage.keys.toList()..sort();
  for (final name in names) {
    final entry = _asMap(coverage[name]);
    final evaluations = (entry['evaluations'] as num?)?.toInt() ?? 0;
    final triggers = (entry['triggers'] as num?)?.toInt() ?? 0;
    final resolutions = (entry['resolutions'] as num?)?.toInt() ?? 0;
    final violations = (entry['violations'] as num?)?.toInt() ?? 0;
    final vacuous = (entry['vacuous'] as bool?) ?? (triggers == 0);
    buf.write(
      _csvRow([name, evaluations, triggers, resolutions, violations, vacuous]),
    );
  }
  return buf.toString();
}

String _buildTransitionsCsv(List<Map<String, Object?>> transitions) {
  final buf = StringBuffer()
    ..write(_csvRow(const ['from', 'action', 'to', 'count']));
  for (final edge in transitions) {
    buf.write(
      _csvRow([
        edge['from'] ?? '',
        edge['action'] ?? '',
        edge['to'] ?? '',
        (edge['count'] as num?)?.toInt() ?? 0,
      ]),
    );
  }
  return buf.toString();
}

List<Map<String, Object?>> _readCounterexampleFilmstrip(
  Map<String, Object?> report,
) {
  final ce = _asMap(report['counterexample']);
  return _asMapList(ce['filmstrip']);
}

String _buildMermaidFromStateGraphMap(Map<String, Object?> stateGraph) {
  final states = _asStringList(stateGraph['states']);
  final transitions = _asMapList(stateGraph['transitions']);
  final ids = <String, String>{};
  for (var i = 0; i < states.length; i++) {
    ids[states[i]] = 'S$i';
  }
  final buf = StringBuffer()..writeln('stateDiagram-v2');
  for (final state in states) {
    final id = ids[state]!;
    final escaped = state.replaceAll('"', "'").replaceAll('\n', ' ');
    buf.writeln('  state "$escaped" as $id');
  }
  if (states.isNotEmpty) {
    buf.writeln('  [*] --> ${ids[states.first]}');
  }
  for (final edge in transitions) {
    final fromId = ids[edge['from'] as String? ?? ''];
    final toId = ids[edge['to'] as String? ?? ''];
    if (fromId == null || toId == null) continue;
    final action = edge['action'] as String? ?? '';
    final count = (edge['count'] as num?)?.toInt() ?? 1;
    final label = '$action (x$count)'
        .replaceAll('"', "'")
        .replaceAll('\n', ' ');
    buf.writeln('  $fromId --> $toId : $label');
  }
  return buf.toString();
}

String _buildReportMarkdown({
  required String name,
  required String status,
  required int? seed,
  required DateTime startedAt,
  required DateTime completedAt,
  required Map<String, Object?> report,
  required Map<String, Object?> temporalCoverage,
  required Map<String, Object?> stateGraphMap,
  required String? stateGraphMermaid,
  required Map<String, String> stateScreenshotFiles,
  required Map<String, Object?> counterexampleMap,
  required List<Map<String, Object?>> filmstripFrames,
  required Map<int, String> filmstripFiles,
}) {
  final buf = StringBuffer()
    ..writeln('# $name')
    ..writeln()
    ..writeln('- **Status**: `$status`')
    ..writeln('- **Seed**: `${seed ?? 'none'}`')
    ..writeln(
      '- **Duration**: `${completedAt.difference(startedAt).inMilliseconds}ms`',
    );

  final runsCompleted = (report['runsCompleted'] as num?)?.toInt();
  final totalSteps = (report['totalSteps'] as num?)?.toInt();
  if (runsCompleted != null && totalSteps != null) {
    buf.writeln(
      '- **Runs / Steps**: `$runsCompleted` runs, `$totalSteps` steps',
    );
  }

  final codeCov = _asMap(report['codeCoverage']);
  if (codeCov.isNotEmpty) {
    final hit = (codeCov['hitLines'] as num?)?.toInt() ?? 0;
    final exec = (codeCov['totalExecutableLines'] as num?)?.toInt() ?? 0;
    final rate = ((codeCov['lineHitRate'] as num?)?.toDouble() ?? 0.0) * 100;
    buf.writeln(
      '- **Line Coverage**: `${rate.toStringAsFixed(1)}%` ($hit/$exec lines)',
    );
  }

  if (temporalCoverage.isNotEmpty) {
    buf
      ..writeln()
      ..writeln('## Property Coverage')
      ..writeln()
      ..writeln(
        '| Property | Evaluations | Triggers | Resolutions | Violations | '
        'Vacuous |',
      )
      ..writeln('|---|---:|---:|---:|---:|---|');
    final propNames = temporalCoverage.keys.toList()..sort();
    for (final prop in propNames) {
      final entry = _asMap(temporalCoverage[prop]);
      final evals = (entry['evaluations'] as num?)?.toInt() ?? 0;
      final triggers = (entry['triggers'] as num?)?.toInt() ?? 0;
      final resolutions = (entry['resolutions'] as num?)?.toInt() ?? 0;
      final violations = (entry['violations'] as num?)?.toInt() ?? 0;
      final vacuous = (entry['vacuous'] as bool?) ?? (triggers == 0);
      buf.writeln(
        '| `${_mdEscape(prop)}` | $evals | $triggers | '
        '$resolutions | $violations | $vacuous |',
      );
    }
  }

  final actionStats = _asMap(report['actionStats']);
  if (actionStats.isNotEmpty) {
    buf
      ..writeln()
      ..writeln('## Action Statistics')
      ..writeln()
      ..writeln('| Action | Attempts | Executed | Guard Blocked |')
      ..writeln('|---|---:|---:|---:|');
    final actions = actionStats.keys.toList()..sort();
    for (final action in actions) {
      final entry = _asMap(actionStats[action]);
      final attempts = (entry['attempts'] as num?)?.toInt() ?? 0;
      final executed = (entry['executed'] as num?)?.toInt() ?? 0;
      final blocked = (entry['guardBlocked'] as num?)?.toInt() ?? 0;
      buf.writeln(
        '| `${_mdEscape(action)}` | $attempts | $executed | $blocked |',
      );
    }
  }

  if (counterexampleMap.isNotEmpty) {
    final prop = counterexampleMap['propertyName'] ?? '';
    final reason = counterexampleMap['reason'] ?? '';
    final orig = counterexampleMap['originalStepCount'] ?? '';
    final shrunk =
        counterexampleMap['shrunkStepCount'] ??
        (counterexampleMap['minimalSteps'] as List?)?.length ??
        '';
    buf
      ..writeln()
      ..writeln('## Counterexample')
      ..writeln()
      ..writeln('- **Property**: `$prop` ($reason)')
      ..writeln('- **Steps**: `$orig` -> `$shrunk`')
      ..writeln()
      ..writeln('See `counterexample.json` for the replayable record.');

    if (filmstripFrames.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('### Shrunk Counterexample Filmstrip')
        ..writeln()
        ..writeln('| Step | Action | State | Violation | Screenshot |')
        ..writeln('|---:|---|---|---|---|');
      for (final frame in filmstripFrames) {
        final idx = (frame['stepIndex'] as num?)?.toInt() ?? 0;
        final label = _mdEscape('${frame['label'] ?? ''}');
        final state = _mdEscape('${frame['stateKey'] ?? ''}');
        final isViol = (frame['isViolation'] as bool?) ?? false;
        final relPath = filmstripFiles[idx] ?? (frame['file'] as String?);
        final imgCell = relPath != null ? '![step $idx]($relPath)' : '';
        buf.writeln(
          '| $idx | `$label` | `$state` | ${isViol ? 'YES' : ''} | $imgCell |',
        );
      }
    }
  }

  if (stateGraphMap.isNotEmpty) {
    final states = _asStringList(stateGraphMap['states']);
    final traces = _asMap(stateGraphMap['shortestTraces']);
    buf
      ..writeln()
      ..writeln('## Discovered UI States (${states.length})');

    if (states.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('| State | Shortest Trace | Screenshot |')
        ..writeln('|---|---|---|');
      for (final state in states) {
        final trace = _asStringList(traces[state]);
        final traceText = trace.isEmpty ? '<Init>' : trace.join(' -> ');
        final relPath = stateScreenshotFiles[state];
        final imgCell = relPath != null
            ? '![${_mdEscape(state)}]($relPath)'
            : '';
        buf.writeln(
          '| `${_mdEscape(state)}` | `${_mdEscape(traceText)}` | $imgCell |',
        );
      }
    }

    if (stateGraphMermaid != null && stateGraphMermaid.trim().isNotEmpty) {
      buf
        ..writeln()
        ..writeln('### State Graph')
        ..writeln()
        ..writeln('```mermaid')
        ..write(stateGraphMermaid.trimRight())
        ..writeln()
        ..writeln('```');
    }
  }

  return buf.toString().trimRight();
}

String _mdEscape(String raw) =>
    raw.replaceAll('|', '\\|').replaceAll('\n', ' ');

Map<String, Object?> _asMap(Object? value) =>
    value is Map ? value.cast<String, Object?>() : const <String, Object?>{};

List<Map<String, Object?>> _asMapList(Object? value) {
  if (value is! List) return const <Map<String, Object?>>[];
  return [
    for (final item in value)
      if (item is Map) item.cast<String, Object?>(),
  ];
}

List<String> _asStringList(Object? value) {
  if (value is! List) return const <String>[];
  return [for (final item in value) '$item'];
}
