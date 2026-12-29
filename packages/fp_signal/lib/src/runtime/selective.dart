part of 'engine.dart';

/// Internal base class for Selective Applicative derived [Signal] nodes.
///
/// Static `rank` and [SignalShapeGraph] inputs include the selector/condition
/// and every declared branch (over-approximation), while runtime listener
/// subscriptions attach only to the selector/condition (`_inputs[0]`) and the
/// currently active branch (`_inputs[1]` or `_inputs[2]`).
abstract base class _SelectiveSignal<TOut> extends _DerivedSignal<TOut> {
  _SelectiveSignal(super.inputs, {super.equals, super.debugLabel});

  @override
  bool get _isSelective => true;

  /// Returns `0` when no branch is needed, `1` for `_inputs[1]`, or `2` for
  /// `_inputs[2]`.
  int _selectSlot(Object? selectorValue);

  /// Computes the derived output given [selectorValue], [slot], and the
  /// active [branchValue] (`null` when [slot] == 0).
  TOut _computeForSlot(Object? selectorValue, int slot, Object? branchValue);

  Signal<Object?>? _branchForSlot(int slot) => slot > 0 ? _inputs[slot] : null;

  bool _shouldAttachBranch(Signal<Object?>? branch) =>
      branch != null &&
      branch is! ConstantSignal<Object?> &&
      !identical(_backingIdentity(branch), _backingIdentity(_inputs[0]));

  @override
  TOut _compute() {
    final selVal = _inputs[0].value;
    final slot = _selectSlot(selVal);
    final branchVal = slot > 0 ? _inputs[slot].value : null;
    return _computeForSlot(selVal, slot, branchVal);
  }

  @pragma('vm:prefer-inline')
  bool _isAttachedInputStale(_DerivedRuntime<TOut> rt, int index) {
    final input = _inputs[index];
    if (input is ConstantSignal<Object?>) return false;
    return rt.lastVersions[index] == -1 ||
        _versionOf(input) != rt.lastVersions[index];
  }

  @pragma('vm:never-inline')
  void _clearInactiveExternalSnapshots(
    _DerivedRuntime<TOut> rt,
    int activeSlot,
  ) {
    if (!_hasExternalInput) return;
    final snapshots = rt.lastExternalSnapshots;
    for (var i = 1; i < snapshots.length; i++) {
      if (i != activeSlot) {
        snapshots[i] = null;
        rt.lastVersions[i] = -1;
      }
    }
  }

  void _stampInputSnapshot(
    _DerivedRuntime<TOut> rt,
    int index,
    Signal<Object?> input,
    Object? externalValue,
  ) {
    rt.lastVersions[index] = _versionOf(input);
    if (_hasExternalInput &&
        input is! ConstantSignal<Object?> &&
        input is! _DerivedSignal<Object?> &&
        input is! ReadOnlySignal<Object?> &&
        input is! BatchSignalNotifiable<Object?>) {
      rt.lastExternalSnapshots[index] = externalValue;
    }
  }

  @override
  bool _recomputeIfStale() {
    final rt = _ensureRuntime();
    final hadDeferredBranch = rt.deferredBranchDirty;
    rt.deferredBranchDirty = false;
    final activeSlot = rt.cachedBranchSlot;
    if (!hadDeferredBranch &&
        rt.hasValue &&
        activeSlot >= 0 &&
        !_isAttachedInputStale(rt, 0) &&
        (activeSlot == 0 || !_isAttachedInputStale(rt, activeSlot))) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
      return false;
    }

    final selector = _inputs[0];
    final selVal = selector.value;
    final targetSlot = _selectSlot(selVal);
    final targetBranch = _branchForSlot(targetSlot);
    final needAttachTarget = _shouldAttachBranch(targetBranch);
    final oldAttached = rt.attachedBranch;
    final sameBackingAsOld =
        needAttachTarget &&
        oldAttached != null &&
        identical(
          _backingIdentity(oldAttached),
          _backingIdentity(targetBranch!),
        );
    final newlyAttachedTarget =
        needAttachTarget && targetBranch != null && !sameBackingAsOld;

    if (newlyAttachedTarget) {
      _attachSingleParent(targetBranch);
    } else if (hadDeferredBranch &&
        sameBackingAsOld &&
        targetBranch is _DerivedSignal<Object?> &&
        targetBranch._isAttached) {
      targetBranch._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
    }

    final Object? branchVal;
    final TOut next;
    try {
      branchVal = targetBranch?.value;
      next = _computeForSlot(selVal, targetSlot, branchVal);
    } catch (_) {
      if (newlyAttachedTarget) {
        try {
          _detachSingleParent(targetBranch);
        } catch (_) {
          // Preserve prior active branch/cache; propagate the primary error.
        }
      }
      rethrow;
    }

    final bool isEqual;
    try {
      isEqual = rt.hasValue && _valuesEqual(rt.cachedValue as TOut, next);
    } catch (_) {
      if (newlyAttachedTarget) {
        try {
          _detachSingleParent(targetBranch);
        } catch (_) {}
      }
      rethrow;
    }

    rt.attachedBranch = sameBackingAsOld
        ? oldAttached
        : (needAttachTarget ? targetBranch : null);
    rt.cachedBranchSlot = targetSlot;
    _stampInputSnapshot(rt, 0, selector, selVal);
    if (targetSlot > 0) {
      _stampInputSnapshot(rt, targetSlot, targetBranch!, branchVal);
    }
    _clearInactiveExternalSnapshots(rt, targetSlot);
    rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;

    if (!isEqual) {
      rt.cachedValue = next;
      rt.hasValue = true;
      _version++;
    }

    if (oldAttached != null && !sameBackingAsOld) {
      try {
        _detachSingleParent(oldAttached);
      } catch (_) {
        // The new active branch is committed; isolate removeListener errors.
      }
    }

    return !isEqual;
  }

  @override
  void _ensureFreshOnAttach() {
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
    final sel = _inputs[0];
    if (sel is! ConstantSignal<Object?>) {
      rt.lastVersions[0] = _versionOf(sel);
    } else {
      rt.lastVersions[0] = 0;
    }
    final slot = rt.cachedBranchSlot;
    if (slot > 0) {
      final branch = _inputs[slot];
      rt.lastVersions[slot] = branch is ConstantSignal<Object?>
          ? 0
          : _versionOf(branch);
    }
    if (_Scheduler.canPullMidFlush) {
      rt.settledCommitEpoch = _Scheduler.flushCommitEpoch;
    }
  }

  @override
  void _refreshDetachedLocal(int visitEpoch) {
    final rt = _ensureRuntime();
    final wasAttached = rt.isAttached;

    for (var attempt = 0; attempt <= _Scheduler._maxWaves; attempt++) {
      final startGlobalVersion = _Scheduler._globalVersion;
      final startVersion = _version;

      final selector = _inputs[0];
      var selChanged = !rt.hasValue || rt.cachedBranchSlot < 0;
      Object? externalSelRead;
      var hasExternalSelRead = false;
      if (selector is ConstantSignal<Object?>) {
        if (rt.lastVersions[0] != 0) selChanged = true;
      } else if (selector is _DerivedSignal<Object?>) {
        if (selector._isAttached && _Scheduler.canPullMidFlush) {
          selector._pullIfStaleDuringFlush(_Scheduler.nextPullVisitEpoch());
        }
        if (selector._version != rt.lastVersions[0]) selChanged = true;
      } else if (selector is MutableSignal<Object?>) {
        if (selector.version != rt.lastVersions[0]) selChanged = true;
      } else if (selector is ReadOnlySignal<Object?>) {
        if (selector._source.version != rt.lastVersions[0]) selChanged = true;
      } else if (selector is BatchSignalNotifiable<Object?>) {
        if (selector.version != rt.lastVersions[0]) selChanged = true;
      } else {
        hasExternalSelRead = true;
        externalSelRead = selector.value;
        if (!rt.hasValue ||
            !_sameSnapshot(rt.lastExternalSnapshots[0], externalSelRead)) {
          selChanged = true;
        }
      }

      final selVal = hasExternalSelRead
          ? externalSelRead
          : _detachedValueOf(selector, visitEpoch, null);
      final targetSlot = _selectSlot(selVal);
      var branchChanged = targetSlot != rt.cachedBranchSlot;
      Object? externalBranchRead;
      var hasExternalBranchRead = false;
      Signal<Object?>? activeBranch;

      if (targetSlot > 0) {
        activeBranch = _inputs[targetSlot];
        if (activeBranch is ConstantSignal<Object?>) {
          if (rt.lastVersions[targetSlot] != 0) branchChanged = true;
        } else if (activeBranch is _DerivedSignal<Object?>) {
          if (activeBranch._isAttached && _Scheduler.canPullMidFlush) {
            activeBranch._pullIfStaleDuringFlush(
              _Scheduler.nextPullVisitEpoch(),
            );
          }
          if (activeBranch._version != rt.lastVersions[targetSlot]) {
            branchChanged = true;
          }
        } else if (activeBranch is MutableSignal<Object?>) {
          if (activeBranch.version != rt.lastVersions[targetSlot]) {
            branchChanged = true;
          }
        } else if (activeBranch is ReadOnlySignal<Object?>) {
          if (activeBranch._source.version != rt.lastVersions[targetSlot]) {
            branchChanged = true;
          }
        } else if (activeBranch is BatchSignalNotifiable<Object?>) {
          if (activeBranch.version != rt.lastVersions[targetSlot]) {
            branchChanged = true;
          }
        } else {
          hasExternalBranchRead = true;
          externalBranchRead = activeBranch.value;
          if (!rt.hasValue ||
              !_sameSnapshot(
                rt.lastExternalSnapshots[targetSlot],
                externalBranchRead,
              )) {
            branchChanged = true;
          }
        }
      }

      if (!selChanged && !branchChanged) {
        if (!_Scheduler.isBatching) {
          rt.lastDetachedVisitEpoch = visitEpoch;
          if (_tracksGlobalVersion && !_Scheduler._isFlushing) {
            rt.validatedGlobalVersion = startGlobalVersion;
          }
        }
        return;
      }

      final preSelVersion = selector is ConstantSignal<Object?>
          ? 0
          : _versionOf(selector);
      final preBranchVersion =
          targetSlot > 0 && activeBranch is! ConstantSignal<Object?>
          ? _versionOf(activeBranch!)
          : 0;
      final Object? branchVal = activeBranch == null
          ? null
          : hasExternalBranchRead
          ? externalBranchRead
          : _detachedValueOf(activeBranch, visitEpoch, null);
      final next = _computeForSlot(selVal, targetSlot, branchVal);
      final globalMoved = _Scheduler._globalVersion != startGlobalVersion;
      final selfMoved = _version != startVersion;
      var inputsMutated = false;

      if (globalMoved ||
          selfMoved ||
          hasExternalSelRead ||
          hasExternalBranchRead) {
        if (wasAttached && !rt.isAttached) {
          for (var i = 0; i < rt.lastVersions.length; i++) {
            rt.lastVersions[i] = -1;
          }
          rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
          return;
        }
        final selMutated =
            (selector is! ConstantSignal<Object?> &&
                _versionOf(selector) != preSelVersion) ||
            (hasExternalSelRead &&
                !_sameSnapshot(externalSelRead, selector.value));
        final branchMutated =
            targetSlot > 0 &&
            ((activeBranch is! ConstantSignal<Object?> &&
                    _versionOf(activeBranch!) != preBranchVersion) ||
                (hasExternalBranchRead &&
                    !_sameSnapshot(externalBranchRead, activeBranch!.value)));
        inputsMutated = selMutated || branchMutated;
        if (selfMoved || inputsMutated) {
          if (rt.isAttached &&
              rt.hasValue &&
              rt.cachedBranchSlot >= 0 &&
              !_isAttachedInputStale(rt, 0) &&
              (rt.cachedBranchSlot == 0 ||
                  !_isAttachedInputStale(rt, rt.cachedBranchSlot))) {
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
        if (!inputsMutated) {
          if (hasExternalSelRead) {
            rt.lastExternalSnapshots[0] = externalSelRead;
          }
          if (targetSlot > 0 && hasExternalBranchRead) {
            rt.lastExternalSnapshots[targetSlot] = externalBranchRead;
          }
          rt.cachedBranchSlot = targetSlot;
          _clearInactiveExternalSnapshots(rt, targetSlot);
        } else {
          rt.cachedBranchSlot = -1;
          _clearInactiveExternalSnapshots(rt, -1);
        }
        rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
      } else {
        rt.cachedBranchSlot = targetSlot;
        rt.lastVersions[0] = _versionOf(selector);
        if (selector is! ConstantSignal<Object?> &&
            selector is! _DerivedSignal<Object?> &&
            selector is! ReadOnlySignal<Object?> &&
            selector is! BatchSignalNotifiable<Object?>) {
          rt.lastExternalSnapshots[0] = externalSelRead;
        }
        if (targetSlot > 0) {
          final b = activeBranch!;
          rt.lastVersions[targetSlot] = _versionOf(b);
          if (b is! ConstantSignal<Object?> &&
              b is! _DerivedSignal<Object?> &&
              b is! ReadOnlySignal<Object?> &&
              b is! BatchSignalNotifiable<Object?>) {
            rt.lastExternalSnapshots[targetSlot] = externalBranchRead;
          }
        }
        _clearInactiveExternalSnapshots(rt, targetSlot);
        rt.lastDetachedVisitEpoch = visitEpoch;
        if (_tracksGlobalVersion && !_Scheduler._isFlushing && !globalMoved) {
          rt.validatedGlobalVersion = startGlobalVersion;
        } else if (globalMoved) {
          rt.validatedGlobalVersion = _kUnvalidatedGlobalVersion;
        }
      }

      if (!isEqual) {
        rt.cachedValue = next;
        rt.hasValue = true;
        _version++;
      }
      return;
    }
  }
}

/// Selective choice combinator over a [selector] yielding
/// [SignalChoice<TLeft, TOut>].
///
/// Attaches to [onLeft] only while the selector resolves to [SignalLeft].
base class SelectSignal<TLeft, TOut> extends _SelectiveSignal<TOut> {
  /// Creates a selective choice signal from [selector] and [onLeft].
  SelectSignal({
    required Signal<SignalChoice<TLeft, TOut>> selector,
    required Signal<TOut Function(TLeft value)> onLeft,
    super.equals,
    super.debugLabel,
  }) : super(<Signal<Object?>>[selector, onLeft]);

  @override
  String get _defaultLabel => 'select<$TLeft, $TOut>';

  @override
  int _selectSlot(Object? selectorValue) => switch (selectorValue) {
    SignalLeft<Object?, Object?>() => 1,
    SignalRight<Object?, Object?>() => 0,
    _ => throw StateError('Expected SignalChoice<$TLeft, $TOut>'),
  };

  @override
  TOut _computeForSlot(Object? selectorValue, int slot, Object? branchValue) {
    if (slot == 0) {
      return (selectorValue as SignalRight<TLeft, TOut>).value;
    }
    final left = (selectorValue as SignalLeft<TLeft, TOut>).value;
    final fn = branchValue as TOut Function(TLeft);
    return fn(left);
  }
}

/// Two-way selective branch over a [selector] yielding
/// [SignalChoice<TLeft, TRight>].
///
/// Attaches only to [onLeft] when [SignalLeft] is active, or [onRight] when
/// [SignalRight] is active.
base class BranchSignal<TLeft, TRight, TOut> extends _SelectiveSignal<TOut> {
  /// Creates a two-way selective branch signal.
  BranchSignal({
    required Signal<SignalChoice<TLeft, TRight>> selector,
    required Signal<TOut Function(TLeft value)> onLeft,
    required Signal<TOut Function(TRight value)> onRight,
    super.equals,
    super.debugLabel,
  }) : super(<Signal<Object?>>[selector, onLeft, onRight]);

  @override
  String get _defaultLabel => 'branch<$TLeft, $TRight, $TOut>';

  @override
  int _selectSlot(Object? selectorValue) => switch (selectorValue) {
    SignalLeft<Object?, Object?>() => 1,
    SignalRight<Object?, Object?>() => 2,
    _ => throw StateError('Expected SignalChoice<$TLeft, $TRight>'),
  };

  @override
  TOut _computeForSlot(Object? selectorValue, int slot, Object? branchValue) {
    if (slot == 1) {
      final left = (selectorValue as SignalLeft<TLeft, TRight>).value;
      final fn = branchValue as TOut Function(TLeft);
      return fn(left);
    }
    final right = (selectorValue as SignalRight<TLeft, TRight>).value;
    final fn = branchValue as TOut Function(TRight);
    return fn(right);
  }
}

/// Boolean conditional [Signal] attaching only to [onTrue] or [onFalse].
base class IfSignal<TOut> extends _SelectiveSignal<TOut> {
  /// Creates a boolean conditional signal choosing between [onTrue] and
  /// [onFalse].
  IfSignal({
    required Signal<bool> condition,
    required Signal<TOut> onTrue,
    required Signal<TOut> onFalse,
    super.equals,
    super.debugLabel,
  }) : super(<Signal<Object?>>[condition, onTrue, onFalse]);

  @override
  String get _defaultLabel => 'if<$TOut>';

  @override
  @pragma('vm:prefer-inline')
  int _selectSlot(Object? selectorValue) => (selectorValue as bool) ? 1 : 2;

  @override
  @pragma('vm:prefer-inline')
  TOut _computeForSlot(Object? selectorValue, int slot, Object? branchValue) =>
      branchValue as TOut;
}

/// Nullable fallback [Signal] attaching to [fallback] only while [source] is
/// `null`.
base class OrElseSignal<T extends Object> extends _SelectiveSignal<T> {
  /// Creates a nullable fallback signal yielding [source] when non-null or
  /// [fallback] otherwise.
  OrElseSignal({
    required Signal<T?> source,
    required Signal<T> fallback,
    super.equals,
    super.debugLabel,
  }) : super(<Signal<Object?>>[source, fallback]);

  @override
  String get _defaultLabel => 'orElse<$T>';

  @override
  @pragma('vm:prefer-inline')
  int _selectSlot(Object? selectorValue) => selectorValue == null ? 1 : 0;

  @override
  @pragma('vm:prefer-inline')
  T _computeForSlot(Object? selectorValue, int slot, Object? branchValue) =>
      slot == 0 ? selectorValue as T : branchValue as T;
}
