import 'dart:async';
import 'dart:math';

import 'package:temporal_prop/temporal_prop.dart';

/// A fuzzable UI or lifecycle action executed against harness [H] inside
/// [widgetPropertyTest].
final class WidgetPbtAction<H> {
  /// Unique action name reported in traces and shrunk counterexamples.
  final String name;

  /// Relative selection weight when multiple actions are enabled.
  final int weight;

  /// Optional precondition determining whether this action can execute on [H].
  final bool Function(H harness)? guard;

  /// Asynchronous or synchronous action body driven against the live widget
  /// harness and [AsyncFuzzController].
  final FutureOr<void> Function(H harness, Random rng, AsyncFuzzController fuzz)
  run;

  /// Creates a [WidgetPbtAction].
  const WidgetPbtAction({
    required this.name,
    required this.run,
    this.weight = 1,
    this.guard,
  }) : assert(weight > 0, 'weight must be positive');

  /// Synchronous convenience constructor for [WidgetPbtAction].
  factory WidgetPbtAction.sync(
    String name,
    void Function(H harness) run, {
    int weight = 1,
    bool Function(H harness)? guard,
  }) => WidgetPbtAction<H>(
    name: name,
    weight: weight,
    guard: guard,
    run: (harness, _, _) => run(harness),
  );

  /// Returns whether this action's [guard] permits execution on [harness].
  bool isEnabled(H harness) => guard?.call(harness) ?? true;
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

  /// Creates a [WidgetPropertyTestReport].
  const WidgetPropertyTestReport({
    required this.seed,
    required this.runsCompleted,
    required this.totalSteps,
    required this.coverage,
    required this.actionStats,
  });

  /// Formats a human-readable summary of coverage and action statistics.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln(
        '[WidgetPBT] PASSED: $runsCompleted runs, $totalSteps total steps '
        '(seed=$seed)',
      );
    if (coverage.isNotEmpty) {
      buf.writeln('  Property Coverage:');
      for (final cov in coverage.values) {
        buf.writeln('    - $cov');
      }
    }
    if (actionStats.isNotEmpty) {
      buf.writeln('  Action Stats:');
      for (final stat in actionStats.values) {
        buf.writeln('    - $stat');
      }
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

  /// Partial report accumulated up to failure.
  final WidgetPropertyTestReport? report;

  /// Creates a [WidgetPropertyFailure].
  WidgetPropertyFailure({
    required this.seed,
    required this.runIndex,
    required this.originalStepCount,
    required List<String> minimalSteps,
    required this.violation,
    this.report,
  }) : minimalSteps = List<String>.unmodifiable(minimalSteps),
       super(
         _formatFailureMessage(
           seed,
           runIndex,
           originalStepCount,
           minimalSteps,
           violation,
         ),
       );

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

/// Runs a stateful property-based test against a live Flutter `WidgetTester`
/// tree whose hosts are monitored via `TemporalWidgetObserver`,
/// `TemporalNavigatorObserver`, `TemporalAsyncZone`, and `TemporalSpec`.
///
/// Interleaves UI/harness [actions], fractional frame [pump] advances
/// (`pumpDurations`), and pending [AsyncFuzzController] completions inside
/// `FakeAsync`, shrinking any reproduced [TemporalViolation] via DDMin +
/// single-step elimination.
Future<WidgetPropertyTestReport> widgetPropertyTest<H>({
  required Future<H> Function(Random rng, AsyncFuzzController fuzz) setup,
  required Future<void> Function([Duration? duration]) pump,
  required List<WidgetPbtAction<H>> actions,
  Future<void> Function(H harness)? teardown,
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
}) async {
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

  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final masterRng = Random(effectiveSeed);
  final aggregatedCoverage = <String, TemporalPropertyCoverage>{};
  final requiredCoverage = <({String monitor, String property}), bool>{};
  final actionStats = <String, PbtActionStats>{
    for (final a in actions) a.name: PbtActionStats(actionName: a.name),
  };
  var totalSteps = 0;

  Future<({List<_WidgetStep> steps, TemporalViolation? violation})> runTrial({
    required int createSeed,
    Random? stepRng,
    List<_WidgetStep>? replay,
  }) async {
    final recorded = <_WidgetStep>[];
    final trial = await TemporalTestZone.runManaged<TemporalViolation?>(
      () async {
        final fuzz = AsyncFuzzController(flush: () => pump(Duration.zero));
        H? harness;
        var initialized = false;
        try {
          harness = await setup(Random(createSeed), fuzz);
          initialized = true;
          await pump(Duration.zero);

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

            recorded.add(step);
            await _executeStep(
              step: step,
              harness: harness as H,
              actions: actions,
              actionStats: actionStats,
              fuzz: fuzz,
              pump: pump,
              isReplay: replay != null,
            );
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
            if (initialized && teardown != null) {
              await teardown(harness as H);
              await pump(Duration.zero);
            }
          } finally {
            TemporalTestZone.current?.disposeAllMonitors();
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
    }

    final violation =
        trial.result ??
        (session.violations.isEmpty ? null : session.violations.first);
    return (steps: recorded, violation: violation);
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
      );

  for (var runIndex = 0; runIndex < runs; runIndex++) {
    final runRng = Random(masterRng.nextInt(0x7fffffff));
    final createSeed = runRng.nextInt(0x7fffffff);
    final outcome = await runTrial(createSeed: createSeed, stepRng: runRng);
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

      throw WidgetPropertyFailure(
        seed: effectiveSeed,
        runIndex: runIndex,
        originalStepCount: outcome.steps.length,
        minimalSteps: [for (final s in minimal) s.description],
        violation: minimalViolation,
        report: buildReport(runIndex + 1),
      );
    }
  }

  final finalReport = buildReport(runs);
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
}) async {
  switch (step) {
    case _WidgetActionStep(:final actionIndex, :final stepSeed):
      final action = actions[actionIndex];
      if (!action.isEnabled(harness)) return;
      if (!isReplay) {
        actionStats[action.name]!.executed++;
      }
      await action.run(harness, Random(stepSeed), fuzz);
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
