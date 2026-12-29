part of 'engine.dart';

/// Detached and batch-pull evaluation paths for [_DerivedSignal].
extension _DerivedDetachedReads<TOut> on _DerivedSignal<TOut> {
  @pragma('vm:never-inline')
  TOut _readDetachedSlow(_DerivedRuntime<TOut>? rt) {
    if (_Scheduler.isBatching) {
      return _readDetachedInBatch();
    }
    final activeEpoch = _Scheduler.activeDetachedReadEpoch;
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
    _Scheduler.runDetachedRead((epoch) => _ensureFreshDetached(epoch));
    return ensured.cachedValue as TOut;
  }

  /// Evaluates this detached node against the staged values of the batch.
  ///
  /// Uses a memo that the outermost read owns, so each reachable detached
  /// node computes at most once for each outermost read. Allocates no
  /// [_runtime] and keeps existing caches and [_version] unchanged so a write
  /// that reverts later in the same batch cannot poison the detached cache.
  TOut _readDetachedInBatch() => _Scheduler.runDetachedBatchMemo((memo) {
    if (!memo.containsKey(this)) {
      _evaluateDetachedInBatch(memo);
    }
    return memo[this] as TOut;
  });

  static Object? _batchInputValue(
    Signal<Object?> input,
    Map<_DerivedSignal<Object?>, Object?> memo,
  ) => (input is _DerivedSignal<Object?> && !input._isAttached)
      ? memo[input]
      : input.value;

  Object? _detachedValueOf(
    Signal<Object?> input,
    int visitEpoch,
    Object? externalRead,
  ) {
    if (input is _DerivedSignal<Object?> && !input._isAttached) {
      final rt = input._runtime;
      if (rt != null &&
          rt.hasValue &&
          (rt.lastDetachedVisitEpoch == visitEpoch ||
              (rt.validatedGlobalVersion != _kUnvalidatedGlobalVersion &&
                  rt.validatedGlobalVersion ==
                      _Scheduler._cleanGlobalVersion))) {
        return rt.cachedValue;
      }
    }
    return externalRead ?? input.value;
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
      if (node is _SelectiveSignal<Object?>) {
        if (cursor == 0) {
          cursors[top] = 1;
          final sel = node._inputs[0];
          if (sel is _DerivedSignal<Object?> &&
              !sel._isAttached &&
              !memo.containsKey(sel)) {
            nodes.add(sel);
            cursors.add(0);
          }
          continue;
        }
        if (cursor == 1) {
          cursors[top] = 2;
          final selVal = _batchInputValue(node._inputs[0], memo);
          final slot = node._selectSlot(selVal);
          if (slot > 0) {
            final branch = node._inputs[slot];
            if (branch is _DerivedSignal<Object?> &&
                !branch._isAttached &&
                !memo.containsKey(branch)) {
              nodes.add(branch);
              cursors.add(0);
            }
          }
          continue;
        }
        nodes.removeLast();
        cursors.removeLast();
        final selVal = _batchInputValue(node._inputs[0], memo);
        final slot = node._selectSlot(selVal);
        final branchVal = slot > 0
            ? _batchInputValue(node._inputs[slot], memo)
            : null;
        memo[node] = node._computeForSlot(selVal, slot, branchVal);
        continue;
      }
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

  void _ensureFreshOnAttachBase() {
    _ensureFreshDetached(_Scheduler.nextDetachedVisitEpoch());
    final rt = _ensureRuntime();
    if (!rt.isAttached) return;
    if (_Scheduler.isBatching) {
      for (var i = 0; i < rt.lastVersions.length; i++) {
        rt.lastVersions[i] = -1;
      }
      rt.settledCommitEpoch = 0;
      rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
      _Scheduler.enqueueOnBatchAttach(this);
      return;
    }
    // Stamp attached input versions so subsequent attached checks match.
    for (var i = 0; i < _inputs.length; i++) {
      final input = _inputs[i];
      if (input is! ConstantSignal<Object?>) {
        rt.lastVersions[i] = _versionOf(input);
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
        try {
          _refreshDetachedLocal(visitEpoch);
        } catch (_) {
          rootRt.detachedEnterEpoch = 0;
          _Scheduler.invalidateActiveDetachedReadEpoch();
          rethrow;
        }
        return;
      }
    }
    rootRt.detachedEnterEpoch = visitEpoch;
    try {
      _Scheduler.withDetachedTraversal((nodes, cursors) {
        nodes.add(this);
        cursors.add(0);
        try {
          while (nodes.isNotEmpty) {
            final top = nodes.length - 1;
            final node = nodes[top];
            final cursor = cursors[top];
            if (node is _SelectiveSignal<Object?>) {
              if (cursor == 0) {
                cursors[top] = 1;
                final sel = node._inputs[0];
                if (sel is _DerivedSignal<Object?>) {
                  if (!sel._isAttached) {
                    final selRt = sel._ensureRuntime();
                    if (selRt.lastDetachedVisitEpoch != visitEpoch &&
                        selRt.detachedEnterEpoch != visitEpoch) {
                      selRt.detachedEnterEpoch = visitEpoch;
                      nodes.add(sel);
                      cursors.add(0);
                      continue;
                    }
                  } else if (_Scheduler.canPullMidFlush) {
                    sel._pullIfStaleDuringFlush(
                      _Scheduler.nextPullVisitEpoch(),
                    );
                  }
                }
                continue;
              }
              if (cursor == 1) {
                cursors[top] = 2;
                final selVal = _detachedValueOf(
                  node._inputs[0],
                  visitEpoch,
                  null,
                );
                final slot = node._selectSlot(selVal);
                if (slot > 0) {
                  final branch = node._inputs[slot];
                  if (branch is _DerivedSignal<Object?> &&
                      !branch._isAttached) {
                    final brRt = branch._ensureRuntime();
                    if (brRt.lastDetachedVisitEpoch != visitEpoch &&
                        brRt.detachedEnterEpoch != visitEpoch) {
                      brRt.detachedEnterEpoch = visitEpoch;
                      nodes.add(branch);
                      cursors.add(0);
                      continue;
                    }
                  }
                }
                continue;
              }
              nodes.removeLast();
              cursors.removeLast();
              try {
                node._refreshDetachedLocal(visitEpoch);
              } catch (_) {
                node._runtime?.detachedEnterEpoch = 0;
                rethrow;
              }
              continue;
            }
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
            try {
              node._refreshDetachedLocal(visitEpoch);
            } catch (_) {
              node._runtime?.detachedEnterEpoch = 0;
              rethrow;
            }
          }
        } catch (_) {
          for (var i = 0; i < nodes.length; i++) {
            nodes[i]._runtime?.detachedEnterEpoch = 0;
          }
          rethrow;
        }
      });
    } catch (_) {
      rootRt.detachedEnterEpoch = 0;
      _Scheduler.invalidateActiveDetachedReadEpoch();
      rethrow;
    }
  }

  /// Recomputes this node when an input changed. Every detached derived
  /// input is already validated for [visitEpoch].
  void _refreshDetachedLocalBase(int visitEpoch) {
    final rt = _ensureRuntime();
    final wasAttached = rt.isAttached;

    for (var attempt = 0; attempt <= _Scheduler._maxWaves; attempt++) {
      final startGlobalVersion = _Scheduler._globalVersion;
      final startVersion = _version;
      var preVersionSum = 0;
      var changed = !rt.hasValue;
      List<Object?>? externalReads;

      for (var i = 0; i < _inputs.length; i++) {
        final input = _inputs[i];
        if (input is ConstantSignal<Object?>) {
          if (rt.lastVersions[i] != 0) changed = true;
        } else if (input is _DerivedSignal<Object?>) {
          if (input._isAttached && _Scheduler.canPullMidFlush) {
            // Pull through the flush path, which marks the parent for
            // notification. Otherwise the parent keeps its committed
            // snapshot until the flush evaluates it.
            input._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
          }
          final ver = input._version;
          preVersionSum += ver;
          if (ver != rt.lastVersions[i]) changed = true;
        } else if (input is MutableSignal<Object?>) {
          final ver = input.version;
          preVersionSum += ver;
          if (ver != rt.lastVersions[i]) changed = true;
        } else if (input is ReadOnlySignal<Object?>) {
          final ver = input._source.version;
          preVersionSum += ver;
          if (ver != rt.lastVersions[i]) changed = true;
        } else if (input is BatchSignalNotifiable<Object?>) {
          final ver = input.version;
          preVersionSum += ver;
          if (ver != rt.lastVersions[i]) changed = true;
        } else {
          preVersionSum += _ExternalSignalAdapter.versionOf(input);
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
      final globalMoved = _Scheduler._globalVersion != startGlobalVersion;
      final selfMoved = _version != startVersion;
      var inputsMutated = false;

      if (globalMoved || selfMoved || externalReads != null) {
        if (wasAttached && !rt.isAttached) {
          for (var i = 0; i < rt.lastVersions.length; i++) {
            rt.lastVersions[i] = -1;
          }
          rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
          return;
        }
        var postVersionSum = 0;
        var externalMutated = false;
        for (var i = 0; i < _inputs.length; i++) {
          final input = _inputs[i];
          if (input is ConstantSignal<Object?>) continue;
          postVersionSum += _versionOf(input);
          if (externalReads != null &&
              input is! _DerivedSignal<Object?> &&
              input is! MutableSignal<Object?> &&
              input is! ReadOnlySignal<Object?> &&
              input is! BatchSignalNotifiable<Object?> &&
              !_sameSnapshot(externalReads[i], input.value)) {
            externalMutated = true;
          }
        }
        inputsMutated = postVersionSum != preVersionSum || externalMutated;
        if (selfMoved || inputsMutated) {
          if (rt.isAttached &&
              rt.hasValue &&
              !_hasAttachedVersionMismatch(rt)) {
            if (!_Scheduler.isBatching) {
              rt.lastDetachedVisitEpoch = visitEpoch;
            }
            return;
          }
          if (!_Scheduler.isBatching && attempt < _Scheduler._maxWaves) {
            _Scheduler.invalidateActiveDetachedReadEpoch();
            continue;
          }
        }
      }

      final isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);

      if (_Scheduler.isBatching || inputsMutated) {
        for (var i = 0; i < rt.lastVersions.length; i++) {
          rt.lastVersions[i] = -1;
        }
        if (externalReads != null && !inputsMutated) {
          for (var i = 0; i < _inputs.length; i++) {
            final input = _inputs[i];
            if (input is! ConstantSignal<Object?> &&
                input is! _DerivedSignal<Object?> &&
                input is! ReadOnlySignal<Object?> &&
                input is! BatchSignalNotifiable<Object?>) {
              rt.lastExternalSnapshots[i] = externalReads[i];
            }
          }
        }
        rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
      } else {
        for (var i = 0; i < _inputs.length; i++) {
          final input = _inputs[i];
          rt.lastVersions[i] = _versionOf(input);
          if (externalReads != null &&
              input is! ConstantSignal<Object?> &&
              input is! _DerivedSignal<Object?> &&
              input is! ReadOnlySignal<Object?> &&
              input is! BatchSignalNotifiable<Object?>) {
            rt.lastExternalSnapshots[i] = externalReads[i];
          }
        }
        rt.lastDetachedVisitEpoch = visitEpoch;
        if (_tracksGlobalVersion && !_Scheduler._isFlushing && !globalMoved) {
          rt.validatedGlobalVersion = startGlobalVersion;
        } else if (globalMoved) {
          rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
        }
      }

      if (isEqual) {
        return;
      }
      rt.cachedValue = next;
      rt.hasValue = true;
      _version++;
      return;
    }
  }
}
