import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _TaggedPayload {
  _TaggedPayload(this.tag) : bytes = List<int>.filled(4096, tag.hashCode);

  final String tag;
  final List<int> bytes;
}

final class _ThrowingRemoveExternalSignal<T> implements Signal<T> {
  _ThrowingRemoveExternalSignal(this.currentValue);

  T currentValue;
  final List<SignalListener> listeners = <SignalListener>[];

  @override
  T get value => currentValue;

  @override
  void addListener(SignalListener listener) {
    listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) {
    listeners.remove(listener);
    throw StateError('external removeListener failed');
  }
}

final class _MutableExternalSignal<T> implements Signal<T> {
  _MutableExternalSignal(this._value);

  T _value;
  final List<SignalListener> _listeners = <SignalListener>[];

  @override
  T get value => _value;

  set value(T next) {
    if (identical(_value, next)) return;
    _value = next;
    for (final l in List<SignalListener>.of(_listeners)) {
      if (_listeners.contains(l)) l();
    }
  }

  @override
  void addListener(SignalListener listener) {
    _listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) {
    _listeners.remove(listener);
  }
}

final class _TestSignalBridge<T> implements SignalBridge<T> {
  _TestSignalBridge(this._inner, this.sourceIdentity);

  final _MutableExternalSignal<T> _inner;

  @override
  final UniqueIdentityKey sourceIdentity;

  @override
  String? get debugLabel => 'TestBridge';

  @override
  T get value => _inner.value;

  @override
  void addListener(SignalListener listener) => _inner.addListener(listener);

  @override
  void removeListener(SignalListener listener) =>
      _inner.removeListener(listener);
}

// Probe 1 helpers: long-lived parents with repeated child create/detach cycles.
void _exerciseRepeatedChildrenUnderLiveParents(
  DisposalLeakTracker tracker,
  MutableSignal<int> liveMutable,
  _MutableExternalSignal<int> liveExt,
  MutableSignal<bool> liveCond,
) {
  for (var i = 0; i < 40; i++) {
    final mapped = liveMutable.map((v) => v + i);
    final combined = (mapped, liveExt).zip.mapN((a, b) => a + b);
    final chosen = liveCond.choose(onTrue: combined, onFalse: liveMutable);
    final obs = SignalTemporalObserver.attach<int>(
      chosen,
      spec: SignalTemporalSpecs.invariant<int>('nonNeg', holds: (v) => v >= 0),
    );
    tracker.trackCreated(mapped, label: 'mapped_$i');
    tracker.trackCreated(combined, label: 'combined_$i');
    tracker.trackCreated(chosen, label: 'chosen_$i');
    tracker.trackCreated(obs, label: 'obs_$i');

    void cb() {}
    chosen.addListener(cb);
    SignalBatch.run(() {
      liveMutable.value = i + 1;
      liveExt.value = i + 2;
      liveCond.value = i.isEven;
    });
    obs.recordDispose();
    obs.dispose();
    chosen.removeListener(cb);

    tracker.trackDisposed(obs);
    tracker.trackDisposed(chosen);
    tracker.trackDisposed(combined);
    tracker.trackDisposed(mapped);
  }
}

final class _RepeatedChildRetentionVm {
  _RepeatedChildRetentionVm() {
    src.addListener(_persistentListener);
  }

  final MutableSignal<int> src = MutableSignal<int>(1);
  final MutableSignal<int> other = MutableSignal<int>(2);
  final List<WeakReference<Object>> _refs = <WeakReference<Object>>[];
  int _counter = 0;

  void _persistentListener() {}

  void churnCycle() {
    final step = ++_counter;
    final payload = _TaggedPayload('churn_$step');
    final child = (src, other).zip.mapN((a, b) => a + b + payload.tag.length);
    final obs = SignalTemporalObserver.attach<int>(
      child,
      spec: SignalTemporalSpecs.invariant<int>('nonNeg', holds: (v) => v >= 0),
    );
    _refs
      ..add(WeakReference<Object>(payload))
      ..add(WeakReference<Object>(child))
      ..add(WeakReference<Object>(obs));

    void cb() {}
    child.addListener(cb);
    SignalBatch.run(() {
      src.value = step;
      other.value = step + 1;
    });
    obs.recordDispose();
    obs.dispose();
    child.removeListener(cb);
  }

  int countAliveRefs() {
    var alive = 0;
    for (final ref in _refs) {
      if (ref.target != null) alive++;
    }
    return alive;
  }

  void dispose() {
    src.removeListener(_persistentListener);
    src.dispose();
    other.dispose();
  }
}

// Probe 2 helpers: held post-disposal handle retention.
SignalTemporalObserver<int> _createAndDisposeObserverHandle(
  DisposalLeakTracker tracker,
) {
  final src = MutableSignal<int>(10);
  final derived = src.map((x) => x * 2);
  final handlerPayload = _TaggedPayload('violationClosurePayload');
  tracker.trackCreated(src, label: 'obsOwnedSrc');
  tracker.trackCreated(derived, label: 'obsOwnedDerived');
  tracker.trackCreated(handlerPayload, label: handlerPayload.tag);

  final obs = SignalTemporalObserver.attach<int>(
    derived,
    spec: SignalTemporalSpecs.invariant<int>('nonNeg', holds: (v) => v >= 0),
    onTemporalViolation: (_, _) {
      handlerPayload.tag.length;
    },
  );
  src.value = 20;
  obs.recordDispose();
  obs.dispose();
  src.dispose();

  tracker.trackDisposed(src);
  tracker.trackDisposed(derived);
  tracker.trackDisposed(handlerPayload);
  return obs;
}

(MutableSignal<_TaggedPayload>, Signal<_TaggedPayload>)
_createAndDisposeMutableSignalHandle(DisposalLeakTracker tracker) {
  final equalsPayload = _TaggedPayload('equalsClosurePayload');
  final listenerPayload = _TaggedPayload('listenerClosurePayload');
  final derivedPayload = _TaggedPayload('derivedChildPayload');
  final stagedPayload = _TaggedPayload('stagedPreDisposePayload');
  final initPayload = _TaggedPayload('initialCommitted');

  tracker.trackCreated(equalsPayload, label: equalsPayload.tag);
  tracker.trackCreated(listenerPayload, label: listenerPayload.tag);
  tracker.trackCreated(derivedPayload, label: derivedPayload.tag);
  tracker.trackCreated(stagedPayload, label: stagedPayload.tag);

  final src = MutableSignal<_TaggedPayload>(
    initPayload,
    equals: (a, b) =>
        a.tag.length == b.tag.length && equalsPayload.tag.isNotEmpty,
  );
  final derived = src.map((p) => p.tag.length + derivedPayload.tag.length);
  tracker.trackCreated(derived, label: 'derivedAfterDispose');

  void listener() {
    listenerPayload.tag.length;
  }

  derived.addListener(listener);
  SignalBatch.run(() {
    src.value = stagedPayload;
    src.dispose();
  });
  derived.removeListener(listener);

  tracker.trackDisposed(equalsPayload);
  tracker.trackDisposed(listenerPayload);
  tracker.trackDisposed(derivedPayload);
  tracker.trackDisposed(stagedPayload);
  tracker.trackDisposed(derived);
  return (src, src.readOnly);
}

UniqueIdentityKey _createAndDisposeSignalForIdentityKey(
  DisposalLeakTracker tracker,
) {
  final payload = _TaggedPayload('identityKeyPinnedCheck');
  final src = MutableSignal<_TaggedPayload>(payload, debugLabel: 'idKeySrc');
  final key = src.readOnly.identityKey;
  expect(key, same(src.identityKey));
  tracker.trackCreated(src, label: 'idKeySrc');
  tracker.trackCreated(payload, label: payload.tag);
  src.dispose();
  tracker.trackDisposed(payload);
  tracker.trackDisposed(src);
  return key;
}

UniqueIdentityKey _attachAndDetachBridgeRetainingIdentityKey(
  DisposalLeakTracker tracker,
) {
  final payload = _TaggedPayload('bridgeKeyPinnedCheck');
  final inner = _MutableExternalSignal<_TaggedPayload>(payload);
  final key = UniqueIdentityKey('pinnedBridge');
  final bridge = _TestSignalBridge<_TaggedPayload>(inner, key);
  final derived = bridge.map((p) => p.tag.length);
  void cb() {}
  derived.addListener(cb);
  derived.removeListener(cb);
  tracker.trackCreated(bridge, label: 'pinnedBridge');
  tracker.trackCreated(inner, label: 'pinnedInner');
  tracker.trackCreated(payload, label: payload.tag);
  tracker.trackDisposed(bridge);
  tracker.trackDisposed(inner);
  tracker.trackDisposed(payload);
  return bridge.identityKey;
}

// Probe 3 & 4 helpers.
void _setupMultiParentPartialDetach(
  DisposalLeakTracker tracker,
  MutableSignal<int> goodSrc,
) {
  final badExt = _ThrowingRemoveExternalSignal<int>(10);
  final combined = (badExt, goodSrc).zip.mapN((a, b) => a + b);
  tracker.trackCreated(combined, label: 'combined');
  void cb() {}
  combined.addListener(cb);
  expect(() => combined.removeListener(cb), throwsStateError);
  tracker.trackDisposed(combined);
}

void _setupSelectivePartialDetach(
  DisposalLeakTracker tracker,
  MutableSignal<bool> cond,
) {
  final badExt = _ThrowingRemoveExternalSignal<int>(1);
  final goodBranch = MutableSignal<int>(2);
  final sel = cond.choose(onTrue: badExt, onFalse: goodBranch);
  tracker.trackCreated(sel, label: 'selective');
  void cb() {}
  sel.addListener(cb);
  expect(() => sel.removeListener(cb), throwsStateError);
  tracker.trackDisposed(sel);
  goodBranch.dispose();
}

void _setupBranchSwitchDetach(
  DisposalLeakTracker tracker,
  MutableSignal<bool> cond,
  MutableSignal<int> goodAnc,
) {
  final badExt = _ThrowingRemoveExternalSignal<int>(1);
  final oldBranch = (badExt, goodAnc).zip.mapN((a, b) => a + b);
  final newBranch = MutableSignal<int>(99);
  final sel = cond.choose(onTrue: oldBranch, onFalse: newBranch);
  tracker.trackCreated(oldBranch, label: 'oldBranch');
  void cb() {}
  sel.addListener(cb);
  cond.value = false;
  tracker.trackDisposed(oldBranch);
  expect(goodAnc.hasListeners, isFalse);
  expect(sel.value, 99);
  sel.removeListener(cb);
  newBranch.dispose();
}

SignalTemporalObserver<int> _setupObserverDisposeThrows(
  DisposalLeakTracker tracker,
) {
  final ext = _ThrowingRemoveExternalSignal<int>(5);
  final handlerPayload = _TaggedPayload('throwingObsHandler');
  tracker.trackCreated(ext, label: 'throwingObsExt');
  tracker.trackCreated(handlerPayload, label: handlerPayload.tag);

  final obs = SignalTemporalObserver.attach<int>(
    ext,
    spec: SignalTemporalSpecs.invariant<int>('pos', holds: (v) => v > 0),
    onTemporalViolation: (_, _) {
      handlerPayload.tag.length;
    },
  );
  expect(() => obs.dispose(), throwsStateError);
  expect(obs.isDisposed, isTrue);

  tracker.trackDisposed(ext);
  tracker.trackDisposed(handlerPayload);
  return obs;
}

Signal<int> _setupAttachedIfSnapshot(
  DisposalLeakTracker tracker,
  MutableSignal<bool> cond,
  _MutableExternalSignal<_TaggedPayload?> extBranch,
  MutableSignal<_TaggedPayload?> otherBranch,
) {
  final payload = _TaggedPayload('attachedIfSnapshot');
  tracker.trackCreated(payload, label: payload.tag);
  extBranch.value = payload;

  final sel = cond
      .choose(onTrue: extBranch, onFalse: otherBranch)
      .map((p) => p?.tag.length ?? 0);
  void cb() {}
  sel.addListener(cb);
  cond.value = false;
  extBranch.value = null;
  tracker.trackDisposed(payload);
  return sel;
}

Signal<int> _setupDetachedIfSnapshot(
  DisposalLeakTracker tracker,
  MutableSignal<bool> cond,
  _MutableExternalSignal<_TaggedPayload?> extBranch,
  MutableSignal<_TaggedPayload?> otherBranch,
) {
  final payload = _TaggedPayload('detachedIfSnapshot');
  tracker.trackCreated(payload, label: payload.tag);
  extBranch.value = payload;

  final sel = cond
      .choose(onTrue: extBranch, onFalse: otherBranch)
      .map((p) => p?.tag.length ?? 0);
  expect(sel.value, payload.tag.length);
  cond.value = false;
  expect(sel.value, 0);
  extBranch.value = null;
  tracker.trackDisposed(payload);
  return sel;
}

Signal<int> _setupSelectSnapshot(
  DisposalLeakTracker tracker,
  MutableSignal<SignalChoice<int, int>> choice,
  _MutableExternalSignal<int Function(int)> extFnSignal,
) {
  final payload = _TaggedPayload('selectFnPayload');
  tracker.trackCreated(payload, label: payload.tag);
  extFnSignal.value = (int x) => x + payload.tag.length;

  final selected = choice.select(extFnSignal);
  void cb() {}
  selected.addListener(cb);
  choice.value = const SignalRight<int, int>(42);
  extFnSignal.value = (int x) => x;
  tracker.trackDisposed(payload);
  return selected;
}

Signal<_TaggedPayload> _setupOrElseSnapshot(
  DisposalLeakTracker tracker,
  MutableSignal<_TaggedPayload?> primary,
  _MutableExternalSignal<_TaggedPayload> extFallback,
) {
  final payload = _TaggedPayload('orElseFallbackPayload');
  tracker.trackCreated(payload, label: payload.tag);
  extFallback.value = payload;

  final fallback = primary.orElse(extFallback);
  void cb() {}
  fallback.addListener(cb);
  final replacement = _TaggedPayload('replacement');
  primary.value = replacement;
  extFallback.value = _TaggedPayload('otherFallback');
  tracker.trackDisposed(payload);
  return fallback;
}

void _setupExternalAdaptersAndBridges(DisposalLeakTracker tracker) {
  for (var i = 0; i < 40; i++) {
    final ext = _MutableExternalSignal<int>(i);
    final bridge = _TestSignalBridge<int>(ext, UniqueIdentityKey('bridge_$i'));
    final derived = bridge.map((x) => x + 1);
    tracker.trackCreated(ext, label: 'ext_$i');
    tracker.trackCreated(derived, label: 'derived_$i');
    void cb() {}
    derived.addListener(cb);
    ext.value = i + 10;
    derived.removeListener(cb);
    tracker.trackDisposed(ext);
    tracker.trackDisposed(derived);
  }
}

void _setupObserverCycles(DisposalLeakTracker tracker) {
  for (var i = 0; i < 50; i++) {
    final src = MutableSignal<int>(i);
    final obs = SignalTemporalObserver.attach<int>(
      src.readOnly,
      spec: SignalTemporalSpecs.invariant<int>('nonNeg', holds: (v) => v >= 0),
    );
    tracker.trackCreated(src, label: 'src_$i');
    tracker.trackCreated(obs, label: 'obs_$i');
    src.value = i + 1;
    obs.recordDispose();
    obs.dispose();
    src.dispose();
    tracker.trackDisposed(obs);
    tracker.trackDisposed(src);
  }

  final bad = _ThrowingRemoveExternalSignal<int>(1);
  expect(
    () => SignalTemporalObserver.attach<int>(
      bad,
      spec: SignalTemporalSpecs.invariant<int>('failInit', holds: (_) => false),
    ),
    throwsA(isA<Object>()),
  );
  expect(bad.listeners, isEmpty);
}

void _setupBatchAbortPayloads(DisposalLeakTracker tracker) {
  final pDisposed = _TaggedPayload('disposedStaged');
  tracker.trackCreated(pDisposed, label: pDisposed.tag);
  final sDisposed = MutableSignal<_TaggedPayload?>(null);
  SignalBatch.run(() {
    sDisposed.value = pDisposed;
    sDisposed.dispose();
  });
  tracker.trackDisposed(pDisposed);

  final pAsync = _TaggedPayload('asyncRejected');
  tracker.trackCreated(pAsync, label: pAsync.tag);
  final sAsync = MutableSignal<_TaggedPayload?>(null);
  expect(
    () => SignalBatch.run(() async {
      sAsync.value = pAsync;
    }),
    throwsArgumentError,
  );
  tracker.trackDisposed(pAsync);
  sAsync.dispose();

  final pThrow = _TaggedPayload('callbackThrow');
  tracker.trackCreated(pThrow, label: pThrow.tag);
  final sThrow = MutableSignal<_TaggedPayload?>(null);
  void cb() {}
  sThrow.addListener(cb);
  expect(
    () => SignalBatch.run(() {
      sThrow.value = pThrow;
      throw StateError('batch fail');
    }),
    throwsStateError,
  );
  sThrow.value = null;
  sThrow.removeListener(cb);
  sThrow.dispose();
  tracker.trackDisposed(pThrow);
}

// Probe 5 helpers: non-LIFO out-of-order attach/detach (A then B, detach A).
// Kept in separate functions so B's closures never share a Dart closure
// Context with A's payloads.
void Function() _attachNonLifoBranchA(
  DisposalLeakTracker tracker,
  MutableSignal<int> src,
  _MutableExternalSignal<int> ext,
) {
  final payloadA = _TaggedPayload('nonLifoListenerA');
  final derivedPayloadA = _TaggedPayload('nonLifoDerivedA');
  final derivedA = (
    src,
    ext,
  ).zip.mapN((a, b) => a + b + derivedPayloadA.tag.length);
  tracker.trackCreated(payloadA, label: payloadA.tag);
  tracker.trackCreated(derivedPayloadA, label: derivedPayloadA.tag);
  tracker.trackCreated(derivedA, label: 'nonLifoDerivedNodeA');

  void listenerA() {
    payloadA.tag.length;
  }

  void derivedListenerA() {
    payloadA.tag.length;
  }

  src.addListener(listenerA);
  ext.addListener(listenerA);
  derivedA.addListener(derivedListenerA);

  return () {
    src.removeListener(listenerA);
    ext.removeListener(listenerA);
    derivedA.removeListener(derivedListenerA);
    tracker.trackDisposed(payloadA);
    tracker.trackDisposed(derivedPayloadA);
    tracker.trackDisposed(derivedA);
  };
}

(void Function(), Signal<int>) _attachNonLifoBranchB(
  MutableSignal<int> src,
  _MutableExternalSignal<int> ext,
  List<int> seenB,
) {
  final derivedB = (src, ext).zip.mapN((a, b) => a * 10 + b);

  void listenerB() {
    seenB.add(src.value);
  }

  void derivedListenerB() {
    seenB.add(derivedB.value);
  }

  src.addListener(listenerB);
  derivedB.addListener(derivedListenerB);

  void cleanupB() {
    src.removeListener(listenerB);
    derivedB.removeListener(derivedListenerB);
  }

  return (cleanupB, derivedB);
}

(void Function(), Signal<int>) _setupNonLifoAttachDetach(
  DisposalLeakTracker tracker,
  MutableSignal<int> src,
  _MutableExternalSignal<int> ext,
  List<int> seenB,
) {
  final detachA = _attachNonLifoBranchA(tracker, src, ext);
  final (cleanupB, derivedB) = _attachNonLifoBranchB(src, ext, seenB);

  // Trigger a flush while both A and B are attached to materialize snapshots.
  SignalBatch.run(() {
    src.value = 5;
    ext.value = 7;
  });

  // Detach A strictly before B (non-LIFO).
  detachA();

  // Verify B continues receiving updates independently after A is detached.
  SignalBatch.run(() {
    src.value = 9;
    ext.value = 3;
  });
  expect(seenB, containsAll(<int>[9, 93]));

  return (cleanupB, derivedB);
}

// Probe 6 helpers: late attach during or after disposal.
void _exerciseLateAttachDuringAndAfterDisposal(
  DisposalLeakTracker tracker,
  MutableSignal<_TaggedPayload?> disposedSrc,
) {
  disposedSrc.dispose();

  final lateListenerPayload = _TaggedPayload('lateListener');
  final lateDerivedPayload = _TaggedPayload('lateDerived');
  final lateWritePayload = _TaggedPayload('lateWrite');
  final lateBatchPayload = _TaggedPayload('lateBatchWrite');
  final lateObsPayload = _TaggedPayload('lateObserver');

  tracker.trackCreated(lateListenerPayload, label: lateListenerPayload.tag);
  tracker.trackCreated(lateDerivedPayload, label: lateDerivedPayload.tag);
  tracker.trackCreated(lateWritePayload, label: lateWritePayload.tag);
  tracker.trackCreated(lateBatchPayload, label: lateBatchPayload.tag);
  tracker.trackCreated(lateObsPayload, label: lateObsPayload.tag);

  void lateListener() {
    lateListenerPayload.tag.length;
  }

  disposedSrc.addListener(lateListener);
  final lateDerived = disposedSrc.map(
    (p) => (p?.tag.length ?? 0) + lateDerivedPayload.tag.length,
  );
  tracker.trackCreated(lateDerived, label: 'lateDerivedNode');
  lateDerived.addListener(lateListener);
  disposedSrc.value = lateWritePayload;
  SignalBatch.run(() {
    disposedSrc.value = lateBatchPayload;
  });

  final lateObs = SignalTemporalObserver.attach<_TaggedPayload?>(
    disposedSrc,
    spec: SignalTemporalSpecs.invariant<_TaggedPayload?>(
      'alwaysOk',
      holds: (_) => true,
    ),
    onTemporalViolation: (_, _) {
      lateObsPayload.tag.length;
    },
  );
  tracker.trackCreated(lateObs, label: 'lateObsNode');
  lateObs.recordDispose();
  lateObs.dispose();
  lateDerived.removeListener(lateListener);
  disposedSrc.removeListener(lateListener);

  expect(disposedSrc.hasListeners, isFalse);

  tracker.trackDisposed(lateListenerPayload);
  tracker.trackDisposed(lateDerivedPayload);
  tracker.trackDisposed(lateDerived);
  tracker.trackDisposed(lateWritePayload);
  tracker.trackDisposed(lateBatchPayload);
  tracker.trackDisposed(lateObsPayload);
  tracker.trackDisposed(lateObs);
}

MutableSignal<_TaggedPayload?> _exerciseSelfDisposingCallbackAttach(
  DisposalLeakTracker tracker,
) {
  final src = MutableSignal<_TaggedPayload?>(_TaggedPayload('init'));
  final midDisposePayload = _TaggedPayload('midDisposeLateAttach');
  tracker.trackCreated(midDisposePayload, label: midDisposePayload.tag);

  void midDisposeListener() {
    midDisposePayload.tag.length;
  }

  void selfDisposer() {
    src.dispose();
    src.addListener(midDisposeListener);
  }

  src.addListener(selfDisposer);
  src.value = _TaggedPayload('trigger');
  expect(src.isDisposed, isTrue);
  expect(src.hasListeners, isFalse);
  tracker.trackDisposed(midDisposePayload);
  return src;
}

// Probe 7 helpers: steady-state ring-buffer & cache eviction (> 64 steps).
(SignalTemporalObserver<_TaggedPayload>, Signal<int>) _exerciseSteadyEviction(
  DisposalLeakTracker tracker,
  MutableSignal<_TaggedPayload> liveSrc,
  _MutableExternalSignal<_TaggedPayload> liveExt,
  MutableSignal<bool> liveCond,
) {
  final obs = SignalTemporalObserver.attach<_TaggedPayload>(
    liveSrc.readOnly,
    spec: SignalTemporalSpecs.invariant<_TaggedPayload>(
      'nonEmpty',
      holds: (p) => p.tag.isNotEmpty,
    ),
  );

  final combined = (
    liveSrc,
    liveExt,
  ).zip.mapN((a, b) => a.tag.length + b.tag.length);
  final sel = liveCond.choose(
    onTrue: combined,
    onFalse: liveSrc.map((p) => p.tag.length),
  );
  void cb() {}
  sel.addListener(cb);

  for (var i = 0; i < 100; i++) {
    final pSrc = _TaggedPayload('evictSrc_$i');
    final pExt = _TaggedPayload('evictExt_$i');
    if (i < 30) {
      tracker.trackCreated(pSrc, label: pSrc.tag);
      tracker.trackCreated(pExt, label: pExt.tag);
    }
    SignalBatch.run(() {
      liveSrc.value = pSrc;
      liveExt.value = pExt;
      liveCond.value = i.isEven;
    });
    if (i < 30) {
      tracker.trackDisposed(pSrc);
      tracker.trackDisposed(pExt);
    }
  }
  return (obs, sel);
}

void main() {
  group('fp_signal memory leak regressions', () {
    test('Probe 1: long-lived parents collect repeated transient children and '
        'pass memoryRetentionPropertyTest with zero growth', () async {
      final tracker = DisposalLeakTracker();
      final liveMutable = MutableSignal<int>(1);
      final liveExt = _MutableExternalSignal<int>(2);
      final liveCond = MutableSignal<bool>(true);
      void keepMulti() {}
      liveMutable.addListener(keepMulti);
      liveExt.addListener(keepMulti);

      _exerciseRepeatedChildrenUnderLiveParents(
        tracker,
        liveMutable,
        liveExt,
        liveCond,
      );

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      liveMutable.removeListener(keepMulti);
      liveExt.removeListener(keepMulti);
      liveMutable.dispose();
      liveCond.dispose();

      final retentionReport =
          await memoryRetentionPropertyTest<_RepeatedChildRetentionVm>(
            generator: TemporalGenerator<_RepeatedChildRetentionVm>(
              name: 'SignalRepeatedChildChurn',
              create: (_, _) => _RepeatedChildRetentionVm(),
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

    test('Probe 2: holding disposed observer, MutableSignal, or identityKey '
        'handles releases observed graphs, equals, and callbacks', () async {
      final tracker = DisposalLeakTracker();
      final heldObs = _createAndDisposeObserverHandle(tracker);
      final (heldMutable, heldReadOnly) = _createAndDisposeMutableSignalHandle(
        tracker,
      );
      final heldIdentityKey = _createAndDisposeSignalForIdentityKey(tracker);
      final heldBridgeKey = _attachAndDetachBridgeRetainingIdentityKey(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(heldObs.isDisposed, isTrue);
      expect(heldMutable.isDisposed, isTrue);
      expect(heldReadOnly.value.tag, 'initialCommitted');
      expect(heldIdentityKey.debugLabel, 'idKeySrc');
      expect(heldBridgeKey.debugLabel, 'pinnedBridge');
    });

    test(
      'Probe 3: Selective clears inactive external branch snapshots on switch '
      'across IfSignal, SelectSignal, and OrElseSignal',
      () async {
        final tracker = DisposalLeakTracker();

        final condA = MutableSignal<bool>(true);
        final extBranchA = _MutableExternalSignal<_TaggedPayload?>(null);
        final otherBranchA = MutableSignal<_TaggedPayload?>(null);
        final keepIfAttached = _setupAttachedIfSnapshot(
          tracker,
          condA,
          extBranchA,
          otherBranchA,
        );

        final condD = MutableSignal<bool>(true);
        final extBranchD = _MutableExternalSignal<_TaggedPayload?>(null);
        final otherBranchD = MutableSignal<_TaggedPayload?>(null);
        final keepIfDetached = _setupDetachedIfSnapshot(
          tracker,
          condD,
          extBranchD,
          otherBranchD,
        );

        final choice = MutableSignal<SignalChoice<int, int>>(
          const SignalLeft<int, int>(1),
        );
        final extFn = _MutableExternalSignal<int Function(int)>((x) => x);
        final keepSelect = _setupSelectSnapshot(tracker, choice, extFn);

        final primary = MutableSignal<_TaggedPayload?>(null);
        final extFallback = _MutableExternalSignal<_TaggedPayload>(
          _TaggedPayload('initFallback'),
        );
        final keepOrElse = _setupOrElseSnapshot(tracker, primary, extFallback);

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(keepIfAttached.value, 0);
        expect(keepIfDetached.value, 0);
        expect(keepSelect.value, 42);
        expect(keepOrElse.value.tag, 'replacement');

        condA.dispose();
        otherBranchA.dispose();
        condD.dispose();
        otherBranchD.dispose();
        choice.dispose();
        primary.dispose();
      },
    );

    test('Probe 4: detach cascade and observer dispose complete cleanup when '
        'removeListener throws', () async {
      final tracker = DisposalLeakTracker();
      final goodSrc = MutableSignal<int>(1);
      final cond = MutableSignal<bool>(true);
      final goodAnc = MutableSignal<int>(3);

      _setupMultiParentPartialDetach(tracker, goodSrc);
      expect(goodSrc.hasListeners, isFalse);

      _setupSelectivePartialDetach(tracker, cond);
      expect(cond.hasListeners, isFalse);

      _setupBranchSwitchDetach(tracker, cond, goodAnc);
      expect(cond.hasListeners, isFalse);

      final heldThrowingObs = _setupObserverDisposeThrows(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(heldThrowingObs.isDisposed, isTrue);
      goodSrc.dispose();
      cond.dispose();
      goodAnc.dispose();
    });

    test('Probe 4b: Expando adapters, observer cycles, and aborted batches '
        'collect without retaining objects', () async {
      final tracker = DisposalLeakTracker();
      _setupExternalAdaptersAndBridges(tracker);
      _setupObserverCycles(tracker);
      _setupBatchAbortPayloads(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
    });

    test('Probe 5: out-of-order non-LIFO detach collects earlier subscriber '
        'and derived node while sibling stays active', () async {
      final tracker = DisposalLeakTracker();
      final src = MutableSignal<int>(1);
      final ext = _MutableExternalSignal<int>(2);
      final seenB = <int>[];

      final (cleanupB, keepDerivedB) = _setupNonLifoAttachDetach(
        tracker,
        src,
        ext,
        seenB,
      );

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(keepDerivedB.value, 93);

      cleanupB();
      src.dispose();
    });

    test('Probe 6: late attach, writes, and observer cycles during or after '
        'disposal leave zero retained payloads or listeners', () async {
      final tracker = DisposalLeakTracker();
      final disposedSrc = MutableSignal<_TaggedPayload?>(null);
      _exerciseLateAttachDuringAndAfterDisposal(tracker, disposedSrc);
      final midDisposedSrc = _exerciseSelfDisposingCallbackAttach(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(disposedSrc.isDisposed, isTrue);
      expect(midDisposedSrc.isDisposed, isTrue);
    });

    test('Probe 7: steady-state ring-buffer (maxTraceHistory=64) and derived '
        'cache eviction collect overwritten payloads', () async {
      final tracker = DisposalLeakTracker();
      final liveSrc = MutableSignal<_TaggedPayload>(_TaggedPayload('initSrc'));
      final liveExt = _MutableExternalSignal<_TaggedPayload>(
        _TaggedPayload('initExt'),
      );
      final liveCond = MutableSignal<bool>(true);

      final (obs, keepSel) = _exerciseSteadyEviction(
        tracker,
        liveSrc,
        liveExt,
        liveCond,
      );

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(obs.isDisposed, isFalse);
      expect(keepSel.value, greaterThan(0));

      obs.dispose();
      liveSrc.dispose();
      liveCond.dispose();
    });
  });
}
