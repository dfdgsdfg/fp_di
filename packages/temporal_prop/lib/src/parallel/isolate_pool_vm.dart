import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'parallel_config.dart';

/// Handle to a parallel VM isolate supervised by [runParallelIsolates].
abstract interface class ParallelWorkerHandle {
  /// Zero-based index of this worker within the current batch.
  int get workerIndex;

  /// Marks this worker as finished cleanly so sibling cancellation skips it and
  /// `--pause-isolates-on-exit` VM coverage remains readable.
  void markDone();

  /// Terminates this worker immediately if it is still running.
  void cancel();
}

/// Default worker count used when callers omit `workers` on the Dart VM.
int get defaultParallelWorkers => max(1, Platform.numberOfProcessors - 1);

/// Whether the current Dart runtime supports multi-Isolate workers.
bool get supportsParallelIsolates => true;

final class _VmWorkerHandle implements ParallelWorkerHandle {
  @override
  final int workerIndex;

  Isolate? isolate;
  bool done = false;
  bool cancelled = false;

  _VmWorkerHandle(this.workerIndex);

  @override
  void markDone() {
    done = true;
  }

  @override
  void cancel() {
    if (done || cancelled) return;
    cancelled = true;
    isolate?.kill(priority: Isolate.immediate);
  }
}

final class _WorkerControlDone {
  const _WorkerControlDone();
}

final class _WorkerControlError {
  final String error;
  final String stackTrace;

  const _WorkerControlError(this.error, this.stackTrace);
}

@pragma('vm:entry-point')
Future<void> _workerTrampoline(
  (
    SendPort coordinatorPort,
    int workerIndex,
    Object? payload,
    FutureOr<void> Function(Object? payload, void Function(Object? msg) post)
    entryPoint,
  )
  init,
) async {
  final (coordinatorPort, workerIndex, payload, entryPoint) = init;
  void post(Object? msg) {
    coordinatorPort.send((workerIndex, msg));
  }

  try {
    await entryPoint(payload, post);
    coordinatorPort.send((workerIndex, const _WorkerControlDone()));
  } catch (err, st) {
    coordinatorPort.send((workerIndex, _WorkerControlError('$err', '$st')));
  }
}

/// Spawns [workerCount] Dart VM isolates running [entryPoint] in parallel and
/// routes worker messages through [onMessage] until every worker is marked done
/// or cancelled.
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
}) async {
  final messagePort = ReceivePort();
  final errorPort = ReceivePort();
  final handles = List<_VmWorkerHandle>.generate(
    workerCount,
    _VmWorkerHandle.new,
    growable: false,
  );
  final completer = Completer<void>();

  void failWith(Object error, [StackTrace? st]) {
    if (!completer.isCompleted) {
      completer.completeError(error, st ?? StackTrace.current);
    }
  }

  void checkBatchComplete() {
    if (completer.isCompleted) return;
    final allSettled = handles.every((h) => h.done || h.cancelled);
    if (allSettled) {
      completer.complete();
    }
  }

  late final StreamSubscription<dynamic> msgSub;
  late final StreamSubscription<dynamic> errSub;

  msgSub = messagePort.listen((raw) {
    if (completer.isCompleted) return;
    if (raw is! (int, Object?)) return;
    final (workerIndex, msg) = raw;
    final handle = handles[workerIndex];
    if (handle.done || handle.cancelled) {
      checkBatchComplete();
      return;
    }

    if (msg is _WorkerControlError) {
      handle.markDone();
      failWith(
        ParallelIsolateError(
          'Parallel worker isolate #$workerIndex threw: ${msg.error}\n'
          '${msg.stackTrace}',
          cause: msg.error,
        ),
      );
      return;
    }

    if (msg is _WorkerControlDone) {
      // Entry point returned without marking the worker settled via onMessage.
      if (!handle.done && !handle.cancelled) {
        handle.markDone();
        failWith(
          ParallelIsolateError(
            'Parallel worker isolate #$workerIndex exited without sending a '
            'terminal result.',
          ),
        );
      } else {
        checkBatchComplete();
      }
      return;
    }

    try {
      onMessage(workerIndex, msg, handles);
      checkBatchComplete();
    } catch (err, st) {
      failWith(err, st);
    }
  });

  errSub = errorPort.listen((raw) {
    if (completer.isCompleted) return;
    final detail = raw is List && raw.length >= 2
        ? '${raw[0]}\n${raw[1]}'
        : '$raw';
    failWith(
      ParallelIsolateError(
        'Parallel worker isolate crashed: $detail',
        cause: raw,
      ),
    );
  });

  try {
    for (var i = 0; i < workerCount; i++) {
      final payload = buildPayload(i);
      try {
        handles[i].isolate = await Isolate.spawn(
          _workerTrampoline,
          (messagePort.sendPort, i, payload, entryPoint),
          onError: errorPort.sendPort,
          errorsAreFatal: true,
          debugName: 'temporal_prop_worker_$i',
        );
      } on ArgumentError catch (err, st) {
        Error.throwWithStackTrace(
          ParallelIsolateError(
            'Cannot send parallel runner closure or payload across an Isolate. '
            'Pass top-level or static builder functions (buildGen, '
            'buildGenerator, modelBuilders) and sendable property callbacks, '
            'or pass workers: 1 for sequential execution.\n'
            'Cause: $err',
            cause: err,
          ),
          st,
        );
      }
    }

    await completer.future;
  } finally {
    // Preserve completed isolates intact for `--pause-isolates-on-exit` VM
    // coverage; terminate only still-running cancelled or aborted workers.
    for (final handle in handles) {
      if (!handle.done && !handle.cancelled) {
        handle.cancel();
      }
    }
    await msgSub.cancel();
    await errSub.cancel();
    messagePort.close();
    errorPort.close();
  }
}
