import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'artifact_bundle.dart';
import 'artifact_writer.dart';
import 'async_fuzz_controller.dart';
import 'gen.dart';
import 'initial_state_spec.dart';
import 'property_runner.dart';

/// Execution context passed to [PbtAction.guided] actions, providing seeded
/// randomness, [AsyncFuzzController] access, and Ephyra-style distribution
/// observability (`classify` and `tag`).
final class PbtContext {
  /// Seeded random generator for the current step.
  final Random rng;

  /// Controller for scheduling and completing fake async operations.
  final AsyncFuzzController fuzz;
  final void Function(String label) _onClassify;
  final void Function(String category, String value) _onTag;

  /// Creates an execution context for a guided [PbtAction].
  const PbtContext({
    required this.rng,
    required this.fuzz,
    required void Function(String label) onClassify,
    required void Function(String category, String value) onTag,
  }) : _onClassify = onClassify,
       _onTag = onTag;

  /// Records a QuickCheck/Ephyra-style classification hit (e.g.
  /// `ctx.classify('purchase_while_hop')`).
  void classify(String label) => _onClassify(label);

  /// Records a categorical distribution observation (e.g.
  /// `ctx.tag('mediaActivated.idMatch', matched ? 'hit' : 'miss')`).
  void tag(String category, String value) => _onTag(category, value);
}

/// Per-action guard and execution counters collected across PBT runs to help
/// developers and coding agents spot blocked or starved actions.
final class PbtActionStats {
  /// Name of the tracked action.
  final String actionName;

  /// Number of times this action was considered for execution.
  int attempts;

  /// Number of times this action was skipped because its guard returned false.
  int guardBlocked;

  /// Number of times this action was actually executed.
  int executed;

  /// Creates action statistics for [actionName].
  PbtActionStats({
    required this.actionName,
    this.attempts = 0,
    this.guardBlocked = 0,
    this.executed = 0,
  });

  /// Ratio of [executed] to [attempts], or `0.0` when [attempts] is zero.
  double get executionRate => attempts == 0 ? 0.0 : executed / attempts;

  /// Adds counters from [other] into this instance.
  void mergeFrom(PbtActionStats other) {
    attempts += other.attempts;
    guardBlocked += other.guardBlocked;
    executed += other.executed;
  }

  /// Serializes these statistics to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'attempts': attempts,
    'guardBlocked': guardBlocked,
    'executed': executed,
    'executionRate': double.parse(executionRate.toStringAsFixed(4)),
  };

  @override
  String toString() =>
      '$actionName: executed=$executed, guardBlocked=$guardBlocked, '
      'attempts=$attempts';
}

/// First-class evolvable generator paired with an immutable `TemporalSpec`
/// oracle (Ephyra-style inductive PBT in pure Dart).
///
/// Coding agents rewrite or tune [TemporalGenerator] values while leaving the
/// target VM and its `TemporalSpec` oracle untouched.
final class TemporalGenerator<VM> {
  /// Display name of this generator.
  final String name;

  /// Factory creating a fresh target VM instance for each run.
  final VM Function(Random rng, AsyncFuzzController fuzz) create;

  /// Actions available to execute on the target VM.
  final List<PbtAction<VM>> actions;

  /// Optional teardown callback invoked after each run.
  final FutureOr<void> Function(VM vm)? dispose;

  /// Strategy for interleaving actions with pending async operations.
  final AsyncInterleavingMode interleaving;

  /// Probability of completing a pending async operation as an error.
  final double asyncErrorProbability;

  /// Default number of runs when `runs` is omitted in [runTemporalGenerator].
  final int defaultRuns;

  /// Default maximum random steps per run when `maxSteps` is omitted.
  final int defaultMaxSteps;

  /// Whether to drain pending async operations before final oracle checks.
  final bool drainBeforeCheck;

  /// Whether to verify monitor quiescence at the end of each run.
  final bool checkQuiescence;

  /// Property names that must trigger at least once across all runs.
  final List<String> requireTriggered;

  /// Optional action-index prefixes into [actions]. Each run replays one
  /// seeded prefix before its random steps (see `temporalPropertyTest`).
  final List<List<int>> initialPrefixes;

  final InitialStateSpec<VM>? _initialStateSpec;

  /// Whether this generator samples and shrinks a typed initial state before
  /// constructing each VM instance.
  bool get hasInitialState => _initialStateSpec != null;

  /// Creates a [TemporalGenerator].
  const TemporalGenerator({
    required this.name,
    required this.create,
    required this.actions,
    this.dispose,
    this.interleaving = AsyncInterleavingMode.mixed,
    this.asyncErrorProbability = 0.25,
    this.defaultRuns = 100,
    this.defaultMaxSteps = 25,
    this.drainBeforeCheck = true,
    this.checkQuiescence = true,
    this.requireTriggered = const [],
    this.initialPrefixes = const [],
  }) : _initialStateSpec = null;

  const TemporalGenerator._withSpec({
    required this.name,
    required this.create,
    required this.actions,
    required InitialStateSpec<VM>? initialStateSpec,
    this.dispose,
    this.interleaving = AsyncInterleavingMode.mixed,
    this.asyncErrorProbability = 0.25,
    this.defaultRuns = 100,
    this.defaultMaxSteps = 25,
    this.drainBeforeCheck = true,
    this.checkQuiescence = true,
    this.requireTriggered = const [],
    this.initialPrefixes = const [],
  }) : _initialStateSpec = initialStateSpec;

  /// Creates a [TemporalGenerator] that samples and jointly shrinks a typed
  /// [initialState] value before instantiating [VM] on every trial and replay.
  static TemporalGenerator<VM> withInitialState<VM, Init>({
    required String name,
    required Gen<Init> initialState,
    required VM Function(Init initial, Random rng, AsyncFuzzController fuzz)
    create,
    required List<PbtAction<VM>> actions,
    FutureOr<void> Function(VM vm)? dispose,
    int initialStateSize = 32,
    AsyncInterleavingMode interleaving = AsyncInterleavingMode.mixed,
    double asyncErrorProbability = 0.25,
    int defaultRuns = 100,
    int defaultMaxSteps = 25,
    bool drainBeforeCheck = true,
    bool checkQuiescence = true,
    List<String> requireTriggered = const [],
    List<List<int>> initialPrefixes = const [],
  }) {
    if (initialStateSize < 0) {
      throw ArgumentError.value(
        initialStateSize,
        'initialStateSize',
        'Must be non-negative',
      );
    }
    final spec = TypedInitialStateSpec<VM, Init>(
      initialState,
      create,
      initialStateSize,
    );
    return TemporalGenerator<VM>._withSpec(
      name: name,
      create: spec.createFromRng,
      actions: actions,
      initialStateSpec: spec,
      dispose: dispose,
      interleaving: interleaving,
      asyncErrorProbability: asyncErrorProbability,
      defaultRuns: defaultRuns,
      defaultMaxSteps: defaultMaxSteps,
      drainBeforeCheck: drainBeforeCheck,
      checkQuiescence: checkQuiescence,
      requireTriggered: requireTriggered,
      initialPrefixes: initialPrefixes,
    );
  }

  /// Returns a copy with the given fields replaced.
  TemporalGenerator<VM> copyWith({
    String? name,
    VM Function(Random rng, AsyncFuzzController fuzz)? create,
    List<PbtAction<VM>>? actions,
    FutureOr<void> Function(VM vm)? dispose,
    AsyncInterleavingMode? interleaving,
    double? asyncErrorProbability,
    int? defaultRuns,
    int? defaultMaxSteps,
    bool? drainBeforeCheck,
    bool? checkQuiescence,
    List<String>? requireTriggered,
    List<List<int>>? initialPrefixes,
  }) => TemporalGenerator<VM>._withSpec(
    name: name ?? this.name,
    create: create ?? this.create,
    actions: actions ?? this.actions,
    initialStateSpec: create != null ? null : _initialStateSpec,
    dispose: dispose ?? this.dispose,
    interleaving: interleaving ?? this.interleaving,
    asyncErrorProbability: asyncErrorProbability ?? this.asyncErrorProbability,
    defaultRuns: defaultRuns ?? this.defaultRuns,
    defaultMaxSteps: defaultMaxSteps ?? this.defaultMaxSteps,
    drainBeforeCheck: drainBeforeCheck ?? this.drainBeforeCheck,
    checkQuiescence: checkQuiescence ?? this.checkQuiescence,
    requireTriggered: requireTriggered ?? this.requireTriggered,
    initialPrefixes: initialPrefixes ?? this.initialPrefixes,
  );
}

/// Package-internal accessor returning the type-erased [InitialStateSpec] for
/// [generator], if configured via [TemporalGenerator.withInitialState].
InitialStateSpec<VM>? initialStateSpecOf<VM>(TemporalGenerator<VM> generator) =>
    generator._initialStateSpec;

/// JSON-serializable corpus entry capturing a deterministic, shrunk
/// counterexample that can be replayed later via [replayCounterexample].
final class TemporalCounterexampleRecord {
  /// Name of the generator that produced this counterexample.
  final String generatorName;

  /// Name of the monitor that reported the violation, if known.
  final String? monitorName;

  /// Whether pending async operations are drained before final checks.
  final bool drainBeforeCheck;

  /// Whether monitor quiescence is checked on replay.
  final bool checkQuiescence;

  /// Master seed of the failing test run.
  final int seed;

  /// Seed used to instantiate the failing VM instance.
  final int createSeed;

  /// Zero-based index of the failing run.
  final int runIndex;

  /// Name of the violated property.
  final String propertyName;

  /// Kind of the violated property.
  final String propertyKind;

  /// Human-readable violation reason.
  final String reason;

  /// Step count before DDMin shrinking.
  final int originalStepCount;

  /// Shrunk minimal step sequence to replay.
  final List<RecordedPbtStep> steps;

  /// Shrunk child path selecting the initial state when created via
  /// `TemporalGenerator.withInitialState`.
  final List<int> initialShrinkPath;

  /// Size parameter used when sampling the initial state, if present.
  final int? initialStateSize;

  /// Human-readable description of the shrunk initial state, if present.
  final String? initialStateDescription;

  /// Formatted trace lines captured at failure time.
  final List<String> formattedTrace;

  /// Creates a counterexample record.
  const TemporalCounterexampleRecord({
    required this.generatorName,
    this.monitorName,
    this.drainBeforeCheck = true,
    this.checkQuiescence = true,
    required this.seed,
    required this.createSeed,
    required this.runIndex,
    required this.propertyName,
    required this.propertyKind,
    required this.reason,
    required this.originalStepCount,
    required this.steps,
    this.initialShrinkPath = const [],
    this.initialStateSize,
    this.initialStateDescription,
    required this.formattedTrace,
  });

  /// Serializes this record to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'generatorName': generatorName,
    'monitorName': monitorName,
    'drainBeforeCheck': drainBeforeCheck,
    'checkQuiescence': checkQuiescence,
    'scheduleVersion': 2,
    'seed': seed,
    'createSeed': createSeed,
    'runIndex': runIndex,
    'propertyName': propertyName,
    'propertyKind': propertyKind,
    'reason': reason,
    'originalStepCount': originalStepCount,
    'shrunkStepCount': steps.length,
    if (initialShrinkPath.isNotEmpty || initialStateSize != null)
      'initialShrinkPath': initialShrinkPath,
    if (initialStateSize != null) 'initialStateSize': initialStateSize,
    if (initialStateDescription != null)
      'initialStateDescription': initialStateDescription,
    'steps': [for (final s in steps) s.toJson()],
    'formattedTrace': formattedTrace,
  };

  /// Returns a formatted JSON representation of this record.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Deserializes a [TemporalCounterexampleRecord] from [json].
  factory TemporalCounterexampleRecord.fromJson(Map<String, Object?> json) {
    final rawSteps = (json['steps'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final rawTrace =
        (json['formattedTrace'] as List<dynamic>? ?? const <dynamic>[])
            .cast<String>();
    final rawInitialShrinkPath =
        (json['initialShrinkPath'] as List<dynamic>? ?? const <dynamic>[])
            .cast<int>();
    return TemporalCounterexampleRecord(
      generatorName: json['generatorName'] as String,
      monitorName: json['monitorName'] as String?,
      drainBeforeCheck: json['drainBeforeCheck'] as bool? ?? true,
      checkQuiescence: json['checkQuiescence'] as bool? ?? true,
      seed: json['seed'] as int,
      createSeed: json['createSeed'] as int,
      runIndex: json['runIndex'] as int,
      propertyName: json['propertyName'] as String,
      propertyKind: json['propertyKind'] as String,
      reason: json['reason'] as String,
      originalStepCount: json['originalStepCount'] as int,
      steps: [
        for (final s in rawSteps)
          RecordedPbtStep.fromJson(s.cast<String, Object?>()),
      ],
      initialShrinkPath: List<int>.unmodifiable(rawInitialShrinkPath),
      initialStateSize: json['initialStateSize'] as int?,
      initialStateDescription: json['initialStateDescription'] as String?,
      formattedTrace: rawTrace,
    );
  }

  /// Parses a [TemporalCounterexampleRecord] from a JSON [source] string.
  factory TemporalCounterexampleRecord.fromJsonString(String source) =>
      TemporalCounterexampleRecord.fromJson(
        (jsonDecode(source) as Map<String, dynamic>).cast<String, Object?>(),
      );
}

/// Structured outcome of executing a [TemporalGenerator] in non-throwing or
/// CLI-friendly observability mode.
final class TemporalGeneratorRunResult {
  /// Name of the executed generator.
  final String generatorName;

  /// Whether all properties passed without violation or vacuity failure.
  final bool passed;

  /// Summary report when [passed] is `true`.
  final TemporalPropertyTestReport? report;

  /// Property failure details when a property failed.
  final TemporalPropertyFailure? failure;

  /// Vacuity failure details when a required property never triggered.
  final TemporalVacuityFailure? vacuityFailure;

  /// Serializable counterexample record when [failure] is present.
  final TemporalCounterexampleRecord? counterexample;

  /// Creates a generator run result.
  const TemporalGeneratorRunResult({
    required this.generatorName,
    required this.passed,
    this.report,
    this.failure,
    this.vacuityFailure,
    this.counterexample,
  });

  /// Serializes this result to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'generatorName': generatorName,
    'status': passed
        ? 'passed'
        : failure != null
        ? 'violation'
        : 'vacuous',
    if (report != null)
      ...report!.toJson()
    else if (vacuityFailure != null && vacuityFailure!.report != null)
      ...vacuityFailure!.report!.toJson()
    else if (failure != null && failure!.report != null)
      ...failure!.report!.toJson(),
    if (counterexample != null) 'counterexample': counterexample!.toJson(),
    if (vacuityFailure != null)
      'vacuityFailure': <String, Object?>{
        'seed': vacuityFailure!.seed,
        'untriggeredProperties': vacuityFailure!.untriggeredProperties,
      },
  };

  /// Returns a formatted JSON representation of this result.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Builds a standard [TemporalArtifactBundle] (`manifest.json`,
  /// `report.json`, `report.md`, `properties.csv`, and optional
  /// `counterexample.json`) from this run result.
  TemporalArtifactBundle toArtifactBundle({
    DateTime? startedAt,
    DateTime? completedAt,
    Map<String, Object?>? provenance,
    Map<String, String> sourceHashes = const {},
  }) => TemporalArtifactBundle.fromReportJson(
    toJson(),
    name: generatorName,
    startedAt: startedAt,
    completedAt: completedAt,
    provenance: provenance ?? collectDefaultTemporalProvenance(),
    sourceHashes: sourceHashes,
  );
}

/// Quantitative comparison between two JSON PBT/hunt reports for Ephyra-style
/// hill-climbing decisions (keep vs. revert).
final class TemporalPbtDiff {
  /// Status string of the `after` report, if present.
  final String? afterStatus;

  /// Line coverage hit rate in the `before` report, if present.
  final double? beforeLineHitRate;

  /// Line coverage hit rate in the `after` report, if present.
  final double? afterLineHitRate;

  /// Change in line coverage hit rate (`after - before`), if both exist.
  final double? lineHitRateDelta;

  /// Properties that were vacuous in `before` and triggered in `after`.
  final List<String> resolvedVacuousProperties;

  /// Properties that were triggered in `before` and became vacuous in `after`.
  final List<String> regressedVacuousProperties;

  /// Per-property change in trigger counts.
  final Map<String, int> propertyTriggerDeltas;

  /// Per-action change in execution counts.
  final Map<String, int> actionExecutionDeltas;

  /// Classification labels newly observed in `after`.
  final List<String> newClassifications;

  /// Process exit code recorded in the `after` report, if any.
  final int? afterTargetExitStatus;

  /// Creates a diff summary between two PBT reports.
  const TemporalPbtDiff({
    this.afterStatus,
    this.beforeLineHitRate,
    this.afterLineHitRate,
    this.lineHitRateDelta,
    this.afterTargetExitStatus,
    required this.resolvedVacuousProperties,
    required this.regressedVacuousProperties,
    required this.propertyTriggerDeltas,
    required this.actionExecutionDeltas,
    required this.newClassifications,
  });

  /// Returns `true` when the new generator improved line coverage, eliminated
  /// vacuous properties, increased property triggers, or hit new classification
  /// buckets without regressing status, coverage, or vacuity.
  bool get improved {
    if (afterTargetExitStatus != null && afterTargetExitStatus != 0) {
      return false;
    }
    if (afterStatus != null && afterStatus != 'passed') return false;
    if (regressedVacuousProperties.isNotEmpty) return false;
    if (lineHitRateDelta != null && lineHitRateDelta! < -1e-9) return false;
    final positiveTriggers = propertyTriggerDeltas.values.any((d) => d > 0);
    final positiveCoverage =
        lineHitRateDelta != null && lineHitRateDelta! > 1e-9;
    return positiveCoverage ||
        resolvedVacuousProperties.isNotEmpty ||
        newClassifications.isNotEmpty ||
        positiveTriggers;
  }

  /// Computes a [TemporalPbtDiff] comparing [before] and [after] JSON reports.
  static TemporalPbtDiff compare(
    Map<String, Object?> before,
    Map<String, Object?> after,
  ) {
    final afterStatus = after['status'] as String?;
    final beforeCov = _readLineHitRate(before);
    final afterCov = _readLineHitRate(after);
    final covDelta = (beforeCov != null && afterCov != null)
        ? double.parse((afterCov - beforeCov).toStringAsFixed(4))
        : null;

    final beforeTemp = _asMap(before['temporalCoverage']);
    final afterTemp = _asMap(after['temporalCoverage']);
    final allProps = <String>{...beforeTemp.keys, ...afterTemp.keys};

    final resolvedVacuous = <String>[];
    final regressedVacuous = <String>[];
    final triggerDeltas = <String, int>{};

    for (final name in allProps.toList()..sort()) {
      final b = _asMap(beforeTemp[name]);
      final a = _asMap(afterTemp[name]);
      final bTrig = (b['triggers'] as num?)?.toInt() ?? 0;
      final aTrig = (a['triggers'] as num?)?.toInt() ?? 0;
      final delta = aTrig - bTrig;
      if (delta != 0) triggerDeltas[name] = delta;

      final bVac = b['vacuous'] == true || (b.isNotEmpty && bTrig == 0);
      final aVac =
          a.isEmpty || a['vacuous'] == true || (a.isNotEmpty && aTrig == 0);
      if (bVac && !aVac && a.isNotEmpty) resolvedVacuous.add(name);
      if (!bVac && aVac && b.isNotEmpty) regressedVacuous.add(name);
    }

    final beforeActions = _asMap(before['actionStats']);
    final afterActions = _asMap(after['actionStats']);
    final allActions = <String>{...beforeActions.keys, ...afterActions.keys};
    final actionDeltas = <String, int>{};
    for (final name in allActions.toList()..sort()) {
      final bExec =
          (_asMap(beforeActions[name])['executed'] as num?)?.toInt() ?? 0;
      final aExec =
          (_asMap(afterActions[name])['executed'] as num?)?.toInt() ?? 0;
      final delta = aExec - bExec;
      if (delta != 0) actionDeltas[name] = delta;
    }

    final beforeClass = _asMap(before['classifications']);
    final afterClass = _asMap(after['classifications']);
    final newClass = <String>[
      for (final key in afterClass.keys)
        if (!beforeClass.containsKey(key) &&
            ((afterClass[key] as num?)?.toInt() ?? 0) > 0)
          key,
    ]..sort();

    return TemporalPbtDiff(
      afterStatus: afterStatus,
      beforeLineHitRate: beforeCov,
      afterLineHitRate: afterCov,
      lineHitRateDelta: covDelta,
      afterTargetExitStatus: (after['targetExitCode'] as num?)?.toInt(),
      resolvedVacuousProperties: List<String>.unmodifiable(resolvedVacuous),
      regressedVacuousProperties: List<String>.unmodifiable(regressedVacuous),
      propertyTriggerDeltas: Map<String, int>.unmodifiable(triggerDeltas),
      actionExecutionDeltas: Map<String, int>.unmodifiable(actionDeltas),
      newClassifications: List<String>.unmodifiable(newClass),
    );
  }

  /// Serializes this diff to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'improved': improved,
    if (beforeLineHitRate != null) 'beforeLineHitRate': beforeLineHitRate,
    if (afterLineHitRate != null) 'afterLineHitRate': afterLineHitRate,
    if (lineHitRateDelta != null) 'lineHitRateDelta': lineHitRateDelta,
    if (afterTargetExitStatus != null) 'targetExitCode': afterTargetExitStatus,
    'resolvedVacuousProperties': resolvedVacuousProperties,
    'regressedVacuousProperties': regressedVacuousProperties,
    'propertyTriggerDeltas': propertyTriggerDeltas,
    'actionExecutionDeltas': actionExecutionDeltas,
    'newClassifications': newClassifications,
  };

  /// Returns a formatted JSON representation of this diff.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of coverage and property deltas.
  String formatSummary() {
    final buf = StringBuffer()..writeln('[TemporalPbtDiff] improved=$improved');
    if (afterTargetExitStatus != null && afterTargetExitStatus != 0) {
      buf.writeln('  Target process failed (exitCode=$afterTargetExitStatus)');
    }
    if (lineHitRateDelta != null) {
      final sign = lineHitRateDelta! >= 0 ? '+' : '';
      final beforePct = (beforeLineHitRate! * 100).toStringAsFixed(1);
      final afterPct = (afterLineHitRate! * 100).toStringAsFixed(1);
      final deltaPct = (lineHitRateDelta! * 100).toStringAsFixed(1);
      buf.writeln(
        '  Code line coverage: $beforePct% -> $afterPct% ($sign$deltaPct%)',
      );
    }
    if (resolvedVacuousProperties.isNotEmpty) {
      final resolved = resolvedVacuousProperties.join(', ');
      buf.writeln('  Resolved vacuous properties: $resolved');
    }
    if (regressedVacuousProperties.isNotEmpty) {
      final regressed = regressedVacuousProperties.join(', ');
      buf.writeln('  Regressed vacuous properties: $regressed');
    }
    if (newClassifications.isNotEmpty) {
      buf.writeln('  New classifications: ${newClassifications.join(', ')}');
    }
    if (propertyTriggerDeltas.isNotEmpty) {
      buf.writeln('  Property trigger deltas: $propertyTriggerDeltas');
    }
    if (actionExecutionDeltas.isNotEmpty) {
      buf.writeln('  Action execution deltas: $actionExecutionDeltas');
    }
    return buf.toString();
  }

  static double? _readLineHitRate(Map<String, Object?> report) {
    final cov = _asMap(report['codeCoverage']);
    final rate = cov['lineHitRate'];
    if (rate is num) return rate.toDouble();
    return null;
  }

  static Map<String, Object?> _asMap(Object? value) {
    if (value is Map) {
      return value.cast<String, Object?>();
    }
    return const <String, Object?>{};
  }
}
