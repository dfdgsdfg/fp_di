part of 'engine.dart';

/// Contract for a [ValueListenable] that participates natively in
/// [ListenableBatch.run] transactions, version-stamped memoization, and diamond
/// flushes.
abstract interface class BatchValueNotifiable<T> implements ValueListenable<T> {
  /// Monotonic revision incremented whenever a committed change alters the
  /// value.
  int get version;

  /// Optional label used by static graph diagnostics.
  String? get debugLabel;

  /// Commits staged updates and notifies registered listeners when the active
  /// [ListenableBatch.run] coordinator executes phase-1 (rank-0) flush.
  void flushBatch();
}

/// Coordinator hook used by callers and [BatchValueNotifiable] implementations.
abstract final class ListenableBatch {
  /// True while execution is inside a [ListenableBatch.run] transaction.
  static bool get isBatching => _Scheduler.isBatching;

  /// Executes [fn] inside an atomic reactive transaction.
  ///
  /// Downstream attached nodes and listeners defer evaluation and flush once in
  /// ascending topological rank order when the outermost [run] returns or
  /// throws.
  static R run<R>(R Function() fn) => _Scheduler.run(fn);

  /// Schedules [notifiable] for the next rank-0 flush.
  ///
  /// Inside [ListenableBatch.run], queues [notifiable] until the outermost
  /// batch exits. Outside [ListenableBatch.run], immediately runs a scoped
  /// two-phase flush (phase 1 commits [notifiable], phase 2 recomputes
  /// downstream derived nodes once in topological rank order).
  static void schedule(BatchValueNotifiable<Object?> notifiable) =>
      _Scheduler.schedule(notifiable);
}

/// Isolate-local two-phase topological flush coordinator.
abstract final class _Scheduler {
  static const int _maxWaves = 100;

  static int _batchDepth = 0;
  static bool _isFlushing = false;
  static bool _inPhase2 = false;
  static bool _canPullMidFlush = false;

  static final Set<BatchValueNotifiable<Object?>> _pendingSources =
      LinkedHashSet<BatchValueNotifiable<Object?>>.identity();
  static final Set<BatchValueNotifiable<Object?>> _nextWaveSources =
      LinkedHashSet<BatchValueNotifiable<Object?>>.identity();
  static final Set<_DerivedValueListenable<Object?>> _dirtyDerived =
      LinkedHashSet<_DerivedValueListenable<Object?>>.identity();
  static final Set<_DerivedValueListenable<Object?>> _nextWaveDerived =
      LinkedHashSet<_DerivedValueListenable<Object?>>.identity();

  static bool get isBatching => _batchDepth > 0;
  static bool get canPullMidFlush => _canPullMidFlush;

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

  static void schedule(BatchValueNotifiable<Object?> notifiable) {
    if (_isFlushing) {
      _nextWaveSources.add(notifiable);
      return;
    }
    _pendingSources.add(notifiable);
    if (_batchDepth == 0) {
      _flushAllWaves();
    }
  }

  static void enqueueDerived(_DerivedValueListenable<Object?> node) {
    if (_isFlushing) {
      _dirtyDerived.add(node);
      return;
    }
    _dirtyDerived.add(node);
    if (_batchDepth == 0) {
      _flushAllWaves();
    }
  }

  static void enqueueFromExternal(
    Iterable<_DerivedValueListenable<Object?>> dependents,
  ) {
    if (_inPhase2) {
      _nextWaveDerived.addAll(dependents);
      return;
    }
    _dirtyDerived.addAll(dependents);
    if (!_isFlushing && _batchDepth == 0) {
      _flushAllWaves();
    }
  }

  static void ensureEnqueuedDuringFlush(_DerivedValueListenable<Object?> node) {
    assert(_isFlushing);
    _dirtyDerived.add(node);
  }

  static void _flushAllWaves() {
    if (_isFlushing) return;
    _isFlushing = true;
    try {
      var wave = 0;
      while (_pendingSources.isNotEmpty || _dirtyDerived.isNotEmpty) {
        wave++;
        if (wave > _maxWaves) {
          throw StateError(
            'ListenableBatch flush exceeded $_maxWaves re-entrant waves.',
          );
        }

        // Phase 1a & 1b: commit built-in notifiers before notifying so
        // mid-flush listeners never pull against a half-committed batch.
        _inPhase2 = false;
        _canPullMidFlush = false;
        while (_pendingSources.isNotEmpty) {
          final sources = _pendingSources.toList(growable: false);
          _pendingSources.clear();
          final builtInNotify = <BatchValueNotifier<Object?>>[];
          final customSources = <BatchValueNotifiable<Object?>>[];
          for (final source in sources) {
            if (source is BatchValueNotifier<Object?>) {
              if (source._commitStaged()) {
                builtInNotify.add(source);
              }
            } else {
              customSources.add(source);
            }
          }
          for (var i = 0; i < customSources.length; i++) {
            final isLastCustom = i == customSources.length - 1;
            _canPullMidFlush =
                isLastCustom &&
                _pendingSources.isEmpty &&
                builtInNotify.isEmpty;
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
        while (_dirtyDerived.isNotEmpty) {
          var minRank = _dirtyDerived.first._rank;
          for (final node in _dirtyDerived) {
            if (node._rank < minRank) {
              minRank = node._rank;
            }
          }
          final layer = <_DerivedValueListenable<Object?>>[];
          for (final node in _dirtyDerived) {
            if (node._rank == minRank) {
              layer.add(node);
            }
          }
          for (final node in layer) {
            _dirtyDerived.remove(node);
          }
          for (final node in layer) {
            if (node._isAttached) {
              node._flushEvaluate();
            } else {
              node._pendingNotify = false;
            }
          }
        }
        _inPhase2 = false;
        _canPullMidFlush = false;

        if (_nextWaveSources.isNotEmpty) {
          _pendingSources.addAll(_nextWaveSources);
          _nextWaveSources.clear();
        }
        if (_nextWaveDerived.isNotEmpty) {
          _dirtyDerived.addAll(_nextWaveDerived);
          _nextWaveDerived.clear();
        }
      }
    } finally {
      for (final node in _dirtyDerived) {
        node._pendingNotify = false;
      }
      for (final node in _nextWaveDerived) {
        node._pendingNotify = false;
      }
      _pendingSources.clear();
      _nextWaveSources.clear();
      _dirtyDerived.clear();
      _nextWaveDerived.clear();
      _inPhase2 = false;
      _canPullMidFlush = false;
      _isFlushing = false;
    }
  }
}

/// Process-wide adapter unifying plain external [ValueListenable] instances as
/// shared rank-0 nodes so diamonds and batches deduplicate without leaking.
final class _ExternalSourceAdapter {
  _ExternalSourceAdapter._(this._source);

  static final Expando<_ExternalSourceAdapter> _adapters =
      Expando<_ExternalSourceAdapter>('fp_listenable.external');

  static _ExternalSourceAdapter of(ValueListenable<Object?> source) {
    var adapter = _adapters[source];
    if (adapter == null) {
      adapter = _ExternalSourceAdapter._(source);
      _adapters[source] = adapter;
    }
    return adapter;
  }

  final ValueListenable<Object?> _source;
  final Set<_DerivedValueListenable<Object?>> _dependents =
      LinkedHashSet<_DerivedValueListenable<Object?>>.identity();
  int _version = 0;

  int get version => _version;

  void attach(_DerivedValueListenable<Object?> dependent) {
    final wasEmpty = _dependents.isEmpty;
    _dependents.add(dependent);
    if (wasEmpty) {
      _source.addListener(_onSourceChanged);
    }
  }

  void detach(_DerivedValueListenable<Object?> dependent) {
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
