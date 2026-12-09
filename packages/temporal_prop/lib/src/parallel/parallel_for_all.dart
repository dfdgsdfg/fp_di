import 'dart:async';

import 'package:temporal_prop/gen.dart';
import 'package:temporal_prop/src/pbt/for_all.dart'
    show
        ForAllShardFailure,
        ForAllShardPass,
        replayForAllFailure,
        runForAllShard;

import 'isolate_pool.dart';
import 'parallel_config.dart';

typedef _StatelessWorkerPayload<T> = ({
  Gen<T> Function() buildGen,
  FutureOr<void> Function(T value, ForAllContext ctx) property,
  int effectiveSeed,
  int totalRuns,
  int startRunIndex,
  int endRunIndex,
  int maxSize,
});

Future<void> _statelessWorkerEntry<T>(
  Object? raw,
  void Function(Object? message) post,
) async {
  final task = raw! as _StatelessWorkerPayload<T>;
  final outcome = await runForAllShard<T>(
    gen: task.buildGen(),
    property: task.property,
    effectiveSeed: task.effectiveSeed,
    totalRuns: task.totalRuns,
    startRunIndex: task.startRunIndex,
    endRunIndex: task.endRunIndex,
    maxSize: task.maxSize,
  );
  switch (outcome) {
    case ForAllShardPass():
      post(<String, Object?>{
        'kind': 'pass',
        'runsCompleted': outcome.runsCompleted,
        'classifications': outcome.classifications,
        'tags': outcome.tags,
      });
    case ForAllShardFailure():
      post(<String, Object?>{
        'kind': 'fail',
        'runIndex': outcome.runIndex,
        'trialSeed': outcome.trialSeed,
        'size': outcome.size,
      });
  }
}

/// Runs a stateless property in parallel across Dart VM isolates with
/// deterministic seed-partitioned sharding.
///
/// Both [buildGen] and [property] must be sendable across isolates (typically
/// top-level or `static` functions capturing only sendable values). On Web or
/// when effective workers equal `1`, runs sequentially in-process.
Future<PropertyCheckReport> forAllParallel<T>({
  required Gen<T> Function() buildGen,
  required FutureOr<void> Function(T value) property,
  int runs = 100,
  int? seed,
  int maxSize = 64,
  bool shrink = true,
  int maxShrinkSteps = 200,
  int? workers,
  ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast,
}) => forAllGuidedParallel<T>(
  buildGen: buildGen,
  property: (value, _) => property(value),
  runs: runs,
  seed: seed,
  maxSize: maxSize,
  shrink: shrink,
  maxShrinkSteps: maxShrinkSteps,
  workers: workers,
  failurePolicy: failurePolicy,
);

/// Runs a guided stateless property in parallel across Dart VM isolates,
/// merging `classify`/`tag` histograms globally before enforcing
/// [requireClassified] vacuity guards.
Future<PropertyCheckReport> forAllGuidedParallel<T>({
  required Gen<T> Function() buildGen,
  required FutureOr<void> Function(T value, ForAllContext ctx) property,
  int runs = 100,
  int? seed,
  int maxSize = 64,
  bool shrink = true,
  int maxShrinkSteps = 200,
  List<String> requireClassified = const [],
  int? workers,
  ParallelFailurePolicy failurePolicy = ParallelFailurePolicy.failFast,
}) async {
  if (runs <= 0) {
    throw ArgumentError.value(runs, 'runs', 'must be positive');
  }
  if (maxSize < 0) {
    throw ArgumentError.value(maxSize, 'maxSize', 'must be non-negative');
  }
  if (maxShrinkSteps < 0) {
    throw ArgumentError.value(
      maxShrinkSteps,
      'maxShrinkSteps',
      'must be non-negative',
    );
  }
  final requestedWorkers = workers ?? defaultParallelWorkers;
  if (requestedWorkers <= 0) {
    throw ArgumentError.value(requestedWorkers, 'workers', 'must be positive');
  }

  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final shards = partitionRuns(runs, requestedWorkers);

  if (shards.length == 1 || !supportsParallelIsolates) {
    return forAllGuided<T>(
      buildGen(),
      property,
      runs: runs,
      seed: effectiveSeed,
      maxSize: maxSize,
      shrink: shrink,
      maxShrinkSteps: maxShrinkSteps,
      requireClassified: requireClassified,
    );
  }

  final mergedClassifications = <String, int>{};
  final mergedTags = <String, Map<String, int>>{};
  var totalCompleted = 0;
  ForAllShardFailure? selectedFailure;

  await runParallelIsolates(
    workerCount: shards.length,
    buildPayload: (i) => (
      buildGen: buildGen,
      property: property,
      effectiveSeed: effectiveSeed,
      totalRuns: runs,
      startRunIndex: shards[i].startRunIndex,
      endRunIndex: shards[i].endRunIndex,
      maxSize: maxSize,
    ),
    entryPoint: _statelessWorkerEntry<T>,
    onMessage: (workerIndex, rawMsg, handles) {
      final msg = (rawMsg! as Map).cast<String, Object?>();
      final kind = msg['kind'] as String;
      handles[workerIndex].markDone();

      if (kind == 'fail') {
        final candidate = ForAllShardFailure(
          runIndex: msg['runIndex'] as int,
          trialSeed: msg['trialSeed'] as int,
          size: msg['size'] as int,
        );
        if (failurePolicy == ParallelFailurePolicy.failFast) {
          selectedFailure ??= candidate;
          for (final h in handles) {
            if (h.workerIndex != workerIndex) h.cancel();
          }
        } else {
          if (selectedFailure == null ||
              candidate.runIndex < selectedFailure!.runIndex) {
            selectedFailure = candidate;
            for (final h in handles) {
              if (shards[h.workerIndex].startRunIndex > candidate.runIndex) {
                h.cancel();
              }
            }
          }
        }
        return;
      }

      if (kind == 'pass') {
        totalCompleted += msg['runsCompleted'] as int;
        final cls = (msg['classifications'] as Map).cast<String, Object?>();
        for (final entry in cls.entries) {
          mergedClassifications[entry.key] =
              (mergedClassifications[entry.key] ?? 0) + (entry.value! as int);
        }
        final tags = (msg['tags'] as Map).cast<String, Object?>();
        for (final entry in tags.entries) {
          final bucket = mergedTags.putIfAbsent(
            entry.key,
            () => <String, int>{},
          );
          final inner = (entry.value! as Map).cast<String, Object?>();
          for (final tagEntry in inner.entries) {
            bucket[tagEntry.key] =
                (bucket[tagEntry.key] ?? 0) + (tagEntry.value! as int);
          }
        }
      }
    },
  );

  if (selectedFailure != null) {
    final fail = selectedFailure!;
    await replayForAllFailure<T>(
      gen: buildGen(),
      property: property,
      effectiveSeed: effectiveSeed,
      runIndex: fail.runIndex,
      trialSeed: fail.trialSeed,
      size: fail.size,
      shrink: shrink,
      maxShrinkSteps: maxShrinkSteps,
    );
  }

  final report = PropertyCheckReport(
    seed: effectiveSeed,
    runsCompleted: totalCompleted,
    classifications: Map<String, int>.unmodifiable(mergedClassifications),
    tags: Map<String, Map<String, int>>.unmodifiable({
      for (final entry in mergedTags.entries)
        entry.key: Map<String, int>.unmodifiable(entry.value),
    }),
  );

  if (requireClassified.isNotEmpty) {
    final missing = [
      for (final label in requireClassified)
        if ((mergedClassifications[label] ?? 0) == 0) label,
    ];
    if (missing.isNotEmpty) {
      throw PropertyVacuityFailure(
        seed: effectiveSeed,
        missingLabels: missing,
        report: report,
      );
    }
  }

  return report;
}
