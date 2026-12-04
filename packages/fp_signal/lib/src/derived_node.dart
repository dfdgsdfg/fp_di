part of 'engine.dart';

/// Returns the backing source identity used for parent-listener deduplication
/// and diamond detection without leaking [ReadOnlySignal] wrappers.
Object _backingIdentity(Signal<Object?> node) {
  if (node is ReadOnlySignal<Object?>) {
    return node._source;
  }
  if (node is SignalBridge<Object?>) {
    return node.sourceIdentity;
  }
  return node;
}

int _staticRankOf(Signal<Object?> node) {
  if (node is _DerivedSignal<Object?>) {
    return node._rank;
  }
  return 0;
}

int _attachedVersionOf(Signal<Object?> node) => switch (node) {
  ConstantSignal<Object?>() => 0,
  final _DerivedSignal<Object?> derived => derived._version,
  final ReadOnlySignal<Object?> readOnly => readOnly._source.version,
  final BatchSignalNotifiable<Object?> notifiable => notifiable.version,
  _ => _ExternalSignalAdapter.of(node).version,
};

bool _sameSnapshot(Object? previous, Object? current) =>
    identical(previous, current) || previous == current;

/// Internal base class for all read-only derived [Signal] nodes.
abstract base class _DerivedSignal<TOut> implements Signal<TOut> {
  _DerivedSignal(
    List<Signal<Object?>> inputs, {
    SignalEquals<TOut>? equals,
    String? debugLabel,
  }) : _inputs = List<Signal<Object?>>.unmodifiable(inputs),
       _equals = equals,
       _debugLabel = debugLabel,
       _rank = _computeRank(inputs),
       _uniqueParents = _dedupeParents(inputs),
       _lastVersions = List<int>.filled(inputs.length, -1),
       _lastExternalSnapshots = List<Object?>.filled(inputs.length, null);

  static int _computeRank(List<Signal<Object?>> inputs) {
    var maxParentRank = 0;
    for (final input in inputs) {
      final r = _staticRankOf(input);
      if (r > maxParentRank) {
        maxParentRank = r;
      }
    }
    return maxParentRank + 1;
  }

  static List<Signal<Object?>> _dedupeParents(List<Signal<Object?>> inputs) {
    final seen = Set<Object>.identity();
    final unique = <Signal<Object?>>[];
    for (final input in inputs) {
      if (input is ConstantSignal<Object?>) continue;
      final id = _backingIdentity(input);
      if (seen.add(id)) {
        unique.add(input);
      }
    }
    return List<Signal<Object?>>.unmodifiable(unique);
  }

  final List<Signal<Object?>> _inputs;
  final SignalEquals<TOut>? _equals;
  final String? _debugLabel;
  final int _rank;
  final List<Signal<Object?>> _uniqueParents;

  final _ListenerList _listeners = _ListenerList();
  final List<int> _lastVersions;
  final List<Object?> _lastExternalSnapshots;

  int _version = 0;
  bool _hasValue = false;
  TOut? _cachedValue;
  bool _pendingNotify = false;
  bool _enqueued = false;
  bool _enqueuedNextWave = false;
  int _settledCommitEpoch = 0;
  int _lastPullVisitEpoch = 0;
  int _lastDetachedVisitEpoch = 0;
  int _detachedEnterEpoch = 0;

  bool get _isAttached => _listeners.isNotEmpty;

  String get _defaultLabel;

  String get _effectiveLabel => _debugLabel ?? _defaultLabel;

  /// Evaluates the derived output synchronously from current input values.
  TOut _compute();

  bool _valuesEqual(TOut previous, TOut next) {
    if (identical(previous, next)) return true;
    final equals = _equals;
    return equals != null ? equals(previous, next) : previous == next;
  }

  @override
  TOut get value {
    if (_isAttached) {
      if (_Scheduler.canPullMidFlush &&
          _settledCommitEpoch != _Scheduler.flushCommitEpoch) {
        _pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
      }
      return _cachedValue as TOut;
    }
    if (_Scheduler.isBatching) {
      return _readDetachedInBatch();
    }
    final activeEpoch = _Scheduler._activeDetachedReadEpoch;
    if (activeEpoch != 0) {
      // A nested read from a transform of the outermost read: every node
      // that this read already validated returns its cache directly.
      _ensureFreshDetached(activeEpoch);
      return _cachedValue as TOut;
    }
    final epoch = _Scheduler.nextDetachedVisitEpoch();
    _Scheduler._activeDetachedReadEpoch = epoch;
    try {
      _ensureFreshDetached(epoch);
    } finally {
      _Scheduler._activeDetachedReadEpoch = 0;
    }
    return _cachedValue as TOut;
  }

  /// Evaluates this detached node against the staged values of the batch.
  ///
  /// Uses a memo that the outermost read owns, so each reachable detached
  /// node computes at most once for each outermost read. Does not change
  /// [_cachedValue], [_hasValue], [_version], or [_lastVersions], so a write
  /// that reverts later in the same batch cannot poison the detached cache.
  TOut _readDetachedInBatch() {
    final outer = _Scheduler._batchReadMemo;
    if (outer != null) {
      if (!outer.containsKey(this)) {
        _evaluateDetachedInBatch(outer);
      }
      return outer[this] as TOut;
    }
    final memo = Map<_DerivedSignal<Object?>, Object?>.identity();
    _Scheduler._batchReadMemo = memo;
    try {
      _evaluateDetachedInBatch(memo);
      return memo[this] as TOut;
    } finally {
      _Scheduler._batchReadMemo = null;
    }
  }

  /// Iterative post-order evaluation of the detached ancestors of this node.
  ///
  /// An attached ancestor is not visited: [_compute] reads its `.value`,
  /// which keeps the attached semantics.
  void _evaluateDetachedInBatch(Map<_DerivedSignal<Object?>, Object?> memo) {
    final nodes = <_DerivedSignal<Object?>>[this];
    final cursors = <int>[0];
    while (nodes.isNotEmpty) {
      final top = nodes.length - 1;
      final node = nodes[top];
      final cursor = cursors[top];
      if (cursor < node._inputs.length) {
        cursors[top] = cursor + 1;
        final input = node._inputs[cursor];
        if (input is _DerivedSignal<Object?> &&
            !input._isAttached &&
            !memo.containsKey(input)) {
          nodes.add(input);
          cursors.add(0);
        }
        continue;
      }
      nodes.removeLast();
      cursors.removeLast();
      memo[node] = node._compute();
    }
  }

  @override
  void addListener(SignalListener listener) {
    final wasDetached = _listeners.isEmpty;
    _listeners.add(listener);
    if (!wasDetached) return;
    try {
      _attachCascade();
    } catch (_) {
      _listeners.remove(listener);
      if (_listeners.isEmpty) {
        _pendingNotify = false;
      }
      rethrow;
    }
  }

  @override
  void removeListener(SignalListener listener) {
    final removed = _listeners.remove(listener);
    if (removed && _listeners.isEmpty) {
      _detachCascade();
    }
  }

  /// Attaches the parents of this newly attached node, and the parents of
  /// every derived ancestor that becomes attached with it, without recursion.
  ///
  /// Each newly attached node refreshes after its own parents attach and
  /// refresh, so it never computes from a stale or empty parent cache. When
  /// any attach or refresh throws, every edge that this call attached is
  /// removed in reverse order before the error propagates.
  void _attachCascade() {
    final nodes = <_DerivedSignal<Object?>>[this];
    final cursors = <int>[0];
    final edgeChildren = <_DerivedSignal<Object?>>[];
    final edgeParents = <Signal<Object?>>[];
    try {
      while (nodes.isNotEmpty) {
        final top = nodes.length - 1;
        final node = nodes[top];
        final cursor = cursors[top];
        if (cursor < node._uniqueParents.length) {
          cursors[top] = cursor + 1;
          final parent = node._uniqueParents[cursor];
          if (parent is _DerivedSignal<Object?>) {
            final newlyAttached = parent._listeners.isEmpty;
            parent._listeners.add(node._onParentChanged);
            edgeChildren.add(node);
            edgeParents.add(parent);
            if (newlyAttached) {
              nodes.add(parent);
              cursors.add(0);
            }
          } else {
            node._attachSourceParent(parent);
            edgeChildren.add(node);
            edgeParents.add(parent);
          }
          continue;
        }
        nodes.removeLast();
        cursors.removeLast();
        node._ensureFreshOnAttach();
      }
    } catch (_) {
      for (var i = edgeChildren.length - 1; i >= 0; i--) {
        try {
          edgeChildren[i]._detachEdge(edgeParents[i]);
        } catch (_) {
          // Keep unwinding: the original error propagates below.
        }
      }
      rethrow;
    }
  }

  /// Detaches this node and every derived ancestor that loses its last
  /// listener with it, without recursion.
  void _detachCascade() {
    final pending = <_DerivedSignal<Object?>>[this];
    while (pending.isNotEmpty) {
      final node = pending.removeLast();
      node._pendingNotify = false;
      for (final parent in node._uniqueParents) {
        if (parent is _DerivedSignal<Object?>) {
          if (parent._listeners.remove(node._onParentChanged) &&
              parent._listeners.isEmpty) {
            pending.add(parent);
          }
        } else {
          node._detachSourceParent(parent);
        }
      }
    }
  }

  /// Removes one edge that [_attachCascade] attached, without cascading.
  void _detachEdge(Signal<Object?> parent) {
    if (parent is _DerivedSignal<Object?>) {
      if (parent._listeners.remove(_onParentChanged) &&
          parent._listeners.isEmpty) {
        parent._pendingNotify = false;
      }
    } else {
      _detachSourceParent(parent);
    }
  }

  void _attachSourceParent(Signal<Object?> parent) {
    switch (parent) {
      case ReadOnlySignal<Object?>():
      case BatchSignalNotifiable<Object?>():
        parent.addListener(_onParentChanged);
      default:
        _ExternalSignalAdapter.of(parent).attach(this);
    }
  }

  void _detachSourceParent(Signal<Object?> parent) {
    switch (parent) {
      case ReadOnlySignal<Object?>():
      case BatchSignalNotifiable<Object?>():
        parent.removeListener(_onParentChanged);
      default:
        _ExternalSignalAdapter.of(parent).detach(this);
    }
  }

  void _onParentChanged() {
    if (!_isAttached) return;
    _Scheduler.enqueueDerived(this);
  }

  bool _hasAttachedVersionMismatch() {
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is ConstantSignal<Object?>) continue;
      if (_attachedVersionOf(input) != _lastVersions[i]) {
        return true;
      }
    }
    return false;
  }

  void _ensureFreshOnAttach() {
    _ensureFreshDetached(_Scheduler.nextDetachedVisitEpoch());
    if (_Scheduler.isBatching) {
      for (var i = 0; i < _lastVersions.length; i++) {
        _lastVersions[i] = -1;
      }
      _settledCommitEpoch = 0;
      _Scheduler.enqueueDerived(this);
      return;
    }
    // Stamp attached adapter versions so subsequent attached checks match.
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is! ConstantSignal<Object?>) {
        _lastVersions[i] = _attachedVersionOf(input);
      }
    }
    if (_Scheduler.canPullMidFlush) {
      _settledCommitEpoch = _Scheduler.flushCommitEpoch;
    }
  }

  /// Validates this node and its detached derived ancestors for [visitEpoch]
  /// with an iterative post-order pass, then recomputes the stale ones.
  ///
  /// An attached derived ancestor is never refreshed through this path,
  /// because that would change its cache without a notification. See
  /// [_refreshDetachedLocal].
  void _ensureFreshDetached(int visitEpoch) {
    if (_lastDetachedVisitEpoch == visitEpoch) return;
    _detachedEnterEpoch = visitEpoch;
    final nodes = <_DerivedSignal<Object?>>[this];
    final cursors = <int>[0];
    while (nodes.isNotEmpty) {
      final top = nodes.length - 1;
      final node = nodes[top];
      final cursor = cursors[top];
      if (cursor < node._inputs.length) {
        cursors[top] = cursor + 1;
        final input = node._inputs[cursor];
        if (input is _DerivedSignal<Object?> &&
            !input._isAttached &&
            input._lastDetachedVisitEpoch != visitEpoch &&
            input._detachedEnterEpoch != visitEpoch) {
          input._detachedEnterEpoch = visitEpoch;
          nodes.add(input);
          cursors.add(0);
        }
        continue;
      }
      nodes.removeLast();
      cursors.removeLast();
      node._refreshDetachedLocal(visitEpoch);
    }
  }

  /// Recomputes this node when an input changed. Every detached derived
  /// input is already validated for [visitEpoch].
  void _refreshDetachedLocal(int visitEpoch) {
    var changed = !_hasValue;
    final externalReads = _inputs.isEmpty
        ? const <Object?>[]
        : List<Object?>.filled(_inputs.length, null);

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantSignal<Object?>():
          if (_lastVersions[i] != 0) changed = true;
        case final _DerivedSignal<Object?> derived:
          if (derived._isAttached && _Scheduler.canPullMidFlush) {
            // Pull through the flush path, which marks the parent for
            // notification. Otherwise the parent keeps its committed
            // snapshot until the flush evaluates it.
            derived._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
          }
          if (derived._version != _lastVersions[i]) changed = true;
        case final ReadOnlySignal<Object?> readOnly:
          if (readOnly._source.version != _lastVersions[i]) changed = true;
        case final BatchSignalNotifiable<Object?> notifiable:
          if (notifiable.version != _lastVersions[i]) changed = true;
        default:
          final snapshot = input.value;
          externalReads[i] = snapshot;
          if (!_hasValue ||
              !_sameSnapshot(_lastExternalSnapshots[i], snapshot)) {
            changed = true;
          }
      }
    }

    if (!changed) {
      if (!_Scheduler.isBatching) {
        _lastDetachedVisitEpoch = visitEpoch;
      }
      return;
    }

    final next = _compute();

    if (_Scheduler.isBatching) {
      for (var i = 0; i < _lastVersions.length; i++) {
        _lastVersions[i] = -1;
      }
    } else {
      for (var i = 0; i < _inputs.length; i++) {
        final input = _inputs[i];
        switch (input) {
          case ConstantSignal<Object?>():
            _lastVersions[i] = 0;
          case final _DerivedSignal<Object?> derived:
            _lastVersions[i] = derived._version;
          case final ReadOnlySignal<Object?> readOnly:
            _lastVersions[i] = readOnly._source.version;
          case final BatchSignalNotifiable<Object?> notifiable:
            _lastVersions[i] = notifiable.version;
          default:
            _lastVersions[i] = _ExternalSignalAdapter.of(input).version;
            _lastExternalSnapshots[i] = externalReads[i];
        }
      }
      _lastDetachedVisitEpoch = visitEpoch;
    }

    if (_hasValue && _valuesEqual(_cachedValue as TOut, next)) {
      return;
    }
    _cachedValue = next;
    _hasValue = true;
    _version++;
  }

  /// Recomputes locally once ancestors are already settled. Returns true if
  /// [_cachedValue] / [_version] changed.
  bool _recomputeIfStale() {
    if (_hasValue && !_hasAttachedVersionMismatch()) {
      _settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }

    final next = _compute();

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantSignal<Object?>():
          _lastVersions[i] = 0;
        case _DerivedSignal<Object?>():
        case ReadOnlySignal<Object?>():
        case BatchSignalNotifiable<Object?>():
          _lastVersions[i] = _attachedVersionOf(input);
        default:
          _lastVersions[i] = _ExternalSignalAdapter.of(input).version;
          _lastExternalSnapshots[i] = input.value;
      }
    }

    _settledCommitEpoch = _Scheduler.flushCommitEpoch;

    if (_hasValue && _valuesEqual(_cachedValue as TOut, next)) {
      return false;
    }
    _cachedValue = next;
    _hasValue = true;
    _version++;
    return true;
  }

  bool _needsPull(int visitEpoch) =>
      _isAttached &&
      _settledCommitEpoch != _Scheduler.flushCommitEpoch &&
      _lastPullVisitEpoch != visitEpoch;

  /// Settles this attached node and its stale attached ancestors mid-flush
  /// with an iterative post-order pass. A node whose value changes is marked
  /// for notification and queued for Phase 2.
  void _pullIfStaleDuringFlush(int visitEpoch) {
    if (!_needsPull(visitEpoch)) return;
    _lastPullVisitEpoch = visitEpoch;
    final nodes = <_DerivedSignal<Object?>>[this];
    final cursors = <int>[0];
    while (nodes.isNotEmpty) {
      final top = nodes.length - 1;
      final node = nodes[top];
      final cursor = cursors[top];
      if (cursor < node._inputs.length) {
        cursors[top] = cursor + 1;
        final input = node._inputs[cursor];
        if (input is _DerivedSignal<Object?> && input._needsPull(visitEpoch)) {
          input._lastPullVisitEpoch = visitEpoch;
          nodes.add(input);
          cursors.add(0);
        }
        continue;
      }
      nodes.removeLast();
      cursors.removeLast();
      if (node._recomputeIfStale()) {
        node._pendingNotify = true;
        _Scheduler.ensureEnqueuedDuringFlush(node);
      }
    }
  }

  void _flushEvaluate() {
    if (_settledCommitEpoch != _Scheduler.flushCommitEpoch &&
        _recomputeIfStale()) {
      _pendingNotify = true;
    }
    if (_pendingNotify) {
      _pendingNotify = false;
      _notifyListeners();
    }
  }

  void _notifyListeners() {
    if (_listeners.isEmpty) return;
    final single = _listeners.singleOrNull;
    if (single != null) {
      single();
      return;
    }
    _listeners.notifyMulti();
  }
}
