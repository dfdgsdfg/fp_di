part of 'engine.dart';

/// Contract for a [Signal] that participates natively in [SignalBatch.run]
/// transactions, version-stamped memoization, and diamond flushes.
abstract interface class BatchSignalNotifiable<T> implements Signal<T> {
  /// Monotonic revision incremented whenever a committed change alters the
  /// value.
  int get version;

  /// Optional label used by static graph diagnostics.
  String? get debugLabel;

  /// Commits staged updates and notifies registered listeners when the active
  /// [SignalBatch.run] coordinator executes phase-1 (rank-0) flush.
  void flushBatch();
}

/// Coordinator hook for callers and [BatchSignalNotifiable] implementations.
abstract final class SignalBatch {
  /// True while execution is inside a [SignalBatch.run] transaction.
  static bool get isBatching => _Scheduler.isBatching;

  /// Executes [fn] inside an atomic reactive transaction.
  ///
  /// Downstream attached nodes and listeners defer evaluation and flush once in
  /// ascending topological rank order when the outermost [run] returns or
  /// throws.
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

  static final Set<BatchSignalNotifiable<Object?>> _pendingSources =
      LinkedHashSet<BatchSignalNotifiable<Object?>>.identity();
  static final Set<BatchSignalNotifiable<Object?>> _nextWaveSources =
      LinkedHashSet<BatchSignalNotifiable<Object?>>.identity();
  static final List<_DerivedSignal<Object?>> _dirtyHeap =
      <_DerivedSignal<Object?>>[];
  static final List<_DerivedSignal<Object?>> _nextWaveDerived =
      <_DerivedSignal<Object?>>[];

  static bool get isBatching => _batchDepth > 0;
  static bool get canPullMidFlush => _canPullMidFlush;
  static int get flushCommitEpoch => _flushCommitEpoch;

  static int nextPullVisitEpoch() => ++_pullVisitEpoch;
  static int nextDetachedVisitEpoch() => ++_detachedVisitEpoch;

  static void _heapPush(_DerivedSignal<Object?> node) {
    if (node._enqueued) return;
    node._enqueued = true;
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
    top._enqueued = false;
    return top;
  }

  static R run<R>(R Function() fn) {
    _batchDepth++;
    try {
      return fn();
    } finally {
      _batchDepth--;
      if (_batchDepth == 0 && !_isFlushing) {
        _flushAllWaves();
      }
    }
  }

  static void schedule(BatchSignalNotifiable<Object?> notifiable) {
    if (_isFlushing) {
      _nextWaveSources.add(notifiable);
      return;
    }
    _pendingSources.add(notifiable);
    if (_batchDepth == 0) {
      _flushAllWaves();
    }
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
        if (!node._enqueuedNextWave) {
          node._enqueuedNextWave = true;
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
      while (_pendingSources.isNotEmpty || _dirtyHeap.isNotEmpty) {
        wave++;
        if (wave > _maxWaves) {
          throw StateError(
            'SignalBatch flush exceeded $_maxWaves re-entrant waves.',
          );
        }

        // Phase 1a & 1b: commit built-in mutable signals before notifying so
        // mid-flush listeners never pull against a half-committed batch.
        _inPhase2 = false;
        _canPullMidFlush = false;
        _flushCommitEpoch++;
        while (_pendingSources.isNotEmpty) {
          final sources = _pendingSources.toList(growable: false);
          _pendingSources.clear();
          final builtInNotify = <MutableSignal<Object?>>[];
          final customSources = <BatchSignalNotifiable<Object?>>[];
          for (final source in sources) {
            if (source is MutableSignal<Object?>) {
              if (source._commitStaged()) {
                builtInNotify.add(source);
              }
            } else {
              customSources.add(source);
            }
          }
          _flushCommitEpoch++;
          for (var i = 0; i < customSources.length; i++) {
            final isLastCustom = i == customSources.length - 1;
            _canPullMidFlush =
                isLastCustom &&
                _pendingSources.isEmpty &&
                builtInNotify.isEmpty;
            _flushCommitEpoch++;
            customSources[i].flushBatch();
          }
          for (final notifier in builtInNotify) {
            _canPullMidFlush = _pendingSources.isEmpty;
            notifier.notifyListeners();
          }
        }

        // Phase 2: evaluate attached derived nodes in ascending rank order.
        _canPullMidFlush = true;
        _inPhase2 = true;
        while (_dirtyHeap.isNotEmpty) {
          final node = _heapPop();
          if (node._isAttached) {
            node._flushEvaluate();
          } else {
            node._pendingNotify = false;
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
            node._enqueuedNextWave = false;
            _heapPush(node);
          }
          _nextWaveDerived.clear();
        }
      }
    } finally {
      for (final node in _dirtyHeap) {
        node._enqueued = false;
        node._pendingNotify = false;
      }
      for (final node in _nextWaveDerived) {
        node._enqueuedNextWave = false;
        node._pendingNotify = false;
      }
      _pendingSources.clear();
      _nextWaveSources.clear();
      _dirtyHeap.clear();
      _nextWaveDerived.clear();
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

  static _ExternalSignalAdapter of(Signal<Object?> source) {
    var adapter = _adapters[source];
    if (adapter == null) {
      adapter = _ExternalSignalAdapter._(source);
      _adapters[source] = adapter;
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
      _source.addListener(_onSourceChanged);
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
