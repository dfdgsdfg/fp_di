import 'package:temporal_prop/model_checker.dart';
import 'package:temporal_prop/src/model_checker/model_scenarios.dart'
    show evaluateModelExpectation;
import 'package:temporal_prop/src/pbt/artifact_bundle.dart';
import 'package:temporal_prop/src/pbt/artifact_writer.dart';

import 'isolate_pool.dart';
import 'parallel_config.dart';

typedef _ModelCheckerWorkerPayload<S> = ({
  int startIndex,
  List<TemporalModel<S> Function()> builders,
  int maxStates,
  int maxDepth,
  bool stopOnFailure,
});

typedef _SuiteWorkerPayload<S> = ({
  int startIndex,
  List<({TemporalModel<S> Function() buildModel, int maxStates, int maxDepth})>
  items,
});

void _modelCheckerWorkerEntry<S>(
  Object? raw,
  void Function(Object? message) post,
) {
  final task = raw! as _ModelCheckerWorkerPayload<S>;
  final checker = ModelChecker(
    maxStates: task.maxStates,
    maxDepth: task.maxDepth,
  );
  for (var i = 0; i < task.builders.length; i++) {
    final result = checker.verify<S>(task.builders[i]());
    post(<String, Object?>{
      'kind': 'result',
      'index': task.startIndex + i,
      'result': result,
    });
    if (task.stopOnFailure && !result.passed) return;
  }
  post(const <String, Object?>{'kind': 'done'});
}

void _suiteWorkerEntry<S>(Object? raw, void Function(Object? message) post) {
  final task = raw! as _SuiteWorkerPayload<S>;
  for (var i = 0; i < task.items.length; i++) {
    final item = task.items[i];
    final checker = ModelChecker(
      maxStates: item.maxStates,
      maxDepth: item.maxDepth,
    );
    final result = checker.verify<S>(item.buildModel());
    post(<String, Object?>{
      'kind': 'result',
      'index': task.startIndex + i,
      'result': result,
    });
  }
  post(const <String, Object?>{'kind': 'done'});
}

/// Parallel portfolio execution helpers for [ModelChecker].
extension ModelCheckerParallelExtension on ModelChecker {
  /// Evaluates a [ModelScenario] verification matrix concurrently across Dart
  /// VM isolates, returning [ModelSuiteReport.outcomes] in input order.
  ///
  /// Each scenario's `buildModel` factory and state type `S` must be sendable
  /// across isolates. On Web or when effective workers equal `1`, delegates to
  /// [ModelChecker.verifySuite]. When [artifactDir] is provided on IO
  /// platforms, writes the standard artifact bundle (`manifest.json`,
  /// `report.json`, `report.md`, and `scenarios.csv`) before returning.
  Future<ModelSuiteReport<S>> verifySuiteParallel<S>(
    String suiteName,
    List<ModelScenario<S>> scenarios, {
    int? workers,
    String? artifactDir,
    Map<String, String> sourceHashes = const {},
  }) async {
    final startedAt = artifactDir != null ? DateTime.now().toUtc() : null;
    if (scenarios.isEmpty) {
      final empty = ModelSuiteReport<S>(
        suiteName: suiteName,
        outcomes: const [],
      );
      if (artifactDir != null) {
        await writeTemporalArtifactBundle(
          empty.toArtifactBundle(
            startedAt: startedAt,
            sourceHashes: sourceHashes,
          ),
          directoryPath: artifactDir,
        );
      }
      return empty;
    }
    final requestedWorkers = workers ?? defaultParallelWorkers;
    if (requestedWorkers <= 0) {
      throw ArgumentError.value(
        requestedWorkers,
        'workers',
        'must be positive',
      );
    }

    final shards = partitionRuns(scenarios.length, requestedWorkers);
    if (shards.length == 1 || !supportsParallelIsolates) {
      return verifySuite<S>(
        suiteName,
        scenarios,
        artifactDir: artifactDir,
        sourceHashes: sourceHashes,
      );
    }

    if (artifactDir != null) {
      await writeTemporalArtifactManifest(
        TemporalArtifactManifest.running(
          name: suiteName,
          startedAt: startedAt,
          provenance: collectDefaultTemporalProvenance(),
          sourceHashes: sourceHashes,
        ),
        directoryPath: artifactDir,
      );
    }

    final rawResults = List<ModelCheckResult<S>?>.filled(
      scenarios.length,
      null,
    );

    await runParallelIsolates(
      workerCount: shards.length,
      buildPayload: (i) {
        final shard = shards[i];
        return (
          startIndex: shard.startRunIndex,
          items: [
            for (var j = shard.startRunIndex; j < shard.endRunIndex; j++)
              (
                buildModel: scenarios[j].buildModel,
                maxStates: scenarios[j].maxStates ?? maxStates,
                maxDepth: scenarios[j].maxDepth ?? maxDepth,
              ),
          ],
        );
      },
      entryPoint: _suiteWorkerEntry<S>,
      onMessage: (workerIndex, rawMsg, handles) {
        final msg = (rawMsg! as Map).cast<String, Object?>();
        final kind = msg['kind'] as String;
        if (kind == 'result') {
          final index = msg['index'] as int;
          rawResults[index] = msg['result']! as ModelCheckResult<S>;
          return;
        }
        if (kind == 'done') {
          handles[workerIndex].markDone();
        }
      },
    );

    final outcomes = <ModelScenarioOutcome<S>>[
      for (var i = 0; i < scenarios.length; i++)
        evaluateModelExpectation<S>(
          scenarioName: scenarios[i].name,
          expectation: scenarios[i].expectation,
          result: rawResults[i]!,
        ),
    ];
    final report = ModelSuiteReport<S>(
      suiteName: suiteName,
      outcomes: outcomes,
    );
    if (artifactDir != null) {
      await writeTemporalArtifactBundle(
        report.toArtifactBundle(
          startedAt: startedAt,
          sourceHashes: sourceHashes,
        ),
        directoryPath: artifactDir,
      );
    }
    return report;
  }

  /// Verifies all models built by [modelBuilders] concurrently across Dart VM
  /// isolates, returning results in the exact index order of [modelBuilders].
  ///
  /// Each builder must be sendable across isolates and its state type `S`
  /// contained in [ModelCheckResult.counterexample] must be sendable. On Web or
  /// when effective workers equal `1`, runs sequentially in-process.
  Future<List<ModelCheckResult<S>>> verifyAllParallel<S>(
    List<TemporalModel<S> Function()> modelBuilders, {
    int? workers,
  }) async {
    if (modelBuilders.isEmpty) return const [];
    final requestedWorkers = workers ?? defaultParallelWorkers;
    if (requestedWorkers <= 0) {
      throw ArgumentError.value(
        requestedWorkers,
        'workers',
        'must be positive',
      );
    }

    final shards = partitionRuns(modelBuilders.length, requestedWorkers);
    if (shards.length == 1 || !supportsParallelIsolates) {
      return List<ModelCheckResult<S>>.unmodifiable([
        for (final build in modelBuilders) verify<S>(build()),
      ]);
    }

    final results = List<ModelCheckResult<S>?>.filled(
      modelBuilders.length,
      null,
    );

    await runParallelIsolates(
      workerCount: shards.length,
      buildPayload: (i) {
        final shard = shards[i];
        return (
          startIndex: shard.startRunIndex,
          builders: modelBuilders.sublist(
            shard.startRunIndex,
            shard.endRunIndex,
          ),
          maxStates: maxStates,
          maxDepth: maxDepth,
          stopOnFailure: false,
        );
      },
      entryPoint: _modelCheckerWorkerEntry<S>,
      onMessage: (workerIndex, rawMsg, handles) {
        final msg = (rawMsg! as Map).cast<String, Object?>();
        final kind = msg['kind'] as String;
        if (kind == 'result') {
          final index = msg['index'] as int;
          results[index] = msg['result']! as ModelCheckResult<S>;
          return;
        }
        if (kind == 'done') {
          handles[workerIndex].markDone();
        }
      },
    );

    return List<ModelCheckResult<S>>.unmodifiable([
      for (final res in results) res!,
    ]);
  }

  /// Verifies [modelBuilders] concurrently across Dart VM isolates and cancels
  /// remaining workers as soon as any model returns `passed == false`.
  ///
  /// Returns the failing [ModelCheckResult], or `null` when every model passes.
  Future<ModelCheckResult<S>?> verifyUntilFailureParallel<S>(
    List<TemporalModel<S> Function()> modelBuilders, {
    int? workers,
  }) async {
    if (modelBuilders.isEmpty) return null;
    final requestedWorkers = workers ?? defaultParallelWorkers;
    if (requestedWorkers <= 0) {
      throw ArgumentError.value(
        requestedWorkers,
        'workers',
        'must be positive',
      );
    }

    final shards = partitionRuns(modelBuilders.length, requestedWorkers);
    if (shards.length == 1 || !supportsParallelIsolates) {
      for (final build in modelBuilders) {
        final res = verify<S>(build());
        if (!res.passed) return res;
      }
      return null;
    }

    ModelCheckResult<S>? firstFailure;

    await runParallelIsolates(
      workerCount: shards.length,
      buildPayload: (i) {
        final shard = shards[i];
        return (
          startIndex: shard.startRunIndex,
          builders: modelBuilders.sublist(
            shard.startRunIndex,
            shard.endRunIndex,
          ),
          maxStates: maxStates,
          maxDepth: maxDepth,
          stopOnFailure: true,
        );
      },
      entryPoint: _modelCheckerWorkerEntry<S>,
      onMessage: (workerIndex, rawMsg, handles) {
        final msg = (rawMsg! as Map).cast<String, Object?>();
        final kind = msg['kind'] as String;
        if (kind == 'result') {
          final result = msg['result']! as ModelCheckResult<S>;
          if (!result.passed && firstFailure == null) {
            firstFailure = result;
            handles[workerIndex].markDone();
            for (final h in handles) {
              if (h.workerIndex != workerIndex) h.cancel();
            }
          }
          return;
        }
        if (kind == 'done') {
          handles[workerIndex].markDone();
        }
      },
    );

    return firstFailure;
  }
}
