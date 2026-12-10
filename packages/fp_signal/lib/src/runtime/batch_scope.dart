part of 'engine.dart';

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

  static void bumpGlobalVersion() {
    _globalVersion++;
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
  static final List<_DerivedSignal<Object?>> _dirtyHeap =
      <_DerivedSignal<Object?>>[];
  static final List<_DerivedSignal<Object?>> _nextWaveDerived =
      <_DerivedSignal<Object?>>[];
  static final List<_DerivedSignal<Object?>> _detachedNodes =
      <_DerivedSignal<Object?>>[];
  static final List<int> _detachedCursors = <int>[];
  static bool _detachedStackInUse = false;

  static bool get isBatching => _batchDepth > 0;
  static bool get canPullMidFlush => _canPullMidFlush;
  static int get flushCommitEpoch => _flushCommitEpoch;

  static int nextPullVisitEpoch() => ++_pullVisitEpoch;
  static int nextDetachedVisitEpoch() => ++_detachedVisitEpoch;

  static void _heapPush(_DerivedSignal<Object?> node) {
    final rt = node._ensureRuntime();
    if (rt.enqueued) return;
    rt.enqueued = true;
    _dirtyHeap.add(node);
    var idx = _dirtyHeap.length - 1;
    while (idx > 0) {
      final parentIdx = (idx - 1) >> 1;
      final parent = _dirtyHeap[parentIdx];
      if (parent._rank <= node._rank) break;
      _dirtyHeap[idx] = parent;
      idx = parentIdx;
    }
    _dirtyHeap[idx] = node;
  }

  static _DerivedSignal<Object?> _heapPop() {
    final top = _dirtyHeap[0];
    final last = _dirtyHeap.removeLast();
    if (_dirtyHeap.isNotEmpty) {
      final length = _dirtyHeap.length;
      final rank = last._rank;
      var idx = 0;
      while (true) {
        final left = (idx << 1) + 1;
        if (left >= length) break;
        var smallest = left;
        final right = left + 1;
        if (right < length &&
            _dirtyHeap[right]._rank < _dirtyHeap[left]._rank) {
          smallest = right;
        }
        final child = _dirtyHeap[smallest];
        if (rank <= child._rank) break;
        _dirtyHeap[idx] = child;
        idx = smallest;
      }
      _dirtyHeap[idx] = last;
    }
    top._runtime?.enqueued = false;
    return top;
  }

  static R run<R>(R Function() fn) {
    _batchDepth++;
    var failed = false;
    var rejectedAsync = false;
    try {
      final result = fn();
      if (result is Future) {
        rejectedAsync = true;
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
      if (_batchDepth == 0 && !_isFlushing) {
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
  }

  static void _discardPendingSources() {
    try {
      final single = _singlePending;
      if (single != null) {
        single.discardStaged();
      }
      for (final source in _pendingSources) {
        source.discardStaged();
      }
    } finally {
      _singlePending = null;
      _pendingSources.clear();
    }
  }

  static void schedule(BatchSignalNotifiable<Object?> notifiable) {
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

  static void enqueueDerived(_DerivedSignal<Object?> node) {
    _heapPush(node);
    if (!_isFlushing && _batchDepth == 0) {
      _flushAllWaves();
    }
  }

  static void enqueueFromExternal(
    Iterable<_DerivedSignal<Object?>> dependents,
  ) {
    _flushCommitEpoch++;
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
    for (final node in dependents) {
      _heapPush(node);
    }
    if (!_isFlushing && _batchDepth == 0) {
      _flushAllWaves();
    }
  }

  static void ensureEnqueuedDuringFlush(_DerivedSignal<Object?> node) {
    assert(_isFlushing);
    _heapPush(node);
  }

  static void _flushAllWaves() {
    if (_isFlushing) return;
    _isFlushing = true;
    try {
      var wave = 0;
      while (_singlePending != null ||
          _pendingSources.isNotEmpty ||
          _dirtyHeap.isNotEmpty) {
        wave++;
        if (wave > _maxWaves) {
          throw StateError(
            'SignalBatch flush exceeded $_maxWaves re-entrant waves.',
          );
        }

        // Phase 1a: commit every scheduled source before any notification,
        // so a Phase 1b listener never pulls against a half-committed wave.
        _inPhase2 = false;
        _canPullMidFlush = false;
        _flushCommitEpoch++;
        while (_singlePending != null || _pendingSources.isNotEmpty) {
          if (_pendingSources.isEmpty) {
            final source = _singlePending!;
            final changed = source.commitBatch();
            _singlePending = null;
            _flushCommitEpoch++;
            if (changed) {
              _canPullMidFlush =
                  _singlePending == null && _pendingSources.isEmpty;
              source.notifyBatchListeners();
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
          for (var i = 0; i < _commitBuffer.length; i++) {
            final source = _commitBuffer[i];
            if (source.commitBatch()) {
              _changedBuffer.add(source);
            }
          }
          _commitBuffer.clear();
          _pendingSources.clear();
          _flushCommitEpoch++;

          // Phase 1b: notify the listeners of every changed source.
          for (var i = 0; i < _changedBuffer.length; i++) {
            _canPullMidFlush =
                _singlePending == null && _pendingSources.isEmpty;
            _changedBuffer[i].notifyBatchListeners();
          }
          _changedBuffer.clear();
        }

        // Phase 2: evaluate attached derived nodes in ascending rank order.
        _canPullMidFlush = true;
        _inPhase2 = true;
        while (_dirtyHeap.isNotEmpty) {
          final node = _heapPop();
          if (node._isAttached) {
            node._flushEvaluateWithChain();
          } else {
            node._runtime?.pendingNotify = false;
            node._releaseRuntimeIfIdle();
          }
        }
        _inPhase2 = false;
        _canPullMidFlush = false;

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
              _heapPush(node);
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
      if (_dirtyHeap.isNotEmpty) {
        for (final node in _dirtyHeap) {
          final rt = node._runtime;
          if (rt != null) {
            rt.enqueued = false;
            rt.pendingNotify = false;
            node._releaseRuntimeIfIdle();
          }
        }
        _dirtyHeap.clear();
      }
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
    }
  }
}

/// Process-wide adapter unifying plain external [Signal] instances as shared
/// rank-0 nodes so diamonds and batches deduplicate without leaking.
final class _ExternalSignalAdapter {
  _ExternalSignalAdapter._(this._source);

  static final Expando<_ExternalSignalAdapter> _adapters =
      Expando<_ExternalSignalAdapter>('fp_signal.external');

  /// Returns the shared adapter of the backing identity of [source], so the
  /// covariant [SignalBridge] views of one external source share one node.
  static _ExternalSignalAdapter of(Signal<Object?> source) {
    final identity = _backingIdentity(source);
    var adapter = _adapters[identity];
    if (adapter == null) {
      adapter = _ExternalSignalAdapter._(source);
      _adapters[identity] = adapter;
    }
    return adapter;
  }

  final Signal<Object?> _source;
  final Set<_DerivedSignal<Object?>> _dependents =
      LinkedHashSet<_DerivedSignal<Object?>>.identity();
  int _version = 0;

  int get version => _version;

  void attach(_DerivedSignal<Object?> dependent) {
    final wasEmpty = _dependents.isEmpty;
    _dependents.add(dependent);
    if (wasEmpty) {
      try {
        _source.addListener(_onSourceChanged);
      } catch (_) {
        // Leave no dependent behind, so a retry subscribes the source again.
        _dependents.remove(dependent);
        rethrow;
      }
    }
  }

  void detach(_DerivedSignal<Object?> dependent) {
    final removed = _dependents.remove(dependent);
    if (removed && _dependents.isEmpty) {
      _source.removeListener(_onSourceChanged);
    }
  }

  void _onSourceChanged() {
    _version++;
    if (_dependents.isNotEmpty) {
      _Scheduler.enqueueFromExternal(_dependents.toList(growable: false));
    }
  }
}
