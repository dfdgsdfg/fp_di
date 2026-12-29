import 'package:fp_signal/fp_signal.dart';
import 'package:test/test.dart';

final class _CountingExternalSignal<T> implements Signal<T> {
  _CountingExternalSignal(this._value);

  T _value;
  final List<SignalListener> _listeners = <SignalListener>[];
  int listenerCount = 0;

  @override
  T get value => _value;

  set value(T next) {
    if (_value == next) return;
    _value = next;
    for (final listener in List<SignalListener>.of(_listeners)) {
      if (_listeners.contains(listener)) {
        listener();
      }
    }
  }

  @override
  void addListener(SignalListener listener) {
    listenerCount++;
    _listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) {
    listenerCount--;
    _listeners.remove(listener);
  }

  void dispose() => _listeners.clear();
}

void main() {
  group('V-T-RT-SG-002 lifecycle, readOnly, and disposal', () {
    test('construction allocates zero upstream listeners and zero evals', () {
      final source1 = _CountingExternalSignal<int>(1);
      final source2 = _CountingExternalSignal<int>(2);
      var transformCalls = 0;
      var combineCalls = 0;

      final mapped = MapSignal<int, int>(
        source: source1,
        transform: (int x) {
          transformCalls++;
          return x * 10;
        },
      );
      final distinct = DistinctSignal<int>(source: mapped);
      final combined = CombiningSignal2<int, int, int>(
        source1: distinct,
        source2: source2,
        combiner: (int a, int b) {
          combineCalls++;
          return a + b;
        },
      );

      expect(source1.listenerCount, 0);
      expect(source2.listenerCount, 0);
      expect(transformCalls, 0);
      expect(combineCalls, 0);
      expect(combined.hashCode, isNonZero);

      source1.dispose();
      source2.dispose();
    });

    test('cascades attach 0->1, detach 1->0, and re-attach cleanly', () {
      final s1 = _CountingExternalSignal<int>(1);
      final s2 = _CountingExternalSignal<int>(2);
      final b = MutableSignal<int>(3);

      final m1 = s1.map((int x) => x + 1);
      final m2 = (
        m1,
        s2,
        b.readOnly,
      ).zip.mapN((int x, int y, int z) => x + y + z);

      expect(s1.listenerCount, 0);
      expect(s2.listenerCount, 0);
      expect(b.hasListeners, isFalse);

      final log = <int>[];
      void l1() => log.add(m2.value);
      void l2() {}

      m2.addListener(l1);
      expect(s1.listenerCount, 1);
      expect(s2.listenerCount, 1);
      expect(b.hasListeners, isTrue);

      m2.addListener(l2);
      expect(s1.listenerCount, 1);
      expect(s2.listenerCount, 1);

      s1.value = 10;
      expect(log, <int>[16]);

      m2.removeListener(l1);
      expect(s1.listenerCount, 1);
      expect(b.hasListeners, isTrue);

      m2.removeListener(l2);
      expect(s1.listenerCount, 0);
      expect(s2.listenerCount, 0);
      expect(b.hasListeners, isFalse);

      // Writes while detached do not trigger callbacks.
      s1.value = 20;
      b.value = 30;
      expect(log, <int>[16]);

      // Re-attach picks up latest state and resumes notifications.
      m2.addListener(l1);
      expect(s1.listenerCount, 1);
      expect(s2.listenerCount, 1);
      expect(b.hasListeners, isTrue);
      expect(m2.value, 53);

      s2.value = 5;
      expect(log, <int>[16, 56]);

      m2.removeListener(l1);
      expect(s1.listenerCount, 0);
      expect(s2.listenerCount, 0);
      expect(b.hasListeners, isFalse);

      s1.dispose();
      s2.dispose();
      b.dispose();
    });

    test('duplicate source input attaches only once (0 -> 1 -> 0)', () {
      final ext = _CountingExternalSignal<int>(5);
      final b = MutableSignal<int>(2);

      final dupExt = (ext, ext).zip.mapN((int x, int y) => x + y);
      final dupMixed = (b, b.readOnly).zip.mapN((int x, int y) => x * y);

      void noop() {}
      dupExt.addListener(noop);
      dupMixed.addListener(noop);

      expect(ext.listenerCount, 1);
      expect(b.hasListeners, isTrue);
      expect(dupExt.value, 10);
      expect(dupMixed.value, 4);

      dupExt.removeListener(noop);
      dupMixed.removeListener(noop);
      expect(ext.listenerCount, 0);
      expect(b.hasListeners, isFalse);

      ext.dispose();
      b.dispose();
    });

    test('failed transform on attach rolls back upstream subscriptions', () {
      final s = _CountingExternalSignal<int>(1);
      final derived = s.map((int _) => throw StateError('boom'));

      void noop() {}
      expect(() => derived.addListener(noop), throwsStateError);
      expect(s.listenerCount, 0);

      s.dispose();
    });

    test('readOnly returns stable cached view and rejects writable casts', () {
      final signal = MutableSignal<int>(42);
      final view1 = signal.readOnly;
      final view2 = signal.readOnly;

      expect(identical(view1, view2), isTrue);
      expect(view1, isA<Signal<int>>());
      expect(view1 is MutableSignal<Object?>, isFalse);
      expect(view1 is BatchSignalNotifiable<Object?>, isFalse);

      final seen = <int>[];
      void onChange() => seen.add(view1.value);
      view1.addListener(onChange);
      signal.value = 99;
      expect(seen, <int>[99]);
      expect(view1.value, 99);

      view1.removeListener(onChange);
      signal.dispose();
    });

    test(
      'disposed signal ignores writes/addListener and keeps remove safe',
      () {
        final signal = MutableSignal<int>(1);
        final derived = signal.map((int x) => x * 2);
        var notifications = 0;
        void onDerived() => notifications++;
        derived.addListener(onDerived);
        expect(derived.value, 2);

        signal.dispose();
        expect(signal.isDisposed, isTrue);

        // Idempotent dispose, safe late remove/add, ignored writes.
        signal.dispose();
        signal.value = 100;
        expect(signal.value, 1);
        expect(notifications, 0);

        void lateListener() {}
        signal.addListener(lateListener);
        signal.removeListener(lateListener);
        expect(signal.hasListeners, isFalse);

        // Detaching downstream after source disposal is safe.
        derived.removeListener(onDerived);

        // Staged write inside batch followed by dispose before exit skips
        // flush.
        final stagedBeforeDispose = MutableSignal<int>(10);
        var stagedEvents = 0;
        stagedBeforeDispose.addListener(() => stagedEvents++);
        SignalBatch.run(() {
          stagedBeforeDispose.value = 20;
          stagedBeforeDispose.dispose();
        });
        expect(stagedBeforeDispose.isDisposed, isTrue);
        expect(stagedBeforeDispose.value, 10);
        expect(stagedEvents, 0);
      },
    );
  });
}
