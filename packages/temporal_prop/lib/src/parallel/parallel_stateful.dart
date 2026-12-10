import 'dart:async';

import 'package:temporal_prop/pbt.dart';
import 'package:temporal_prop/runtime.dart';
import 'package:temporal_prop/src/pbt/property_runner.dart'
    show
        TemporalPropertyShardFailure,
        TemporalPropertyShardPass,
        checkTemporalVacuity,
        runTemporalPropertyShard,
        runTemporalPropertyTest,
        validateTemporalPrefixes;
import 'package:temporal_prop/src/pbt/temporal_generator.dart'
    show initialStateSpecOf;
import 'package:temporal_prop/trace.dart';

import 'isolate_pool.dart';

typedef _StatefulWorkerPayload<VM> = ({
  TemporalGenerator<VM> Function() buildGenerator,
  int effectiveSeed,
  int startRunIndex,
  int endRunIndex,
  int? maxSteps,
  bool shrink,
});

Future<void> _statefulWorkerEntry<VM>(
  Object? raw,
  void Function(Object? message) post,
) async {
  final task = raw! as _StatefulWorkerPayload<VM>;
  final generator = task.buildGenerator();
  final outcome = await runTemporalPropertyShard<VM>(
    create: generator.create,
    actions: generator.actions,
    dispose: generator.dispose,
    effectiveSeed: task.effectiveSeed,
    startRunIndex: task.startRunIndex,
    endRunIndex: task.endRunIndex,
    maxSteps: task.maxSteps ?? generator.defaultMaxSteps,
    interleaving: generator.interleaving,
    asyncErrorProbability: generator.asyncErrorProbability,
    drainBeforeCheck: generator.drainBeforeCheck,
    checkQuiescence: generator.checkQuiescence,
    shrink: task.shrink,
    initialPrefixes: generator.initialPrefixes,
    initialStateSpec: initialStateSpecOf(generator),
    onFailureDetected: (runIndex) {
      post(<String, Object?>{'kind': 'failureDetected', 'runIndex': runIndex});
    },
  );

  switch (outcome) {
    case TemporalPropertyShardPass():
      post(<String, Object?>{
        'kind': 'pass',
        'report': _encodeReport(outcome.report),
        'requiredCoverage': _encodeRequiredCoverage(outcome.requiredCoverage),
      });
    case TemporalPropertyShardFailure():
      final failure = outcome.failure;
      final record = failure.toCounterexampleRecord(
        generatorName: generator.name,
      );
      post(<String, Object?>{
        'kind': 'failureResult',
        'runIndex': failure.runIndex,
        'counterexample': record.toJson(),
        'violation': _encodeViolation(failure.violation),
        if (failure.report != null) 'report': _encodeReport(failure.report!),
      });
  }
}

/// Runs a stateful [TemporalGenerator] in parallel across Dart VM isolates
/// and returns a structured [TemporalGeneratorRunResult].
///
/// The [buildGenerator] factory must be sendable across isolates (typically a
/// top-level or `static` function). On Web or when effective workers equal `1`,
/// executes sequentially in-process. When [artifactDir] is provided on IO
/// platforms, writes the standard artifact bundle (`manifest.json`,
/// `report.json`, `report.md`, `properties.csv`, and optional
/// `counterexample.json`) before returning or rethrowing.
Future<TemporalGeneratorRunResult> runTemporalGeneratorParallel<VM>({
  required TemporalGenerator<VM> Function() buildGenerator,
  int? runs,
  int? maxSteps,
  int? seed,
  bool shrink = true,
  bool throwOnFailure = false,
  int? workers,
  ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast,
  String? artifactDir,
  Map<String, String> sourceHashes = const {},
}) async {
  final startedAt = DateTime.now().toUtc();
  final template = buildGenerator();
  if (artifactDir != null) {
    await writeTemporalArtifactManifest(
      TemporalArtifactManifest.running(
        name: template.name,
        startedAt: startedAt,
        provenance: collectDefaultTemporalProvenance(),
        sourceHashes: sourceHashes,
      ),
      directoryPath: artifactDir,
    );
  }
  TemporalGeneratorRunResult result;
  Object? caughtError;
  StackTrace? caughtStack;

  try {
    final report = await temporalPropertyTestParallel<VM>(
      buildGenerator: buildGenerator,
      runs: runs,
      maxSteps: maxSteps,
      seed: seed,
      shrink: shrink,
      workers: workers,
      failurePolicy: failurePolicy,
    );
    result = TemporalGeneratorRunResult(
      generatorName: template.name,
      passed: true,
      report: report,
    );
  } on TemporalPropertyFailure catch (failure, st) {
    result = TemporalGeneratorRunResult(
      generatorName: template.name,
      passed: false,
      failure: failure,
      counterexample: failure.toCounterexampleRecord(
        generatorName: template.name,
      ),
    );
    if (throwOnFailure) {
      caughtError = failure;
      caughtStack = st;
    }
  } on TemporalVacuityFailure catch (vacuity, st) {
    result = TemporalGeneratorRunResult(
      generatorName: template.name,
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
          name: template.name,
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

  if (artifactDir != null) {
    final bundle = result.toArtifactBundle(
      startedAt: startedAt,
      sourceHashes: sourceHashes,
    );
    await writeTemporalArtifactBundle(bundle, directoryPath: artifactDir);
  }
  if (caughtError != null) {
    Error.throwWithStackTrace(caughtError, caughtStack!);
  }
  return result;
}

/// Runs a stateful temporal property test across multiple Dart VM isolates
/// with two-stage sibling cancellation and global vacuity checking.
///
/// When [artifactDir] is provided on IO platforms, writes a `running`
/// `manifest.json` before starting and finalizes the standard artifact bundle
/// (`manifest.json`, `report.json`, `report.md`, `properties.csv`, and
/// optional `counterexample.json`) before returning or rethrowing.
Future<TemporalPropertyTestReport> temporalPropertyTestParallel<VM>({
  required TemporalGenerator<VM> Function() buildGenerator,
  int? runs,
  int? maxSteps,
  int? seed,
  bool shrink = true,
  int? workers,
  ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast,
  String? artifactDir,
  Map<String, String> sourceHashes = const {},
}) async {
  if (artifactDir != null) {
    final res = await runTemporalGeneratorParallel<VM>(
      buildGenerator: buildGenerator,
      runs: runs,
      maxSteps: maxSteps,
      seed: seed,
      shrink: shrink,
      throwOnFailure: true,
      workers: workers,
      failurePolicy: failurePolicy,
      artifactDir: artifactDir,
      sourceHashes: sourceHashes,
    );
    return res.report!;
  }
  final template = buildGenerator();
  final effectiveRuns = runs ?? template.defaultRuns;
  final effectiveMaxSteps = maxSteps ?? template.defaultMaxSteps;
  final requireTriggered = template.requireTriggered;
  final requestedWorkers = workers ?? defaultParallelWorkers;
  if (effectiveRuns <= 0) {
    throw ArgumentError.value(effectiveRuns, 'runs', 'must be positive');
  }
  if (effectiveMaxSteps <= 0) {
    throw ArgumentError.value(
      effectiveMaxSteps,
      'maxSteps',
      'must be positive',
    );
  }
  if (requestedWorkers <= 0) {
    throw ArgumentError.value(requestedWorkers, 'workers', 'must be positive');
  }
  validateTemporalPrefixes(template.initialPrefixes, template.actions.length);

  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final shards = partitionRuns(effectiveRuns, requestedWorkers);

  if (shards.length == 1 || !supportsParallelIsolates) {
    return runTemporalPropertyTest<VM>(
      create: template.create,
      actions: template.actions,
      dispose: template.dispose,
      runs: effectiveRuns,
      maxSteps: effectiveMaxSteps,
      seed: effectiveSeed,
      interleaving: template.interleaving,
      asyncErrorProbability: template.asyncErrorProbability,
      drainBeforeCheck: template.drainBeforeCheck,
      checkQuiescence: template.checkQuiescence,
      shrink: shrink,
      requireTriggered: requireTriggered,
      initialPrefixes: template.initialPrefixes,
      initialStateSpec: initialStateSpecOf(template),
    );
  }

  final passingShardsByWorker = <int, Map<String, Object?>>{};
  int? winningWorker;
  int? bestDetectedRun;
  Map<String, Object?>? winningFailurePayload;
  int? winningFailureWorker;

  await runParallelIsolates(
    workerCount: shards.length,
    buildPayload: (i) => (
      buildGenerator: buildGenerator,
      effectiveSeed: effectiveSeed,
      startRunIndex: shards[i].startRunIndex,
      endRunIndex: shards[i].endRunIndex,
      maxSteps: maxSteps,
      shrink: shrink,
    ),
    entryPoint: _statefulWorkerEntry<VM>,
    onMessage: (workerIndex, rawMsg, handles) {
      final msg = (rawMsg! as Map).cast<String, Object?>();
      final kind = msg['kind'] as String;

      if (kind == 'failureDetected') {
        final runIndex = msg['runIndex'] as int;
        if (failurePolicy == ParallelFailurePolicy.failFast) {
          if (winningWorker == null) {
            winningWorker = workerIndex;
            bestDetectedRun = runIndex;
            for (final h in handles) {
              if (h.workerIndex != workerIndex) h.cancel();
            }
          } else if (winningWorker != workerIndex) {
            handles[workerIndex].cancel();
          }
        } else {
          if (bestDetectedRun == null || runIndex < bestDetectedRun!) {
            final previousWinner = winningWorker;
            if (previousWinner != null && previousWinner != workerIndex) {
              handles[previousWinner].cancel();
            }
            winningWorker = workerIndex;
            bestDetectedRun = runIndex;
            for (final h in handles) {
              if (shards[h.workerIndex].startRunIndex > runIndex) {
                h.cancel();
              }
            }
          } else {
            handles[workerIndex].cancel();
          }
        }
        return;
      }

      handles[workerIndex].markDone();

      if (kind == 'failureResult') {
        final runIndex = msg['runIndex'] as int;
        if (winningWorker == null ||
            winningWorker == workerIndex ||
            (bestDetectedRun != null && runIndex <= bestDetectedRun!)) {
          winningFailurePayload = msg;
          winningFailureWorker = workerIndex;
        }
        return;
      }

      if (kind == 'pass') {
        passingShardsByWorker[workerIndex] = msg;
      }
    },
  );

  final sortedPassingWorkers = passingShardsByWorker.keys.toList()..sort();

  if (winningFailurePayload != null) {
    final payload = winningFailurePayload!;
    final ceMap = (payload['counterexample']! as Map).cast<String, Object?>();
    final record = TemporalCounterexampleRecord.fromJson(ceMap);
    final violationMap = (payload['violation']! as Map).cast<String, Object?>();
    final violation = _decodeViolation(violationMap);
    final partialReport = payload['report'] != null
        ? _decodeReport(
            (payload['report']! as Map).cast<String, Object?>(),
            effectiveSeed,
          )
        : null;

    final priorReports = <TemporalPropertyTestReport>[];
    for (final workerId in sortedPassingWorkers) {
      if (failurePolicy == ParallelFailurePolicy.lowestRunIndex &&
          winningFailureWorker != null &&
          workerId >= winningFailureWorker!) {
        continue;
      }
      final reportMap = (passingShardsByWorker[workerId]!['report']! as Map)
          .cast<String, Object?>();
      priorReports.add(_decodeReport(reportMap, effectiveSeed));
    }
    if (partialReport != null) {
      priorReports.add(partialReport);
    }
    final mergedFailureReport = priorReports.isEmpty
        ? null
        : priorReports.length == 1
        ? priorReports.single
        : _mergePartialReports(effectiveSeed, priorReports);

    throw TemporalPropertyFailure(
      seed: record.seed,
      createSeed: record.createSeed,
      runIndex: record.runIndex,
      originalStepCount: record.originalStepCount,
      minimalSteps: record.steps,
      violation: violation,
      initialShrinkPath: record.initialShrinkPath,
      initialStateSize: record.initialStateSize,
      initialStateDescription: record.initialStateDescription,
      drainBeforeCheck: record.drainBeforeCheck,
      checkQuiescence: record.checkQuiescence,
      report: mergedFailureReport,
    );
  }

  final passingReports = <TemporalPropertyTestReport>[];
  final mergedRequiredCoverage = <({String monitor, String property}), bool>{};

  for (final workerId in sortedPassingWorkers) {
    final shard = passingShardsByWorker[workerId]!;
    final reportMap = (shard['report']! as Map).cast<String, Object?>();
    passingReports.add(_decodeReport(reportMap, effectiveSeed));

    final reqList = (shard['requiredCoverage']! as List)
        .cast<Map<Object?, Object?>>();
    for (final rawReq in reqList) {
      final req = rawReq.cast<String, Object?>();
      final key = (
        monitor: req['monitor']! as String,
        property: req['property']! as String,
      );
      mergedRequiredCoverage[key] =
          (mergedRequiredCoverage[key] ?? false) || (req['triggered']! as bool);
    }
  }

  final finalReport = _mergePartialReports(effectiveSeed, passingReports);

  checkTemporalVacuity(
    seed: effectiveSeed,
    requireTriggered: requireTriggered,
    requiredCoverage: mergedRequiredCoverage,
    aggregatedCoverage: finalReport.coverage,
    report: finalReport,
  );

  return finalReport;
}

TemporalPropertyTestReport _mergePartialReports(
  int effectiveSeed,
  Iterable<TemporalPropertyTestReport> partials,
) {
  final mergedCoverage = <String, TemporalPropertyCoverage>{};
  final mergedActionStats = <String, PbtActionStats>{};
  final mergedClassifications = <String, int>{};
  final mergedTags = <String, Map<String, int>>{};
  var totalRunsCompleted = 0;
  var totalSteps = 0;

  for (final partial in partials) {
    totalRunsCompleted += partial.runsCompleted;
    totalSteps += partial.totalSteps;

    for (final entry in partial.coverage.entries) {
      mergedCoverage
          .putIfAbsent(
            entry.key,
            () => TemporalPropertyCoverage(
              propertyName: entry.value.propertyName,
              propertyKind: entry.value.propertyKind,
            ),
          )
          .mergeFrom(entry.value);
    }
    for (final entry in partial.actionStats.entries) {
      mergedActionStats
          .putIfAbsent(entry.key, () => PbtActionStats(actionName: entry.key))
          .mergeFrom(entry.value);
    }
    for (final entry in partial.classifications.entries) {
      mergedClassifications[entry.key] =
          (mergedClassifications[entry.key] ?? 0) + entry.value;
    }
    for (final entry in partial.tags.entries) {
      final bucket = mergedTags.putIfAbsent(entry.key, () => <String, int>{});
      for (final tagEntry in entry.value.entries) {
        bucket[tagEntry.key] = (bucket[tagEntry.key] ?? 0) + tagEntry.value;
      }
    }
  }

  return TemporalPropertyTestReport(
    seed: effectiveSeed,
    runsCompleted: totalRunsCompleted,
    totalSteps: totalSteps,
    coverage: Map<String, TemporalPropertyCoverage>.unmodifiable(
      mergedCoverage,
    ),
    actionStats: Map<String, PbtActionStats>.unmodifiable(mergedActionStats),
    classifications: Map<String, int>.unmodifiable(mergedClassifications),
    tags: Map<String, Map<String, int>>.unmodifiable({
      for (final entry in mergedTags.entries)
        entry.key: Map<String, int>.unmodifiable(entry.value),
    }),
  );
}

Map<String, Object?> _encodeViolation(TemporalViolation v) => <String, Object?>{
  'monitorName': v.monitorName,
  'propertyName': v.propertyName,
  'propertyKind': v.propertyKind,
  'formulaDescription': v.formulaDescription,
  'reason': v.reason,
  'stepIndex': v.stepIndex,
  'formattedTrace': v.formattedTrace,
};

TemporalViolation _decodeViolation(Map<String, Object?> json) =>
    TemporalViolation(
      monitorName: json['monitorName']! as String,
      propertyName: json['propertyName']! as String,
      propertyKind: json['propertyKind']! as String,
      formulaDescription: json['formulaDescription']! as String,
      reason: json['reason']! as String,
      stepIndex: json['stepIndex']! as int,
      formattedTrace: (json['formattedTrace']! as List).cast<String>(),
    );

List<Map<String, Object?>> _encodeRequiredCoverage(
  Map<({String monitor, String property}), bool> map,
) => [
  for (final entry in map.entries)
    <String, Object?>{
      'monitor': entry.key.monitor,
      'property': entry.key.property,
      'triggered': entry.value,
    },
];

Map<String, Object?> _encodeReport(TemporalPropertyTestReport report) =>
    <String, Object?>{
      'runsCompleted': report.runsCompleted,
      'totalSteps': report.totalSteps,
      'coverage': <String, Object?>{
        for (final entry in report.coverage.entries)
          entry.key: <String, Object?>{
            'propertyName': entry.value.propertyName,
            'propertyKind': entry.value.propertyKind,
            'evaluations': entry.value.evaluations,
            'triggers': entry.value.triggers,
            'resolutions': entry.value.resolutions,
            'violations': entry.value.violations,
          },
      },
      'actionStats': <String, Object?>{
        for (final entry in report.actionStats.entries)
          entry.key: <String, Object?>{
            'attempts': entry.value.attempts,
            'guardBlocked': entry.value.guardBlocked,
            'executed': entry.value.executed,
          },
      },
      'classifications': report.classifications,
      'tags': report.tags,
    };

TemporalPropertyTestReport _decodeReport(
  Map<String, Object?> json,
  int effectiveSeed,
) {
  final covMap = <String, TemporalPropertyCoverage>{};
  final rawCov = (json['coverage']! as Map).cast<String, Object?>();
  for (final entry in rawCov.entries) {
    final c = (entry.value! as Map).cast<String, Object?>();
    final item =
        TemporalPropertyCoverage(
            propertyName: c['propertyName']! as String,
            propertyKind: c['propertyKind']! as String,
          )
          ..evaluations = c['evaluations']! as int
          ..triggers = c['triggers']! as int
          ..resolutions = c['resolutions']! as int
          ..violations = c['violations']! as int;
    covMap[entry.key] = item;
  }

  final actionMap = <String, PbtActionStats>{};
  final rawActions = (json['actionStats']! as Map).cast<String, Object?>();
  for (final entry in rawActions.entries) {
    final a = (entry.value! as Map).cast<String, Object?>();
    actionMap[entry.key] = PbtActionStats(
      actionName: entry.key,
      attempts: a['attempts']! as int,
      guardBlocked: a['guardBlocked']! as int,
      executed: a['executed']! as int,
    );
  }

  final rawClass = (json['classifications']! as Map).cast<String, Object?>();
  final classMap = <String, int>{
    for (final entry in rawClass.entries) entry.key: entry.value! as int,
  };

  final rawTags = (json['tags']! as Map).cast<String, Object?>();
  final tagsMap = <String, Map<String, int>>{
    for (final entry in rawTags.entries)
      entry.key: Map<String, int>.unmodifiable({
        for (final inner
            in (entry.value! as Map).cast<String, Object?>().entries)
          inner.key: inner.value! as int,
      }),
  };

  return TemporalPropertyTestReport(
    seed: effectiveSeed,
    runsCompleted: json['runsCompleted']! as int,
    totalSteps: json['totalSteps']! as int,
    coverage: covMap,
    actionStats: actionMap,
    classifications: classMap,
    tags: tagsMap,
  );
}
