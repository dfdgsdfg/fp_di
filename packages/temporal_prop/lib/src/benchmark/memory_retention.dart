import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../pbt/artifact_bundle.dart';
import '../pbt/artifact_writer.dart';
import '../pbt/async_fuzz_controller.dart';
import '../pbt/initial_state_spec.dart';
import '../pbt/property_runner.dart';
import '../pbt/temporal_generator.dart';
import '../runtime/temporal_test_zone.dart';
import 'memory_sampler.dart';

/// Metric extracted during [runMemoryRetentionCheck] and
/// [memoryRetentionPropertyTest].
enum RetentionMetricKind {
  /// Caller-supplied deterministic `int Function(VM)` measurement.
  custom,

  /// VM live heap usage (`MemorySnapshot.heapUsageBytes`).
  liveHeapBytes,

  /// OS resident set size (`MemorySnapshot.rssBytes`).
  rssBytes,

  /// Allocated bytes collected during each cycle
  /// (`MemorySnapshot.allocatedBytes`).
  allocatedBytes,

  /// Allocated object instances collected during each cycle
  /// (`MemorySnapshot.allocatedInstances`).
  allocatedInstances,
}

/// Minimal reproducible step sequence discovered by
/// [runMemoryRetentionCheck] or [memoryRetentionPropertyTest].
final class MemoryRetentionCounterexample {
  /// Master seed used for the retention run.
  final int seed;

  /// Zero-based failing trial index.
  final int runIndex;

  /// Seed used to instantiate the failing VM.
  final int createSeed;

  /// Measured metric name.
  final String metricName;

  /// Measurement unit (for example `'bytes'` or `'entries'`).
  final String unit;

  /// Baseline reading captured immediately after warmup cycles.
  final int baseline;

  /// Ordered readings captured after each measured cycle.
  final List<int> cycleReadings;

  /// Signed growth (`cycleReadings.last - baseline`).
  final int totalGrowth;

  /// Average growth per measured cycle (`totalGrowth / cycleReadings.length`).
  final double growthPerCycle;

  /// Step count before DDMin shrinking.
  final int originalStepCount;

  /// Step count after DDMin shrinking.
  int get shrunkStepCount => minimalSteps.length;

  /// Number of shrink evaluations executed.
  final int shrinkAttempts;

  /// Minimized step sequence reproducing the retention failure.
  final List<RecordedPbtStep> minimalSteps;

  /// Failure summary explaining which retention threshold failed.
  final String reason;

  /// Creates a [MemoryRetentionCounterexample].
  MemoryRetentionCounterexample({
    required this.seed,
    required this.runIndex,
    required this.createSeed,
    required this.metricName,
    required this.unit,
    required this.baseline,
    required List<int> cycleReadings,
    required this.totalGrowth,
    required this.growthPerCycle,
    required this.originalStepCount,
    required this.shrinkAttempts,
    required List<RecordedPbtStep> minimalSteps,
    required this.reason,
  }) : cycleReadings = List<int>.unmodifiable(cycleReadings),
       minimalSteps = List<RecordedPbtStep>.unmodifiable(minimalSteps);

  /// Serializes this counterexample to a JSON map compatible with
  /// [TemporalArtifactBundle].
  Map<String, Object?> toJson() => <String, Object?>{
    'propertyName': 'MemoryRetention($metricName)',
    'reason': reason,
    'seed': seed,
    'runIndex': runIndex,
    'createSeed': createSeed,
    'metricName': metricName,
    'unit': unit,
    'baseline': baseline,
    'cycleReadings': cycleReadings,
    'totalGrowth': totalGrowth,
    'growthPerCycle': growthPerCycle,
    'originalStepCount': originalStepCount,
    'shrunkStepCount': shrunkStepCount,
    'shrinkAttempts': shrinkAttempts,
    'minimalSteps': [for (final step in minimalSteps) step.toJson()],
  };

  /// Deserializes a [MemoryRetentionCounterexample] from JSON produced by
  /// [toJson].
  factory MemoryRetentionCounterexample.fromJson(Map<String, Object?> json) {
    final rawReadings = json['cycleReadings'] as List<dynamic>? ?? const [];
    final rawSteps = json['minimalSteps'] as List<dynamic>? ?? const [];
    final steps = <RecordedPbtStep>[
      for (final raw in rawSteps)
        RecordedPbtStep.fromJson((raw as Map).cast<String, Object?>()),
    ];
    return MemoryRetentionCounterexample(
      seed: (json['seed'] as num).toInt(),
      runIndex: (json['runIndex'] as num).toInt(),
      createSeed: (json['createSeed'] as num).toInt(),
      metricName: json['metricName'] as String,
      unit: json['unit'] as String,
      baseline: (json['baseline'] as num).toInt(),
      cycleReadings: [for (final v in rawReadings) (v as num).toInt()],
      totalGrowth: (json['totalGrowth'] as num).toInt(),
      growthPerCycle: (json['growthPerCycle'] as num).toDouble(),
      originalStepCount:
          (json['originalStepCount'] as num?)?.toInt() ?? steps.length,
      shrinkAttempts: (json['shrinkAttempts'] as num?)?.toInt() ?? 0,
      minimalSteps: steps,
      reason: json['reason'] as String,
    );
  }

  /// Parses a JSON-encoded [MemoryRetentionCounterexample].
  factory MemoryRetentionCounterexample.fromJsonString(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Expected JSON object for MemoryRetentionCounterexample',
      );
    }
    return MemoryRetentionCounterexample.fromJson(
      decoded.cast<String, Object?>(),
    );
  }

  /// Returns formatted indented JSON for this counterexample.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of the shrunk retention failure.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln('MemoryRetention($metricName) failed: $reason')
      ..writeln(
        '  baseline=$baseline$unit readings=$cycleReadings$unit '
        'growth=$totalGrowth$unit (${growthPerCycle.toStringAsFixed(2)}/cycle)',
      )
      ..writeln(
        '  seed=$seed run=#$runIndex '
        'steps=$originalStepCount->$shrunkStepCount '
        '(shrinkAttempts=$shrinkAttempts)',
      );
    for (var i = 0; i < minimalSteps.length; i++) {
      buf.writeln('    ${i + 1}. ${minimalSteps[i].description}');
    }
    return buf.toString();
  }
}

/// Summary report returned by [runMemoryRetentionCheck] and
/// [memoryRetentionPropertyTest].
final class MemoryRetentionReport {
  /// Generator name.
  final String generatorName;

  /// Measured metric name.
  final String metricName;

  /// Measurement unit.
  final String unit;

  /// Master seed used for the suite.
  final int seed;

  /// Number of candidate sequence trials executed before completion or failure.
  final int runsCompleted;

  /// Total steps executed across trials.
  final int totalSteps;

  /// Number of warmup cycles executed before baseline sampling.
  final int warmupCycles;

  /// Number of measured cycles executed per candidate sequence.
  final int measureCycles;

  /// Highest growth (`last - baseline`) observed across trials.
  final int maxObservedGrowth;

  /// Highest final retained reading observed across trials.
  final int maxObservedRetained;

  /// Highest per-cycle growth rate observed across trials.
  final double maxObservedGrowthPerCycle;

  /// Whether every trial satisfied all configured retention bounds.
  bool get passed => counterexample == null;

  /// Minimized failing counterexample, or `null` when [passed] is `true`.
  final MemoryRetentionCounterexample? counterexample;

  /// Creates a [MemoryRetentionReport].
  const MemoryRetentionReport({
    required this.generatorName,
    required this.metricName,
    required this.unit,
    required this.seed,
    required this.runsCompleted,
    required this.totalSteps,
    required this.warmupCycles,
    required this.measureCycles,
    required this.maxObservedGrowth,
    required this.maxObservedRetained,
    required this.maxObservedGrowthPerCycle,
    this.counterexample,
  });

  /// Serializes this report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'generatorName': generatorName,
    'status': passed ? 'passed' : 'violation',
    'metricName': metricName,
    'unit': unit,
    'seed': seed,
    'runsCompleted': runsCompleted,
    'totalSteps': totalSteps,
    'warmupCycles': warmupCycles,
    'measureCycles': measureCycles,
    'maxObservedGrowth': maxObservedGrowth,
    'maxObservedRetained': maxObservedRetained,
    'maxObservedGrowthPerCycle': maxObservedGrowthPerCycle,
    'passed': passed,
    if (counterexample != null) 'counterexample': counterexample!.toJson(),
  };

  /// Returns formatted indented JSON for this report.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of this retention run.
  String formatSummary() {
    if (counterexample != null) {
      return counterexample!.formatSummary();
    }
    return '[MemoryRetention PASS] $generatorName ($metricName/$unit): '
        'runs=$runsCompleted, cycles=$warmupCycles+$measureCycles, '
        'maxGrowth=$maxObservedGrowth$unit, '
        'maxRetained=$maxObservedRetained$unit, seed=$seed';
  }

  /// Builds a standard [TemporalArtifactBundle] (`manifest.json`,
  /// `report.json`, `report.md`, and `counterexample.json` on failure).
  TemporalArtifactBundle toArtifactBundle({
    DateTime? startedAt,
    DateTime? completedAt,
    Map<String, Object?>? provenance,
    Map<String, String> sourceHashes = const <String, String>{},
  }) => TemporalArtifactBundle.fromReportJson(
    toJson(),
    name: '$generatorName.retention',
    startedAt: startedAt,
    completedAt: completedAt,
    provenance: provenance ?? collectDefaultTemporalProvenance(),
    sourceHashes: sourceHashes,
  );
}

/// Per-trial summary event emitted via `onTrialComplete`.
final class MemoryRetentionTrialEvent {
  /// Zero-based trial index.
  final int runIndex;

  /// Number of generated candidate steps executed per cycle in this trial.
  final int stepCount;

  /// Baseline reading captured immediately after warmup cycles.
  final int baseline;

  /// Ordered readings captured after each measured cycle.
  final List<int> cycleReadings;

  /// Signed growth (`cycleReadings.last - baseline`).
  final int totalGrowth;

  /// Average growth per measured cycle.
  final double growthPerCycle;

  /// Whether this trial exceeded a configured retention bound.
  final bool violated;

  /// Creates a [MemoryRetentionTrialEvent].
  MemoryRetentionTrialEvent({
    required this.runIndex,
    required this.stepCount,
    required this.baseline,
    required List<int> cycleReadings,
    required this.totalGrowth,
    required this.growthPerCycle,
    required this.violated,
  }) : cycleReadings = List<int>.unmodifiable(cycleReadings);
}

/// Outcome returned by [replayMemoryRetentionCounterexample].
final class MemoryRetentionReplayResult {
  /// Measured metric name.
  final String metricName;

  /// Measurement unit.
  final String unit;

  /// Baseline reading captured immediately after warmup cycles.
  final int baseline;

  /// Ordered readings captured after each replayed cycle.
  final List<int> cycleReadings;

  /// Signed growth (`cycleReadings.last - baseline`).
  final int totalGrowth;

  /// Average growth per measured cycle.
  final double growthPerCycle;

  /// Whether the configured retention violation reproduced on replay.
  final bool reproduced;

  /// Reproduced failure reason, or `null` when [reproduced] is `false`.
  final String? reason;

  /// Creates a [MemoryRetentionReplayResult].
  MemoryRetentionReplayResult({
    required this.metricName,
    required this.unit,
    required this.baseline,
    required List<int> cycleReadings,
    required this.totalGrowth,
    required this.growthPerCycle,
    required this.reproduced,
    this.reason,
  }) : cycleReadings = List<int>.unmodifiable(cycleReadings);

  /// Serializes this replay outcome to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'metricName': metricName,
    'unit': unit,
    'baseline': baseline,
    'cycleReadings': cycleReadings,
    'totalGrowth': totalGrowth,
    'growthPerCycle': growthPerCycle,
    'reproduced': reproduced,
    if (reason != null) 'reason': reason,
  };

  /// Formats a human-readable summary of this replay result.
  String formatSummary() =>
      '[MemoryRetentionReplay ${reproduced ? 'REPRODUCED' : 'FIXED'}] '
      '$metricName ($unit): baseline=$baseline$unit '
      'readings=$cycleReadings$unit '
      'growth=$totalGrowth$unit (${growthPerCycle.toStringAsFixed(2)}/cycle)'
      '${reason == null ? '' : ' — $reason'}';
}

/// Assertion error thrown by [memoryRetentionPropertyTest] when a retention
/// bound fails.
final class MemoryRetentionFailure extends AssertionError {
  /// Full retention check report including statistics.
  final MemoryRetentionReport report;

  /// Minimized failing counterexample.
  final MemoryRetentionCounterexample counterexample;

  /// Creates a [MemoryRetentionFailure].
  MemoryRetentionFailure({required this.report, required this.counterexample})
    : super(counterexample.formatSummary());

  @override
  String toString() => message?.toString() ?? counterexample.formatSummary();
}

void _validateRetentionSetup<VM>({
  required TemporalGenerator<VM> generator,
  required FutureOr<int> Function(VM vm)? measure,
  required MemorySampler? memorySampler,
  required RetentionMetricKind? samplerMetric,
  required int warmupCycles,
  required int measureCycles,
  required int? maxGrowth,
  required double? maxGrowthPerCycle,
  required int? maxRetained,
}) {
  if (warmupCycles < 0) {
    throw ArgumentError.value(warmupCycles, 'warmupCycles', 'Must be >= 0');
  }
  if (measureCycles < 1) {
    throw ArgumentError.value(measureCycles, 'measureCycles', 'Must be >= 1');
  }
  if ((measure == null) == (memorySampler == null)) {
    throw ArgumentError('Specify exactly one of measure or memorySampler.');
  }
  if (measure != null &&
      samplerMetric != null &&
      samplerMetric != RetentionMetricKind.custom) {
    throw ArgumentError(
      'samplerMetric applies only when memorySampler is provided.',
    );
  }
  if (maxGrowth != null && maxGrowth < 0) {
    throw ArgumentError.value(maxGrowth, 'maxGrowth', 'Must be >= 0');
  }
  if (maxGrowthPerCycle != null &&
      (!maxGrowthPerCycle.isFinite || maxGrowthPerCycle < 0)) {
    throw ArgumentError.value(
      maxGrowthPerCycle,
      'maxGrowthPerCycle',
      'Must be finite and >= 0',
    );
  }
  if (maxRetained != null && maxRetained < 0) {
    throw ArgumentError.value(maxRetained, 'maxRetained', 'Must be >= 0');
  }
  if (maxGrowth == null && maxGrowthPerCycle == null && maxRetained == null) {
    throw ArgumentError(
      'Specify at least one retention bound (maxGrowth, maxGrowthPerCycle, '
      'or maxRetained).',
    );
  }
  if (generator.actions.map((a) => a.name).toSet().length !=
      generator.actions.length) {
    throw StateError('PBT action names must be unique');
  }
  validateTemporalPrefixes(generator.initialPrefixes, generator.actions.length);
}

/// Runs a shrinkable property-based memory retention check over [generator].
///
/// Provide either [measure] (deterministic custom counter such as live map
/// entries or open subscriptions) or [memorySampler] (`RssMemorySampler` or
/// `VmServiceMemorySampler`), along with at least one threshold (`maxGrowth`,
/// `maxGrowthPerCycle`, or `maxRetained`).
Future<MemoryRetentionReport> runMemoryRetentionCheck<VM>({
  required TemporalGenerator<VM> generator,
  FutureOr<int> Function(VM vm)? measure,
  MemorySampler? memorySampler,
  RetentionMetricKind? samplerMetric,
  String? metricName,
  String? unit,
  int runs = 30,
  int maxSteps = 20,
  int warmupCycles = 1,
  int measureCycles = 3,
  bool freshVmPerCycle = false,
  FutureOr<void> Function(VM vm)? onCycleEnd,
  int? maxGrowth,
  double? maxGrowthPerCycle,
  int? maxRetained,
  bool requireMonotonicGrowth = false,
  int? seed,
  bool shrink = true,
  int maxShrinkAttempts = 120,
  void Function(MemoryRetentionTrialEvent event)? onTrialComplete,
  void Function(int attempt, int stepCount, bool accepted)? onShrinkStep,
  String? artifactDir,
  Map<String, Object?>? provenance,
  Map<String, String> sourceHashes = const <String, String>{},
}) async {
  if (runs < 1) {
    throw ArgumentError.value(runs, 'runs', 'Must be >= 1');
  }
  if (maxSteps < 1) {
    throw ArgumentError.value(maxSteps, 'maxSteps', 'Must be >= 1');
  }
  if (maxShrinkAttempts < 0) {
    throw ArgumentError.value(
      maxShrinkAttempts,
      'maxShrinkAttempts',
      'Must be >= 0',
    );
  }
  _validateRetentionSetup<VM>(
    generator: generator,
    measure: measure,
    memorySampler: memorySampler,
    samplerMetric: samplerMetric,
    warmupCycles: warmupCycles,
    measureCycles: measureCycles,
    maxGrowth: maxGrowth,
    maxGrowthPerCycle: maxGrowthPerCycle,
    maxRetained: maxRetained,
  );

  final effectiveKind = measure != null
      ? RetentionMetricKind.custom
      : await _resolveSamplerMetricKind(memorySampler!, samplerMetric);
  final resolvedMetricName = metricName ?? _defaultMetricName(effectiveKind);
  final resolvedUnit = unit ?? _defaultUnit(effectiveKind);

  final effectiveSeed = seed ?? DateTime.now().microsecondsSinceEpoch;
  final masterRng = Random(effectiveSeed);
  final initialStateSpec = initialStateSpecOf(generator);

  final startedAt = DateTime.now().toUtc();
  final effectiveArtifactDir = artifactDir ?? readTemporalArtifactDirEnv();
  final resolvedProvenance = provenance ?? collectDefaultTemporalProvenance();
  if (effectiveArtifactDir != null) {
    await writeTemporalArtifactManifest(
      TemporalArtifactManifest.running(
        name: '${generator.name}.retention',
        seed: effectiveSeed,
        startedAt: startedAt,
        provenance: resolvedProvenance,
        sourceHashes: sourceHashes,
      ),
      directoryPath: effectiveArtifactDir,
    );
  }

  var runsCompleted = 0;
  var totalSteps = 0;
  var maxObservedGrowth = 0;
  var maxObservedRetained = 0;
  var maxObservedGrowthPerCycle = 0.0;

  try {
    for (var runIndex = 0; runIndex < runs; runIndex++) {
      final runSeed = masterRng.nextInt(0x7fffffff);
      final runRng = Random(runSeed);
      final createSeed = runRng.nextInt(0x7fffffff);

      final candidateSteps = await _sampleCandidateSteps<VM>(
        generator: generator,
        initialStateSpec: initialStateSpec,
        createSeed: createSeed,
        runRng: runRng,
        maxSteps: maxSteps,
      );
      totalSteps += candidateSteps.length;
      runsCompleted++;

      if (candidateSteps.isEmpty) continue;

      final initialEval = await _evaluateSequence<VM>(
        steps: candidateSteps,
        generator: generator,
        initialStateSpec: initialStateSpec,
        createSeed: createSeed,
        warmupCycles: warmupCycles,
        measureCycles: measureCycles,
        freshVmPerCycle: freshVmPerCycle,
        onCycleEnd: onCycleEnd,
        measure: measure,
        memorySampler: memorySampler,
        metricKind: effectiveKind,
        metricName: resolvedMetricName,
        unit: resolvedUnit,
        maxGrowth: maxGrowth,
        maxGrowthPerCycle: maxGrowthPerCycle,
        maxRetained: maxRetained,
        requireMonotonicGrowth: requireMonotonicGrowth,
      );

      if (initialEval.totalGrowth > maxObservedGrowth) {
        maxObservedGrowth = initialEval.totalGrowth;
      }
      if (initialEval.cycleReadings.last > maxObservedRetained) {
        maxObservedRetained = initialEval.cycleReadings.last;
      }
      if (initialEval.growthPerCycle > maxObservedGrowthPerCycle) {
        maxObservedGrowthPerCycle = initialEval.growthPerCycle;
      }
      onTrialComplete?.call(
        MemoryRetentionTrialEvent(
          runIndex: runIndex,
          stepCount: candidateSteps.length,
          baseline: initialEval.baseline,
          cycleReadings: initialEval.cycleReadings,
          totalGrowth: initialEval.totalGrowth,
          growthPerCycle: initialEval.growthPerCycle,
          violated: initialEval.violationReason != null,
        ),
      );

      if (initialEval.violationReason != null) {
        var bestSteps = candidateSteps;
        var bestEval = initialEval;
        var shrinkAttempts = 0;

        if (shrink && bestSteps.length > 1 && maxShrinkAttempts > 0) {
          Future<bool> testCandidate(List<RecordedPbtStep> candidate) async {
            if (candidate.isEmpty || shrinkAttempts >= maxShrinkAttempts) {
              return false;
            }
            final attempt = ++shrinkAttempts;
            final res = await _evaluateSequence<VM>(
              steps: candidate,
              generator: generator,
              initialStateSpec: initialStateSpec,
              createSeed: createSeed,
              warmupCycles: warmupCycles,
              measureCycles: measureCycles,
              freshVmPerCycle: freshVmPerCycle,
              onCycleEnd: onCycleEnd,
              measure: measure,
              memorySampler: memorySampler,
              metricKind: effectiveKind,
              metricName: resolvedMetricName,
              unit: resolvedUnit,
              maxGrowth: maxGrowth,
              maxGrowthPerCycle: maxGrowthPerCycle,
              maxRetained: maxRetained,
              requireMonotonicGrowth: requireMonotonicGrowth,
            );
            final accepted = res.violationReason != null;
            onShrinkStep?.call(attempt, candidate.length, accepted);
            if (accepted) {
              bestEval = res;
            }
            return accepted;
          }

          // DDMin chunk removal while keeping non-empty sequences.
          var chunkCount = 2;
          while (bestSteps.length >= 2 &&
              chunkCount <= bestSteps.length &&
              shrinkAttempts < maxShrinkAttempts) {
            final chunkSize = (bestSteps.length / chunkCount).ceil();
            var reduced = false;
            for (var start = 0; start < bestSteps.length; start += chunkSize) {
              if (shrinkAttempts >= maxShrinkAttempts) break;
              final end = min(start + chunkSize, bestSteps.length);
              final candidate = <RecordedPbtStep>[
                ...bestSteps.sublist(0, start),
                ...bestSteps.sublist(end),
              ];
              if (candidate.isEmpty) continue;
              if (await testCandidate(candidate)) {
                bestSteps = candidate;
                chunkCount = max(2, chunkCount - 1);
                reduced = true;
                break;
              }
            }
            if (!reduced) {
              if (chunkCount == bestSteps.length) break;
              chunkCount = min(bestSteps.length, chunkCount * 2);
            }
          }

          // Single-step backward cleanup pass.
          var changed = true;
          while (changed &&
              bestSteps.length > 1 &&
              shrinkAttempts < maxShrinkAttempts) {
            changed = false;
            for (var i = bestSteps.length - 1; i >= 0; i--) {
              if (shrinkAttempts >= maxShrinkAttempts) break;
              final candidate = List<RecordedPbtStep>.of(bestSteps)
                ..removeAt(i);
              if (candidate.isEmpty) continue;
              if (await testCandidate(candidate)) {
                bestSteps = candidate;
                changed = true;
                break;
              }
            }
          }
        }

        final counterexample = MemoryRetentionCounterexample(
          seed: effectiveSeed,
          runIndex: runIndex,
          createSeed: createSeed,
          metricName: resolvedMetricName,
          unit: resolvedUnit,
          baseline: bestEval.baseline,
          cycleReadings: bestEval.cycleReadings,
          totalGrowth: bestEval.totalGrowth,
          growthPerCycle: bestEval.growthPerCycle,
          originalStepCount: candidateSteps.length,
          shrinkAttempts: shrinkAttempts,
          minimalSteps: bestSteps,
          reason: bestEval.violationReason!,
        );
        final report = MemoryRetentionReport(
          generatorName: generator.name,
          metricName: resolvedMetricName,
          unit: resolvedUnit,
          seed: effectiveSeed,
          runsCompleted: runsCompleted,
          totalSteps: totalSteps,
          warmupCycles: warmupCycles,
          measureCycles: measureCycles,
          maxObservedGrowth: maxObservedGrowth,
          maxObservedRetained: maxObservedRetained,
          maxObservedGrowthPerCycle: maxObservedGrowthPerCycle,
          counterexample: counterexample,
        );
        if (effectiveArtifactDir != null) {
          await writeTemporalArtifactBundle(
            report.toArtifactBundle(
              startedAt: startedAt,
              completedAt: DateTime.now().toUtc(),
              provenance: resolvedProvenance,
              sourceHashes: sourceHashes,
            ),
            directoryPath: effectiveArtifactDir,
          );
        }
        return report;
      }
    }

    final report = MemoryRetentionReport(
      generatorName: generator.name,
      metricName: resolvedMetricName,
      unit: resolvedUnit,
      seed: effectiveSeed,
      runsCompleted: runsCompleted,
      totalSteps: totalSteps,
      warmupCycles: warmupCycles,
      measureCycles: measureCycles,
      maxObservedGrowth: maxObservedGrowth,
      maxObservedRetained: maxObservedRetained,
      maxObservedGrowthPerCycle: maxObservedGrowthPerCycle,
    );
    if (effectiveArtifactDir != null) {
      await writeTemporalArtifactBundle(
        report.toArtifactBundle(
          startedAt: startedAt,
          completedAt: DateTime.now().toUtc(),
          provenance: resolvedProvenance,
          sourceHashes: sourceHashes,
        ),
        directoryPath: effectiveArtifactDir,
      );
    }
    return report;
  } catch (_) {
    if (effectiveArtifactDir != null) {
      await writeTemporalArtifactManifest(
        TemporalArtifactManifest(
          name: '${generator.name}.retention',
          status: 'failed',
          seed: effectiveSeed,
          startedAt: startedAt,
          completedAt: DateTime.now().toUtc(),
          provenance: resolvedProvenance,
          sourceHashes: sourceHashes,
          files: const <String>['manifest.json'],
        ),
        directoryPath: effectiveArtifactDir,
      );
    }
    rethrow;
  }
}

/// Runs [runMemoryRetentionCheck] and throws [MemoryRetentionFailure] (an
/// [AssertionError]) when any retention bound is exceeded.
Future<MemoryRetentionReport> memoryRetentionPropertyTest<VM>({
  required TemporalGenerator<VM> generator,
  FutureOr<int> Function(VM vm)? measure,
  MemorySampler? memorySampler,
  RetentionMetricKind? samplerMetric,
  String? metricName,
  String? unit,
  int runs = 30,
  int maxSteps = 20,
  int warmupCycles = 1,
  int measureCycles = 3,
  bool freshVmPerCycle = false,
  FutureOr<void> Function(VM vm)? onCycleEnd,
  int? maxGrowth,
  double? maxGrowthPerCycle,
  int? maxRetained,
  bool requireMonotonicGrowth = false,
  int? seed,
  bool shrink = true,
  int maxShrinkAttempts = 120,
  void Function(MemoryRetentionTrialEvent event)? onTrialComplete,
  void Function(int attempt, int stepCount, bool accepted)? onShrinkStep,
  String? artifactDir,
  Map<String, Object?>? provenance,
  Map<String, String> sourceHashes = const <String, String>{},
}) async {
  final report = await runMemoryRetentionCheck<VM>(
    generator: generator,
    measure: measure,
    memorySampler: memorySampler,
    samplerMetric: samplerMetric,
    metricName: metricName,
    unit: unit,
    runs: runs,
    maxSteps: maxSteps,
    warmupCycles: warmupCycles,
    measureCycles: measureCycles,
    freshVmPerCycle: freshVmPerCycle,
    onCycleEnd: onCycleEnd,
    maxGrowth: maxGrowth,
    maxGrowthPerCycle: maxGrowthPerCycle,
    maxRetained: maxRetained,
    requireMonotonicGrowth: requireMonotonicGrowth,
    seed: seed,
    shrink: shrink,
    maxShrinkAttempts: maxShrinkAttempts,
    onTrialComplete: onTrialComplete,
    onShrinkStep: onShrinkStep,
    artifactDir: artifactDir,
    provenance: provenance,
    sourceHashes: sourceHashes,
  );
  if (report.counterexample != null) {
    throw MemoryRetentionFailure(
      report: report,
      counterexample: report.counterexample!,
    );
  }
  return report;
}

/// Replays a previously captured [counterexample] against [generator] to verify
/// whether the retention violation still reproduces or has been fixed.
Future<MemoryRetentionReplayResult> replayMemoryRetentionCounterexample<VM>({
  required MemoryRetentionCounterexample counterexample,
  required TemporalGenerator<VM> generator,
  FutureOr<int> Function(VM vm)? measure,
  MemorySampler? memorySampler,
  RetentionMetricKind? samplerMetric,
  int warmupCycles = 1,
  int? measureCycles,
  bool freshVmPerCycle = false,
  FutureOr<void> Function(VM vm)? onCycleEnd,
  int? maxGrowth,
  double? maxGrowthPerCycle,
  int? maxRetained,
  bool requireMonotonicGrowth = false,
}) async {
  final effectiveCycles =
      measureCycles ??
      (counterexample.cycleReadings.isNotEmpty
          ? counterexample.cycleReadings.length
          : 3);
  _validateRetentionSetup<VM>(
    generator: generator,
    measure: measure,
    memorySampler: memorySampler,
    samplerMetric: samplerMetric,
    warmupCycles: warmupCycles,
    measureCycles: effectiveCycles,
    maxGrowth: maxGrowth,
    maxGrowthPerCycle: maxGrowthPerCycle,
    maxRetained: maxRetained,
  );
  final effectiveKind = measure != null
      ? RetentionMetricKind.custom
      : await _resolveSamplerMetricKind(memorySampler!, samplerMetric);
  final resolvedMetricName = counterexample.metricName.isNotEmpty
      ? counterexample.metricName
      : _defaultMetricName(effectiveKind);
  final resolvedUnit = counterexample.unit.isNotEmpty
      ? counterexample.unit
      : _defaultUnit(effectiveKind);

  final res = await _evaluateSequence<VM>(
    steps: counterexample.minimalSteps,
    generator: generator,
    initialStateSpec: initialStateSpecOf(generator),
    createSeed: counterexample.createSeed,
    warmupCycles: warmupCycles,
    measureCycles: effectiveCycles,
    freshVmPerCycle: freshVmPerCycle,
    onCycleEnd: onCycleEnd,
    measure: measure,
    memorySampler: memorySampler,
    metricKind: effectiveKind,
    metricName: resolvedMetricName,
    unit: resolvedUnit,
    maxGrowth: maxGrowth,
    maxGrowthPerCycle: maxGrowthPerCycle,
    maxRetained: maxRetained,
    requireMonotonicGrowth: requireMonotonicGrowth,
  );
  return MemoryRetentionReplayResult(
    metricName: resolvedMetricName,
    unit: resolvedUnit,
    baseline: res.baseline,
    cycleReadings: res.cycleReadings,
    totalGrowth: res.totalGrowth,
    growthPerCycle: res.growthPerCycle,
    reproduced: res.violationReason != null,
    reason: res.violationReason,
  );
}

Future<RetentionMetricKind> _resolveSamplerMetricKind(
  MemorySampler sampler,
  RetentionMetricKind? requested,
) async {
  if (requested != null) {
    if (requested == RetentionMetricKind.custom) {
      throw ArgumentError(
        'RetentionMetricKind.custom requires a `measure` callback.',
      );
    }
    return requested;
  }
  final probeRaw = sampler.captureAfter();
  final probe = probeRaw is Future<MemorySnapshot> ? await probeRaw : probeRaw;
  if (probe.heapUsageBytes != null) return RetentionMetricKind.liveHeapBytes;
  if (probe.rssBytes != null) return RetentionMetricKind.rssBytes;
  if (probe.allocatedBytes != null) return RetentionMetricKind.allocatedBytes;
  if (probe.allocatedInstances != null) {
    return RetentionMetricKind.allocatedInstances;
  }
  throw StateError(
    'MemorySampler "${sampler.name}" did not report liveHeapBytes, rssBytes, '
    'allocatedBytes, or allocatedInstances.',
  );
}

String _defaultMetricName(RetentionMetricKind kind) => switch (kind) {
  RetentionMetricKind.custom => 'custom',
  RetentionMetricKind.liveHeapBytes => 'liveHeapBytes',
  RetentionMetricKind.rssBytes => 'rssBytes',
  RetentionMetricKind.allocatedBytes => 'allocatedBytes',
  RetentionMetricKind.allocatedInstances => 'allocatedInstances',
};

String _defaultUnit(RetentionMetricKind kind) => switch (kind) {
  RetentionMetricKind.custom => 'units',
  RetentionMetricKind.liveHeapBytes => 'bytes',
  RetentionMetricKind.rssBytes => 'bytes',
  RetentionMetricKind.allocatedBytes => 'bytes',
  RetentionMetricKind.allocatedInstances => 'count',
};

int _extractMetricFromSnapshot(
  MemorySnapshot snapshot,
  RetentionMetricKind kind,
  String samplerName,
) {
  final value = switch (kind) {
    RetentionMetricKind.liveHeapBytes => snapshot.heapUsageBytes,
    RetentionMetricKind.rssBytes => snapshot.rssBytes,
    RetentionMetricKind.allocatedBytes => snapshot.allocatedBytes,
    RetentionMetricKind.allocatedInstances => snapshot.allocatedInstances,
    RetentionMetricKind.custom => null,
  };
  if (value == null) {
    throw StateError(
      'MemorySampler "$samplerName" returned null for metric '
      '${_defaultMetricName(kind)}.',
    );
  }
  return value;
}

VM _createVm<VM>({
  required TemporalGenerator<VM> generator,
  required InitialStateSpec<VM>? initialStateSpec,
  required int createSeed,
  required AsyncFuzzController fuzz,
}) {
  if (initialStateSpec != null) {
    return initialStateSpec.createInstance(
      createSeed,
      initialStateSpec.initialStateSize,
      const <int>[],
      fuzz,
    );
  }
  return generator.create(Random(createSeed), fuzz);
}

Future<List<RecordedPbtStep>> _sampleCandidateSteps<VM>({
  required TemporalGenerator<VM> generator,
  required InitialStateSpec<VM>? initialStateSpec,
  required int createSeed,
  required Random runRng,
  required int maxSteps,
}) async {
  final steps = <RecordedPbtStep>[];
  final fuzz = AsyncFuzzController();

  await TemporalTestZone.runManaged<void>(() async {
    final session = TemporalTestZone.current!;
    VM? vm;
    var created = false;
    try {
      vm = _createVm(
        generator: generator,
        initialStateSpec: initialStateSpec,
        createSeed: createSeed,
        fuzz: fuzz,
      );
      created = true;
      await AsyncFuzzController.flushMicrotasks();

      if (generator.initialPrefixes.isNotEmpty) {
        final prefix = generator
            .initialPrefixes[runRng.nextInt(generator.initialPrefixes.length)];
        for (final actionIndex in prefix) {
          final action = generator.actions[actionIndex];
          if (!action.isEnabled(vm as VM)) break;
          final step = recordPbtActionStep(
            actionIndex: actionIndex,
            action: action,
            stepSeed: runRng.nextInt(0x7fffffff),
          );
          steps.add(step);
          await executeRecordedPbtStep<VM>(
            instance: vm,
            actions: generator.actions,
            fuzz: fuzz,
            step: step,
          );
          const yieldStep = RecordedYieldStep();
          steps.add(yieldStep);
          await executeRecordedPbtStep<VM>(
            instance: vm,
            actions: generator.actions,
            fuzz: fuzz,
            step: yieldStep,
          );
        }
      }

      final budget = 1 + runRng.nextInt(maxSteps);
      var yieldNext = false;
      for (var i = 0; i < budget || yieldNext; i++) {
        final RecordedPbtStep step;
        if (yieldNext) {
          i--;
          yieldNext = false;
          step = const RecordedYieldStep();
        } else {
          final picked = pickNextRandomPbtStep<VM>(
            instance: vm as VM,
            actions: generator.actions,
            fuzz: fuzz,
            interleaving: generator.interleaving,
            asyncErrorProbability: generator.asyncErrorProbability,
            rng: runRng,
          );
          if (picked == null) break;
          step = picked.step;
          yieldNext = picked.scheduleYield;
        }
        steps.add(step);
        await executeRecordedPbtStep<VM>(
          instance: vm as VM,
          actions: generator.actions,
          fuzz: fuzz,
          step: step,
        );
      }

      if (generator.drainBeforeCheck) {
        await fuzz.drainAll();
      }
    } finally {
      try {
        if (created && generator.dispose != null) {
          await generator.dispose!(vm as VM);
          await AsyncFuzzController.flushMicrotasks();
        }
      } finally {
        session.disposeAllMonitors();
      }
    }
  });

  return List<RecordedPbtStep>.unmodifiable(steps);
}

Future<
  ({
    int baseline,
    List<int> cycleReadings,
    int totalGrowth,
    double growthPerCycle,
    String? violationReason,
  })
>
_evaluateSequence<VM>({
  required List<RecordedPbtStep> steps,
  required TemporalGenerator<VM> generator,
  required InitialStateSpec<VM>? initialStateSpec,
  required int createSeed,
  required int warmupCycles,
  required int measureCycles,
  required bool freshVmPerCycle,
  required FutureOr<void> Function(VM vm)? onCycleEnd,
  required FutureOr<int> Function(VM vm)? measure,
  required MemorySampler? memorySampler,
  required RetentionMetricKind metricKind,
  required String metricName,
  required String unit,
  required int? maxGrowth,
  required double? maxGrowthPerCycle,
  required int? maxRetained,
  required bool requireMonotonicGrowth,
}) async {
  final isDeltaSampler =
      metricKind == RetentionMetricKind.allocatedBytes ||
      metricKind == RetentionMetricKind.allocatedInstances;

  Future<int> sampleAfterCycle(VM? activeVm) async {
    if (measure != null) {
      final raw = measure(activeVm as VM);
      return raw is Future<int> ? await raw : raw;
    }
    final raw = memorySampler!.captureAfter();
    final snap = raw is Future<MemorySnapshot> ? await raw : raw;
    return _extractMetricFromSnapshot(snap, metricKind, memorySampler.name);
  }

  Future<void> prepareBeforeCycle() async {
    if (memorySampler == null || !isDeltaSampler) return;
    final raw = memorySampler.captureBefore();
    if (raw is Future<MemorySnapshot>) {
      await raw;
    }
  }

  Future<void> replayOnVm(VM vm, AsyncFuzzController fuzz) async {
    for (final step in steps) {
      await executeRecordedPbtStep<VM>(
        instance: vm,
        actions: generator.actions,
        fuzz: fuzz,
        step: step,
      );
    }
    if (generator.drainBeforeCheck) {
      await fuzz.drainAll();
    }
    await onCycleEnd?.call(vm);
  }

  Future<int> runFreshVmCycle({required bool sample}) async {
    await prepareBeforeCycle();
    final fuzz = AsyncFuzzController();
    VM? vm;
    var created = false;
    try {
      vm = _createVm(
        generator: generator,
        initialStateSpec: initialStateSpec,
        createSeed: createSeed,
        fuzz: fuzz,
      );
      created = true;
      await AsyncFuzzController.flushMicrotasks();
      await replayOnVm(vm as VM, fuzz);
    } finally {
      if (created && generator.dispose != null) {
        await generator.dispose!(vm as VM);
        await AsyncFuzzController.flushMicrotasks();
      }
    }
    return sample ? await sampleAfterCycle(vm) : 0;
  }

  late int baseline;
  final readings = <int>[];

  await TemporalTestZone.runManaged<void>(() async {
    final session = TemporalTestZone.current!;
    if (freshVmPerCycle) {
      try {
        var lastWarmupReading = 0;
        for (var w = 0; w < warmupCycles; w++) {
          final isLastWarmup = w == warmupCycles - 1;
          lastWarmupReading = await runFreshVmCycle(
            sample: isLastWarmup && !isDeltaSampler,
          );
        }
        if (isDeltaSampler) {
          baseline = 0;
        } else if (warmupCycles > 0) {
          baseline = lastWarmupReading;
        } else if (measure != null) {
          final fuzz = AsyncFuzzController();
          final probeVm = _createVm(
            generator: generator,
            initialStateSpec: initialStateSpec,
            createSeed: createSeed,
            fuzz: fuzz,
          );
          try {
            baseline = await sampleAfterCycle(probeVm);
          } finally {
            if (generator.dispose != null) {
              await generator.dispose!(probeVm);
            }
          }
        } else {
          baseline = await sampleAfterCycle(null);
        }

        for (var c = 0; c < measureCycles; c++) {
          readings.add(await runFreshVmCycle(sample: true));
        }
      } finally {
        session.disposeAllMonitors();
      }
    } else {
      final fuzz = AsyncFuzzController();
      VM? vm;
      var created = false;
      try {
        vm = _createVm(
          generator: generator,
          initialStateSpec: initialStateSpec,
          createSeed: createSeed,
          fuzz: fuzz,
        );
        created = true;
        await AsyncFuzzController.flushMicrotasks();

        for (var w = 0; w < warmupCycles; w++) {
          await prepareBeforeCycle();
          await replayOnVm(vm as VM, fuzz);
        }
        baseline = isDeltaSampler ? 0 : await sampleAfterCycle(vm);

        for (var c = 0; c < measureCycles; c++) {
          await prepareBeforeCycle();
          await replayOnVm(vm as VM, fuzz);
          readings.add(await sampleAfterCycle(vm));
        }
      } finally {
        try {
          if (created && generator.dispose != null) {
            await generator.dispose!(vm as VM);
            await AsyncFuzzController.flushMicrotasks();
          }
        } finally {
          session.disposeAllMonitors();
        }
      }
    }
  });

  final totalGrowth = readings.last - baseline;
  final growthPerCycle = totalGrowth / measureCycles;
  final reason = _checkViolation(
    metricName: metricName,
    unit: unit,
    baseline: baseline,
    readings: readings,
    totalGrowth: totalGrowth,
    growthPerCycle: growthPerCycle,
    maxGrowth: maxGrowth,
    maxGrowthPerCycle: maxGrowthPerCycle,
    maxRetained: maxRetained,
    requireMonotonicGrowth: requireMonotonicGrowth,
  );

  return (
    baseline: baseline,
    cycleReadings: readings,
    totalGrowth: totalGrowth,
    growthPerCycle: growthPerCycle,
    violationReason: reason,
  );
}

String? _checkViolation({
  required String metricName,
  required String unit,
  required int baseline,
  required List<int> readings,
  required int totalGrowth,
  required double growthPerCycle,
  required int? maxGrowth,
  required double? maxGrowthPerCycle,
  required int? maxRetained,
  required bool requireMonotonicGrowth,
}) {
  if (maxRetained != null && readings.last > maxRetained) {
    return '$metricName final retained ${readings.last}$unit exceeded '
        'maxRetained=$maxRetained$unit';
  }
  final hasGrowthBound = maxGrowth != null || maxGrowthPerCycle != null;
  if (!hasGrowthBound || totalGrowth <= 0) return null;

  if (requireMonotonicGrowth && readings.length >= 2) {
    var prev = baseline;
    for (final r in readings) {
      if (r < prev) return null;
      prev = r;
    }
  }

  if (maxGrowth != null && totalGrowth > maxGrowth) {
    return '$metricName grew by $totalGrowth$unit over ${readings.length} '
        'cycle(s) (maxGrowth=$maxGrowth$unit)';
  }
  if (maxGrowthPerCycle != null && growthPerCycle > maxGrowthPerCycle) {
    return '$metricName grew by ${growthPerCycle.toStringAsFixed(2)}$unit/cycle '
        '(maxGrowthPerCycle=${maxGrowthPerCycle.toStringAsFixed(2)}$unit)';
  }
  return null;
}
