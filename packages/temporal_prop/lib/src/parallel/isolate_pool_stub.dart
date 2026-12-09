import 'dart:async';

/// Handle to a parallel worker supervised by [runParallelIsolates].
abstract interface class ParallelWorkerHandle {
  /// Zero-based index of this worker within the current batch.
  int get workerIndex;

  /// Marks this worker as finished cleanly so sibling cancellation skips it and
  /// `--pause-isolates-on-exit` VM coverage remains readable.
  void markDone();

  /// Terminates this worker immediately if it is still running.
  void cancel();
}

/// Default worker count used when callers omit `workers`.
///
/// Returns `1` on platforms without `dart:isolate` support (such as Web).
int get defaultParallelWorkers => 1;

/// Whether the current Dart runtime supports multi-Isolate workers.
bool get supportsParallelIsolates => false;

/// Sequential fallback entry point for platforms without `dart:isolate`.
Future<void> runParallelIsolates({
  required int workerCount,
  required Object? Function(int workerIndex) buildPayload,
  required FutureOr<void> Function(
    Object? payload,
    void Function(Object? message) post,
  )
  entryPoint,
  required void Function(
    int workerIndex,
    Object? message,
    List<ParallelWorkerHandle> workers,
  )
  onMessage,
}) {
  throw UnsupportedError(
    'Parallel isolates are unsupported on this platform; callers should '
    'execute sequentially when supportsParallelIsolates is false.',
  );
}
