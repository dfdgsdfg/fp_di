/// Policy controlling failure selection when running property trials across
/// multiple isolates.
enum ParallelFailurePolicy {
  /// Stop all active sibling isolates as soon as any worker detects a failure.
  ///
  /// Minimizes wall-clock latency when locating any failing counterexample.
  failFast,

  /// Select the failing trial with the smallest global `runIndex`.
  ///
  /// Cancels shards starting strictly after the best observed failing index and
  /// preserves the exact failing trial index of single-isolate execution.
  lowestRunIndex,
}

/// Raised when a parallel isolate fails to spawn (for example due to a
/// captured non-sendable closure) or terminates with an uncaught worker error.
final class ParallelIsolateError extends StateError {
  /// Underlying error object reported during spawn or execution, if available.
  final Object? cause;

  /// Creates a [ParallelIsolateError] with an actionable [message].
  ParallelIsolateError(super.message, {this.cause});
}

/// Contiguous run-index shard `[startRunIndex, endRunIndex)` assigned to one
/// parallel worker.
final class ParallelShardRange {
  /// Zero-based index of the worker assigned to this shard.
  final int workerIndex;

  /// Inclusive starting global trial index.
  final int startRunIndex;

  /// Exclusive ending global trial index.
  final int endRunIndex;

  /// Creates an immutable shard range.
  const ParallelShardRange({
    required this.workerIndex,
    required this.startRunIndex,
    required this.endRunIndex,
  });

  /// Number of trials in this shard (`endRunIndex - startRunIndex`).
  int get length => endRunIndex - startRunIndex;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ParallelShardRange &&
          workerIndex == other.workerIndex &&
          startRunIndex == other.startRunIndex &&
          endRunIndex == other.endRunIndex;

  @override
  int get hashCode => Object.hash(workerIndex, startRunIndex, endRunIndex);

  @override
  String toString() =>
      'ParallelShardRange(worker=$workerIndex, [$startRunIndex, $endRunIndex))';
}

/// Partitions `[0, runs)` into contiguous shards for up to [workers] workers.
///
/// Clamps the effective worker count to `[1, runs]` and distributes remainder
/// trials evenly across the leading shards.
List<ParallelShardRange> partitionRuns(int runs, int workers) {
  if (runs <= 0) {
    throw ArgumentError.value(runs, 'runs', 'must be positive');
  }
  if (workers <= 0) {
    throw ArgumentError.value(workers, 'workers', 'must be positive');
  }

  final effectiveWorkers = workers > runs ? runs : workers;
  final base = runs ~/ effectiveWorkers;
  final remainder = runs % effectiveWorkers;

  final shards = <ParallelShardRange>[];
  var cursor = 0;
  for (var i = 0; i < effectiveWorkers; i++) {
    final size = base + (i < remainder ? 1 : 0);
    shards.add(
      ParallelShardRange(
        workerIndex: i,
        startRunIndex: cursor,
        endRunIndex: cursor + size,
      ),
    );
    cursor += size;
  }
  return List<ParallelShardRange>.unmodifiable(shards);
}
