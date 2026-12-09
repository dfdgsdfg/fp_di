import 'package:temporal_prop/model_checker.dart';

import 'isolate_pool.dart';
import 'parallel_config.dart';

typedef _ModelCheckerWorkerPayload<S> = ({
  int startIndex,
  List<TemporalModel<S> Function()> builders,
  int maxStates,
  int maxDepth,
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
  }
  post(const <String, Object?>{'kind': 'done'});
}

/// Parallel portfolio execution helpers for [ModelChecker].
extension ModelCheckerParallelExtension on ModelChecker {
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
