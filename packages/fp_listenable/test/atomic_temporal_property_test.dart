import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class _AtomicHookError implements Exception {
  const _AtomicHookError();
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

enum _BatchOpKind {
  write,
  forceNotify,
  read,
  attach,
  detach,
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
  bool isNotifying = false;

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
    isNotifying = true;
    try {
      super.notifyListeners();
    } finally {
      isNotifying = false;
    }
  }
}

final class _AtomicTelemetry {
  int hooksFired = 0;
  int nestedBatchesFired = 0;
  int throwsIsolated = 0;
  int asyncRejectsChecked = 0;
  int guardedSwitchesChecked = 0;
  int duplicateRemovalsChecked = 0;
  int forceNotificationsChecked = 0;
  int disposalsChecked = 0;

  List<String> missing() => <String>[
    if (hooksFired == 0) 'hooksFired',
    if (nestedBatchesFired == 0) 'nestedBatchesFired',
    if (throwsIsolated == 0) 'throwsIsolated',
    if (asyncRejectsChecked == 0) 'asyncRejectsChecked',
    if (guardedSwitchesChecked == 0) 'guardedSwitchesChecked',
    if (duplicateRemovalsChecked == 0) 'duplicateRemovalsChecked',
    if (forceNotificationsChecked == 0) 'forceNotificationsChecked',
    if (disposalsChecked == 0) 'disposalsChecked',
  ];
}

final class _AtomicObs {
  const _AtomicObs({
    required this.isBatching,
    required this.batchDerivedMatch,
    required this.externalDerivedMatch,
    required this.lastReadFresh,
    required this.guardedOffEvalClean,
    required this.duplicateDispatchClean,
    required this.s1Disposed,
    required this.s1Value,
    required this.anyExtAttached,
    required this.extListenerCount,
  });

  final bool isBatching;
  final bool batchDerivedMatch;
  final bool externalDerivedMatch;
  final bool lastReadFresh;
  final bool guardedOffEvalClean;
  final bool duplicateDispatchClean;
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
    holds: (s) => s.state!.externalDerivedMatch,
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
      s1 = BatchValueNotifier<int>(init1, debugLabel: 's1'),
      ext = _CountingValueNotifier(initExt),
      opt = BatchValueNotifier<int?>(initOpt, debugLabel: 'opt') {
    d0 = s0.map((int x) => x + 1 + s0.bumpBias, debugLabel: 'd0');
    d1 = (s0, s1).zip.mapN((int a, int b) => a + b, debugLabel: 'd1');
    d2 = (d0, d1).zip.mapN((int a, int b) => (a * 2) + b, debugLabel: 'd2');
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
    dupFn = _onDupNotify;
    monitor = _atomicSpec.createMonitor(name: 'AtomicListenable');
    monitor.onCreate(initialState: observe());
  }

  final _AtomicTelemetry telemetry;
  final _NotifyingBatchInt s0;
  final BatchValueNotifier<int> s1;
  final _CountingValueNotifier ext;
  final BatchValueNotifier<int?> opt;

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
  late final TemporalMonitor<_AtomicObs, void, String, void, void> monitor;

  int guardedTrueEvals = 0;
  bool guardedEvaluatedOnNull = false;
  bool guardedOffEvalClean = true;
  bool lastReadFresh = true;
  bool s1Disposed = false;

  late final VoidCallback dupFn;
  int dupActiveCount = 0;
  bool dupArmed = false;
  int dupInvocationsThisWave = 0;
  bool duplicateDispatchClean = true;

  bool get anyExtDependentAttached =>
      isAttachedNode(3) ||
      isAttachedNode(4) ||
      (isAttachedNode(6) && opt.value != null);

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

  bool isAttachedNode(int nodeIdx) =>
      listeners[nodeIdx].isNotEmpty || hookDispatchers[3 + nodeIdx] != null;

  void _onDupNotify() {
    dupInvocationsThisWave++;
    if (dupArmed) {
      dupArmed = false;
      s0.removeListener(dupFn);
      dupActiveCount--;
      telemetry.duplicateRemovalsChecked++;
    }
  }

  void clearDupListeners() {
    while (dupActiveCount > 0) {
      s0.removeListener(dupFn);
      dupActiveCount--;
    }
    dupArmed = false;
  }

  void armDupListeners(bool triple) {
    clearDupListeners();
    final count = triple ? 3 : 2;
    for (var i = 0; i < count; i++) {
      s0.addListener(dupFn);
    }
    dupActiveCount = count;
    dupArmed = true;
  }

  void armHook(int targetIdx, _HookOp op) {
    if (targetIdx == 1 && s1Disposed) return;
    // Never throw inside Flutter ChangeNotifier.notifyListeners on plain `ext`
    // because Flutter does not reset `_notificationCallStackDepth` on throws.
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
        ext.value = val;
      case 3:
        opt.value = val.isOdd ? null : val;
    }
  }

  void attachNode(int nodeIdx) {
    void listener() {}
    listeners[nodeIdx].add(listener);
    nodes[nodeIdx].addListener(listener);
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
    lastReadFresh = first == expected && second == first;
  }

  void runGuardedStep(String eventName, void Function() body) {
    final preDupCount = dupActiveCount;
    final wasDupArmed = dupArmed;
    final preS0Ver = s0.version;
    final preOptVal = opt.value;
    final selAttachedBefore = isAttachedNode(5);
    dupInvocationsThisWave = 0;

    var caughtHookError = false;
    try {
      body();
    } on _AtomicHookError {
      caughtHookError = true;
      telemetry.throwsIsolated++;
    }

    if (!caughtHookError) {
      final waves = s0.version - preS0Ver;
      if (waves > 0 && preDupCount > 0) {
        final expectedPerWave = wasDupArmed ? preDupCount - 1 : preDupCount;
        if (dupInvocationsThisWave != waves * expectedPerWave) {
          duplicateDispatchClean = false;
        }
      }
    }

    if (selAttachedBefore &&
        preOptVal != null &&
        opt.value == null &&
        !caughtHookError) {
      telemetry.guardedSwitchesChecked++;
    }
    if (guardedEvaluatedOnNull) {
      guardedOffEvalClean = false;
    }

    monitor.onStateChange(observe(), event: eventName);
  }

  _AtomicObs observe() {
    var batchMatch = true;
    for (final i in const <int>[0, 1, 2, 5]) {
      if (isAttachedNode(i) && nodes[i].value != expectedNode(i)) {
        batchMatch = false;
      }
    }
    var extMatch = true;
    for (final i in const <int>[3, 4, 6]) {
      if (isAttachedNode(i) && nodes[i].value != expectedNode(i)) {
        extMatch = false;
      }
    }
    return _AtomicObs(
      isBatching: ListenableBatch.isBatching,
      batchDerivedMatch: batchMatch,
      externalDerivedMatch: extMatch,
      lastReadFresh: lastReadFresh,
      guardedOffEvalClean: guardedOffEvalClean,
      duplicateDispatchClean: duplicateDispatchClean,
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
  final srcGen = Gen.constantFrom(const <int>[0, 1, 2, 3]);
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
                case _BatchOpKind.forceNotify:
                  telemetry.forceNotificationsChecked++;
                  vm.s0.ping();
                case _BatchOpKind.read:
                  final _ = vm.nodes[op.nodeIdx].value;
                case _BatchOpKind.attach:
                  vm.attachNode(op.nodeIdx);
                case _BatchOpKind.detach:
                  vm.detachNode(op.nodeIdx);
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
            try {
              ListenableBatch.run(() {
                return ListenableBatch.run(() async {
                  vm._applySourceWriteRaw(0, vm.s0.value + 1);
                });
              });
            } on ArgumentError {
              // Uncaught nested async batch unwinds cleanly.
            }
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
      PbtAction.withInput<_AtomicListenableVm, bool>(
        name: 'armDuplicateSelfRemove',
        weight: 2,
        input: Gen.boolean(),
        run: (vm, triple, _) => vm.runGuardedStep('armDuplicateSelfRemove', () {
          vm.armDupListeners(triple);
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
      test('discovers interleaved flush, forceNotify, batch, hook, selective, '
          'duplicate, and disposal sequences cleanly', () async {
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
      });
    },
  );
}
