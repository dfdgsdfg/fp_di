part of 'engine.dart';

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
       _hasExternalInput = _hasExternalInputIn(inputs),
       _tracksGlobalVersion = _tracksGlobalVersionIn(inputs),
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

  // Known caveat: `_runtime` (including `cachedValue`) stays allocated while
  // `rt.hasValue` is true across a `1 -> 0` detach so detached `.value` reads
  // and `1 -> 0 -> 1` re-attaches reuse the version-stamped cache without
  // recomputation. A long-lived detached derived node (for example, an
  // inactive Selective branch retained in `_inputs`) therefore holds its last
  // computed output until its next `.value` read, re-attach, or GC.
  void _releaseRuntimeIfIdle() {
    final rt = _runtime;
    if (rt != null &&
        !rt.hasValue &&
        !rt.isAttached &&
        !rt.isAttaching &&
        !rt.enqueued &&
        !rt.enqueuedNextWave) {
      _runtime = null;
    }
  }

  bool get _isAttached => _runtime?.isAttached ?? false;

  bool get _isSelective => false;

  String get _defaultLabel;

  String get _effectiveLabel => _debugLabel ?? _defaultLabel;

  /// Evaluates the derived output synchronously from current input values.
  TOut _compute();

  @pragma('vm:prefer-inline')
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

  @override
  void addListener(SignalListener listener) {
    final rt = _ensureRuntime();
    if (rt.isAttaching) {
      (rt.pendingAttachListeners ??= <SignalListener>[]).add(listener);
      return;
    }
    if (rt.isAttached) {
      rt.listeners.add(listener);
      rt.syncAttachmentState();
      return;
    }
    rt.isAttaching = true;
    rt.listeners.add(listener);
    rt.syncAttachmentState();
    try {
      _attachCascade();
      final pending = rt.pendingAttachListeners;
      if (pending != null && pending.isNotEmpty) {
        for (var i = 0; i < pending.length; i++) {
          rt.listeners.add(pending[i]);
        }
        pending.clear();
        rt.syncAttachmentState();
      }
      if (!rt.isAttached) {
        _detachCascade();
      }
    } catch (_) {
      rt.listeners.remove(listener);
      final pending = rt.pendingAttachListeners;
      if (pending != null && pending.isNotEmpty) {
        pending.clear();
      }
      rt.syncAttachmentState();
      if (!rt.isAttached) {
        rt.pendingNotify = false;
        _releaseRuntimeIfIdle();
      }
      rethrow;
    } finally {
      rt.isAttaching = false;
      rt.pendingAttachListeners = null;
    }
  }

  @override
  void removeListener(SignalListener listener) {
    final rt = _runtime;
    if (rt == null) return;
    if (rt.isAttaching) {
      final pending = rt.pendingAttachListeners;
      if (pending != null) {
        final index = pending.lastIndexOf(listener);
        if (index >= 0) {
          pending.removeAt(index);
          return;
        }
      }
      rt.listeners.remove(listener);
      rt.syncAttachmentState();
      return;
    }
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
  @pragma('vm:never-inline')
  void _attachCascade() {
    final edgeChildren = <_DerivedSignal<Object?>>[];
    final edgeParents = <Signal<Object?>>[];
    try {
      _runAttachLoop(
        <_DerivedSignal<Object?>>[this],
        <int>[0],
        edgeChildren,
        edgeParents,
      );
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

  @pragma('vm:never-inline')
  void _attachSingleParent(Signal<Object?> parent) {
    final edgeChildren = <_DerivedSignal<Object?>>[];
    final edgeParents = <Signal<Object?>>[];
    try {
      if (parent is _DerivedSignal<Object?>) {
        final parentRt = parent._ensureRuntime();
        final newlyAttached = !parentRt.isAttached;
        parentRt.derivedChildren.add(this);
        parentRt.syncAttachmentState();
        edgeChildren.add(this);
        edgeParents.add(parent);
        if (newlyAttached) {
          _runAttachLoop(
            <_DerivedSignal<Object?>>[parent],
            <int>[0],
            edgeChildren,
            edgeParents,
          );
        } else if (_Scheduler.canPullMidFlush) {
          parent._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
        }
      } else {
        _attachSourceParent(this, parent);
        edgeChildren.add(this);
        edgeParents.add(parent);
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

  static void _runAttachLoop(
    List<_DerivedSignal<Object?>> nodes,
    List<int> cursors,
    List<_DerivedSignal<Object?>> edgeChildren,
    List<Signal<Object?>> edgeParents,
  ) {
    while (nodes.isNotEmpty) {
      final top = nodes.length - 1;
      final node = nodes[top];
      final cursor = cursors[top];
      if (node is _SelectiveSignal<Object?>) {
        if (cursor == 0) {
          cursors[top] = 1;
          final sel = node._inputs[0];
          if (sel is! ConstantSignal<Object?>) {
            if (sel is _DerivedSignal<Object?>) {
              final selRt = sel._ensureRuntime();
              final newlyAttached = !selRt.isAttached;
              selRt.derivedChildren.add(node);
              selRt.syncAttachmentState();
              edgeChildren.add(node);
              edgeParents.add(sel);
              if (newlyAttached) {
                nodes.add(sel);
                cursors.add(0);
              } else if (_Scheduler.canPullMidFlush) {
                sel._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
              }
            } else {
              _attachSourceParent(node, sel);
              edgeChildren.add(node);
              edgeParents.add(sel);
            }
          }
          continue;
        }
        if (cursor == 1) {
          cursors[top] = 2;
          final sel = node._inputs[0];
          if (sel is _DerivedSignal<Object?> &&
              sel._isAttached &&
              _Scheduler.canPullMidFlush) {
            sel._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
          }
          final selVal = sel.value;
          final slot = node._selectSlot(selVal);
          final branch = node._branchForSlot(slot);
          if (node._shouldAttachBranch(branch)) {
            final b = branch!;
            final nodeRt = node._ensureRuntime();
            if (b is _DerivedSignal<Object?>) {
              final bRt = b._ensureRuntime();
              final newlyAttached = !bRt.isAttached;
              bRt.derivedChildren.add(node);
              bRt.syncAttachmentState();
              nodeRt.attachedBranch = b;
              edgeChildren.add(node);
              edgeParents.add(b);
              if (newlyAttached) {
                nodes.add(b);
                cursors.add(0);
              } else if (_Scheduler.canPullMidFlush) {
                b._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
              }
            } else {
              _attachSourceParent(node, b);
              nodeRt.attachedBranch = b;
              edgeChildren.add(node);
              edgeParents.add(b);
            }
          }
          continue;
        }
        nodes.removeLast();
        cursors.removeLast();
        node._ensureFreshOnAttach();
        continue;
      }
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
          } else if (_Scheduler.canPullMidFlush) {
            parent._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
          }
        } else {
          _attachSourceParent(node, parent);
          edgeChildren.add(node);
          edgeParents.add(parent);
        }
        continue;
      }
      nodes.removeLast();
      cursors.removeLast();
      node._ensureFreshOnAttach();
    }
  }

  /// Detaches this node and every derived ancestor that loses its last
  /// listener with it, without recursion.
  @pragma('vm:never-inline')
  void _detachCascade() {
    final pending = <_DerivedSignal<Object?>>[this];
    _runDetachLoop(pending);
  }

  @pragma('vm:never-inline')
  void _detachSingleParent(Signal<Object?> parent) {
    final pending = <_DerivedSignal<Object?>>[];
    Object? firstError;
    StackTrace? firstStack;
    if (parent is _DerivedSignal<Object?>) {
      final parentRt = parent._runtime;
      if (parentRt != null && parentRt.derivedChildren.remove(this)) {
        parentRt.syncAttachmentState();
        if (!parentRt.isAttached) {
          pending.add(parent);
        }
      }
    } else {
      try {
        _detachSourceParent(this, parent);
      } catch (error, stackTrace) {
        firstError = error;
        firstStack = stackTrace;
      }
    }
    if (pending.isNotEmpty) {
      try {
        _runDetachLoop(pending);
      } catch (error, stackTrace) {
        if (firstError == null) {
          firstError = error;
          firstStack = stackTrace;
        }
      }
    }
    final error = firstError;
    if (error != null) {
      Error.throwWithStackTrace(error, firstStack!);
    }
  }

  static void _runDetachLoop(List<_DerivedSignal<Object?>> pending) {
    Object? firstError;
    StackTrace? firstStack;

    void tryDetachStep(_DerivedSignal<Object?> child, Signal<Object?> parent) {
      try {
        _detachStep(child, parent, pending);
      } catch (error, stackTrace) {
        if (firstError == null) {
          firstError = error;
          firstStack = stackTrace;
        }
      }
    }

    while (pending.isNotEmpty) {
      final node = pending.removeLast();
      final rt = node._runtime;
      rt?.pendingNotify = false;
      rt?.deferredBranchDirty = false;
      if (node is _SelectiveSignal<Object?>) {
        if (rt != null) {
          node._clearInactiveExternalSnapshots(rt, rt.cachedBranchSlot);
        }
        final attachedBranch = rt?.attachedBranch;
        if (attachedBranch != null) {
          rt!.attachedBranch = null;
          tryDetachStep(node, attachedBranch);
        }
        final sel = node._inputs[0];
        if (sel is! ConstantSignal<Object?>) {
          tryDetachStep(node, sel);
        }
      } else {
        for (final parent in node._uniqueParents) {
          tryDetachStep(node, parent);
        }
      }
      node._releaseRuntimeIfIdle();
    }
    final error = firstError;
    if (error != null) {
      Error.throwWithStackTrace(error, firstStack!);
    }
  }

  static void _detachStep(
    _DerivedSignal<Object?> child,
    Signal<Object?> parent,
    List<_DerivedSignal<Object?>> pending,
  ) {
    if (parent is _DerivedSignal<Object?>) {
      final parentRt = parent._runtime;
      if (parentRt != null && parentRt.derivedChildren.remove(child)) {
        parentRt.syncAttachmentState();
        if (!parentRt.isAttached) {
          pending.add(parent);
        }
      }
    } else {
      _detachSourceParent(child, parent);
    }
  }

  /// Removes one edge that [_attachCascade] attached, without cascading.
  void _detachEdge(Signal<Object?> parent) {
    final selfRt = _runtime;
    if (selfRt != null &&
        this is _SelectiveSignal<Object?> &&
        identical(selfRt.attachedBranch, parent)) {
      selfRt.attachedBranch = null;
    }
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
      _detachSourceParent(this, parent);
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
      if (_versionOf(input) != rt.lastVersions[i]) {
        return true;
      }
    }
    return false;
  }

  @pragma('vm:prefer-inline')
  bool _commitSingleParentValue(
    _DerivedRuntime<TOut> rt,
    TOut next,
    int parentVersion,
  ) {
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);
    rt.lastVersions[0] = parentVersion;
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
    if (isEqual) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
  }

  @pragma('vm:prefer-inline')
  bool _commitTwoParentValue(
    _DerivedRuntime<TOut> rt,
    TOut next,
    int parentVersion1,
    int parentVersion2,
  ) {
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);
    final lastVersions = rt.lastVersions;
    lastVersions[0] = parentVersion1;
    lastVersions[1] = parentVersion2;
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
    if (isEqual) {
      return false;
    }
    rt.cachedValue = next;
    rt.hasValue = true;
    _version++;
    return true;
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
    final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);

    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      rt.lastVersions[i] = _versionOf(input);
      if (_hasExternalInput &&
          input is! ConstantSignal<Object?> &&
          input is! _DerivedSignal<Object?> &&
          input is! ReadOnlySignal<Object?> &&
          input is! BatchSignalNotifiable<Object?>) {
        rt.lastExternalSnapshots[i] = input.value;
      }
    }

    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;

    if (isEqual) {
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
      if (node is _SelectiveSignal<Object?>) {
        if (cursor == 0) {
          cursors[top] = 1;
          final sel = node._inputs[0];
          if (sel is _DerivedSignal<Object?> && sel._needsPull(visitEpoch)) {
            sel._runtime!.lastPullVisitEpoch = visitEpoch;
            nodes.add(sel);
            cursors.add(0);
          }
          continue;
        }
        if (cursor == 1) {
          cursors[top] = 2;
          final selVal = node._inputs[0].value;
          final slot = node._selectSlot(selVal);
          if (slot > 0) {
            final branch = node._inputs[slot];
            if (branch is _DerivedSignal<Object?> &&
                branch._needsPull(visitEpoch)) {
              branch._runtime!.lastPullVisitEpoch = visitEpoch;
              nodes.add(branch);
              cursors.add(0);
            }
          }
          continue;
        }
        nodes.removeLast();
        cursors.removeLast();
        if (node._recomputeIfStale()) {
          node._ensureRuntime().pendingNotify = true;
          _Scheduler.ensureEnqueuedDuringFlush(node);
        }
        continue;
      }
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

  bool _tryDeferForSelectiveBranches() {
    final rt = _runtime;
    if (rt == null || rt.listeners.isNotEmpty || rt.derivedChildren.isEmpty) {
      return false;
    }
    final visited = Set<_DerivedSignal<Object?>>.identity();
    final stack = <_DerivedSignal<Object?>>[this];
    final owningSelectives = <_SelectiveSignal<Object?>>[];
    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      if (!visited.add(cur)) continue;
      final curRt = cur._runtime;
      if (curRt == null ||
          curRt.listeners.isNotEmpty ||
          curRt.derivedChildren.isEmpty) {
        return false;
      }
      final children = curRt.derivedChildren;
      final multi = children._multi;
      final len = multi != null
          ? multi.length
          : (children._single != null ? 1 : 0);
      for (var i = 0; i < len; i++) {
        final child = multi != null ? multi[i] : children._single!;
        if (child is _SelectiveSignal<Object?> &&
            identical(child._runtime?.attachedBranch, cur) &&
            !identical(
              _backingIdentity(child._inputs[0]),
              _backingIdentity(cur),
            )) {
          owningSelectives.add(child);
        } else {
          stack.add(child);
        }
      }
    }
    if (owningSelectives.isEmpty) return false;
    for (var i = 0; i < owningSelectives.length; i++) {
      final sel = owningSelectives[i];
      final selRt = sel._ensureRuntime();
      selRt.deferredBranchDirty = true;
      selRt.settledCommitEpoch = 0;
      _Scheduler._dirtyQueue.enqueue(sel);
    }
    return true;
  }

  void _flushEvaluateWithChain() {
    _DerivedSignal<Object?> current = this;
    _DerivedRuntime<Object?>? rt = current._runtime;
    if (rt == null || !rt.isAttached) return;
    if (rt.settledCommitEpoch != _Scheduler.flushCommitEpoch) {
      if (current._tryDeferForSelectiveBranches()) return;
      if (current._recomputeIfStale()) {
        rt.pendingNotify = true;
      }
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
            _Scheduler.minDirtyRank >= next._rank) {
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

  void _ensureFreshOnAttach() => _ensureFreshOnAttachBase();

  void _refreshDetachedLocal(int visitEpoch) =>
      _refreshDetachedLocalBase(visitEpoch);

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
