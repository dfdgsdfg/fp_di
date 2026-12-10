import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ObjectCreated;
import 'package:temporal_prop/temporal_prop.dart';

import 'observed_state_graph.dart';
import 'temporal_allocation_tracker.dart';

/// Execution context passed to [WidgetPbtAction.guided] actions, providing
/// seeded randomness, [AsyncFuzzController] access, and distribution
/// observability (`classify` and `tag`).
final class WidgetPbtContext {
  /// Seeded random generator for the current step.
  final Random rng;

  /// Controller for scheduling and completing fake async operations.
  final AsyncFuzzController fuzz;
  final void Function(String label) _onClassify;
  final void Function(String category, String value) _onTag;

  /// Creates a [WidgetPbtContext].
  const WidgetPbtContext({
    required this.rng,
    required this.fuzz,
    required void Function(String label) onClassify,
    required void Function(String category, String value) onTag,
  }) : _onClassify = onClassify,
       _onTag = onTag;

  /// Records a QuickCheck/Ephyra-style classification hit.
  void classify(String label) => _onClassify(label);

  /// Records a categorical distribution observation.
  void tag(String category, String value) => _onTag(category, value);
}

/// A fuzzable UI or lifecycle action executed against harness [H] inside
/// [widgetPropertyTest] or [runWidgetPropertyTest].
final class WidgetPbtAction<H> {
  /// Unique action name reported in traces and shrunk counterexamples.
  final String name;

  /// Relative selection weight when multiple actions are enabled.
  final int weight;

  /// Optional precondition determining whether this action can execute on [H].
  final bool Function(H harness)? guard;

  final FutureOr<void> Function(H harness, WidgetPbtContext ctx) _runGuided;

  /// Creates a [WidgetPbtAction].
  WidgetPbtAction({
    required this.name,
    required FutureOr<void> Function(
      H harness,
      Random rng,
      AsyncFuzzController fuzz,
    )
    run,
    this.weight = 1,
    this.guard,
  }) : assert(weight > 0, 'weight must be positive'),
       _runGuided = ((h, ctx) => run(h, ctx.rng, ctx.fuzz));

  /// Action receiving a full [WidgetPbtContext] with `classify` and `tag`.
  const WidgetPbtAction.guided({
    required this.name,
    required FutureOr<void> Function(H harness, WidgetPbtContext ctx) run,
    this.weight = 1,
    this.guard,
  }) : assert(weight > 0, 'weight must be positive'),
       _runGuided = run;

  /// Synchronous convenience constructor for [WidgetPbtAction].
  factory WidgetPbtAction.sync(
    String name,
    void Function(H harness) run, {
    int weight = 1,
    bool Function(H harness)? guard,
  }) => WidgetPbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (harness, _) => run(harness),
  );

  /// Returns whether this action's [guard] permits execution on [harness].
  bool isEnabled(H harness) => guard?.call(harness) ?? true;

  /// Executes this action against [harness] with [ctx].
  FutureOr<void> execute(H harness, WidgetPbtContext ctx) =>
      _runGuided(harness, ctx);
}

/// Summary report returned when [widgetPropertyTest] completes without finding
/// a temporal violation.
final class WidgetPropertyTestReport {
  /// Master seed used for the widget property run.
  final int seed;

  /// Total number of trials completed.
  final int runsCompleted;

  /// Total steps executed across all trials.
  final int totalSteps;

  /// Aggregated temporal property coverage across all trials.
  final Map<String, TemporalPropertyCoverage> coverage;

  /// Per-action execution statistics collected across all trials.
  final Map<String, PbtActionStats> actionStats;

  /// Counts of classification labels recorded via `ctx.classify(...)`.
  final Map<String, int> classifications;

  /// Categorical histograms recorded via `ctx.tag(...)`.
  final Map<String, Map<String, int>> tags;

  /// Optional graph of discovered abstract UI states and PNG screenshots.
  final ObservedStateGraph? stateGraph;

  /// Creates a [WidgetPropertyTestReport].
  const WidgetPropertyTestReport({
    required this.seed,
    required this.runsCompleted,
    required this.totalSteps,
    required this.coverage,
    required this.actionStats,
    this.classifications = const {},
    this.tags = const {},
    this.stateGraph,
  });

  /// Properties whose trigger / antecedent never became true across all runs.
  List<String> get vacuousProperties => List<String>.unmodifiable([
    for (final cov in coverage.values)
      if (!cov.wasTriggered) cov.propertyName,
  ]);

  /// Serializes this report in `TemporalPbtDiff`-compatible JSON format.
  Map<String, Object?> toJson({String? generatorName}) => <String, Object?>{
    'generatorName': ?generatorName,
    'status': 'passed',
    'seed': seed,
    'runsCompleted': runsCompleted,
    'totalSteps': totalSteps,
    'vacuousProperties': vacuousProperties,
    'temporalCoverage': <String, Object?>{
      for (final entry in coverage.entries)
        entry.key: <String, Object?>{
          'kind': entry.value.propertyKind,
          'evaluations': entry.value.evaluations,
          'triggers': entry.value.triggers,
          'resolutions': entry.value.resolutions,
          'violations': entry.value.violations,
          'vacuous': !entry.value.wasTriggered,
        },
    },
    'actionStats': <String, Object?>{
      for (final entry in actionStats.entries) entry.key: entry.value.toJson(),
    },
    'classifications': classifications,
    'tags': tags,
    if (stateGraph != null) 'observedStateGraph': stateGraph!.toJson(),
  };

  /// Formats [toJson] as indented JSON.
  String toJsonString({String? generatorName}) => const JsonEncoder.withIndent(
    '  ',
  ).convert(toJson(generatorName: generatorName));

  /// Formats a human-readable summary of coverage, action stats, and states.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln(
        '[WidgetPBT] PASSED: $runsCompleted runs, $totalSteps total steps '
        '(seed=$seed)',
      );
    if (stateGraph != null) {
      buf.writeln(
        '  Observed UI States: ${stateGraph!.states.length}, '
        'Transitions: ${stateGraph!.transitions.length}',
      );
    }
    if (coverage.isNotEmpty) {
      buf.writeln('  Property Coverage:');
      for (final cov in coverage.values) {
        final vac = cov.wasTriggered ? '' : ' [VACUOUS]';
        buf.writeln('    - $cov$vac');
      }
    }
    if (actionStats.isNotEmpty) {
      buf.writeln('  Action Stats:');
      for (final stat in actionStats.values) {
        buf.writeln('    - $stat');
      }
    }
    if (classifications.isNotEmpty) {
      buf.writeln('  Classifications: $classifications');
    }
    if (tags.isNotEmpty) {
      buf.writeln('  Tags: $tags');
    }
    return buf.toString();
  }
}

/// Thrown when [widgetPropertyTest] finds and shrinks a [TemporalViolation].
final class WidgetPropertyFailure extends AssertionError {
  /// Master seed of the failing run.
  final int seed;

  /// Zero-based index of the trial that first uncovered the violation.
  final int runIndex;

  /// Number of steps in the original failing sequence before shrinking.
  final int originalStepCount;

  /// Minimized sequence of step descriptions after shrinking.
  final List<String> minimalSteps;

  /// Temporal violation preserved by the shrunk sequence.
  final TemporalViolation violation;

  /// Optional filmstrip frames captured along the shrunk failing sequence.
  final List<ObservedFilmstripFrame> filmstrip;

  /// Partial UI state graph discovered before failure, if enabled.
  final ObservedStateGraph? stateGraph;

  /// Partial report accumulated up to failure.
  final WidgetPropertyTestReport? report;

  /// Creates a [WidgetPropertyFailure].
  WidgetPropertyFailure({
    required this.seed,
    required this.runIndex,
    required this.originalStepCount,
    required List<String> minimalSteps,
    required this.violation,
    List<ObservedFilmstripFrame> filmstrip = const [],
    this.stateGraph,
    this.report,
  }) : minimalSteps = List<String>.unmodifiable(minimalSteps),
       filmstrip = List<ObservedFilmstripFrame>.unmodifiable(filmstrip),
       super(
         _formatFailureMessage(
           seed,
           runIndex,
           originalStepCount,
           minimalSteps,
           violation,
         ),
       );

  /// Serializes this shrunk counterexample for corpus archiving or replay.
  Map<String, Object?> toCounterexampleJson({
    String generatorName = 'WidgetPBT',
  }) => <String, Object?>{
    'generatorName': generatorName,
    'seed': seed,
    'runIndex': runIndex,
    'originalStepCount': originalStepCount,
    'monitorName': violation.monitorName,
    'propertyName': violation.propertyName,
    'propertyKind': violation.propertyKind,
    'reason': violation.reason,
    'minimalSteps': minimalSteps,
    if (filmstrip.isNotEmpty)
      'filmstrip': [for (final f in filmstrip) f.toJson()],
  };

  static String _formatFailureMessage(
    int seed,
    int runIndex,
    int originalStepCount,
    List<String> minimalSteps,
    TemporalViolation violation,
  ) {
    final steps = [
      for (var i = 0; i < minimalSteps.length; i++)
        '    ${i + 1}. ${minimalSteps[i]}',
    ].join('\n');
    return '[WidgetPropertyFailure] seed=$seed, run=#$runIndex '
        '(shrunk $originalStepCount steps -> ${minimalSteps.length} steps)\n'
        '  Minimal Action Sequence:\n$steps\n\n$violation';
  }
}

/// Structured non-throwing outcome returned by [runWidgetPropertyTest] for
/// `temporal_hunt --flutter` CLI integration and `TemporalPbtDiff`.
final class WidgetPropertyRunResult {
  /// Delimiter marking start of JSON output in `flutter test` stdout.
  static const String huntJsonBeginMarker = 'TEMPORAL_HUNT_JSON_BEGIN';

  /// Delimiter marking end of JSON output in `flutter test` stdout.
  static const String huntJsonEndMarker = 'TEMPORAL_HUNT_JSON_END';

  /// Display name of this widget property suite.
  final String name;

  /// Whether all trials passed without temporal violations or vacuity failures.
  final bool passed;

  /// Passing report when [passed] is `true`.
  final WidgetPropertyTestReport? report;

  /// Shrunk violation details when a temporal rule failed.
  final WidgetPropertyFailure? failure;

  /// Vacuity details when required properties never triggered.
  final TemporalVacuityFailure? vacuityFailure;

  /// Output directory where the standard artifact bundle was written, if any.
  final String? artifactDir;

  /// Relative PNG paths per observed state written inside [artifactDir].
  final Map<String, String> screenshotFiles;

  /// Relative PNG paths per counterexample step written inside [artifactDir].
  final Map<int, String> filmstripFiles;

  /// Creates a [WidgetPropertyRunResult].
  const WidgetPropertyRunResult({
    required this.name,
    required this.passed,
    this.report,
    this.failure,
    this.vacuityFailure,
    this.artifactDir,
    this.screenshotFiles = const {},
    this.filmstripFiles = const {},
  });

  /// Returns a copy of this result with recorded artifact paths.
  WidgetPropertyRunResult withArtifactPaths({
    required String artifactDir,
    required Map<String, String> screenshotFiles,
    required Map<int, String> filmstripFiles,
  }) => WidgetPropertyRunResult(
    name: name,
    passed: passed,
    report: report,
    failure: failure,
    vacuityFailure: vacuityFailure,
    artifactDir: artifactDir,
    screenshotFiles: screenshotFiles,
    filmstripFiles: filmstripFiles,
  );

  /// Serializes this result to `TemporalPbtDiff`-compatible JSON.
  Map<String, Object?> toJson() {
    Map<String, Object?> withAttachedFiles(Map<String, Object?> raw) {
      final out = Map<String, Object?>.of(raw);
      final graphKey = out.containsKey('observedStateGraph')
          ? 'observedStateGraph'
          : 'stateGraph';
      if (screenshotFiles.isNotEmpty && out[graphKey] is Map) {
        final sg = Map<String, Object?>.of(
          (out[graphKey]! as Map).cast<String, Object?>(),
        );
        sg['screenshotFiles'] = screenshotFiles;
        out[graphKey] = sg;
      }
      if (filmstripFiles.isNotEmpty && out['counterexample'] is Map) {
        final ce = Map<String, Object?>.of(
          (out['counterexample']! as Map).cast<String, Object?>(),
        );
        if (ce['filmstrip'] is List) {
          final frames = <Map<String, Object?>>[];
          for (final item in ce['filmstrip']! as List) {
            if (item is Map) {
              final frame = Map<String, Object?>.of(
                item.cast<String, Object?>(),
              );
              final idx = (frame['stepIndex'] as num?)?.toInt();
              final path = idx != null ? filmstripFiles[idx] : null;
              if (path != null) frame['file'] = path;
              frames.add(frame);
            }
          }
          ce['filmstrip'] = frames;
        }
        out['counterexample'] = ce;
      }
      if (artifactDir != null) {
        out['artifactDir'] = artifactDir;
      }
      return out;
    }

    if (report != null) {
      return withAttachedFiles(report!.toJson(generatorName: name));
    }
    if (vacuityFailure != null) {
      final vacReport = WidgetPropertyTestReport(
        seed: vacuityFailure!.seed,
        runsCompleted: 0,
        totalSteps: 0,
        coverage: vacuityFailure!.coverage,
        actionStats: const {},
      );
      return withAttachedFiles(<String, Object?>{
        ...vacReport.toJson(generatorName: name),
        'status': 'vacuous',
        'vacuityFailure': <String, Object?>{
          'seed': vacuityFailure!.seed,
          'untriggeredProperties': vacuityFailure!.untriggeredProperties,
        },
      });
    }
    final fail = failure!;
    final base =
        fail.report?.toJson(generatorName: name) ??
        <String, Object?>{'generatorName': name, 'seed': fail.seed};
    return withAttachedFiles(<String, Object?>{
      ...base,
      'status': 'violation',
      'counterexample': fail.toCounterexampleJson(generatorName: name),
    });
  }

  /// Builds a standard [TemporalArtifactBundle] (`manifest.json`,
  /// `report.json`, `report.md`, `properties.csv`, optional `transitions.csv`,
  /// `counterexample.json`, and `screenshots/*.png`).
  TemporalArtifactBundle toArtifactBundle({
    DateTime? startedAt,
    DateTime? completedAt,
    Map<String, Object?>? provenance,
    Map<String, String> sourceHashes = const {},
  }) {
    final graph = report?.stateGraph ?? failure?.stateGraph;
    final filmstrip = failure?.filmstrip ?? const <ObservedFilmstripFrame>[];
    return TemporalArtifactBundle.fromReportJson(
      toJson(),
      name: name,
      startedAt: startedAt,
      completedAt: completedAt,
      provenance: provenance ?? collectDefaultTemporalProvenance(),
      sourceHashes: sourceHashes,
      stateGraphMermaid: graph?.toMermaid(),
      stateScreenshots: graph?.stateScreenshots ?? const {},
      existingScreenshotPaths: screenshotFiles,
      filmstripFrames: [for (final f in filmstrip) f.toJson()],
      filmstripPngs: {
        for (final f in filmstrip)
          if (f.pngBytes != null) f.stepIndex: f.pngBytes!,
      },
      existingFilmstripPaths: filmstripFiles,
    );
  }

  /// Formats [toJson] as indented JSON.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats JSON wrapped with [huntJsonBeginMarker] and [huntJsonEndMarker]
  /// so `temporal_hunt --flutter` extracts it cleanly from `flutter test` logs.
  String formatHuntOutput() =>
      '$huntJsonBeginMarker\n${toJsonString()}\n$huntJsonEndMarker';
}

/// Non-throwing wrapper over [widgetPropertyTest] returning a
/// [WidgetPropertyRunResult] ready for `temporal_hunt --flutter` and
/// `TemporalPbtDiff`.
///
/// When [artifactDir] (or the `TEMPORAL_HUNT_OUT_DIR` environment variable set
/// by `temporal_hunt --flutter`) is present, writes the standard artifact
/// bundle (`manifest.json`, `report.json`, `report.md`, `properties.csv`,
/// `transitions.csv`, `counterexample.json`, and `screenshots/*.png`).
Future<WidgetPropertyRunResult> runWidgetPropertyTest<H>({
  required String name,
  required Future<H> Function(Random rng, AsyncFuzzController fuzz) setup,
  required Future<void> Function([Duration? duration]) pump,
  required List<WidgetPbtAction<H>> actions,
  Future<void> Function(H harness)? teardown,
  String Function(H harness)? observeState,
  FutureOr<void> Function(String stateKey, List<String> trace, H harness)?
  onNewState,
  Future<Uint8List?> Function(H harness)? captureFrame,
  List<List<String>> initialPrefixes = const [],
  bool visitAllPrefixes = true,
  List<Duration> pumpDurations = const [
    Duration.zero,
    Duration(milliseconds: 50),
    Duration(milliseconds: 150),
  ],
  double pumpProbability = 0.35,
  double asyncErrorProbability = 0.0,
  int runs = 25,
  int maxSteps = 15,
  int? seed,
  bool shrink = true,
  bool drainBeforeCheck = true,
  bool checkQuiescence = true,
  List<String> requireTriggered = const [],
  bool trackDisposedObjects = false,
  bool Function(ObjectCreated event)? allocationFilter,
  bool throwOnFailure = false,
  String? artifactDir,
  Map<String, String> sourceHashes = const {},
}) async {
  final startedAt = DateTime.now().toUtc();
  if (artifactDir != null) {
    await writeTemporalArtifactManifest(
      TemporalArtifactManifest.running(
        name: name,
        startedAt: startedAt,
        provenance: collectDefaultTemporalProvenance(),
        sourceHashes: sourceHashes,
      ),
      directoryPath: artifactDir,
    );
  }
  WidgetPropertyRunResult result;
  Object? caughtError;
  StackTrace? caughtStack;

  try {
    final report = await widgetPropertyTest<H>(
      setup: setup,
      pump: pump,
      actions: actions,
      teardown: teardown,
      observeState: observeState,
      onNewState: onNewState,
      captureFrame: captureFrame,
      initialPrefixes: initialPrefixes,
      visitAllPrefixes: visitAllPrefixes,
      pumpDurations: pumpDurations,
      pumpProbability: pumpProbability,
      asyncErrorProbability: asyncErrorProbability,
      runs: runs,
      maxSteps: maxSteps,
      seed: seed,
      shrink: shrink,
      drainBeforeCheck: drainBeforeCheck,
      checkQuiescence: checkQuiescence,
      requireTriggered: requireTriggered,
      trackDisposedObjects: trackDisposedObjects,
      allocationFilter: allocationFilter,
    );
    result = WidgetPropertyRunResult(name: name, passed: true, report: report);
  } on WidgetPropertyFailure catch (failure, st) {
    result = WidgetPropertyRunResult(
      name: name,
      passed: false,
      failure: failure,
    );
    if (throwOnFailure) {
      caughtError = failure;
      caughtStack = st;
    }
  } on TemporalVacuityFailure catch (vacuity, st) {
    result = WidgetPropertyRunResult(
      name: name,
      passed: false,
      vacuityFailure: vacuity,
    );
    if (throwOnFailure) {
      caughtError = vacuity;
      caughtStack = st;
    }
  } on Object catch (error) {
    if (artifactDir != null) {
      await writeTemporalArtifactManifest(
        TemporalArtifactManifest(
          name: name,
          status: 'failed',
          startedAt: startedAt,
          completedAt: DateTime.now().toUtc(),
          provenance: <String, Object?>{
            ...collectDefaultTemporalProvenance(),
            'error': '$error',
          },
          sourceHashes: sourceHashes,
          files: const <String>['manifest.json'],
        ),
        directoryPath: artifactDir,
      );
    }
    rethrow;
  }

  final effectiveDir = artifactDir ?? readTemporalArtifactDirEnv();
  if (effectiveDir != null) {
    final bundle = result.toArtifactBundle(
      startedAt: startedAt,
      sourceHashes: sourceHashes,
    );
    final writtenDir = await writeTemporalArtifactBundle(
      bundle,
      directoryPath: effectiveDir,
    );
    result = result.withArtifactPaths(
      artifactDir: writtenDir,
      screenshotFiles: bundle.stateScreenshotFiles,
      filmstripFiles: bundle.filmstripFiles,
    );
  }

  if (caughtError != null) {
    Error.throwWithStackTrace(caughtError, caughtStack!);
  }
  return result;
}

sealed class _WidgetStep {
  String get description;
}

final class _WidgetActionStep implements _WidgetStep {
  final int actionIndex;
  final int stepSeed;
  @override
  final String description;

  const _WidgetActionStep({
    required this.actionIndex,
    required this.stepSeed,
    required this.description,
  });
}

final class _WidgetPumpStep implements _WidgetStep {
  final Duration duration;
  @override
  String get description => duration == Duration.zero
      ? 'pump()'
      : 'pump(${duration.inMilliseconds}ms)';

  const _WidgetPumpStep(this.duration);
}

final class _WidgetCompleteAsyncStep implements _WidgetStep {
  final int pendingIndex;
  final bool asError;
  @override
  String get description =>
      'completeAsync(idx=$pendingIndex${asError ? ', asError' : ''})';

  const _WidgetCompleteAsyncStep({
    required this.pendingIndex,
    required this.asError,
  });
}

final class _StateGraphCollector {
  final List<String> states = <String>[];
  final Set<String> _seenStates = <String>{};
  final Map<String, List<String>> shortestTraces = <String, List<String>>{};
  final Map<String, Uint8List> screenshots = <String, Uint8List>{};
  final Map<({String from, String action, String to}), int> _edgeCounts =
      <({String from, String action, String to}), int>{};
  final List<({String from, String action, String to})> _edgeOrder =
      <({String from, String action, String to})>[];

  Future<void> recordInitial<H>(
    H harness, {
    required String Function(H harness) observeState,
    FutureOr<void> Function(String stateKey, List<String> trace, H harness)?
    onNewState,
    Future<Uint8List?> Function(H harness)? captureFrame,
  }) async {
    final key = observeState(harness);
    if (_seenStates.add(key)) {
      states.add(key);
      shortestTraces[key] = const <String>[];
      if (onNewState != null) {
        await onNewState(key, const <String>[], harness);
      }
      if (captureFrame != null) {
        final png = await captureFrame(harness);
        if (png != null) screenshots[key] = png;
      }
    }
  }

  Future<String> recordStep<H>(
    H harness, {
    required String fromState,
    required String actionLabel,
    required List<String> currentTrace,
    required String Function(H harness) observeState,
    FutureOr<void> Function(String stateKey, List<String> trace, H harness)?
    onNewState,
    Future<Uint8List?> Function(H harness)? captureFrame,
  }) async {
    final toState = observeState(harness);
    final edgeKey = (from: fromState, action: actionLabel, to: toState);
    if (!_edgeCounts.containsKey(edgeKey)) {
      _edgeOrder.add(edgeKey);
    }
    _edgeCounts[edgeKey] = (_edgeCounts[edgeKey] ?? 0) + 1;

    final existing = shortestTraces[toState];
    if (existing == null || currentTrace.length < existing.length) {
      shortestTraces[toState] = List<String>.of(currentTrace);
    }
    if (_seenStates.add(toState)) {
      states.add(toState);
      if (onNewState != null) {
        await onNewState(
          toState,
          List<String>.unmodifiable(currentTrace),
          harness,
        );
      }
      if (captureFrame != null) {
        final png = await captureFrame(harness);
        if (png != null) screenshots[toState] = png;
      }
    }
    return toState;
  }

  ObservedStateGraph build() => ObservedStateGraph(
    states: states,
    transitions: [
      for (final edge in _edgeOrder)
        ObservedStateTransition(
          from: edge.from,
          action: edge.action,
          to: edge.to,
          count: _edgeCounts[edge]!,
        ),
    ],
    shortestTraces: shortestTraces,
    stateScreenshots: screenshots,
  );
}

/// Runs a stateful property-based test against a live Flutter `WidgetTester`
/// tree whose hosts are monitored via `TemporalWidgetObserver`,
/// `TemporalNavigatorObserver`, `TemporalAsyncZone`, and `TemporalSpec`.
///
/// Interleaves UI/harness [actions], fractional frame [pump] advances
/// (`pumpDurations`), and pending [AsyncFuzzController] completions inside
/// `FakeAsync`, shrinking any reproduced [TemporalViolation] via DDMin +
/// single-step elimination.
///
/// Optional [observeState], [onNewState], [captureFrame], and [initialPrefixes]
/// (such as BFS prefixes from `ModelChecker.extractShortestPrefixes`) enable
/// exhaustive UI state-space traversal, Mermaid state map generation, and PNG
/// screenshot capture on discovered states and shrunk counterexamples. When
/// [artifactDir] is provided, writes the standard artifact bundle
/// (`manifest.json`, `report.json`, `report.md`, `properties.csv`,
/// `transitions.csv`, `counterexample.json`, and `screenshots/*.png`).
Future<WidgetPropertyTestReport> widgetPropertyTest<H>({
  required Future<H> Function(Random rng, AsyncFuzzController fuzz) setup,
  required Future<void> Function([Duration? duration]) pump,
  required List<WidgetPbtAction<H>> actions,
  Future<void> Function(H harness)? teardown,
  String Function(H harness)? observeState,
  FutureOr<void> Function(String stateKey, List<String> trace, H harness)?
  onNewState,
  Future<Uint8List?> Function(H harness)? captureFrame,
  List<List<String>> initialPrefixes = const [],
  bool visitAllPrefixes = true,
  List<Duration> pumpDurations = const [
    Duration.zero,
    Duration(milliseconds: 50),
    Duration(milliseconds: 150),
  ],
  double pumpProbability = 0.35,
  double asyncErrorProbability = 0.0,
  int runs = 25,
  int maxSteps = 15,
  int? seed,
  bool shrink = true,
  bool drainBeforeCheck = true,
  bool checkQuiescence = true,
  List<String> requireTriggered = const [],
  bool trackDisposedObjects = false,
  bool Function(ObjectCreated event)? allocationFilter,
  String? artifactDir,
  String artifactName = 'WidgetPBT',
  Map<String, String> sourceHashes = const {},
}) async {
  if (artifactDir != null) {
    final result = await runWidgetPropertyTest<H>(
      name: artifactName,
      setup: setup,
      pump: pump,
      actions: actions,
      teardown: teardown,
      observeState: observeState,
      onNewState: onNewState,
      captureFrame: captureFrame,
      initialPrefixes: initialPrefixes,
      visitAllPrefixes: visitAllPrefixes,
      pumpDurations: pumpDurations,
      pumpProbability: pumpProbability,
      asyncErrorProbability: asyncErrorProbability,
      runs: runs,
      maxSteps: maxSteps,
      seed: seed,
      shrink: shrink,
      drainBeforeCheck: drainBeforeCheck,
      checkQuiescence: checkQuiescence,
      requireTriggered: requireTriggered,
      trackDisposedObjects: trackDisposedObjects,
      allocationFilter: allocationFilter,
      throwOnFailure: true,
      artifactDir: artifactDir,
      sourceHashes: sourceHashes,
    );
    return result.report!;
  }
  if (runs <= 0) throw ArgumentError.value(runs, 'runs', 'must be positive');
  if (maxSteps <= 0) {
    throw ArgumentError.value(maxSteps, 'maxSteps', 'must be positive');
  }
  if (actions.isEmpty) {
    throw ArgumentError.value(actions, 'actions', 'must not be empty');
  }
  if (pumpDurations.isEmpty) {
    throw ArgumentError.value(
      pumpDurations,
      'pumpDurations',
      'must not be empty',
    );
  }

  final actionIndexByName = <String, int>{
    for (var i = 0; i < actions.length; i++) actions[i].name: i,
  };
  final resolvedPrefixes = <List<int>>[];
  for (final prefix in initialPrefixes) {
    final indices = <int>[];
    for (final name in prefix) {
      final idx = actionIndexByName[name];
      if (idx == null) {
        throw ArgumentError.value(
          name,
          'initialPrefixes',
          'Unknown action name "$name" in initialPrefixes',
        );
      }
      indices.add(idx);
    }
    resolvedPrefixes.add(indices);
  }

  final effectiveRuns = visitAllPrefixes && resolvedPrefixes.length > runs
      ? resolvedPrefixes.length
      : runs;
  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final masterRng = Random(effectiveSeed);
  final aggregatedCoverage = <String, TemporalPropertyCoverage>{};
  final requiredCoverage = <({String monitor, String property}), bool>{};
  final actionStats = <String, PbtActionStats>{
    for (final a in actions) a.name: PbtActionStats(actionName: a.name),
  };
  final classifications = <String, int>{};
  final tags = <String, Map<String, int>>{};
  final graphCollector = observeState != null ? _StateGraphCollector() : null;
  var totalSteps = 0;

  WidgetPbtContext makeContext(int stepSeed, AsyncFuzzController fuzz) =>
      WidgetPbtContext(
        rng: Random(stepSeed),
        fuzz: fuzz,
        onClassify: (label) =>
            classifications[label] = (classifications[label] ?? 0) + 1,
        onTag: (category, value) {
          final bucket = tags.putIfAbsent(category, () => <String, int>{});
          bucket[value] = (bucket[value] ?? 0) + 1;
        },
      );

  Future<
    ({
      List<_WidgetStep> steps,
      TemporalViolation? violation,
      List<ObservedFilmstripFrame> filmstrip,
    })
  >
  runTrial({
    required int createSeed,
    Random? stepRng,
    List<int>? seedPrefix,
    List<_WidgetStep>? replay,
    bool captureFilmstrip = false,
  }) async {
    final recorded = <_WidgetStep>[];
    final filmstrip = <ObservedFilmstripFrame>[];
    final allocationTracker = trackDisposedObjects
        ? (TemporalAllocationTracker(filter: allocationFilter)..start())
        : null;
    TemporalViolation? leakViolation;
    final trial = await TemporalTestZone.runManaged<TemporalViolation?>(
      () async {
        final fuzz = AsyncFuzzController(flush: () => pump(Duration.zero));
        H? harness;
        var initialized = false;
        try {
          harness = await setup(Random(createSeed), fuzz);
          initialized = true;
          await pump(Duration.zero);

          final traceLabels = <String>[];
          String? currentState;
          if (graphCollector != null && replay == null) {
            await graphCollector.recordInitial<H>(
              harness as H,
              observeState: observeState!,
              onNewState: onNewState,
              captureFrame: captureFrame,
            );
            currentState = observeState(harness);
          }
          if (captureFilmstrip && captureFrame != null) {
            filmstrip.add(
              ObservedFilmstripFrame(
                stepIndex: 0,
                label: '<Init>',
                stateKey: observeState?.call(harness as H),
                pngBytes: await captureFrame(harness as H),
                isViolation: TemporalTestZone.current!.violations.isNotEmpty,
              ),
            );
          }

          Future<void> runAndObserve(_WidgetStep step) async {
            recorded.add(step);
            traceLabels.add(step.description);
            allocationTracker?.markStep(recorded.length, step.description);
            await _executeStep(
              step: step,
              harness: harness as H,
              actions: actions,
              actionStats: actionStats,
              fuzz: fuzz,
              pump: pump,
              isReplay: replay != null,
              makeContext: (s) => makeContext(s, fuzz),
            );
            if (graphCollector != null && replay == null) {
              currentState = await graphCollector.recordStep<H>(
                harness as H,
                fromState: currentState!,
                actionLabel: step.description,
                currentTrace: traceLabels,
                observeState: observeState!,
                onNewState: onNewState,
                captureFrame: captureFrame,
              );
            }
            if (captureFilmstrip && captureFrame != null) {
              final violatedHere =
                  TemporalTestZone.current!.violations.isNotEmpty;
              filmstrip.add(
                ObservedFilmstripFrame(
                  stepIndex: filmstrip.length,
                  label: step.description,
                  stateKey: observeState?.call(harness as H),
                  pngBytes: await captureFrame(harness as H),
                  isViolation: violatedHere,
                ),
              );
            }
          }

          if (replay == null &&
              seedPrefix != null &&
              seedPrefix.isNotEmpty &&
              TemporalTestZone.current!.violations.isEmpty) {
            for (final actionIndex in seedPrefix) {
              if (TemporalTestZone.current!.violations.isNotEmpty) break;
              final action = actions[actionIndex];
              actionStats[action.name]!.attempts++;
              if (!action.isEnabled(harness as H)) {
                actionStats[action.name]!.guardBlocked++;
                break;
              }
              final step = _WidgetActionStep(
                actionIndex: actionIndex,
                stepSeed: stepRng!.nextInt(0x7fffffff),
                description: action.name,
              );
              await runAndObserve(step);
            }
          }

          final budget = replay?.length ?? (1 + stepRng!.nextInt(maxSteps));
          for (var i = 0; i < budget; i++) {
            final currentViolations = TemporalTestZone.current!.violations;
            if (currentViolations.isNotEmpty) break;

            final _WidgetStep step;
            if (replay != null) {
              step = replay[i];
            } else {
              step = _pickNextStep(
                harness: harness as H,
                actions: actions,
                actionStats: actionStats,
                fuzz: fuzz,
                rng: stepRng!,
                pumpDurations: pumpDurations,
                pumpProbability: pumpProbability,
                asyncErrorProbability: asyncErrorProbability,
              );
            }
            await runAndObserve(step);
          }

          final session = TemporalTestZone.current!;
          if (session.violations.isEmpty && drainBeforeCheck) {
            await fuzz.drainAll(stopWhen: () => session.violations.isNotEmpty);
            await pump(Duration.zero);
          }
          if (session.violations.isEmpty && checkQuiescence) {
            session.checkAllQuiescence();
          }
          return session.violations.isEmpty ? null : session.violations.first;
        } finally {
          try {
            try {
              if (initialized && teardown != null) {
                await teardown(harness as H);
                await pump(Duration.zero);
              }
            } finally {
              TemporalTestZone.current?.disposeAllMonitors();
            }
          } finally {
            leakViolation = allocationTracker?.checkNoLeaks(
              traceSteps: [for (final s in recorded) s.description],
            );
          }
        }
      },
      throwOnViolation: false,
    );

    final session = trial.session;
    if (replay == null) {
      for (final monitor in session.monitors) {
        for (final cov in monitor.coverage.values) {
          requiredCoverage.update(
            (monitor: monitor.name, property: cov.propertyName),
            (seen) => seen || cov.wasTriggered,
            ifAbsent: () => cov.wasTriggered,
          );
        }
      }
      for (final entry in session.aggregateCoverage().entries) {
        final existing = aggregatedCoverage.putIfAbsent(
          entry.key,
          () => TemporalPropertyCoverage(
            propertyName: entry.value.propertyName,
            propertyKind: entry.value.propertyKind,
          ),
        );
        existing.mergeFrom(entry.value);
      }
      if (trackDisposedObjects) {
        final cov = aggregatedCoverage.putIfAbsent(
          'NoLeakedDisposables',
          () => TemporalPropertyCoverage(
            propertyName: 'NoLeakedDisposables',
            propertyKind: 'Disposal',
          ),
        );
        cov.evaluations++;
        cov.triggers++;
        if (leakViolation == null) {
          cov.resolutions++;
        } else {
          cov.violations++;
        }
      }
    }

    final violation =
        trial.result ??
        (session.violations.isEmpty ? null : session.violations.first) ??
        leakViolation;
    return (steps: recorded, violation: violation, filmstrip: filmstrip);
  }

  WidgetPropertyTestReport buildReport(int completed) =>
      WidgetPropertyTestReport(
        seed: effectiveSeed,
        runsCompleted: completed,
        totalSteps: totalSteps,
        coverage: Map<String, TemporalPropertyCoverage>.unmodifiable(
          aggregatedCoverage,
        ),
        actionStats: Map<String, PbtActionStats>.unmodifiable(actionStats),
        classifications: Map<String, int>.unmodifiable(classifications),
        tags: Map<String, Map<String, int>>.unmodifiable({
          for (final entry in tags.entries)
            entry.key: Map<String, int>.unmodifiable(entry.value),
        }),
        stateGraph: graphCollector?.build(),
      );

  for (var runIndex = 0; runIndex < effectiveRuns; runIndex++) {
    final runRng = Random(masterRng.nextInt(0x7fffffff));
    final createSeed = runRng.nextInt(0x7fffffff);
    final List<int>? prefixForRun;
    if (resolvedPrefixes.isEmpty) {
      prefixForRun = null;
    } else if (visitAllPrefixes && runIndex < resolvedPrefixes.length) {
      prefixForRun = resolvedPrefixes[runIndex];
    } else {
      prefixForRun = resolvedPrefixes[runRng.nextInt(resolvedPrefixes.length)];
    }

    final outcome = await runTrial(
      createSeed: createSeed,
      stepRng: runRng,
      seedPrefix: prefixForRun,
    );
    totalSteps += outcome.steps.length;

    final violation = outcome.violation;
    if (violation != null) {
      var minimal = outcome.steps;
      var minimalViolation = violation;
      if (shrink && minimal.length > 1) {
        Future<bool> reproduces(List<_WidgetStep> candidate) async {
          final check = await runTrial(
            createSeed: createSeed,
            replay: candidate,
          );
          final hit = check.violation;
          if (hit == null ||
              hit.propertyName != violation.propertyName ||
              hit.monitorName != violation.monitorName) {
            return false;
          }
          minimalViolation = hit;
          return true;
        }

        minimal = await _shrinkWidgetSteps(minimal, reproduces);
      }

      var filmstrip = const <ObservedFilmstripFrame>[];
      if (captureFrame != null) {
        final traceOutcome = await runTrial(
          createSeed: createSeed,
          replay: minimal,
          captureFilmstrip: true,
        );
        filmstrip = traceOutcome.filmstrip;
      }

      throw WidgetPropertyFailure(
        seed: effectiveSeed,
        runIndex: runIndex,
        originalStepCount: outcome.steps.length,
        minimalSteps: [for (final s in minimal) s.description],
        violation: minimalViolation,
        filmstrip: filmstrip,
        stateGraph: graphCollector?.build(),
        report: buildReport(runIndex + 1),
      );
    }
  }

  final finalReport = buildReport(effectiveRuns);
  _checkVacuity(
    seed: effectiveSeed,
    requireTriggered: requireTriggered,
    requiredCoverage: requiredCoverage,
    aggregatedCoverage: aggregatedCoverage,
  );
  return finalReport;
}

_WidgetStep _pickNextStep<H>({
  required H harness,
  required List<WidgetPbtAction<H>> actions,
  required Map<String, PbtActionStats> actionStats,
  required AsyncFuzzController fuzz,
  required Random rng,
  required List<Duration> pumpDurations,
  required double pumpProbability,
  required double asyncErrorProbability,
}) {
  if (fuzz.hasPending && rng.nextDouble() < 0.45) {
    return _WidgetCompleteAsyncStep(
      pendingIndex: rng.nextInt(fuzz.pendingCount),
      asError: rng.nextDouble() < asyncErrorProbability,
    );
  }
  if (rng.nextDouble() < pumpProbability) {
    return _WidgetPumpStep(pumpDurations[rng.nextInt(pumpDurations.length)]);
  }

  final enabled = <int>[];
  var totalWeight = 0;
  for (var j = 0; j < actions.length; j++) {
    final action = actions[j];
    actionStats[action.name]!.attempts++;
    if (action.isEnabled(harness)) {
      enabled.add(j);
      totalWeight += action.weight;
    } else {
      actionStats[action.name]!.guardBlocked++;
    }
  }

  if (enabled.isEmpty) {
    if (fuzz.hasPending) {
      return _WidgetCompleteAsyncStep(
        pendingIndex: 0,
        asError: rng.nextDouble() < asyncErrorProbability,
      );
    }
    return _WidgetPumpStep(pumpDurations[rng.nextInt(pumpDurations.length)]);
  }

  var roll = rng.nextInt(totalWeight);
  var picked = enabled.last;
  for (final idx in enabled) {
    roll -= actions[idx].weight;
    if (roll < 0) {
      picked = idx;
      break;
    }
  }
  return _WidgetActionStep(
    actionIndex: picked,
    stepSeed: rng.nextInt(0x7fffffff),
    description: actions[picked].name,
  );
}

Future<void> _executeStep<H>({
  required _WidgetStep step,
  required H harness,
  required List<WidgetPbtAction<H>> actions,
  required Map<String, PbtActionStats> actionStats,
  required AsyncFuzzController fuzz,
  required Future<void> Function([Duration? duration]) pump,
  required bool isReplay,
  required WidgetPbtContext Function(int stepSeed) makeContext,
}) async {
  switch (step) {
    case _WidgetActionStep(:final actionIndex, :final stepSeed):
      final action = actions[actionIndex];
      if (!action.isEnabled(harness)) return;
      if (!isReplay) {
        actionStats[action.name]!.executed++;
      }
      await action.execute(harness, makeContext(stepSeed));
    case _WidgetPumpStep(:final duration):
      await pump(duration);
    case _WidgetCompleteAsyncStep(:final pendingIndex, :final asError):
      await fuzz.completeAt(pendingIndex, asError: asError);
  }
}

Future<List<_WidgetStep>> _shrinkWidgetSteps(
  List<_WidgetStep> initial,
  Future<bool> Function(List<_WidgetStep> candidate) reproduces,
) async {
  var current = List<_WidgetStep>.of(initial);
  var chunkSize = (current.length / 2).ceil();
  while (chunkSize >= 1 && current.length > 1) {
    var removedChunk = false;
    for (var start = 0; start < current.length; start += chunkSize) {
      final end = min(start + chunkSize, current.length);
      final candidate = <_WidgetStep>[
        ...current.sublist(0, start),
        ...current.sublist(end),
      ];
      if (candidate.isEmpty) continue;
      if (await reproduces(candidate)) {
        current = candidate;
        removedChunk = true;
        break;
      }
    }
    if (!removedChunk) {
      chunkSize = chunkSize == 1 ? 0 : (chunkSize / 2).ceil();
    }
  }

  var improved = true;
  while (improved && current.length > 1) {
    improved = false;
    for (var i = 0; i < current.length; i++) {
      final candidate = <_WidgetStep>[
        ...current.sublist(0, i),
        ...current.sublist(i + 1),
      ];
      if (await reproduces(candidate)) {
        current = candidate;
        improved = true;
        break;
      }
    }
  }
  return current;
}

void _checkVacuity({
  required int seed,
  required List<String> requireTriggered,
  required Map<({String monitor, String property}), bool> requiredCoverage,
  required Map<String, TemporalPropertyCoverage> aggregatedCoverage,
}) {
  if (requireTriggered.isEmpty) return;
  final untriggered = <String>[];
  for (final propName in requireTriggered) {
    final matches = requiredCoverage.entries.where(
      (e) =>
          e.key.property == propName ||
          '${e.key.monitor}.${e.key.property}' == propName,
    );
    if (matches.isEmpty || matches.any((e) => !e.value)) {
      untriggered.add(propName);
    }
  }
  if (untriggered.isNotEmpty) {
    throw TemporalVacuityFailure(
      seed: seed,
      untriggeredProperties: untriggered,
      coverage: aggregatedCoverage,
    );
  }
}
