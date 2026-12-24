import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';
import 'package:fp_listenable/tooling.dart';
import 'package:fp_signal/fp_signal.dart' show SignalAlgebra;
import 'package:temporal_prop/temporal_prop.dart';

final class _TaggedPayload {
  _TaggedPayload(this.tag) : bytes = List<int>.filled(4096, tag.hashCode);

  final String tag;
  final List<int> bytes;
}

// Probe 1 helpers: long-lived parents + repeated transient children.
void _exerciseRepeatedChildrenUnderLiveParents(
  DisposalLeakTracker tracker,
  BatchValueNotifier<int> liveBatch,
  ValueNotifier<int> livePlain,
) {
  for (var i = 0; i < 40; i++) {
    final mapped = liveBatch.readOnly.map((v) => v + i);
    final combined = (mapped, livePlain).zip.mapN((a, b) => a + b);
    final roundTrip = livePlain
        .asSignal()
        .map((v) => v * 2)
        .asValueListenable();
    final obsBatch = ListenableTemporalObserver.attach<int>(
      combined,
      spec: SignalTemporalSpecs.invariant<int>('nonNeg', holds: (v) => v >= 0),
    );
    final obsPlain = ListenableTemporalObserver.attach<int>(
      roundTrip,
      spec: SignalTemporalSpecs.invariant<int>('even', holds: (v) => v.isEven),
    );
    tracker.trackCreated(mapped, label: 'vlMapped_$i');
    tracker.trackCreated(combined, label: 'vlCombined_$i');
    tracker.trackCreated(roundTrip, label: 'vlRoundTrip_$i');
    tracker.trackCreated(obsBatch, label: 'vlObsBatch_$i');
    tracker.trackCreated(obsPlain, label: 'vlObsPlain_$i');

    void cb() {}
    combined.addListener(cb);
    roundTrip.addListener(cb);
    ListenableBatch.run(() => liveBatch.value = i + 1);
    livePlain.value = i + 2;
    obsBatch.recordDispose();
    obsBatch.dispose();
    obsPlain.recordDispose();
    obsPlain.dispose();
    combined.removeListener(cb);
    roundTrip.removeListener(cb);

    tracker.trackDisposed(obsPlain);
    tracker.trackDisposed(obsBatch);
    tracker.trackDisposed(roundTrip);
    tracker.trackDisposed(combined);
    tracker.trackDisposed(mapped);
  }
}

final class _ListenableChurnVm {
  _ListenableChurnVm() {
    bvn.addListener(_persistentListener);
    plain.addListener(_persistentListener);
  }

  final BatchValueNotifier<int> bvn = BatchValueNotifier<int>(1);
  final ValueNotifier<int> plain = ValueNotifier<int>(2);
  final List<WeakReference<Object>> _refs = <WeakReference<Object>>[];
  int _counter = 0;

  void _persistentListener() {}

  void churnCycle() {
    final step = ++_counter;
    final payload = _TaggedPayload('vlChurn_$step');
    final derived = (
      bvn.readOnly,
      plain,
    ).zip.mapN((a, b) => a + b + payload.tag.length);
    final obs = ListenableTemporalObserver.attach<int>(
      derived,
      spec: SignalTemporalSpecs.invariant<int>('nonNeg', holds: (v) => v >= 0),
    );
    _refs
      ..add(WeakReference<Object>(payload))
      ..add(WeakReference<Object>(derived))
      ..add(WeakReference<Object>(obs));

    void cb() {}
    derived.addListener(cb);
    ListenableBatch.run(() => bvn.value = step);
    plain.value = step + 1;
    obs.recordDispose();
    obs.dispose();
    derived.removeListener(cb);
  }

  int countAliveRefs() {
    var alive = 0;
    for (final ref in _refs) {
      if (ref.target != null) alive++;
    }
    return alive;
  }

  void dispose() {
    bvn.removeListener(_persistentListener);
    plain.removeListener(_persistentListener);
    bvn.dispose();
    plain.dispose();
  }
}

void _setupBridgeExpandoChain(DisposalLeakTracker tracker) {
  for (var i = 0; i < 40; i++) {
    final notifier = ValueNotifier<_TaggedPayload?>(_TaggedPayload('L1_$i'));
    final bridgedSig = notifier.asSignal();
    final derived = bridgedSig.map((p) => p?.tag.length ?? 0);
    final derivedVl = derived.asValueListenable();
    final bvn = BatchValueNotifier<int>(i);
    final bvnSig = bvn.readOnly.asSignal();
    final backVl = bvnSig.asValueListenable();

    tracker.trackCreated(notifier, label: 'plainNotifier_$i');
    tracker.trackCreated(bridgedSig, label: 'bridgedSig_$i');
    tracker.trackCreated(derivedVl, label: 'derivedVl_$i');
    tracker.trackCreated(bvn, label: 'bvn_$i');
    tracker.trackCreated(backVl, label: 'backVl_$i');

    void cb() {}
    derivedVl.addListener(cb);
    backVl.addListener(cb);
    notifier.value = null;
    bvn.value = i + 1;
    derivedVl.removeListener(cb);
    backVl.removeListener(cb);
    notifier.dispose();
    bvn.dispose();

    tracker.trackDisposed(backVl);
    tracker.trackDisposed(bvn);
    tracker.trackDisposed(derivedVl);
    tracker.trackDisposed(bridgedSig);
    tracker.trackDisposed(notifier);
  }
}

// Probe 2 helpers: held post-disposal handles.
(
  ListenableTemporalObserver<int>,
  ListenableTemporalObserver<int>,
  BatchValueNotifier<_TaggedPayload>,
  ValueListenable<_TaggedPayload>,
)
_createAndDisposeHeldHandles(DisposalLeakTracker tracker) {
  final batchSrc = BatchValueNotifier<int>(1);
  final plainSrc = ValueNotifier<int>(2);
  final batchObsPayload = _TaggedPayload('batchObsViolationPayload');
  final plainObsPayload = _TaggedPayload('plainObsViolationPayload');
  tracker.trackCreated(batchSrc, label: 'heldObsBatchSrc');
  tracker.trackCreated(plainSrc, label: 'heldObsPlainSrc');
  tracker.trackCreated(batchObsPayload, label: batchObsPayload.tag);
  tracker.trackCreated(plainObsPayload, label: plainObsPayload.tag);

  final batchObs = ListenableTemporalObserver.attach<int>(
    batchSrc.readOnly,
    spec: SignalTemporalSpecs.invariant<int>('pos', holds: (v) => v > 0),
    onTemporalViolation: (_, _) {
      batchObsPayload.tag.length;
    },
  );
  final plainObs = ListenableTemporalObserver.attach<int>(
    plainSrc,
    spec: SignalTemporalSpecs.invariant<int>('pos', holds: (v) => v > 0),
    onTemporalViolation: (_, _) {
      plainObsPayload.tag.length;
    },
  );
  batchSrc.value = 3;
  plainSrc.value = 4;
  batchObs.recordDispose();
  batchObs.dispose();
  plainObs.recordDispose();
  plainObs.dispose();
  batchSrc.dispose();
  plainSrc.dispose();

  tracker.trackDisposed(batchSrc);
  tracker.trackDisposed(plainSrc);
  tracker.trackDisposed(batchObsPayload);
  tracker.trackDisposed(plainObsPayload);

  final eqPayload = _TaggedPayload('bvnEqualsPayload');
  final listenerPayload = _TaggedPayload('bvnListenerPayload');
  final derivedPayload = _TaggedPayload('bvnDerivedPayload');
  tracker.trackCreated(eqPayload, label: eqPayload.tag);
  tracker.trackCreated(listenerPayload, label: listenerPayload.tag);
  tracker.trackCreated(derivedPayload, label: derivedPayload.tag);

  final heldBvn = BatchValueNotifier<_TaggedPayload>(
    _TaggedPayload('frozenCommitted'),
    equals: (a, b) => a.tag.length == b.tag.length && eqPayload.tag.isNotEmpty,
  );
  final child = heldBvn.readOnly.map(
    (p) => p.tag.length + derivedPayload.tag.length,
  );
  tracker.trackCreated(child, label: 'heldBvnDerivedChild');
  void cb() {
    listenerPayload.tag.length;
  }

  child.addListener(cb);
  heldBvn.dispose();
  child.removeListener(cb);

  tracker.trackDisposed(eqPayload);
  tracker.trackDisposed(listenerPayload);
  tracker.trackDisposed(derivedPayload);
  tracker.trackDisposed(child);

  return (batchObs, plainObs, heldBvn, heldBvn.readOnly);
}

(UniqueIdentityKey, UniqueIdentityKey?, LocalKey)
_attachAndDisposePlainNotifierRetainingIdentityKeys(
  DisposalLeakTracker tracker,
) {
  final payload = _TaggedPayload('plainNotifierKeyPinnedPayload');
  final notifier = ValueNotifier<_TaggedPayload>(payload);
  final derived = notifier.map((p) => p.tag.length);
  void cb() {}
  derived.addListener(cb);
  derived.removeListener(cb);

  final directKey = notifier.identityKey;
  final graphKey = ValueShapeGraph.of(notifier).root.identityKey;
  final localKey = directKey.toLocalKey();
  notifier.dispose();

  tracker.trackCreated(notifier, label: 'plainNotifierKeyPinned');
  tracker.trackCreated(payload, label: payload.tag);
  tracker.trackDisposed(notifier);
  tracker.trackDisposed(payload);
  return (directKey, graphKey, localKey);
}

// Probe 3 helpers.
ValueListenable<int> _setupIfPlainNotifierSnapshot(
  DisposalLeakTracker tracker,
  BatchValueNotifier<bool> cond,
  ValueNotifier<_TaggedPayload?> plainBranch,
  BatchValueNotifier<_TaggedPayload?> otherBranch,
) {
  final payload = _TaggedPayload('ifPlainNotifierPayload');
  tracker.trackCreated(payload, label: payload.tag);
  plainBranch.value = payload;

  final chosen = cond.readOnly
      .choose(onTrue: plainBranch, onFalse: otherBranch.readOnly)
      .map((p) => p?.tag.length ?? 0);
  void cb() {}
  chosen.addListener(cb);
  cond.value = false;
  plainBranch.value = null;
  tracker.trackDisposed(payload);
  return chosen;
}

ValueListenable<_TaggedPayload> _setupOrElsePlainNotifierSnapshot(
  DisposalLeakTracker tracker,
  BatchValueNotifier<_TaggedPayload?> primary,
  ValueNotifier<_TaggedPayload> plainFallback,
) {
  final payload = _TaggedPayload('orElsePlainNotifierPayload');
  tracker.trackCreated(payload, label: payload.tag);
  plainFallback.value = payload;

  final result = primary.readOnly.orElse(plainFallback);
  void cb() {}
  result.addListener(cb);
  primary.value = _TaggedPayload('replacement');
  plainFallback.value = _TaggedPayload('otherFallback');
  tracker.trackDisposed(payload);
  return result;
}

final class _SelectorSwapHarness {
  _SelectorSwapHarness(DisposalLeakTracker tracker) {
    final p1 = _TaggedPayload('selectorOldPayload');
    tracker.trackCreated(p1, label: p1.tag);
    _current = BatchValueNotifier<_TaggedPayload>(p1);
    tracker.trackCreated(_current!, label: 'selectorOldNotifier');
  }

  BatchValueNotifier<_TaggedPayload>? _current;

  Widget buildWidget() {
    final src = _current!;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ValueListenableSelector<_TaggedPayload, _TaggedPayload>(
        valueListenable: src.readOnly,
        selector: (v) => v,
        builder: (_, v, _) => Text(v.tag),
      ),
    );
  }

  Widget swapAndDisposeOld(DisposalLeakTracker tracker) {
    final old = _current!;
    final oldPayload = old.value;
    final replacement = BatchValueNotifier<_TaggedPayload>(
      _TaggedPayload('selectorNewPayload'),
    );
    _current = replacement;
    old.dispose();
    tracker.trackDisposed(oldPayload);
    tracker.trackDisposed(old);
    return buildWidget();
  }

  void dispose() {
    _current?.dispose();
    _current = null;
  }
}

// Probe 5 helpers: non-LIFO attach/detach (A then B, detach A before B).
// Kept in separate functions so B's closures never share a Dart closure
// Context with A's payloads.
void Function() _attachNonLifoListenableA(
  DisposalLeakTracker tracker,
  BatchValueNotifier<int> bvn,
  ValueNotifier<int> plain,
) {
  final payloadA = _TaggedPayload('vlNonLifoListenerA');
  final derivedPayloadA = _TaggedPayload('vlNonLifoDerivedA');
  final derivedA = (
    bvn.readOnly,
    plain,
  ).zip.mapN((a, b) => a + b + derivedPayloadA.tag.length);
  tracker.trackCreated(payloadA, label: payloadA.tag);
  tracker.trackCreated(derivedPayloadA, label: derivedPayloadA.tag);
  tracker.trackCreated(derivedA, label: 'vlNonLifoDerivedNodeA');

  void listenerA() {
    payloadA.tag.length;
  }

  void derivedListenerA() {
    payloadA.tag.length;
  }

  bvn.addListener(listenerA);
  plain.addListener(listenerA);
  derivedA.addListener(derivedListenerA);

  return () {
    bvn.removeListener(listenerA);
    plain.removeListener(listenerA);
    derivedA.removeListener(derivedListenerA);
    tracker.trackDisposed(payloadA);
    tracker.trackDisposed(derivedPayloadA);
    tracker.trackDisposed(derivedA);
  };
}

void Function() _attachNonLifoListenableB(
  BatchValueNotifier<int> bvn,
  ValueNotifier<int> plain,
  List<int> seenB,
) {
  final derivedB = (bvn.readOnly, plain).zip.mapN((a, b) => a * 10 + b);

  void listenerB() {
    seenB.add(bvn.value);
  }

  void derivedListenerB() {
    seenB.add(derivedB.value);
  }

  bvn.addListener(listenerB);
  derivedB.addListener(derivedListenerB);

  return () {
    bvn.removeListener(listenerB);
    derivedB.removeListener(derivedListenerB);
  };
}

void Function() _setupNonLifoListenable(
  DisposalLeakTracker tracker,
  BatchValueNotifier<int> bvn,
  ValueNotifier<int> plain,
  List<int> seenB,
) {
  final detachA = _attachNonLifoListenableA(tracker, bvn, plain);
  final cleanupB = _attachNonLifoListenableB(bvn, plain, seenB);

  ListenableBatch.run(() => bvn.value = 3);
  plain.value = 4;

  detachA();

  ListenableBatch.run(() => bvn.value = 8);
  plain.value = 2;
  expect(seenB, containsAll(<int>[8, 82]));

  return cleanupB;
}

// Probe 6 helpers: late attach during or after disposal.
void _exerciseLateAttachAfterDispose(
  DisposalLeakTracker tracker,
  BatchValueNotifier<_TaggedPayload?> disposedBvn,
) {
  disposedBvn.dispose();

  final lateListenerPayload = _TaggedPayload('vlLateListener');
  final lateDerivedPayload = _TaggedPayload('vlLateDerived');
  final lateWritePayload = _TaggedPayload('vlLateWrite');
  final lateBatchPayload = _TaggedPayload('vlLateBatch');
  final lateObsPayload = _TaggedPayload('vlLateObs');

  tracker.trackCreated(lateListenerPayload, label: lateListenerPayload.tag);
  tracker.trackCreated(lateDerivedPayload, label: lateDerivedPayload.tag);
  tracker.trackCreated(lateWritePayload, label: lateWritePayload.tag);
  tracker.trackCreated(lateBatchPayload, label: lateBatchPayload.tag);
  tracker.trackCreated(lateObsPayload, label: lateObsPayload.tag);

  void lateListener() {
    lateListenerPayload.tag.length;
  }

  disposedBvn.addListener(lateListener);
  final lateDerived = disposedBvn.readOnly.map(
    (p) => (p?.tag.length ?? 0) + lateDerivedPayload.tag.length,
  );
  tracker.trackCreated(lateDerived, label: 'vlLateDerivedNode');
  lateDerived.addListener(lateListener);
  disposedBvn.value = lateWritePayload;
  ListenableBatch.run(() => disposedBvn.value = lateBatchPayload);

  final lateObs = ListenableTemporalObserver.attach<_TaggedPayload?>(
    disposedBvn,
    spec: SignalTemporalSpecs.invariant<_TaggedPayload?>(
      'ok',
      holds: (_) => true,
    ),
    onTemporalViolation: (_, _) {
      lateObsPayload.tag.length;
    },
  );
  tracker.trackCreated(lateObs, label: 'vlLateObsNode');
  lateObs.recordDispose();
  lateObs.dispose();
  lateDerived.removeListener(lateListener);
  disposedBvn.removeListener(lateListener);

  expect(disposedBvn.hasListeners, isFalse);

  tracker.trackDisposed(lateListenerPayload);
  tracker.trackDisposed(lateDerivedPayload);
  tracker.trackDisposed(lateDerived);
  tracker.trackDisposed(lateWritePayload);
  tracker.trackDisposed(lateBatchPayload);
  tracker.trackDisposed(lateObsPayload);
  tracker.trackDisposed(lateObs);
}

// Probe 7 helpers: steady-state ring-buffer & selector eviction.
(
  ListenableTemporalObserver<_TaggedPayload>,
  ListenableTemporalObserver<_TaggedPayload>,
)
_exerciseObserverEviction(
  DisposalLeakTracker tracker,
  BatchValueNotifier<_TaggedPayload> liveBvn,
  ValueNotifier<_TaggedPayload> livePlain,
) {
  final obsBvn = ListenableTemporalObserver.attach<_TaggedPayload>(
    liveBvn.readOnly,
    spec: SignalTemporalSpecs.invariant<_TaggedPayload>(
      'nonEmpty',
      holds: (p) => p.tag.isNotEmpty,
    ),
  );
  final obsPlain = ListenableTemporalObserver.attach<_TaggedPayload>(
    livePlain,
    spec: SignalTemporalSpecs.invariant<_TaggedPayload>(
      'nonEmpty',
      holds: (p) => p.tag.isNotEmpty,
    ),
  );

  for (var i = 0; i < 100; i++) {
    final pBvn = _TaggedPayload('evictBvn_$i');
    final pPlain = _TaggedPayload('evictPlain_$i');
    if (i < 30) {
      tracker.trackCreated(pBvn, label: pBvn.tag);
      tracker.trackCreated(pPlain, label: pPlain.tag);
    }
    ListenableBatch.run(() => liveBvn.value = pBvn);
    livePlain.value = pPlain;
    if (i < 30) {
      tracker.trackDisposed(pBvn);
      tracker.trackDisposed(pPlain);
    }
  }
  return (obsBvn, obsPlain);
}

final class _SelectorEvictionHarness {
  final BatchValueNotifier<_TaggedPayload> src =
      BatchValueNotifier<_TaggedPayload>(_TaggedPayload('selInit'));

  Widget buildWidget() => Directionality(
    textDirection: TextDirection.ltr,
    child: ValueListenableSelector<_TaggedPayload, _TaggedPayload>(
      valueListenable: src.readOnly,
      selector: (v) => v,
      builder: (_, v, _) => Text(v.tag),
    ),
  );

  void pumpUpdates(DisposalLeakTracker tracker) {
    for (var i = 0; i < 40; i++) {
      final p = _TaggedPayload('selEvict_$i');
      if (i < 30) {
        tracker.trackCreated(p, label: p.tag);
      }
      src.value = p;
      if (i < 30) {
        tracker.trackDisposed(p);
      }
    }
  }

  void dispose() => src.dispose();
}

void main() {
  group('fp_listenable memory leak regressions', () {
    test('Probe 1: long-lived notifiers collect repeated children and pass '
        'memoryRetentionPropertyTest with zero growth', () async {
      final tracker = DisposalLeakTracker();
      final liveBatch = BatchValueNotifier<int>(1);
      final livePlain = ValueNotifier<int>(2);
      void keepMulti() {}
      liveBatch.addListener(keepMulti);
      livePlain.addListener(keepMulti);

      _exerciseRepeatedChildrenUnderLiveParents(tracker, liveBatch, livePlain);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      liveBatch.removeListener(keepMulti);
      livePlain.removeListener(keepMulti);
      liveBatch.dispose();
      livePlain.dispose();

      final retentionReport =
          await memoryRetentionPropertyTest<_ListenableChurnVm>(
            generator: TemporalGenerator<_ListenableChurnVm>(
              name: 'ListenableRepeatedChildChurn',
              create: (_, _) => _ListenableChurnVm(),
              dispose: (vm) => vm.dispose(),
              actions: [PbtAction.sync('churnCycle', (vm) => vm.churnCycle())],
            ),
            measure: (vm) => vm.countAliveRefs(),
            metricName: 'aliveTransientRefs',
            unit: 'refs',
            runs: 8,
            maxSteps: 8,
            warmupCycles: 1,
            measureCycles: 3,
            onCycleEnd: (_) => DisposalLeakTracker.forceGc(cycles: 2),
            maxGrowth: 0,
            maxRetained: 0,
            seed: 2026,
          );
      expect(retentionReport.passed, isTrue);
      expect(retentionReport.maxObservedGrowth, 0);
    });

    test('Probe 1b: 3-hop Expando bridges and observer cycles are garbage '
        'collected', () async {
      final tracker = DisposalLeakTracker();
      _setupBridgeExpandoChain(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
    });

    test(
      'Probe 2: holding disposed ListenableTemporalObserver or '
      'BatchValueNotifier handles releases observed graphs and callbacks',
      () async {
        final tracker = DisposalLeakTracker();
        final (heldBatchObs, heldPlainObs, heldBvn, heldReadOnly) =
            _createAndDisposeHeldHandles(tracker);
        final (heldNotifierKey, heldGraphKey, heldLocalKey) =
            _attachAndDisposePlainNotifierRetainingIdentityKeys(tracker);

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
        expect(heldBatchObs.isDisposed, isTrue);
        expect(heldPlainObs.isDisposed, isTrue);
        expect(heldBvn.isDisposed, isTrue);
        expect(heldReadOnly.value.tag, 'frozenCommitted');
        expect(heldGraphKey, same(heldNotifierKey));
        expect(heldLocalKey.tryToIdentityKey(), same(heldNotifierKey));
      },
    );

    test('Probe 3: selective ValueListenables release inactive plain '
        'ValueNotifier snapshots on branch switch', () async {
      final tracker = DisposalLeakTracker();
      final cond = BatchValueNotifier<bool>(true);
      final plainBranch = ValueNotifier<_TaggedPayload?>(null);
      final otherBranch = BatchValueNotifier<_TaggedPayload?>(null);
      final keepIf = _setupIfPlainNotifierSnapshot(
        tracker,
        cond,
        plainBranch,
        otherBranch,
      );

      final primary = BatchValueNotifier<_TaggedPayload?>(null);
      final plainFallback = ValueNotifier<_TaggedPayload>(
        _TaggedPayload('initFallback'),
      );
      final keepOrElse = _setupOrElsePlainNotifierSnapshot(
        tracker,
        primary,
        plainFallback,
      );

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(keepIf.value, 0);
      expect(keepOrElse.value.tag, 'replacement');

      cond.dispose();
      plainBranch.dispose();
      otherBranch.dispose();
      primary.dispose();
      plainFallback.dispose();
    });

    testWidgets('Probe 3b: ValueListenableSelector releases previous '
        'valueListenable and selected payload on didUpdateWidget swap', (
      WidgetTester tester,
    ) async {
      final tracker = DisposalLeakTracker();
      final harness = _SelectorSwapHarness(tracker);

      await tester.pumpWidget(harness.buildWidget());
      await tester.pumpWidget(harness.swapAndDisposeOld(tracker));
      await tester.pump();

      final report = await tester.runAsync(
        () => tracker.collectLeaks(autoConnectVmService: false, gcCycles: 3),
      );
      expect(report!.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.dispose();
    });

    testWidgets('Probe 4: ValueListenableSelector swap errors and unmount '
        'detach listeners cleanly', (WidgetTester tester) async {
      final first = BatchValueNotifier<int>(1);
      final second = BatchValueNotifier<int>(2);
      final throwingDerived = second.map<int>(
        (_) => throw StateError('sel boom'),
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableSelector<int, int>(
            valueListenable: first.readOnly,
            selector: (v) => v,
            builder: (_, v, _) => Text('$v'),
          ),
        ),
      );
      expect(first.hasListeners, isTrue);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableSelector<int, int>(
            valueListenable: throwingDerived,
            selector: (v) => v,
            builder: (_, v, _) => Text('$v'),
          ),
        ),
      );
      expect(tester.takeException(), isStateError);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(first.hasListeners, isFalse);
      expect(second.hasListeners, isFalse);

      first.dispose();
      second.dispose();
    });

    test('Probe 5: out-of-order non-LIFO detach collects earlier subscriber '
        'and derived listenable while sibling stays active', () async {
      final tracker = DisposalLeakTracker();
      final bvn = BatchValueNotifier<int>(1);
      final plain = ValueNotifier<int>(2);
      final seenB = <int>[];

      final cleanupB = _setupNonLifoListenable(tracker, bvn, plain, seenB);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      cleanupB();
      bvn.dispose();
      plain.dispose();
    });

    test('Probe 6: late attach, writes, and observer cycles after disposal '
        'leave zero retained payloads or listeners', () async {
      final tracker = DisposalLeakTracker();
      final disposedBvn = BatchValueNotifier<_TaggedPayload?>(null);
      _exerciseLateAttachAfterDispose(tracker, disposedBvn);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(disposedBvn.isDisposed, isTrue);
    });

    test(
      'Probe 7: steady-state observer ring-buffer (> 64 steps) collects '
      'evicted payloads for BatchValueNotifier and plain ValueNotifier',
      () async {
        final tracker = DisposalLeakTracker();
        final liveBvn = BatchValueNotifier<_TaggedPayload>(
          _TaggedPayload('initBvn'),
        );
        final livePlain = ValueNotifier<_TaggedPayload>(
          _TaggedPayload('initPlain'),
        );

        final (obsBvn, obsPlain) = _exerciseObserverEviction(
          tracker,
          liveBvn,
          livePlain,
        );

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
        expect(obsBvn.isDisposed, isFalse);
        expect(obsPlain.isDisposed, isFalse);

        obsBvn.dispose();
        obsPlain.dispose();
        liveBvn.dispose();
        livePlain.dispose();
      },
    );

    testWidgets('Probe 7b: mounted ValueListenableSelector releases '
        'overwritten selected payloads over repeated updates', (
      WidgetTester tester,
    ) async {
      final tracker = DisposalLeakTracker();
      final harness = _SelectorEvictionHarness();

      await tester.pumpWidget(harness.buildWidget());
      harness.pumpUpdates(tracker);
      await tester.pump();

      final report = await tester.runAsync(
        () => tracker.collectLeaks(autoConnectVmService: false, gcCycles: 3),
      );
      expect(report!.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      await tester.pumpWidget(const SizedBox.shrink());
      harness.dispose();
    });
  });
}
