import 'dart:async';
import 'dart:math';

/// Deterministic controller for pending fake async operations during stateful
/// property-based testing.
///
/// Fake use cases / repositories register pending futures through [schedule].
/// The PBT runner can then interleave UI/VM events with out-of-order async
/// completions (success or error) and deterministically shrink any failing
/// interleaving.
final class AsyncFuzzController {
  final List<_PendingAsyncOp> _pending = <_PendingAsyncOp>[];
  final Future<void> Function()? _flush;

  /// Creates an [AsyncFuzzController].
  ///
  /// Custom test harnesses (such as `widgetPropertyTest` inside `FakeAsync`)
  /// can supply [flush] to pump microtasks and pending frames between async
  /// completions without calling `Future.delayed`.
  AsyncFuzzController({Future<void> Function()? flush}) : _flush = flush;

  Future<void> _flushPending() => _flush?.call() ?? flushMicrotasks();

  /// Number of pending operations awaiting completion.
  int get pendingCount => _pending.length;

  /// Whether any pending operations are awaiting completion.
  bool get hasPending => _pending.isNotEmpty;

  /// Labels of all currently pending operations in queue order.
  List<String> get pendingLabels =>
      List<String>.unmodifiable([for (final op in _pending) op.label]);

  /// Registers a pending async operation that resolves when the PBT runner
  /// completes it via [completeAt], [completeRandom], or [drainAll].
  /// Factory exceptions settle the returned future with the exception.
  /// Actions must detach futures that depend on controller completion.
  Future<T> schedule<T>(
    String label,
    T Function() onSuccess, {
    Object Function()? onError,
  }) {
    final completer = Completer<T>();
    _pending.add(
      _PendingAsyncOp(
        label: label,
        resolveSuccess: () {
          if (!completer.isCompleted) {
            try {
              completer.complete(onSuccess());
            } catch (error, stack) {
              completer.completeError(error, stack);
            }
          }
        },
        resolveError: onError == null
            ? null
            : () {
                if (!completer.isCompleted) {
                  try {
                    completer.completeError(onError());
                  } catch (error, stack) {
                    completer.completeError(error, stack);
                  }
                }
              },
      ),
    );
    return completer.future;
  }

  /// Completes the pending operation at [index] (clamped safely if shrinking
  /// altered queue length) and yields microtasks so continuations execute.
  Future<String?> completeAt(int index, {bool asError = false}) async {
    if (_pending.isEmpty) return null;
    final clamped = index % _pending.length;
    final op = _pending.removeAt(clamped);
    if (asError && op.resolveError != null) {
      op.resolveError!();
      await _flushPending();
      return '${op.label} [error]';
    }
    op.resolveSuccess();
    await _flushPending();
    return op.label;
  }

  /// Completes a randomly chosen pending operation.
  Future<String?> completeRandom(Random rng, {double errorProbability = 0.2}) {
    if (_pending.isEmpty) return Future<String?>.value(null);
    final index = rng.nextInt(_pending.length);
    final asError = rng.nextDouble() < errorProbability;
    return completeAt(index, asError: asError);
  }

  /// Completes all remaining pending operations in FIFO order, flushing
  /// microtasks after each completion, stopping early when [stopWhen] returns
  /// `true`.
  ///
  /// By default, bounds draining by [maxRounds] wave rounds so fan-out VMs
  /// with many non-respawning operations drain cleanly while infinite
  /// re-spawning loops still fail loudly with [StateError]. When
  /// [maxIterations] is explicitly provided, it caps total individual
  /// completions.
  Future<void> drainAll({
    int maxRounds = 64,
    int? maxIterations,
    bool Function()? stopWhen,
  }) async {
    bool shouldStop() => stopWhen?.call() ?? false;
    if (shouldStop()) return;

    if (maxIterations != null) {
      var count = 0;
      while (_pending.isNotEmpty && count < maxIterations) {
        if (shouldStop()) return;
        await completeAt(0);
        if (shouldStop()) return;
        count++;
      }
      await _flushPending();
      if (shouldStop()) return;
      if (hasPending) {
        throw StateError(
          'Incomplete async drain after $maxIterations completions: '
          '$pendingCount pending',
        );
      }
      return;
    }

    var round = 0;
    while (_pending.isNotEmpty && round < maxRounds) {
      final waveSize = _pending.length;
      for (var i = 0; i < waveSize && _pending.isNotEmpty; i++) {
        if (shouldStop()) return;
        await completeAt(0);
        if (shouldStop()) return;
      }
      await _flushPending();
      if (shouldStop()) return;
      round++;
    }
    if (shouldStop()) return;
    if (hasPending) {
      throw StateError(
        'Incomplete async drain after $maxRounds rounds: '
        '$pendingCount pending',
      );
    }
  }

  /// Flushes queued microtasks so `async`/`await` continuations settle.
  static Future<void> flushMicrotasks({int rounds = 4}) async {
    for (var i = 0; i < rounds; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }
}

final class _PendingAsyncOp {
  final String label;
  final void Function() resolveSuccess;
  final void Function()? resolveError;

  _PendingAsyncOp({
    required this.label,
    required this.resolveSuccess,
    this.resolveError,
  });
}
