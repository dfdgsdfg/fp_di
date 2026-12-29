import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class _AtomicHookError implements Exception {
  const _AtomicHookError();
}

final class _AtomicComputeError implements Exception {
  const _AtomicComputeError();
}

final class _AtomicEqualsError implements Exception {
  const _AtomicEqualsError();
}

final class _AtomicDiscardError implements Exception {
  const _AtomicDiscardError();
}

enum _HookKind {
  readDerived,
  writeSource,
  forceNotifyS0,
  nestedBatch,
  nestedAsyncReject,
  attachDetach,
  disposeS1,
  throwError,
}

final class _HookOp {
  const _HookOp({
    required this.kind,
    required this.srcIdx,
    required this.nodeIdx,
    required this.val,
  });

  final _HookKind kind;
  final int srcIdx;
  final int nodeIdx;
  final int val;

  @override
  String toString() =>
      'Hook(${kind.name}, src=$srcIdx, node=$nodeIdx, val=$val)';
}

enum _ComputeFaultKind { reentrantAddAndThrow, reentrantWrite, throwError }

final class _ComputeFault {
  const _ComputeFault({
    required this.nodeIdx,
    required this.kind,
    required this.srcIdx,
    required this.val,
  });

  final int nodeIdx;
  final _ComputeFaultKind kind;
  final int srcIdx;
  final int val;

  @override
  String toString() =>
      'ComputeFault(node=$nodeIdx, ${kind.name}, src=$srcIdx, val=$val)';
}

enum _BatchOpKind {
  write,
  writeCustom,
  forceNotify,
  read,
  attach,
  detach,
  armHook,
  armDup,
  disposeS1,
  nestedBatch,
  nestedAsync,
}

final class _BatchAtom {
  const _BatchAtom({
    required this.kind,
    required this.srcIdx,
    required this.nodeIdx,
    required this.val,
  });

  final _BatchOpKind kind;
  final int srcIdx;
  final int nodeIdx;
  final int val;

  @override
  String toString() => 'Op(${kind.name}, src=$srcIdx, node=$nodeIdx, val=$val)';
}

final class _NotifyingBatchInt extends BatchValueNotifier<int> {
  _NotifyingBatchInt(super.initialValue, {super.debugLabel});

  int _committedBias = 0;
  int? _stagedBias;

  int get bumpBias => (ListenableBatch.isBatching && _stagedBias != null)
      ? _stagedBias!
      : _committedBias;

  void ping() {
    if (isDisposed) return;
    _stagedBias = bumpBias + 1;
    notifyListeners();
  }

  @override
  bool commitBatch() {
    final staged = _stagedBias;
    _stagedBias = null;
    if (!isDisposed && staged != null) {
      _committedBias = staged;
    }
    return super.commitBatch();
  }

  @override
  void discardStaged() {
    _stagedBias = null;
    super.discardStaged();
  }
}

final class _CountingValueNotifier extends ValueNotifier<int> {
  _CountingValueNotifier(super.value);

  int listenerCount = 0;
  int _notifyDepth = 0;
  bool get isNotifying => _notifyDepth > 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }

  @override
  void notifyListeners() {
    _notifyDepth++;
    try {
      super.notifyListeners();
    } finally {
      _notifyDepth--;
    }
  }
}

final class _FlakyCustomListenable implements BatchValueNotifiable<int> {
  _FlakyCustomListenable(this._committed, this.telemetry);

  final _AtomicTelemetry telemetry;
  int _committed;
  int? _staged;
  bool _hasStaged = false;
  bool _disposed = false;
  int _version = 0;
  bool armDiscardThrow = false;
  final List<VoidCallback> _listeners = <VoidCallback>[];

  @override
  String? get debugLabel => 'sCustom';

  @override
  int get version => _version;

  @override
  int get value =>
      (_hasStaged && ListenableBatch.isBatching) ? _staged! : _committed;

  void write(int next) {
    if (_disposed) return;
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this);
  }

  @override
  void addListener(VoidCallback listener) {
    if (_disposed) return;
    _listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_disposed) return;
    _listeners.remove(listener);
  }

  @override
  bool commitBatch() {
    if (_disposed || !_hasStaged) return false;
    final next = _staged!;
    _staged = null;
    _hasStaged = false;
    if (_committed == next) return false;
    _committed = next;
    _version++;
    return _listeners.isNotEmpty;
  }

  @override
  void notifyBatchListeners() {
    if (_disposed || _listeners.isEmpty) return;
    final snapshot = List<VoidCallback>.of(_listeners);
    for (var i = 0; i < snapshot.length; i++) {
      snapshot[i]();
    }
  }

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
    if (armDiscardThrow) {
      armDiscardThrow = false;
      telemetry.discardThrowsFired++;
      throw const _AtomicDiscardError();
    }
  }

  void dispose() {
    _disposed = true;
    _staged = null;
    _hasStaged = false;
    _listeners.clear();
  }
}

final class _AtomicTelemetry {
  int hooksFired = 0;
  int nestedBatchesFired = 0;
  int throwsIsolated = 0;
  int asyncRejectsChecked = 0;
  int guardedSwitchesChecked = 0;
  int duplicateRemovalsChecked = 0;
  int crossDupRemovalsChecked = 0;
  int forceNotificationsChecked = 0;
  int computeFaultsFired = 0;
  int equalsFaultsFired = 0;
  int discardThrowsFired = 0;
  int disposalsChecked = 0;

  List<String> missing() => <String>[
    if (hooksFired == 0) 'hooksFired',
    if (nestedBatchesFired == 0) 'nestedBatchesFired',
    if (throwsIsolated == 0) 'throwsIsolated',
    if (asyncRejectsChecked == 0) 'asyncRejectsChecked',
    if (guardedSwitchesChecked == 0) 'guardedSwitchesChecked',
    if (duplicateRemovalsChecked == 0) 'duplicateRemovalsChecked',
    if (crossDupRemovalsChecked == 0) 'crossDupRemovalsChecked',
    if (forceNotificationsChecked == 0) 'forceNotificationsChecked',
    if (computeFaultsFired == 0) 'computeFaultsFired',
    if (equalsFaultsFired == 0) 'equalsFaultsFired',
    if (discardThrowsFired == 0) 'discardThrowsFired',
    if (disposalsChecked == 0) 'disposalsChecked',
  ];
}

final class _AtomicObs {
  const _AtomicObs({
    required this.isBatching,
    required this.batchDerivedMatch,
    required this.externalDerivedMatch,
    required this.extDirtyAfterAbortedWave,
    required this.lastReadFresh,
    required this.guardedOffEvalClean,
    required this.duplicateDispatchClean,
    required this.zombieProbeCalls,
    required this.s1Disposed,
    required this.s1Value,
    required this.anyExtAttached,
    required this.extListenerCount,
  });

  final bool isBatching;
  final bool batchDerivedMatch;
  final bool externalDerivedMatch;
  final bool extDirtyAfterAbortedWave;
  final bool lastReadFresh;
  final bool guardedOffEvalClean;
  final bool duplicateDispatchClean;
  final int zombieProbeCalls;
  final bool s1Disposed;
  final int s1Value;
  final bool anyExtAttached;
  final int extListenerCount;
}

final TemporalSpec<_AtomicObs, void, String, void, void>
_atomicSpec = TemporalSpec<_AtomicObs, void, String, void, void>.all([
  TemporalSpec.invariant('SchedulerIdle', holds: (s) => !s.state!.isBatching),
  TemporalSpec.invariant(
    'AllBatchDerivedMatch',
    holds: (s) => s.state!.batchDerivedMatch,
  ),
  TemporalSpec.invariant(
    'AllExternalDerivedMatch',
    holds: (s) =>
        s.state!.extDirtyAfterAbortedWave || s.state!.externalDerivedMatch,
  ),
  TemporalSpec.invariant(
    'DetachedReadFresh',
    when: (s) => s.event == 'read',
    holds: (s) => s.state!.lastReadFresh,
  ),
  TemporalSpec.invariant(
    'GuardedSelectiveZeroOffEval',
    holds: (s) => s.state!.guardedOffEvalClean,
  ),
  TemporalSpec.invariant(
    'NoDuplicateOverDispatch',
    holds: (s) => s.state!.duplicateDispatchClean,
  ),
  TemporalSpec.invariant(
    'NoZombieAttachListener',
    holds: (s) => s.state!.zombieProbeCalls == 0,
  ),
  TemporalSpec.invariant(
    'DetachedExternalClean',
    when: (s) => s.hasState && !s.state!.anyExtAttached,
    holds: (s) => s.state!.extListenerCount == 0,
  ),
  TemporalSpec.transition(
    'DisposedSourceFrozen',
    (prev, next, _) =>
        !prev.s1Disposed || (next.s1Disposed && next.s1Value == prev.s1Value),
  ),
], debugLabel: 'AtomicListenableSpec');

final class _AtomicListenableVm {
  _AtomicListenableVm(
    int init0,
    int init1,
    int initExt,
    int? initOpt,
    this.telemetry,
  ) : s0 = _NotifyingBatchInt(init0, debugLabel: 's0'),
      ext = _CountingValueNotifier(initExt),
      opt = BatchValueNotifier<int?>(initOpt, debugLabel: 'opt'),
      sCustom = _FlakyCustomListenable(init0, telemetry) {
    s1 = BatchValueNotifier<int>(
      init1,
      debugLabel: 's1',
      equals: (int prev, int next) {
        if (armS1EqualsThrow && !ext.isNotifying) {
          armS1EqualsThrow = false;
          telemetry.equalsFaultsFired++;
          throw const _AtomicEqualsError();
        }
        if (armS1EqualsDispose) {
          armS1EqualsDispose = false;
          telemetry.equalsFaultsFired++;
          s1.dispose();
          s1Disposed = true;
          telemetry.disposalsChecked++;
          return false;
        }
        return prev == next;
      },
    );

    d0 = s0.map((int x) {
      _maybeRunComputeFault(0);
      staleAfterComputeThrow.remove(0);
      return x + 1 + s0.bumpBias;
    }, debugLabel: 'd0');
    d1 = (s0, s1).zip.mapN((int a, int b) {
      _maybeRunComputeFault(1);
      staleAfterComputeThrow.remove(1);
      return a + b;
    }, debugLabel: 'd1');
    d2 = (d0, d1).zip.mapN((int a, int b) {
      staleAfterComputeThrow.remove(2);
      return (a * 2) + b;
    }, debugLabel: 'd2');
    dExt1 = ext.map((int x) => x * 10, debugLabel: 'dExt1');
    dExt2 = dExt1.map((int x) => x + 1, debugLabel: 'dExt2');
    dSel = opt
        .map((int? v) => v != null)
        .choose(
          onTrue: opt.map((int? v) {
            if (v == null) {
              guardedEvaluatedOnNull = true;
              throw StateError(
                'O1 violation: evaluated onTrue while opt == null',
              );
            }
            _maybeRunComputeFault(5);
            staleAfterComputeThrow.remove(5);
            guardedTrueEvals++;
            return v * 10;
          }),
          onFalse: const ConstantValueListenable<int>(-1),
          debugLabel: 'dSel',
        );
    dOptSel = opt
        .map((int? v) => v != null)
        .choose(onTrue: dExt1, onFalse: d0, debugLabel: 'dOptSel');

    nodes = <ValueListenable<int>>[d0, d1, d2, dExt1, dExt2, dSel, dOptSel];
    hookTargets = <ValueListenable<Object?>>[s0, s1, ext, ...nodes];
    listeners = List<List<VoidCallback>>.generate(
      nodes.length,
      (_) => <VoidCallback>[],
    );
    hookQueues = List<List<_HookOp>>.generate(
      hookTargets.length,
      (_) => <_HookOp>[],
    );
    hookDispatchers = <VoidCallback?>[
      for (var i = 0; i < hookTargets.length; i++) null,
    ];
    computeFaults = <int, _ComputeFault?>{0: null, 1: null, 5: null};
    dupFn = _onDupNotify;
    crossRemoverFn = _onCrossRemove;
    dupWaveProbeFn = () => dupWavesThisStep++;
    zombieProbeFn = () => zombieProbeCalls++;
    monitor = _atomicSpec.createMonitor(name: 'AtomicListenable');
    monitor.onCreate(initialState: observe());
  }

  final _AtomicTelemetry telemetry;
  final _NotifyingBatchInt s0;
  late final BatchValueNotifier<int> s1;
  final _CountingValueNotifier ext;
  final BatchValueNotifier<int?> opt;
  final _FlakyCustomListenable sCustom;

  late final SignalValueListenable<int> d0;
  late final SignalValueListenable<int> d1;
  late final SignalValueListenable<int> d2;
  late final SignalValueListenable<int> dExt1;
  late final SignalValueListenable<int> dExt2;
  late final SignalValueListenable<int> dSel;
  late final SignalValueListenable<int> dOptSel;

  late final List<ValueListenable<int>> nodes;
  late final List<ValueListenable<Object?>> hookTargets;
  late final List<List<VoidCallback>> listeners;
  late final List<List<_HookOp>> hookQueues;
  late final List<VoidCallback?> hookDispatchers;
  late final Map<int, _ComputeFault?> computeFaults;
  late final TemporalMonitor<_AtomicObs, void, String, void, void> monitor;

  int guardedTrueEvals = 0;
  bool guardedEvaluatedOnNull = false;
  bool guardedOffEvalClean = true;
  bool lastReadFresh = true;
  bool extDirtyAfterAbortedWave = false;
  bool _extMutatedThisStep = false;
  bool s1Disposed = false;
  bool armS1EqualsThrow = false;
  bool armS1EqualsDispose = false;

  bool _attachingD2 = false;
  final Set<int> _faultNodesThisStep = <int>{};
  final Set<int> staleAfterComputeThrow = <int>{};
  int zombieProbeCalls = 0;
  late final VoidCallback zombieProbeFn;

  late final VoidCallback dupFn;
  late final VoidCallback crossRemoverFn;
  late final VoidCallback dupWaveProbeFn;
  ValueListenable<int>? _dupTarget;
  bool dupOnDerived = false;
  bool dupCrossRemover = false;
  bool _hasCrossRemover = false;
  bool _hasWaveProbe = false;
  int dupActiveCount = 0;
  bool dupArmed = false;
  int dupInvocationsThisWave = 0;
  int dupWavesThisStep = 0;
  bool duplicateDispatchClean = true;

  bool get anyExtDependentAttached =>
      isAttachedNode(3) ||
      isAttachedNode(4) ||
      (isAttachedNode(6) &&
          (opt.value != null || staleAfterComputeThrow.contains(6)));

  bool _hasDirectListener(int nodeIdx) =>
      listeners[nodeIdx].isNotEmpty ||
      hookDispatchers[3 + nodeIdx] != null ||
      (nodeIdx == 0 && dupOnDerived && dupActiveCount > 0);

  bool isAttachedNode(int nodeIdx) => switch (nodeIdx) {
    0 =>
      _hasDirectListener(0) ||
          _hasDirectListener(2) ||
          (_hasDirectListener(6) && opt.value == null),
    1 => _hasDirectListener(1) || _hasDirectListener(2),
    3 =>
      _hasDirectListener(3) ||
          _hasDirectListener(4) ||
          (_hasDirectListener(6) && opt.value != null),
    _ => _hasDirectListener(nodeIdx),
  };

  void _maybeRunComputeFault(int nodeIdx) {
    final f = computeFaults[nodeIdx];
    if (f == null) return;
    computeFaults[nodeIdx] = null;
    if (ext.isNotifying && f.kind != _ComputeFaultKind.reentrantWrite) {
      return;
    }
    telemetry.computeFaultsFired++;
    switch (f.kind) {
      case _ComputeFaultKind.reentrantAddAndThrow:
        _faultNodesThisStep.add(nodeIdx);
        if (_attachingD2) {
          d2.addListener(zombieProbeFn);
        }
        throw const _AtomicComputeError();
      case _ComputeFaultKind.reentrantWrite:
        _applySourceWriteRaw(f.srcIdx, f.val);
      case _ComputeFaultKind.throwError:
        _faultNodesThisStep.add(nodeIdx);
        throw const _AtomicComputeError();
    }
  }

  int expectedNode(int nodeIdx) {
    final v0 = s0.value;
    final v1 = s1.value;
    final vExt = ext.value;
    final vOpt = opt.value;
    final e0 = v0 + 1 + s0.bumpBias;
    final e1 = v0 + v1;
    final e2 = (e0 * 2) + e1;
    final eExt1 = vExt * 10;
    final eExt2 = eExt1 + 1;
    final eSel = vOpt == null ? -1 : vOpt * 10;
    final eOptSel = vOpt == null ? e0 : eExt1;
    return switch (nodeIdx) {
      0 => e0,
      1 => e1,
      2 => e2,
      3 => eExt1,
      4 => eExt2,
      5 => eSel,
      _ => eOptSel,
    };
  }

  void _onDupNotify() {
    dupInvocationsThisWave++;
    if (dupArmed && !dupCrossRemover) {
      dupArmed = false;
      _dupTarget!.removeListener(dupFn);
      dupActiveCount--;
      telemetry.duplicateRemovalsChecked++;
      if (dupOnDerived) {
        telemetry.crossDupRemovalsChecked++;
      }
    }
  }

  void _onCrossRemove() {
    if (dupArmed && dupCrossRemover) {
      dupArmed = false;
      _dupTarget!.removeListener(dupFn);
      dupActiveCount--;
      telemetry.duplicateRemovalsChecked++;
      telemetry.crossDupRemovalsChecked++;
    }
  }

  void clearDupListeners() {
    final target = _dupTarget;
    if (target == null) return;
    if (_hasCrossRemover) {
      target.removeListener(crossRemoverFn);
      _hasCrossRemover = false;
    }
    while (dupActiveCount > 0) {
      target.removeListener(dupFn);
      dupActiveCount--;
    }
    if (_hasWaveProbe) {
      target.removeListener(dupWaveProbeFn);
      _hasWaveProbe = false;
    }
    _dupTarget = null;
    dupOnDerived = false;
    dupCrossRemover = false;
    dupArmed = false;
  }

  void armDupListeners({
    required bool onDerived,
    required bool triple,
    required bool crossRemover,
  }) {
    clearDupListeners();
    final ValueListenable<int> target = onDerived ? d0 : s0;
    _dupTarget = target;
    dupOnDerived = onDerived;
    dupCrossRemover = crossRemover;
    final count = triple ? 3 : 2;
    if (crossRemover) {
      target.addListener(crossRemoverFn);
      _hasCrossRemover = true;
    }
    for (var i = 0; i < count; i++) {
      target.addListener(dupFn);
    }
    target.addListener(dupWaveProbeFn);
    _hasWaveProbe = true;
    dupActiveCount = count;
    dupArmed = true;
  }

  void armHook(int targetIdx, _HookOp op) {
    if (targetIdx == 1 && s1Disposed) return;
    final safeOp = (targetIdx == 2 && op.kind == _HookKind.throwError)
        ? _HookOp(
            kind: _HookKind.readDerived,
            srcIdx: op.srcIdx,
            nodeIdx: op.nodeIdx,
            val: op.val,
          )
        : op;
    final q = hookQueues[targetIdx];
    q.add(safeOp);
    if (hookDispatchers[targetIdx] == null) {
      void dispatcher() => _fireHooks(targetIdx);
      hookDispatchers[targetIdx] = dispatcher;
      hookTargets[targetIdx].addListener(dispatcher);
    }
  }

  void armComputeFault(_ComputeFault fault) {
    computeFaults[fault.nodeIdx] = fault;
  }

  void _fireHooks(int targetIdx) {
    final q = hookQueues[targetIdx];
    final dispatcher = hookDispatchers[targetIdx];
    if (q.isEmpty) {
      if (dispatcher != null) {
        hookDispatchers[targetIdx] = null;
        hookTargets[targetIdx].removeListener(dispatcher);
      }
      return;
    }
    final ops = List<_HookOp>.of(q);
    q.clear();
    if (dispatcher != null) {
      hookDispatchers[targetIdx] = null;
      hookTargets[targetIdx].removeListener(dispatcher);
    }

    for (final op in ops) {
      telemetry.hooksFired++;
      switch (op.kind) {
        case _HookKind.readDerived:
          final _ = nodes[op.nodeIdx].value;
        case _HookKind.writeSource:
          _applySourceWriteRaw(op.srcIdx, op.val);
        case _HookKind.forceNotifyS0:
          telemetry.forceNotificationsChecked++;
          s0.ping();
        case _HookKind.nestedBatch:
          telemetry.nestedBatchesFired++;
          ListenableBatch.run(() {
            _applySourceWriteRaw(op.srcIdx, op.val);
            final _ = nodes[op.nodeIdx].value;
            final detached = [
              for (var i = 0; i < nodes.length; i++)
                if (!isAttachedNode(i)) i,
            ].firstOrNull;
            if (detached != null) {
              void temp() {}
              nodes[detached].addListener(temp);
              nodes[detached].removeListener(temp);
            }
          });
        case _HookKind.nestedAsyncReject:
          telemetry.asyncRejectsChecked++;
          try {
            ListenableBatch.run(() async {
              _applySourceWriteRaw(op.srcIdx, op.val);
            });
          } on ArgumentError {
            // Expected synchronous-batch enforcement inside hooks.
          }
        case _HookKind.attachDetach:
          void temp() {}
          nodes[op.nodeIdx].addListener(temp);
          nodes[op.nodeIdx].removeListener(temp);
        case _HookKind.disposeS1:
          if (!s1Disposed) {
            s1.dispose();
            s1Disposed = true;
            telemetry.disposalsChecked++;
          }
        case _HookKind.throwError:
          if (!ext.isNotifying) {
            throw const _AtomicHookError();
          }
      }
    }
  }

  void _applySourceWriteRaw(int srcIdx, int val) {
    switch (srcIdx) {
      case 0:
        s0.value = val;
      case 1:
        s1.value = val;
      case 2:
        if (ext.value != val) {
          _extMutatedThisStep = true;
          ext.value = val;
          extDirtyAfterAbortedWave = false;
        }
      case 3:
        opt.value = val.isOdd ? null : val;
    }
  }

  void attachNode(int nodeIdx) {
    void listener() {}
    if (nodeIdx == 2) {
      _attachingD2 = true;
      try {
        nodes[2].addListener(listener);
      } finally {
        _attachingD2 = false;
      }
      listeners[2].add(listener);
      return;
    }
    nodes[nodeIdx].addListener(listener);
    listeners[nodeIdx].add(listener);
  }

  void detachNode(int nodeIdx) {
    if (listeners[nodeIdx].isEmpty) return;
    final listener = listeners[nodeIdx].removeLast();
    nodes[nodeIdx].removeListener(listener);
  }

  void readNode(int nodeIdx) {
    final first = nodes[nodeIdx].value;
    final second = nodes[nodeIdx].value;
    final expected = expectedNode(nodeIdx);
    if ((isAttachedNode(nodeIdx) && staleAfterComputeThrow.contains(nodeIdx)) ||
        (extDirtyAfterAbortedWave &&
            (nodeIdx == 3 || nodeIdx == 4 || nodeIdx == 6))) {
      lastReadFresh = second == first;
    } else {
      lastReadFresh = first == expected && second == first;
    }
  }

  void _markStaleFromComputeFault(int? faultNode) {
    switch (faultNode) {
      case 0:
        staleAfterComputeThrow.addAll(const <int>[0, 2, 6]);
      case 1:
        staleAfterComputeThrow.addAll(const <int>[1, 2]);
      case 5:
        staleAfterComputeThrow.add(5);
    }
  }

  void runGuardedStep(String eventName, void Function() body) {
    final preDupCount = dupActiveCount;
    final wasDupArmed = dupArmed;
    final preOptVal = opt.value;
    final selAttachedBefore = isAttachedNode(5);
    dupInvocationsThisWave = 0;
    dupWavesThisStep = 0;
    _faultNodesThisStep.clear();
    _extMutatedThisStep = false;

    var caughtError = false;
    try {
      body();
    } on _AtomicHookError {
      caughtError = true;
      telemetry.throwsIsolated++;
    } on _AtomicComputeError {
      caughtError = true;
      telemetry.throwsIsolated++;
    } on _AtomicEqualsError {
      caughtError = true;
      telemetry.throwsIsolated++;
    } finally {
      for (final faultNode in _faultNodesThisStep) {
        _markStaleFromComputeFault(faultNode);
      }
      _faultNodesThisStep.clear();
      if (caughtError && _extMutatedThisStep) {
        extDirtyAfterAbortedWave = true;
      }
    }

    if (!caughtError && dupWavesThisStep > 0 && preDupCount > 0) {
      final expectedPerWave = wasDupArmed ? preDupCount - 1 : preDupCount;
      if (dupInvocationsThisWave != dupWavesThisStep * expectedPerWave) {
        duplicateDispatchClean = false;
      }
    }

    if (selAttachedBefore &&
        preOptVal != null &&
        opt.value == null &&
        !caughtError) {
      telemetry.guardedSwitchesChecked++;
    }
    if (guardedEvaluatedOnNull) {
      guardedOffEvalClean = false;
    }

    monitor.onStateChange(observe(), event: eventName);
  }

  _AtomicObs observe() {
    if (opt.value == null) {
      staleAfterComputeThrow.remove(5);
    } else {
      staleAfterComputeThrow.remove(6);
    }
    for (final i in const <int>[0, 1, 2, 5, 6]) {
      if (!isAttachedNode(i)) {
        staleAfterComputeThrow.remove(i);
      }
    }
    var batchMatch = true;
    for (final i in const <int>[0, 1, 2, 5]) {
      if (isAttachedNode(i) &&
          !staleAfterComputeThrow.contains(i) &&
          nodes[i].value != expectedNode(i)) {
        batchMatch = false;
      }
    }
    var extMatch = true;
    for (final i in const <int>[3, 4, 6]) {
      if (isAttachedNode(i) &&
          !staleAfterComputeThrow.contains(i) &&
          nodes[i].value != expectedNode(i)) {
        extMatch = false;
      }
    }
    if (extDirtyAfterAbortedWave && !anyExtDependentAttached) {
      extDirtyAfterAbortedWave = false;
    }
    return _AtomicObs(
      isBatching: ListenableBatch.isBatching,
      batchDerivedMatch: batchMatch,
      externalDerivedMatch: extMatch,
      extDirtyAfterAbortedWave: extDirtyAfterAbortedWave,
      lastReadFresh: lastReadFresh,
      guardedOffEvalClean: guardedOffEvalClean,
      duplicateDispatchClean: duplicateDispatchClean,
      zombieProbeCalls: zombieProbeCalls,
      s1Disposed: s1Disposed,
      s1Value: s1.value,
      anyExtAttached: anyExtDependentAttached || hookQueues[2].isNotEmpty,
      extListenerCount: ext.listenerCount,
    );
  }

  void dispose() {
    clearDupListeners();
    for (var i = 0; i < hookTargets.length; i++) {
      final d = hookDispatchers[i];
      if (d != null) {
        hookTargets[i].removeListener(d);
        hookDispatchers[i] = null;
      }
      hookQueues[i].clear();
    }
    for (var i = 0; i < nodes.length; i++) {
      for (final l in listeners[i]) {
        nodes[i].removeListener(l);
      }
      listeners[i].clear();
    }
    sCustom.armDiscardThrow = false;
    sCustom.dispose();
    s0.dispose();
    s1.dispose();
    ext.dispose();
    opt.dispose();
    monitor.onDispose();
    monitor.disposeMonitor();
  }
}

TemporalGenerator<_AtomicListenableVm> _buildAtomicListenableGenerator(
  _AtomicTelemetry telemetry,
) {
  final initGen = Gen.combine4(
    Gen.integer(min: 1, max: 10),
    Gen.integer(min: 1, max: 10),
    Gen.integer(min: 1, max: 10),
    Gen.integer(min: 1, max: 10).nullable(),
  );
  final nodeGen = Gen.constantFrom(const <int>[0, 1, 2, 3, 4, 5, 6]);
  final computeNodeGen = Gen.constantFrom(const <int>[0, 1, 5]);
  final srcGen = Gen.constantFrom(const <int>[0, 1, 2, 3]);
  final reentrantWriteSrcGen = Gen.constantFrom(const <int>[1, 2]);
  final hookTargetGen = Gen.constantFrom(const <int>[
    0,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
  ]);
  final valGen = Gen.constantFrom(<int>[for (var i = 1; i <= 12; i++) i]);
  final hookGen = Gen.combine4(
    Gen.constantFrom(_HookKind.values),
    srcGen,
    nodeGen,
    valGen,
  ).map((t) => _HookOp(kind: t.$1, srcIdx: t.$2, nodeIdx: t.$3, val: t.$4));
  final computeFaultGen =
      Gen.combine4(
        computeNodeGen,
        Gen.constantFrom(_ComputeFaultKind.values),
        reentrantWriteSrcGen,
        valGen,
      ).map(
        (t) =>
            _ComputeFault(nodeIdx: t.$1, kind: t.$2, srcIdx: t.$3, val: t.$4),
      );
  final batchAtomGen = Gen.combine4(
    Gen.constantFrom(_BatchOpKind.values),
    srcGen,
    nodeGen,
    valGen,
  ).map((t) => _BatchAtom(kind: t.$1, srcIdx: t.$2, nodeIdx: t.$3, val: t.$4));

  return TemporalGenerator.withInitialState<
    _AtomicListenableVm,
    (int, int, int, int?)
  >(
    name: 'AtomicListenableGenerator',
    initialState: initGen,
    create: (init, _, _) =>
        _AtomicListenableVm(init.$1, init.$2, init.$3, init.$4, telemetry),
    actions: [
      PbtAction.withInput<_AtomicListenableVm, int>(
        name: 'attach',
        weight: 4,
        input: nodeGen,
        run: (vm, n, _) => vm.runGuardedStep('attach', () => vm.attachNode(n)),
      ),
      PbtAction.withInput<_AtomicListenableVm, int>(
        name: 'detach',
        weight: 1,
        input: nodeGen,
        guard: (vm) => vm.listeners.any((l) => l.isNotEmpty),
        run: (vm, n, _) {
          final target = vm.listeners[n].isNotEmpty
              ? n
              : vm.listeners.indexWhere((l) => l.isNotEmpty);
          if (target < 0) return;
          vm.runGuardedStep('detach', () => vm.detachNode(target));
        },
      ),
      PbtAction.withInput<_AtomicListenableVm, int>(
        name: 'read',
        weight: 2,
        input: nodeGen,
        run: (vm, n, _) => vm.runGuardedStep('read', () => vm.readNode(n)),
      ),
      PbtAction.withInput<_AtomicListenableVm, (int, int)>(
        name: 'writeSource',
        weight: 4,
        input: Gen.combine2(srcGen, valGen),
        run: (vm, input, _) => vm.runGuardedStep('writeSource', () {
          vm._applySourceWriteRaw(input.$1, input.$2);
        }),
      ),
      PbtAction.sync('forceNotifyS0', (vm) {
        vm.runGuardedStep('forceNotifyS0', () {
          vm.telemetry.forceNotificationsChecked++;
          vm.s0.ping();
        });
      }),
      PbtAction.withInput<_AtomicListenableVm, (List<_BatchAtom>, bool)>(
        name: 'runBatch',
        weight: 3,
        input: Gen.combine2(
          Gen.list(batchAtomGen, minLength: 1, maxLength: 3),
          Gen.boolean(),
        ),
        run: (vm, input, _) => vm.runGuardedStep('runBatch', () {
          final (ops, runOuterAsync) = input;
          ListenableBatch.run(() {
            for (final op in ops) {
              switch (op.kind) {
                case _BatchOpKind.write:
                  vm._applySourceWriteRaw(op.srcIdx, op.val);
                case _BatchOpKind.writeCustom:
                  vm.sCustom.write(op.val);
                case _BatchOpKind.forceNotify:
                  telemetry.forceNotificationsChecked++;
                  vm.s0.ping();
                case _BatchOpKind.read:
                  final _ = vm.nodes[op.nodeIdx].value;
                case _BatchOpKind.attach:
                  vm.attachNode(op.nodeIdx);
                case _BatchOpKind.detach:
                  vm.detachNode(op.nodeIdx);
                case _BatchOpKind.armHook:
                  vm.armHook(
                    op.nodeIdx,
                    _HookOp(
                      kind: _HookKind.readDerived,
                      srcIdx: op.srcIdx,
                      nodeIdx: op.nodeIdx,
                      val: op.val,
                    ),
                  );
                case _BatchOpKind.armDup:
                  vm.armDupListeners(
                    onDerived: op.nodeIdx.isOdd,
                    triple: op.val.isEven,
                    crossRemover: op.srcIdx.isOdd,
                  );
                case _BatchOpKind.disposeS1:
                  if (!vm.s1Disposed) {
                    vm.s1.dispose();
                    vm.s1Disposed = true;
                    telemetry.disposalsChecked++;
                  }
                case _BatchOpKind.nestedBatch:
                  telemetry.nestedBatchesFired++;
                  ListenableBatch.run(() {
                    vm._applySourceWriteRaw(op.srcIdx, op.val);
                    final _ = vm.nodes[op.nodeIdx].value;
                  });
                case _BatchOpKind.nestedAsync:
                  telemetry.asyncRejectsChecked++;
                  try {
                    ListenableBatch.run(() async {
                      vm.sCustom.write(vm.sCustom.value + 1);
                      vm._applySourceWriteRaw(op.srcIdx, op.val);
                    });
                  } on ArgumentError {
                    // Caught inside outer sync batch; outer must still discard.
                  }
              }
            }
          });
          if (runOuterAsync) {
            telemetry.asyncRejectsChecked++;
            final prevCustom = vm.sCustom.value;
            final prevS0 = vm.s0.value;
            try {
              ListenableBatch.run(() {
                return ListenableBatch.run(() async {
                  vm.sCustom.write(prevCustom + 1);
                  vm.s0.value = prevS0 + 1;
                });
              });
            } on ArgumentError {
              // N3: discarding throwing sCustom must still discard s0.
            }
            expect(vm.sCustom.value, prevCustom);
            expect(vm.s0.value, prevS0);
          }
        }),
      ),
      PbtAction.withInput<_AtomicListenableVm, (int, _HookOp)>(
        name: 'armHook',
        weight: 3,
        input: Gen.combine2(hookTargetGen, hookGen),
        run: (vm, input, _) => vm.runGuardedStep('armHook', () {
          vm.armHook(input.$1, input.$2);
        }),
      ),
      PbtAction.withInput<_AtomicListenableVm, _ComputeFault>(
        name: 'armComputeFault',
        weight: 2,
        input: computeFaultGen,
        run: (vm, fault, _) => vm.runGuardedStep('armComputeFault', () {
          vm.armComputeFault(fault);
        }),
      ),
      PbtAction.withInput<_AtomicListenableVm, bool>(
        name: 'armEqualsFault',
        weight: 2,
        input: Gen.boolean(),
        guard: (vm) => !vm.s1Disposed,
        run: (vm, disposeInstead, _) => vm.runGuardedStep('armEqualsFault', () {
          if (disposeInstead) {
            vm.armS1EqualsDispose = true;
          } else {
            vm.armS1EqualsThrow = true;
          }
        }),
      ),
      PbtAction.sync('armDiscardThrow', (vm) {
        vm.runGuardedStep('armDiscardThrow', () {
          vm.sCustom.armDiscardThrow = true;
        });
      }),
      PbtAction.withInput<_AtomicListenableVm, (bool, bool, bool)>(
        name: 'armDuplicateRemoval',
        weight: 2,
        input: Gen.combine3(Gen.boolean(), Gen.boolean(), Gen.boolean()),
        run: (vm, cfg, _) => vm.runGuardedStep('armDuplicateRemoval', () {
          vm.armDupListeners(
            onDerived: cfg.$1,
            triple: cfg.$2,
            crossRemover: cfg.$3,
          );
        }),
      ),
      PbtAction.sync('disposeS1', (vm) {
        if (vm.s1Disposed) return;
        vm.runGuardedStep('disposeS1', () {
          final frozen = vm.s1.value;
          vm.s1.dispose();
          vm.s1Disposed = true;
          vm.s1.value = frozen + 99;
          vm.telemetry.disposalsChecked++;
        });
      }),
    ],
    dispose: (vm) => vm.dispose(),
  );
}

void main() {
  group(
    'Atomic composable TemporalGenerator property suite (fp_listenable)',
    () {
      test(
        'discovers interleaved flush, forceNotify, batch, hook, compute, '
        'equals/discard, selective, duplicate, and disposal sequences cleanly',
        () async {
          final telemetry = _AtomicTelemetry();
          final gen = _buildAtomicListenableGenerator(telemetry);
          final result = await runTemporalGenerator(
            gen,
            runs: 80,
            maxSteps: 35,
            seed: 20261229,
            throwOnFailure: true,
          );
          expect(result.passed, isTrue);
          final report = result.report!;
          expect(report.vacuousProperties, isEmpty);
          for (final entry in report.actionStats.entries) {
            expect(entry.value.executed, greaterThan(0), reason: entry.key);
          }
          expect(telemetry.missing(), isEmpty);
        },
      );
    },
  );
}
