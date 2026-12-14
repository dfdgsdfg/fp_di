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
  final Object sourceIdentity;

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
    final bridge = _TestSignalBridge<int>(ext, Object());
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

void main() {
  group('fp_signal memory leak regressions', () {
    test('detach cascade completes across remaining parents/selectors when one '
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

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      goodSrc.dispose();
      cond.dispose();
      goodAnc.dispose();
    });

    test('Selective clears inactive external branch snapshots on switch '
        'across IfSignal, SelectSignal, and OrElseSignal', () async {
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

      final report = await tracker.collectLeaks(gcCycles: 3);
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
    });

    test(
      'Expando adapters, SignalTemporalObserver, and aborted batches collect '
      'without retaining objects',
      () async {
        final tracker = DisposalLeakTracker();
        _setupExternalAdaptersAndBridges(tracker);
        _setupObserverCycles(tracker);
        _setupBatchAbortPayloads(tracker);

        final report = await tracker.collectLeaks(gcCycles: 3);
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
      },
    );
  });
}
