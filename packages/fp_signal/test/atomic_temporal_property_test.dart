import 'dart:convert';

import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _AtomicHookError implements Exception {
  const _AtomicHookError();
}

enum _HookKind {
  readDerived,
  writeSource,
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

enum _BatchOpKind { write, read, attach, detach, nestedBatch, nestedAsync }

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

final class _ExternalIntSignal implements Signal<int> {
  _ExternalIntSignal(this._value);

  int _value;
  final List<SignalListener> _listeners = <SignalListener>[];
  int listenerCount = 0;

  @override
  int get value => _value;

  set value(int next) {
    if (_value == next) return;
    _value = next;
    Object? firstErr;
    StackTrace? firstSt;
    for (final listener in List<SignalListener>.of(_listeners)) {
      if (_listeners.contains(listener)) {
        try {
          listener();
        } catch (err, st) {
          if (firstErr == null) {
            firstErr = err;
            firstSt = st;
          }
        }
      }
    }
    if (firstErr != null) {
      Error.throwWithStackTrace(firstErr, firstSt!);
    }
  }

  @override
  void addListener(SignalListener listener) {
    listenerCount++;
    _listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) {
    if (_listeners.remove(listener)) {
      listenerCount--;
    }
  }

  void dispose() => _listeners.clear();
}

final class _AtomicTelemetry {
  int hooksFired = 0;
  int nestedBatchesFired = 0;
  int throwsIsolated = 0;
  int asyncRejectsChecked = 0;
  int guardedSwitchesChecked = 0;
  int duplicateRemovalsChecked = 0;
  int disposalsChecked = 0;

  List<String> missing() => <String>[
    if (hooksFired == 0) 'hooksFired',
    if (nestedBatchesFired == 0) 'nestedBatchesFired',
    if (throwsIsolated == 0) 'throwsIsolated',
    if (asyncRejectsChecked == 0) 'asyncRejectsChecked',
    if (guardedSwitchesChecked == 0) 'guardedSwitchesChecked',
    if (duplicateRemovalsChecked == 0) 'duplicateRemovalsChecked',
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
    'DetachedExternalClean',
    when: (s) => s.hasState && !s.state!.anyExtAttached,
    holds: (s) => s.state!.extListenerCount == 0,
  ),
  TemporalSpec.transition(
    'DisposedSourceFrozen',
    (prev, next, _) =>
        !prev.s1Disposed || (next.s1Disposed && next.s1Value == prev.s1Value),
  ),
], debugLabel: 'AtomicSignalSpec');

final class _AtomicSignalVm {
  _AtomicSignalVm(
    int init0,
    int init1,
    int initExt,
    int? initOpt,
    this.telemetry,
  ) : s0 = MutableSignal<int>(init0, debugLabel: 's0'),
      s1 = MutableSignal<int>(init1, debugLabel: 's1'),
      ext = _ExternalIntSignal(initExt),
      opt = MutableSignal<int?>(initOpt, debugLabel: 'opt') {
    d0 = s0.map((int x) => x + 1, debugLabel: 'd0');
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
          onFalse: const ConstantSignal<int>(-1),
          debugLabel: 'dSel',
        );
    dOptSel = opt
        .map((int? v) => v != null)
        .choose(onTrue: dExt1, onFalse: d0, debugLabel: 'dOptSel');

    nodes = <Signal<int>>[d0, d1, d2, dExt1, dExt2, dSel, dOptSel];
    hookTargets = <Signal<Object?>>[s0, s1, ext, ...nodes];
    listeners = List<List<SignalListener>>.generate(
      nodes.length,
      (_) => <SignalListener>[],
    );
    hookQueues = List<List<_HookOp>>.generate(
      hookTargets.length,
      (_) => <_HookOp>[],
    );
    hookDispatchers = <SignalListener?>[
      for (var i = 0; i < hookTargets.length; i++) null,
    ];
    dupFn = _onDupNotify;
    monitor = _atomicSpec.createMonitor(name: 'AtomicSignal');
    monitor.onCreate(initialState: observe());
  }

  final _AtomicTelemetry telemetry;
  final MutableSignal<int> s0;
  final MutableSignal<int> s1;
  final _ExternalIntSignal ext;
  final MutableSignal<int?> opt;

  late final Signal<int> d0;
  late final Signal<int> d1;
  late final Signal<int> d2;
  late final Signal<int> dExt1;
  late final Signal<int> dExt2;
  late final Signal<int> dSel;
  late final Signal<int> dOptSel;

  late final List<Signal<int>> nodes;
  late final List<Signal<Object?>> hookTargets;
  late final List<List<SignalListener>> listeners;
  late final List<List<_HookOp>> hookQueues;
  late final List<SignalListener?> hookDispatchers;
  late final TemporalMonitor<_AtomicObs, void, String, void, void> monitor;

  int guardedTrueEvals = 0;
  bool guardedEvaluatedOnNull = false;
  bool guardedOffEvalClean = true;
  bool lastReadFresh = true;
  bool extDirtyAfterAbortedWave = false;
  bool s1Disposed = false;

  late final SignalListener dupFn;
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
    final e0 = v0 + 1;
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

  bool isExternalNode(int nodeIdx) =>
      nodeIdx == 3 || nodeIdx == 4 || nodeIdx == 6;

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
    final q = hookQueues[targetIdx];
    q.add(op);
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
        case _HookKind.nestedBatch:
          telemetry.nestedBatchesFired++;
          SignalBatch.run(() {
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
            SignalBatch.run(() async {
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
          throw const _AtomicHookError();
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
          try {
            ext.value = val;
            extDirtyAfterAbortedWave = false;
          } on _AtomicHookError {
            extDirtyAfterAbortedWave = true;
            rethrow;
          }
        }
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
    if (!extDirtyAfterAbortedWave || !isExternalNode(nodeIdx)) {
      lastReadFresh = first == expected && second == first;
    } else {
      lastReadFresh = second == first;
    }
  }

  void runGuardedStep(String eventName, void Function() body) {
    final preDupCount = dupActiveCount;
    final wasDupArmed = dupArmed;
    final preS0Ver = s0.version;
    final preOptVal = opt.value;
    final selAttachedBefore = isAttachedNode(5);
    final evalsBefore = guardedTrueEvals;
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

    final optNeverBecameNonNull = opt.value == null;
    if (selAttachedBefore &&
        preOptVal != null &&
        optNeverBecameNonNull &&
        !caughtHookError) {
      telemetry.guardedSwitchesChecked++;
      if (guardedEvaluatedOnNull) {
        guardedOffEvalClean = false;
      }
    }
    if (guardedEvaluatedOnNull) {
      guardedOffEvalClean = false;
    }
    // Check opt didn't switch non-null -> null cleanly with extra evals on
    // simple single write.
    if (eventName == 'writeSource' &&
        selAttachedBefore &&
        preOptVal != null &&
        opt.value == null &&
        !caughtHookError &&
        hookQueues.every((q) => q.isEmpty)) {
      if (guardedTrueEvals != evalsBefore && guardedEvaluatedOnNull) {
        guardedOffEvalClean = false;
      }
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
    if (extDirtyAfterAbortedWave && !anyExtDependentAttached) {
      extDirtyAfterAbortedWave = false;
    }
    return _AtomicObs(
      isBatching: SignalBatch.isBatching,
      batchDerivedMatch: batchMatch,
      externalDerivedMatch: extMatch,
      extDirtyAfterAbortedWave: extDirtyAfterAbortedWave,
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

TemporalGenerator<_AtomicSignalVm> _buildAtomicSignalGenerator(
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
    _AtomicSignalVm,
    (int, int, int, int?)
  >(
    name: 'AtomicSignalGenerator',
    initialState: initGen,
    create: (init, _, _) =>
        _AtomicSignalVm(init.$1, init.$2, init.$3, init.$4, telemetry),
    actions: [
      PbtAction.withInput<_AtomicSignalVm, int>(
        name: 'attach',
        weight: 4,
        input: nodeGen,
        run: (vm, n, _) => vm.runGuardedStep('attach', () => vm.attachNode(n)),
      ),
      PbtAction.withInput<_AtomicSignalVm, int>(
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
      PbtAction.withInput<_AtomicSignalVm, int>(
        name: 'read',
        weight: 2,
        input: nodeGen,
        run: (vm, n, _) => vm.runGuardedStep('read', () => vm.readNode(n)),
      ),
      PbtAction.withInput<_AtomicSignalVm, (int, int)>(
        name: 'writeSource',
        weight: 4,
        input: Gen.combine2(srcGen, valGen),
        run: (vm, input, _) => vm.runGuardedStep('writeSource', () {
          vm._applySourceWriteRaw(input.$1, input.$2);
        }),
      ),
      PbtAction.withInput<_AtomicSignalVm, (List<_BatchAtom>, bool)>(
        name: 'runBatch',
        weight: 3,
        input: Gen.combine2(
          Gen.list(batchAtomGen, minLength: 1, maxLength: 3),
          Gen.boolean(),
        ),
        run: (vm, input, _) => vm.runGuardedStep('runBatch', () {
          final (ops, runOuterAsync) = input;
          SignalBatch.run(() {
            for (final op in ops) {
              switch (op.kind) {
                case _BatchOpKind.write:
                  vm._applySourceWriteRaw(op.srcIdx, op.val);
                case _BatchOpKind.read:
                  final _ = vm.nodes[op.nodeIdx].value;
                case _BatchOpKind.attach:
                  vm.attachNode(op.nodeIdx);
                case _BatchOpKind.detach:
                  vm.detachNode(op.nodeIdx);
                case _BatchOpKind.nestedBatch:
                  telemetry.nestedBatchesFired++;
                  SignalBatch.run(() {
                    vm._applySourceWriteRaw(op.srcIdx, op.val);
                    final _ = vm.nodes[op.nodeIdx].value;
                  });
                case _BatchOpKind.nestedAsync:
                  telemetry.asyncRejectsChecked++;
                  try {
                    SignalBatch.run(() async {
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
              SignalBatch.run(() {
                return SignalBatch.run(() async {
                  vm._applySourceWriteRaw(0, vm.s0.value + 1);
                });
              });
            } on ArgumentError {
              // Uncaught nested async batch unwinds cleanly.
            }
          }
        }),
      ),
      PbtAction.withInput<_AtomicSignalVm, (int, _HookOp)>(
        name: 'armHook',
        weight: 3,
        input: Gen.combine2(hookTargetGen, hookGen),
        run: (vm, input, _) => vm.runGuardedStep('armHook', () {
          vm.armHook(input.$1, input.$2);
        }),
      ),
      PbtAction.withInput<_AtomicSignalVm, bool>(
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
  group('Atomic composable TemporalGenerator property suite (fp_signal)', () {
    test('discovers interleaved flush, batch, hook, selective, duplicate, and '
        'disposal sequences cleanly', () async {
      final telemetry = _AtomicTelemetry();
      final gen = _buildAtomicSignalGenerator(telemetry);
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

    test(
      'supports deterministic JSON counterexample shrinking and replay',
      () async {
        final failingSpec =
            _atomicSpec +
            TemporalSpec<_AtomicObs, void, String, void, void>.invariant(
              'noFiveInS1',
              holds: (s) => s.state!.s1Value < 15,
            );
        final buggyGen =
            TemporalGenerator.withInitialState<
              ({
                MutableSignal<int> s1,
                TemporalMonitor<_AtomicObs, void, String, void, void> monitor,
              }),
              int
            >(
              name: 'AtomicShrinkSmoke',
              initialState: Gen.integer(min: 1, max: 5),
              create: (init, _, _) {
                final s1 = MutableSignal<int>(init);
                final monitor = failingSpec.createMonitor(name: 'AtomicShrink');
                monitor.onCreate(
                  initialState: _AtomicObs(
                    isBatching: false,
                    batchDerivedMatch: true,
                    externalDerivedMatch: true,
                    extDirtyAfterAbortedWave: false,
                    lastReadFresh: true,
                    guardedOffEvalClean: true,
                    duplicateDispatchClean: true,
                    s1Disposed: false,
                    s1Value: init,
                    anyExtAttached: false,
                    extListenerCount: 0,
                  ),
                );
                return (s1: s1, monitor: monitor);
              },
              actions: [
                PbtAction.withInput(
                  name: 'bump',
                  input: Gen.integer(min: 5, max: 15),
                  run: (vm, v, _) {
                    vm.s1.value = vm.s1.value + v;
                    vm.monitor.onStateChange(
                      _AtomicObs(
                        isBatching: false,
                        batchDerivedMatch: true,
                        externalDerivedMatch: true,
                        extDirtyAfterAbortedWave: false,
                        lastReadFresh: true,
                        guardedOffEvalClean: true,
                        duplicateDispatchClean: true,
                        s1Disposed: false,
                        s1Value: vm.s1.value,
                        anyExtAttached: false,
                        extListenerCount: 0,
                      ),
                      event: 'bump',
                    );
                  },
                ),
              ],
              dispose: (vm) {
                vm.s1.dispose();
                vm.monitor.onDispose();
                vm.monitor.disposeMonitor();
              },
            );

        final result = await runTemporalGenerator(
          buggyGen,
          runs: 30,
          maxSteps: 10,
          seed: 20261229,
          shrink: true,
        );
        expect(result.passed, isFalse);
        final record = result.counterexample!;
        expect(record.propertyName, 'noFiveInS1');
        final restored = TemporalCounterexampleRecord.fromJson(
          jsonDecode(record.toJsonString()) as Map<String, dynamic>,
        );
        final replayed = await replayCounterexample(buggyGen, restored);
        expect(replayed?.propertyName, 'noFiveInS1');
      },
    );
  });
}
