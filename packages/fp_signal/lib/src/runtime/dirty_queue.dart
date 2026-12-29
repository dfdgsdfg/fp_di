part of 'engine.dart';

/// Priority queue of dirty attached [_DerivedSignal] nodes ordered by ascending
/// static topological [_DerivedSignal._rank].
///
/// Uses fixed `O(1)` rank buckets for shallow graphs (`rank <= _maxBucketRank`)
/// and falls back to a binary min-heap for deeper nodes.
final class _DirtyQueue {
  static const int _maxBucketRank = 30;
  static const int _emptyRank = 0x7fffffff;

  final List<List<_DerivedSignal<Object?>>> _rankBuckets =
      List<List<_DerivedSignal<Object?>>>.generate(
        _maxBucketRank + 1,
        (_) => <_DerivedSignal<Object?>>[],
        growable: false,
      );
  final List<_DerivedSignal<Object?>> _heap = <_DerivedSignal<Object?>>[];
  int _queuedBucketCount = 0;
  int _minBucketRank = _maxBucketRank + 1;
  int _minRank = _emptyRank;

  @pragma('vm:prefer-inline')
  bool get isNotEmpty => _queuedBucketCount > 0 || _heap.isNotEmpty;

  @pragma('vm:prefer-inline')
  int get minRank => _minRank;

  void enqueue(_DerivedSignal<Object?> node) {
    final rt = node._ensureRuntime();
    if (rt.enqueued) return;
    rt.enqueued = true;
    final rank = node._rank;
    if (rank < _minRank) {
      _minRank = rank;
    }
    if (rank <= _maxBucketRank) {
      _rankBuckets[rank].add(node);
      _queuedBucketCount++;
      if (rank < _minBucketRank) {
        _minBucketRank = rank;
      }
      return;
    }
    _heapPushRaw(node);
  }

  _DerivedSignal<Object?> popMin() {
    if (_queuedBucketCount > 0) {
      final bucket = _rankBuckets[_minBucketRank];
      final node = bucket.removeLast();
      _queuedBucketCount--;
      if (bucket.isEmpty) {
        if (_queuedBucketCount == 0) {
          _minBucketRank = _maxBucketRank + 1;
          _minRank = _heap.isNotEmpty ? _heap[0]._rank : _emptyRank;
        } else {
          var nextRank = _minBucketRank + 1;
          while (nextRank <= _maxBucketRank && _rankBuckets[nextRank].isEmpty) {
            nextRank++;
          }
          _minBucketRank = nextRank;
          _minRank = nextRank;
        }
      }
      node._runtime?.enqueued = false;
      return node;
    }
    final top = _heapPopRaw();
    _minRank = _heap.isNotEmpty ? _heap[0]._rank : _emptyRank;
    return top;
  }

  @pragma('vm:never-inline')
  void clearOnAbort() {
    if (_queuedBucketCount > 0) {
      for (var rank = 0; rank <= _maxBucketRank; rank++) {
        final bucket = _rankBuckets[rank];
        if (bucket.isEmpty) continue;
        for (final node in bucket) {
          final rt = node._runtime;
          if (rt != null) {
            rt.enqueued = false;
            rt.pendingNotify = false;
            rt.deferredBranchDirty = false;
            node._releaseRuntimeIfIdle();
          }
        }
        bucket.clear();
      }
      _queuedBucketCount = 0;
      _minBucketRank = _maxBucketRank + 1;
    }
    if (_heap.isNotEmpty) {
      for (final node in _heap) {
        final rt = node._runtime;
        if (rt != null) {
          rt.enqueued = false;
          rt.pendingNotify = false;
          rt.deferredBranchDirty = false;
          node._releaseRuntimeIfIdle();
        }
      }
      _heap.clear();
    }
    _minRank = _emptyRank;
  }

  @pragma('vm:never-inline')
  void _heapPushRaw(_DerivedSignal<Object?> node) {
    _heap.add(node);
    var idx = _heap.length - 1;
    while (idx > 0) {
      final parentIdx = (idx - 1) >> 1;
      final parent = _heap[parentIdx];
      if (parent._rank <= node._rank) break;
      _heap[idx] = parent;
      idx = parentIdx;
    }
    _heap[idx] = node;
  }

  @pragma('vm:never-inline')
  _DerivedSignal<Object?> _heapPopRaw() {
    final top = _heap[0];
    final last = _heap.removeLast();
    if (_heap.isNotEmpty) {
      final length = _heap.length;
      final rank = last._rank;
      var idx = 0;
      while (true) {
        final left = (idx << 1) + 1;
        if (left >= length) break;
        var smallest = left;
        final right = left + 1;
        if (right < length && _heap[right]._rank < _heap[left]._rank) {
          smallest = right;
        }
        final child = _heap[smallest];
        if (rank <= child._rank) break;
        _heap[idx] = child;
        idx = smallest;
      }
      _heap[idx] = last;
    }
    top._runtime?.enqueued = false;
    return top;
  }
}
