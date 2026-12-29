part of 'engine.dart';

/// Sentinel stored in `_DerivedRuntime.validatedGlobalVersion` when a node's
/// detached cache is invalid or tracks an external source.
const int _kUnvalidatedGlobalVersion = -2;

/// Sentinel stored in `_Scheduler._cleanGlobalVersion` while a batch or flush
/// is active so detached reads bypass the fast cache check.
const int _kDirtyGlobalVersion = -1;

/// Coordinator hook for callers and [BatchSignalNotifiable] implementations.
abstract final class SignalBatch {
  /// True while execution is inside a [SignalBatch.run] batch.
  static bool get isBatching => _Scheduler.isBatching;

  /// Executes [fn] inside a synchronous deferred coalescing batch.
  ///
  /// Writes to batch participants stage inside [fn], and downstream attached
  /// nodes and listeners defer evaluation. When the outermost [run] returns
  /// or throws, the scheduler flushes the staged writes once in ascending
  /// topological rank order. A batch is not a transaction: a throw inside
  /// [fn] does not roll back the staged writes, and the flush still commits
  /// them.
  ///
  /// [fn] must be synchronous. A callback that returns a [Future] throws an
  /// [ArgumentError]. When that batch is the outermost one and no flush is
  /// running, the scheduler discards its staged writes instead of committing
  /// them. A batch that a listener starts during a flush has already queued
  /// its writes for the next wave, and those writes still commit.
  ///
  /// When [fn] throws, its error propagates even if a listener also throws
  /// during the flush.
  static R run<R>(R Function() fn) => _Scheduler.run(fn);

  /// Schedules [notifiable] for the next rank-0 flush.
  ///
  /// Inside [SignalBatch.run], queues [notifiable] until the outermost batch
  /// exits. Outside [SignalBatch.run], immediately runs a scoped two-phase
  /// flush (phase 1 commits [notifiable], phase 2 recomputes downstream derived
  /// nodes once in topological rank order).
  static void schedule(BatchSignalNotifiable<Object?> notifiable) =>
      _Scheduler.schedule(notifiable);
}

/// Isolate-local two-phase topological flush coordinator.
abstract final class _Scheduler {
  static const int _maxWaves = 100;

  static int _batchDepth = 0;
  static bool _isFlushing = false;
  static bool _inPhase2 = false;
  static bool _canPullMidFlush = false;
  static int _flushCommitEpoch = 1;
  static int _pullVisitEpoch = 0;
  static int _detachedVisitEpoch = 0;
  static int _globalVersion = 0;

  /// Equals `_globalVersion` when neither a batch nor a flush is active, and
  /// `-1` otherwise, letting detached reads validate with one int check.
  static int _cleanGlobalVersion = 0;

  static void bumpGlobalVersion() {
    _globalVersion++;
    if (_activeDetachedReadEpoch != 0) {
      _activeDetachedReadEpoch = ++_detachedVisitEpoch;
    }
    if (_batchDepth == 0 && !_isFlushing) {
      _cleanGlobalVersion = _globalVersion;
    }
  }

  static void invalidateActiveDetachedReadEpoch() {
    if (_activeDetachedReadEpoch != 0) {
      _activeDetachedReadEpoch = ++_detachedVisitEpoch;
    }
    _batchReadMemo?.clear();
  }

  @pragma('vm:prefer-inline')
  static void _syncCleanGlobalVersion() {
    _cleanGlobalVersion = (_batchDepth == 0 && !_isFlushing)
        ? _globalVersion
        : _kDirtyGlobalVersion;
  }

  /// Visit epoch of the outermost detached `.value` read in progress, or `0`.
  ///
  /// A nested detached read from inside a transform reuses this epoch, so
  /// each node validates at most once for each outermost read.
  static int _activeDetachedReadEpoch = 0;

  /// Memo of the detached values that one outermost read computes inside a
  /// batch, or `null`.
  ///
  /// The outermost detached read inside [SignalBatch.run] owns the memo and
  /// clears it when it returns or throws.
  static Map<_DerivedSignal<Object?>, Object?>? _batchReadMemo;

  static BatchSignalNotifiable<Object?>? _singlePending;
  static final Set<BatchSignalNotifiable<Object?>> _pendingSources =
      LinkedHashSet<BatchSignalNotifiable<Object?>>.identity();
  static final Set<BatchSignalNotifiable<Object?>> _nextWaveSources =
      LinkedHashSet<BatchSignalNotifiable<Object?>>.identity();
  static final List<BatchSignalNotifiable<Object?>> _commitBuffer =
      <BatchSignalNotifiable<Object?>>[];
  static final List<BatchSignalNotifiable<Object?>> _changedBuffer =
      <BatchSignalNotifiable<Object?>>[];
  static final _DirtyQueue _dirtyQueue = _DirtyQueue();
  static final List<_DerivedSignal<Object?>> _nextWaveDerived =
      <_DerivedSignal<Object?>>[];
  static final List<_DerivedSignal<Object?>> _detachedNodes =
      <_DerivedSignal<Object?>>[];
  static final List<int> _detachedCursors = <int>[];
  static bool _detachedStackInUse = false;

  static bool get isBatching => _batchDepth > 0;
  static bool get canPullMidFlush => _canPullMidFlush && _batchDepth == 0;
  static int get flushCommitEpoch => _flushCommitEpoch;
  static int get activeDetachedReadEpoch => _activeDetachedReadEpoch;
  static int get minDirtyRank => _dirtyQueue.minRank;

  @pragma('vm:prefer-inline')
  static bool get isFlushing => _isFlushing;

  static int nextPullVisitEpoch() => ++_pullVisitEpoch;
  static int nextDetachedVisitEpoch() => ++_detachedVisitEpoch;

  static T runDetachedRead<T>(T Function(int epoch) body) {
    final epoch = ++_detachedVisitEpoch;
    _activeDetachedReadEpoch = epoch;
    try {
      return body(epoch);
    } finally {
      _activeDetachedReadEpoch = 0;
    }
  }

  static T runDetachedBatchMemo<T>(
    T Function(Map<_DerivedSignal<Object?>, Object?> memo) body,
  ) {
    final outer = _batchReadMemo;
    if (outer != null) {
      return body(outer);
    }
    final memo = Map<_DerivedSignal<Object?>, Object?>.identity();
    _batchReadMemo = memo;
    try {
      return body(memo);
    } finally {
      _batchReadMemo = null;
    }
  }

  static void withDetachedTraversal(
    void Function(List<_DerivedSignal<Object?>> nodes, List<int> cursors) body,
  ) {
    final usePool = !_detachedStackInUse;
    final List<_DerivedSignal<Object?>> nodes;
    final List<int> cursors;
    if (usePool) {
      _detachedStackInUse = true;
      nodes = _detachedNodes;
      cursors = _detachedCursors;
    } else {
      nodes = <_DerivedSignal<Object?>>[];
      cursors = <int>[];
    }
    try {
      body(nodes, cursors);
    } finally {
      if (usePool) {
        nodes.clear();
        cursors.clear();
        _detachedStackInUse = false;
      }
    }
  }

  static bool _rejectedAsyncInBatch = false;

  static R run<R>(R Function() fn) {
    _batchDepth++;
    _cleanGlobalVersion = _kDirtyGlobalVersion;
    var failed = false;
    try {
      final result = fn();
      if (result is Future) {
        _rejectedAsyncInBatch = true;
        throw ArgumentError(
          'SignalBatch.run requires a synchronous callback; async/Future '
          'callbacks break batch boundaries.',
        );
      }
      return result;
    } catch (_) {
      failed = true;
      rethrow;
    } finally {
      _batchDepth--;
      if (_batchDepth == 0) {
        final rejectedAsync = _rejectedAsyncInBatch;
        _rejectedAsyncInBatch = false;
        if (!_isFlushing) {
          if (rejectedAsync) {
            // Do not commit the writes staged before the first `await`. Still
            // flush, so nodes queued by external changes or attaches settle.
            _discardPendingSources();
          }
          if (failed) {
            // The flush resets scheduler state in its own `finally`. A listener
            // error from the flush must not mask the callback error, which
            // propagates when this `finally` completes normally.
            try {
              _flushAllWaves();
            } catch (_) {}
          } else {
            _flushAllWaves();
          }
        }
      }
      _syncCleanGlobalVersion();
    }
  }

  @pragma('vm:never-inline')
  static void _discardPendingSources() {
    final single = _singlePending;
    _singlePending = null;
    if (single != null) {
      try {
        single.discardStaged();
      } catch (_) {}
    }
    if (_pendingSources.isEmpty) return;
    try {
      for (final source in _pendingSources) {
        try {
          source.discardStaged();
        } catch (_) {}
      }
    } finally {
      _pendingSources.clear();
    }
  }

  @pragma('vm:prefer-inline')
  static void schedule(BatchSignalNotifiable<Object?> notifiable) {
    _batchReadMemo?.clear();
    if (_isFlushing) {
      _nextWaveSources.add(notifiable);
      return;
    }
    if (_pendingSources.isEmpty) {
      final single = _singlePending;
      if (single == null) {
        _singlePending = notifiable;
      } else if (!identical(single, notifiable)) {
        _pendingSources.add(single);
        _singlePending = null;
        _pendingSources.add(notifiable);
      }
    } else {
      _pendingSources.add(notifiable);
    }
    if (_batchDepth == 0) {
      _flushAllWaves();
    }
  }

  /// Removes [notifiable] from the pending and next-wave source queues.
  static void unschedule(BatchSignalNotifiable<Object?> notifiable) {
    if (identical(_singlePending, notifiable)) {
      _singlePending = null;
    }
    _pendingSources.remove(notifiable);
    _nextWaveSources.remove(notifiable);
  }

  @pragma('vm:prefer-inline')
  static void flushIfNeeded() {
    if (!_isFlushing && _batchDepth == 0) {
      _flushAllWaves();
    }
  }

  static void enqueueDerived(_DerivedSignal<Object?> node) {
    _dirtyQueue.enqueue(node);
    flushIfNeeded();
  }

  static void enqueueOnBatchAttach(_DerivedSignal<Object?> node) {
    if (_isFlushing) {
      final rt = node._ensureRuntime();
      if (!rt.enqueuedNextWave) {
        rt.enqueuedNextWave = true;
        _nextWaveDerived.add(node);
      }
      return;
    }
    enqueueDerived(node);
  }

  static void enqueueFromExternal(
    Iterable<_DerivedSignal<Object?>> dependents,
  ) {
    invalidateActiveDetachedReadEpoch();
    if (_inPhase2) {
      for (final node in dependents) {
        final rt = node._ensureRuntime();
        if (!rt.enqueuedNextWave) {
          rt.enqueuedNextWave = true;
          _nextWaveDerived.add(node);
        }
      }
      return;
    }
    _flushCommitEpoch++;
    for (final node in dependents) {
      _dirtyQueue.enqueue(node);
    }
    flushIfNeeded();
  }

  static void ensureEnqueuedDuringFlush(_DerivedSignal<Object?> node) {
    assert(_isFlushing);
    _dirtyQueue.enqueue(node);
  }

  @pragma('vm:never-inline')
  static void _flushAllWaves() {
    if (_isFlushing) return;
    _isFlushing = true;
    _cleanGlobalVersion = _kDirtyGlobalVersion;
    try {
      var wave = 0;
      while (_singlePending != null ||
          _pendingSources.isNotEmpty ||
          _dirtyQueue.isNotEmpty) {
        wave++;
        if (wave > _maxWaves) {
          throw StateError(
            'SignalBatch flush exceeded $_maxWaves re-entrant waves.',
          );
        }

        Object? waveError;
        StackTrace? waveStackTrace;

        // Phase 1a: commit every scheduled source before any notification,
        // so a Phase 1b listener never pulls against a half-committed wave.
        _inPhase2 = false;
        _canPullMidFlush = false;
        _flushCommitEpoch++;
        while (_singlePending != null || _pendingSources.isNotEmpty) {
          if (_pendingSources.isEmpty) {
            final source = _singlePending!;
            _singlePending = null;
            final beforeVersion = source.version;
            final bool changed;
            try {
              changed = source.commitBatch();
            } catch (error, stackTrace) {
              waveError ??= error;
              waveStackTrace ??= stackTrace;
              try {
                source.discardStaged();
              } catch (_) {}
              break;
            }
            if (source.version != beforeVersion) {
              bumpGlobalVersion();
            }
            _flushCommitEpoch++;
            if (changed) {
              _canPullMidFlush =
                  _singlePending == null && _pendingSources.isEmpty;
              try {
                source.notifyBatchListeners();
              } catch (error, stackTrace) {
                waveError ??= error;
                waveStackTrace ??= stackTrace;
              }
            }
            continue;
          }

          if (_singlePending != null) {
            _pendingSources.add(_singlePending!);
            _singlePending = null;
          }

          // The sources stay in `_pendingSources` until all of them commit,
          // so an abort can still discard the values that did not commit.
          _commitBuffer.addAll(_pendingSources);
          _changedBuffer.clear();
          var commitFailed = false;
          for (var i = 0; i < _commitBuffer.length; i++) {
            final source = _commitBuffer[i];
            final beforeVersion = source.version;
            final bool changed;
            try {
              changed = source.commitBatch();
            } catch (error, stackTrace) {
              waveError ??= error;
              waveStackTrace ??= stackTrace;
              commitFailed = true;
              break;
            }
            if (changed) {
              _changedBuffer.add(source);
            }
            if (source.version != beforeVersion) {
              bumpGlobalVersion();
            }
          }
          _commitBuffer.clear();
          if (commitFailed) {
            _discardPendingSources();
          } else {
            _pendingSources.clear();
          }
          _flushCommitEpoch++;

          // Phase 1b: notify the listeners of every changed source.
          for (var i = 0; i < _changedBuffer.length; i++) {
            _canPullMidFlush =
                _singlePending == null && _pendingSources.isEmpty;
            try {
              _changedBuffer[i].notifyBatchListeners();
            } catch (error, stackTrace) {
              waveError ??= error;
              waveStackTrace ??= stackTrace;
            }
          }
          _changedBuffer.clear();
          if (commitFailed) {
            break;
          }
        }

        // Phase 2: evaluate attached derived nodes in ascending rank order.
        _canPullMidFlush = true;
        _inPhase2 = true;
        while (_dirtyQueue.isNotEmpty) {
          final node = _dirtyQueue.popMin();
          if (node._isAttached) {
            try {
              node._flushEvaluateWithChain();
            } catch (error, stackTrace) {
              waveError ??= error;
              waveStackTrace ??= stackTrace;
            }
          } else {
            node._runtime?.pendingNotify = false;
            node._releaseRuntimeIfIdle();
          }
        }
        _inPhase2 = false;
        _canPullMidFlush = false;

        if (waveError != null) {
          Error.throwWithStackTrace(waveError, waveStackTrace!);
        }

        if (_nextWaveSources.isNotEmpty) {
          _pendingSources.addAll(_nextWaveSources);
          _nextWaveSources.clear();
        }
        if (_nextWaveDerived.isNotEmpty) {
          for (final node in _nextWaveDerived) {
            final rt = node._runtime;
            if (rt != null) {
              rt.enqueuedNextWave = false;
            }
            if (node._isAttached) {
              _dirtyQueue.enqueue(node);
            } else {
              node._releaseRuntimeIfIdle();
            }
          }
          _nextWaveDerived.clear();
        }
      }
    } finally {
      // Abort cleanup (Listenable model in
      // verification/test/tla_port_listenable_test.dart: staged writes are
      // discarded so a staged value that did not commit must not resurrect in a
      // later batch). The sets are empty after a completed flush. An error
      // from `discardStaged` must not replace the error of the abort.
      final single = _singlePending;
      if (single != null) {
        _singlePending = null;
        try {
          single.discardStaged();
        } catch (_) {}
      }
      if (_pendingSources.isNotEmpty) {
        for (final source in _pendingSources) {
          try {
            source.discardStaged();
          } catch (_) {}
        }
        _pendingSources.clear();
      }
      if (_nextWaveSources.isNotEmpty) {
        for (final source in _nextWaveSources) {
          try {
            source.discardStaged();
          } catch (_) {}
        }
        _nextWaveSources.clear();
      }
      if (_commitBuffer.isNotEmpty) {
        _commitBuffer.clear();
      }
      if (_changedBuffer.isNotEmpty) {
        _changedBuffer.clear();
      }
      _dirtyQueue.clearOnAbort();
      if (_nextWaveDerived.isNotEmpty) {
        for (final node in _nextWaveDerived) {
          final rt = node._runtime;
          if (rt != null) {
            rt.enqueuedNextWave = false;
            rt.pendingNotify = false;
            node._releaseRuntimeIfIdle();
          }
        }
        _nextWaveDerived.clear();
      }
      _flushCommitEpoch++;
      _inPhase2 = false;
      _canPullMidFlush = false;
      _isFlushing = false;
      _syncCleanGlobalVersion();
    }
  }
}
