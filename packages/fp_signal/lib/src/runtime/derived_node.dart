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

@pragma('vm:prefer-inline')
int _fastVersionOf(Signal<Object?> node) => switch (node) {
  final _DerivedSignal<Object?> derived => derived._version,
  final MutableSignal<Object?> mutable => mutable.version,
  final ReadOnlySignal<Object?> readOnly => readOnly._source.version,
  ConstantSignal<Object?>() => 0,
  final BatchSignalNotifiable<Object?> notifiable => notifiable.version,
  _ => _ExternalSignalAdapter.of(node).version,
};

bool _sameSnapshot(Object? previous, Object? current) =>
    identical(previous, current) || previous == current;

/// Internal base class for all read-only derived [Signal] nodes.
///
/// Stores immutable graph declaration fields directly and allocates mutable
/// runtime evaluation and listener state lazily in [_runtime].
abstract base class _DerivedSignal<TOut> implements Signal<TOut> {
  _DerivedSignal(
    List<Signal<Object?>> inputs, {
    SignalEquals<TOut>? equals,
    String? debugLabel,
  }) : _inputs = inputs,
       _equals = equals,
       _debugLabel = debugLabel,
       _rank = _computeRank(inputs),
       _hasExternalInput = _computeHasExternalInput(inputs),
       _tracksGlobalVersion = _computeTracksGlobalVersion(inputs),
       _uniqueParents = _dedupeParents(inputs) {
    _ensureShapeProbeRegistered();
  }

  static int _computeRank(List<Signal<Object?>> inputs) {
    var maxParentRank = 0;
    for (var i = 0; i < inputs.length; i++) {
      final r = _staticRankOf(inputs[i]);
      if (r > maxParentRank) {
        maxParentRank = r;
      }
    }
    return maxParentRank + 1;
  }

  static bool _computeHasExternalInput(List<Signal<Object?>> inputs) {
    for (var i = 0; i < inputs.length; i++) {
      final input = inputs[i];
      if (input is! ConstantSignal<Object?> &&
          input is! _DerivedSignal<Object?> &&
          input is! ReadOnlySignal<Object?> &&
          input is! BatchSignalNotifiable<Object?>) {
        return true;
      }
    }
    return false;
  }

  static bool _computeTracksGlobalVersion(List<Signal<Object?>> inputs) {
    for (var i = 0; i < inputs.length; i++) {
      final input = inputs[i];
      if (input is ConstantSignal<Object?> ||
          input is MutableSignal<Object?> ||
          input is ReadOnlySignal<Object?>) {
        continue;
      }
      if (input is _DerivedSignal<Object?> && input._tracksGlobalVersion) {
        continue;
      }
      return false;
    }
    return true;
  }

  static List<Signal<Object?>> _dedupeParents(List<Signal<Object?>> inputs) {
    if (inputs.isEmpty) return const <Signal<Object?>>[];
    if (inputs.length == 1) {
      return inputs[0] is ConstantSignal<Object?>
          ? const <Signal<Object?>>[]
          : inputs;
    }
    if (inputs.length == 2) {
      final a = inputs[0];
      final b = inputs[1];
      final aConst = a is ConstantSignal<Object?>;
      final bConst = b is ConstantSignal<Object?>;
      if (aConst && bConst) return const <Signal<Object?>>[];
      if (aConst) return <Signal<Object?>>[b];
      if (bConst) return <Signal<Object?>>[a];
      if (identical(_backingIdentity(a), _backingIdentity(b))) {
        return <Signal<Object?>>[a];
      }
      return inputs;
    }
    final seen = Set<Object>.identity();
    final unique = <Signal<Object?>>[];
    for (var i = 0; i < inputs.length; i++) {
      final input = inputs[i];
      if (input is ConstantSignal<Object?>) continue;
      final id = _backingIdentity(input);
      if (seen.add(id)) {
        unique.add(input);
      }
    }
    return unique.length == inputs.length ? inputs : unique;
  }

  final List<Signal<Object?>> _inputs;
  final SignalEquals<TOut>? _equals;
  final String? _debugLabel;
  final int _rank;
  final bool _hasExternalInput;
  final bool _tracksGlobalVersion;
  final List<Signal<Object?>> _uniqueParents;

  /// Monotonic output revision across attach/detach cycles.
  int _version = 0;
  _DerivedRuntime<TOut>? _runtime;

  _DerivedRuntime<TOut> _ensureRuntime() => _runtime ??= _DerivedRuntime<TOut>(
    _inputs.length,
    hasExternalInput: _hasExternalInput,
  );

  void _releaseRuntimeIfIdle() {
    final rt = _runtime;
    if (rt != null &&
        !rt.hasValue &&
        !rt.isAttached &&
        !rt.enqueued &&
        !rt.enqueuedNextWave) {
      _runtime = null;
    }
  }

  bool get _isAttached => _runtime?.isAttached ?? false;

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
  @pragma('vm:prefer-inline')
  TOut get value {
    final rt = _runtime;
    if (rt != null) {
      if (rt.isAttached) {
        if (!_Scheduler.canPullMidFlush ||
            rt.settledCommitEpoch == _Scheduler.flushCommitEpoch) {
          return rt.cachedValue as TOut;
        }
        return _readAttachedSlow(rt);
      }
      if (rt.validatedGlobalVersion == _Scheduler._cleanGlobalVersion) {
        return rt.cachedValue as TOut;
      }
    }
    return _readDetachedSlow(rt);
  }

  @pragma('vm:never-inline')
  TOut _readAttachedSlow(_DerivedRuntime<TOut> rt) {
    _pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
    return rt.cachedValue as TOut;
  }

  @pragma('vm:never-inline')
  TOut _readDetachedSlow(_DerivedRuntime<TOut>? rt) {
    if (_Scheduler.isBatching) {
      return _readDetachedInBatch();
    }
    final activeEpoch = _Scheduler._activeDetachedReadEpoch;
    if (activeEpoch != 0) {
      if (rt != null && rt.lastDetachedVisitEpoch == activeEpoch) {
        return rt.cachedValue as TOut;
      }
      // A nested read from a transform of the outermost read: every node
      // that this read already validated returns its cache directly.
      final ensured = rt ?? _ensureRuntime();
      _ensureFreshDetached(activeEpoch);
      return ensured.cachedValue as TOut;
    }
    final ensured = rt ?? _ensureRuntime();
    final epoch = _Scheduler.nextDetachedVisitEpoch();
    _Scheduler._activeDetachedReadEpoch = epoch;
    try {
      _ensureFreshDetached(epoch);
    } finally {
      _Scheduler._activeDetachedReadEpoch = 0;
    }
    return ensured.cachedValue as TOut;
  }

  /// Evaluates this detached node against the staged values of the batch.
  ///
  /// Uses a memo that the outermost read owns, so each reachable detached
  /// node computes at most once for each outermost read. Allocates no
  /// [_runtime] and keeps existing caches and [_version] unchanged so a write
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
    final rt = _ensureRuntime();
    final wasDetached = !rt.isAttached;
    rt.listeners.add(listener);
    rt.syncAttachmentState();
    if (!wasDetached) return;
    try {
      _attachCascade();
    } catch (_) {
      rt.listeners.remove(listener);
      rt.syncAttachmentState();
      if (!rt.isAttached) {
        rt.pendingNotify = false;
        _releaseRuntimeIfIdle();
      }
      rethrow;
    }
  }

  @override
  void removeListener(SignalListener listener) {
    final rt = _runtime;
    if (rt == null) return;
    final removed = rt.listeners.remove(listener);
    if (!removed) return;
    rt.syncAttachmentState();
    if (!rt.isAttached) {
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
            final parentRt = parent._ensureRuntime();
            final newlyAttached = !parentRt.isAttached;
            parentRt.derivedChildren.add(node);
            parentRt.syncAttachmentState();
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
      node._runtime?.pendingNotify = false;
      for (final parent in node._uniqueParents) {
        if (parent is _DerivedSignal<Object?>) {
          final parentRt = parent._runtime;
          if (parentRt != null && parentRt.derivedChildren.remove(node)) {
            parentRt.syncAttachmentState();
            if (!parentRt.isAttached) {
              pending.add(parent);
            }
          }
        } else {
          node._detachSourceParent(parent);
        }
      }
      node._releaseRuntimeIfIdle();
    }
  }

  /// Removes one edge that [_attachCascade] attached, without cascading.
  void _detachEdge(Signal<Object?> parent) {
    if (parent is _DerivedSignal<Object?>) {
      final parentRt = parent._runtime;
      if (parentRt != null && parentRt.derivedChildren.remove(this)) {
        parentRt.syncAttachmentState();
        if (!parentRt.isAttached) {
          parentRt.pendingNotify = false;
          parent._releaseRuntimeIfIdle();
        }
      }
    } else {
      _detachSourceParent(parent);
    }
  }

  void _attachSourceParent(Signal<Object?> parent) {
    switch (parent) {
      case final MutableSignal<Object?> mutable:
        mutable._addDerivedChild(this);
      case final ReadOnlySignal<Object?> readOnly:
        readOnly._source._addDerivedChild(this);
      case BatchSignalNotifiable<Object?>():
        parent.addListener(_onParentChanged);
      default:
        _ExternalSignalAdapter.of(parent).attach(this);
    }
  }

  void _detachSourceParent(Signal<Object?> parent) {
    switch (parent) {
      case final MutableSignal<Object?> mutable:
        mutable._removeDerivedChild(this);
      case final ReadOnlySignal<Object?> readOnly:
        readOnly._source._removeDerivedChild(this);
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

  bool _hasAttachedVersionMismatch(_DerivedRuntime<TOut> rt) {
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is ConstantSignal<Object?>) continue;
      if (_fastVersionOf(input) != rt.lastVersions[i]) {
        return true;
      }
    }
    return false;
  }

  void _ensureFreshOnAttach() {
    _ensureFreshDetached(_Scheduler.nextDetachedVisitEpoch());
    final rt = _ensureRuntime();
    if (_Scheduler.isBatching) {
      for (var i = 0; i < rt.lastVersions.length; i++) {
        rt.lastVersions[i] = -1;
      }
      rt.settledCommitEpoch = 0;
      rt.validatedGlobalVersion = -2;
      _Scheduler.enqueueDerived(this);
      return;
    }
    // Stamp attached adapter versions so subsequent attached checks match.
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is! ConstantSignal<Object?>) {
        rt.lastVersions[i] = _fastVersionOf(input);
      }
    }
    if (_Scheduler.canPullMidFlush) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    }
  }

  /// Validates this node and its detached derived ancestors for [visitEpoch]
  /// with an iterative post-order pass, then recomputes the stale ones.
  ///
  /// An attached derived ancestor is never refreshed through this path,
  /// because that would change its cache without a notification. See
  /// [_refreshDetachedLocal].
  void _ensureFreshDetached(int visitEpoch) {
    final rootRt = _ensureRuntime();
    if (rootRt.lastDetachedVisitEpoch == visitEpoch) return;
    if (_inputs.length == 1) {
      final only = _inputs[0];
      if (only is! _DerivedSignal<Object?> || only._isAttached) {
        _refreshDetachedLocal(visitEpoch);
        return;
      }
    }
    rootRt.detachedEnterEpoch = visitEpoch;
    final usePool = !_Scheduler._detachedStackInUse;
    final List<_DerivedSignal<Object?>> nodes;
    final List<int> cursors;
    if (usePool) {
      _Scheduler._detachedStackInUse = true;
      nodes = _Scheduler._detachedNodes..add(this);
      cursors = _Scheduler._detachedCursors..add(0);
    } else {
      nodes = <_DerivedSignal<Object?>>[this];
      cursors = <int>[0];
    }
    try {
      while (nodes.isNotEmpty) {
        final top = nodes.length - 1;
        final node = nodes[top];
        final cursor = cursors[top];
        if (cursor < node._inputs.length) {
          cursors[top] = cursor + 1;
          final input = node._inputs[cursor];
          if (input is _DerivedSignal<Object?> && !input._isAttached) {
            final inputRt = input._ensureRuntime();
            if (inputRt.lastDetachedVisitEpoch != visitEpoch &&
                inputRt.detachedEnterEpoch != visitEpoch) {
              inputRt.detachedEnterEpoch = visitEpoch;
              nodes.add(input);
              cursors.add(0);
            }
          }
          continue;
        }
        nodes.removeLast();
        cursors.removeLast();
        node._refreshDetachedLocal(visitEpoch);
      }
    } finally {
      if (usePool) {
        nodes.clear();
        cursors.clear();
        _Scheduler._detachedStackInUse = false;
      }
    }
  }

  /// Recomputes this node when an input changed. Every detached derived
  /// input is already validated for [visitEpoch].
  void _refreshDetachedLocal(int visitEpoch) {
    final startGlobalVersion = _Scheduler._globalVersion;
    final rt = _ensureRuntime();
    var changed = !rt.hasValue;
    List<Object?>? externalReads;

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantSignal<Object?>():
          if (rt.lastVersions[i] != 0) changed = true;
        case final _DerivedSignal<Object?> derived:
          if (derived._isAttached && _Scheduler.canPullMidFlush) {
            // Pull through the flush path, which marks the parent for
            // notification. Otherwise the parent keeps its committed
            // snapshot until the flush evaluates it.
            derived._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
          }
          if (derived._version != rt.lastVersions[i]) changed = true;
        case final ReadOnlySignal<Object?> readOnly:
          if (readOnly._source.version != rt.lastVersions[i]) changed = true;
        case final BatchSignalNotifiable<Object?> notifiable:
          if (notifiable.version != rt.lastVersions[i]) changed = true;
        default:
          final snapshot = input.value;
          (externalReads ??= List<Object?>.filled(_inputs.length, null))[i] =
              snapshot;
          if (!rt.hasValue ||
              !_sameSnapshot(rt.lastExternalSnapshots[i], snapshot)) {
            changed = true;
          }
      }
    }

    if (!changed) {
      if (!_Scheduler.isBatching) {
        rt.lastDetachedVisitEpoch = visitEpoch;
        if (_tracksGlobalVersion && !_Scheduler._isFlushing) {
          rt.validatedGlobalVersion = startGlobalVersion;
        }
      }
      return;
    }

    final next = _compute();
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);

    if (_Scheduler.isBatching) {
      for (var i = 0; i < rt.lastVersions.length; i++) {
        rt.lastVersions[i] = -1;
      }
      rt.validatedGlobalVersion = -2;
    } else {
      for (var i = 0; i < _inputs.length; i++) {
        final input = _inputs[i];
        switch (input) {
          case ConstantSignal<Object?>():
            rt.lastVersions[i] = 0;
          case final _DerivedSignal<Object?> derived:
            rt.lastVersions[i] = derived._version;
          case final ReadOnlySignal<Object?> readOnly:
            rt.lastVersions[i] = readOnly._source.version;
          case final BatchSignalNotifiable<Object?> notifiable:
            rt.lastVersions[i] = notifiable.version;
          default:
            rt.lastVersions[i] = _ExternalSignalAdapter.of(input).version;
            rt.lastExternalSnapshots[i] = externalReads![i];
        }
      }
      rt.lastDetachedVisitEpoch = visitEpoch;
      if (_tracksGlobalVersion && !_Scheduler._isFlushing) {
        rt.validatedGlobalVersion = startGlobalVersion;
      }
    }

    if (isEqual) {
      return;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
  }

  /// Recomputes locally once ancestors are already settled. Returns true if
  /// `cachedValue` / `_version` changed.
  bool _recomputeIfStale() {
    final rt = _ensureRuntime();
    if (rt.hasValue && !_hasAttachedVersionMismatch(rt)) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }

    final next = _compute();

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      switch (input) {
        case ConstantSignal<Object?>():
          rt.lastVersions[i] = 0;
        case final _DerivedSignal<Object?> derived:
          rt.lastVersions[i] = derived._version;
        case final ReadOnlySignal<Object?> readOnly:
          rt.lastVersions[i] = readOnly._source.version;
        case final BatchSignalNotifiable<Object?> notifiable:
          rt.lastVersions[i] = notifiable.version;
        default:
          rt.lastVersions[i] = _ExternalSignalAdapter.of(input).version;
          rt.lastExternalSnapshots[i] = input.value;
      }
    }

    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = -2;

    if (rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next)) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
  }

  bool _needsPull(int visitEpoch) {
    final rt = _runtime;
    return rt != null &&
        rt.isAttached &&
        rt.settledCommitEpoch != _Scheduler.flushCommitEpoch &&
        rt.lastPullVisitEpoch != visitEpoch;
  }

  /// Settles this attached node and its stale attached ancestors mid-flush
  /// with an iterative post-order pass. A node whose value changes is marked
  /// for notification and queued for Phase 2.
  void _pullIfStaleDuringFlush(int visitEpoch) {
    if (!_needsPull(visitEpoch)) return;
    _runtime!.lastPullVisitEpoch = visitEpoch;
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
          input._runtime!.lastPullVisitEpoch = visitEpoch;
          nodes.add(input);
          cursors.add(0);
        }
        continue;
      }
      nodes.removeLast();
      cursors.removeLast();
      if (node._recomputeIfStale()) {
        node._ensureRuntime().pendingNotify = true;
        _Scheduler.ensureEnqueuedDuringFlush(node);
      }
    }
  }

  bool get _supportsSingleParentChain => false;

  bool _recomputeFromSingleParent(Object? parentValue, int parentVersion) =>
      throw UnsupportedError('_recomputeFromSingleParent not supported');

  void _flushEvaluateWithChain() {
    _DerivedSignal<Object?> current = this;
    _DerivedRuntime<Object?>? rt = current._runtime;
    if (rt == null || !rt.isAttached) return;
    if (rt.settledCommitEpoch != _Scheduler.flushCommitEpoch &&
        current._recomputeIfStale()) {
      rt.pendingNotify = true;
    }
    if (!rt.pendingNotify) return;

    while (true) {
      rt!.pendingNotify = false;
      final next = rt.singleDerivedChild;
      if (next != null && next._supportsSingleParentChain) {
        final nextRt = next._runtime;
        if (nextRt != null &&
            nextRt.isAttached &&
            !nextRt.enqueued &&
            nextRt.settledCommitEpoch != _Scheduler.flushCommitEpoch &&
            _Scheduler._minDirtyRank >= next._rank) {
          final changed = next._recomputeFromSingleParent(
            rt.cachedValue,
            current._version,
          );
          if (!changed) {
            if (nextRt.pendingNotify && nextRt.isAttached) {
              current = next;
              rt = nextRt;
              continue;
            }
            return;
          }
          if (!nextRt.isAttached) return;
          nextRt.pendingNotify = true;
          current = next;
          rt = nextRt;
          continue;
        }
      }
      current._notifyListeners();
      return;
    }
  }

  void _notifyListeners() {
    final rt = _runtime;
    if (rt == null) return;
    if (rt.derivedChildren.isNotEmpty) {
      rt.derivedChildren.enqueueAll();
    }
    if (rt.listeners.isEmpty) return;
    final single = rt.listeners.singleOrNull;
    if (single != null) {
      single();
      return;
    }
    rt.listeners.notifyMulti();
  }
}
