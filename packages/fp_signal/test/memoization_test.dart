import 'package:fp_signal/fp_signal.dart';
import 'package:test/test.dart';

final class _Box {
  const _Box(this.id, this.tag);

  final int id;
  final String tag;
}

final class _PlainExternalSignal<T> implements Signal<T> {
  _PlainExternalSignal(this._value);

  T _value;
  final List<SignalListener> _listeners = <SignalListener>[];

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
  void addListener(SignalListener listener) => _listeners.add(listener);

  @override
  void removeListener(SignalListener listener) => _listeners.remove(listener);

  void dispose() => _listeners.clear();
}

void main() {
  group('V-T-RT-SG-003 memoization, equality skip, and error isolation', () {
    test('attached repeated reads return cached value without re-eval', () {
      final source = MutableSignal<int>(2);
      var evals = 0;
      final derived = source.map((int x) {
        evals++;
        return x * x;
      });

      void noop() {}
      derived.addListener(noop);
      expect(evals, 1);
      expect(derived.value, 4);
      expect(derived.value, 4);
      expect(derived.value, 4);
      expect(evals, 1);

      source.value = 3;
      expect(derived.value, 9);
      expect(derived.value, 9);
      expect(evals, 2);

      derived.removeListener(noop);
      source.dispose();
    });

    test('detached multi-hop chains memoize cleanly on unchanged sources', () {
      final source = MutableSignal<int>(1);
      var bEvals = 0;
      var cEvals = 0;

      final b = source.map((int x) {
        bEvals++;
        return x + 10;
      });
      final c = b.map((int y) {
        cEvals++;
        return y * 2;
      });

      expect(c.value, 22);
      expect(bEvals, 1);
      expect(cEvals, 1);

      // Repeated detached reads do not recompute.
      expect(c.value, 22);
      expect(c.value, 22);
      expect(bEvals, 1);
      expect(cEvals, 1);

      // Updating root source invalidates detached multi-hop chain lazily.
      source.value = 5;
      expect(bEvals, 1);
      expect(cEvals, 1);
      expect(c.value, 30);
      expect(bEvals, 2);
      expect(cEvals, 2);
      expect(c.value, 30);
      expect(bEvals, 2);
      expect(cEvals, 2);

      // Same behavior over plain external Signal.
      final ext = _PlainExternalSignal<int>(2);
      var ebEvals = 0;
      var ecEvals = 0;
      final eb = ext.map((int x) {
        ebEvals++;
        return x + 1;
      });
      final ec = eb.map((int y) {
        ecEvals++;
        return y * 10;
      });
      expect(ec.value, 30);
      expect(ec.value, 30);
      expect(ebEvals, 1);
      expect(ecEvals, 1);

      ext.value = 4;
      expect(ec.value, 50);
      expect(ec.value, 50);
      expect(ebEvals, 2);
      expect(ecEvals, 2);

      source.dispose();
      ext.dispose();
    });

    test('equal recomputed output retains prior instance and skips notify', () {
      final source = MutableSignal<int>(1);
      var downstreamEvals = 0;
      var notifications = 0;

      final mapped = source.map<_Box>(
        (int x) => _Box(x.isEven ? 2 : 1, 'v$x'),
        equals: (_Box a, _Box b) => a.id == b.id,
      );
      final downstream = mapped.map((_Box box) {
        downstreamEvals++;
        return box.tag;
      });

      downstream.addListener(() => notifications++);
      final firstBox = mapped.value;
      expect(firstBox.tag, 'v1');
      expect(downstreamEvals, 1);
      expect(notifications, 0);

      // 1 -> 3 has same parity id (1), so equals returns true.
      source.value = 3;
      expect(identical(mapped.value, firstBox), isTrue);
      expect(mapped.value.tag, 'v1');
      expect(downstreamEvals, 1);
      expect(notifications, 0);

      // 3 -> 4 changes parity id (1 -> 2), notifying downstream once.
      source.value = 4;
      expect(identical(mapped.value, firstBox), isFalse);
      expect(mapped.value.tag, 'v4');
      expect(downstreamEvals, 2);
      expect(notifications, 1);

      // Detached equal suppression also retains prior instance.
      final detachedSource = MutableSignal<int>(1);
      final detachedMapped = detachedSource.map<_Box>(
        (int x) => _Box(x.isEven ? 2 : 1, 'd$x'),
        equals: (_Box a, _Box b) => a.id == b.id,
      );
      final firstDetached = detachedMapped.value;
      detachedSource.value = 3;
      expect(identical(detachedMapped.value, firstDetached), isTrue);

      source.dispose();
      detachedSource.dispose();
    });

    test('unobserved MutableSignal skips custom equals but bumps version', () {
      var equalsCalls = 0;
      final source = MutableSignal<int>(
        1,
        equals: (int a, int b) {
          equalsCalls++;
          return a == b;
        },
      );
      final derived = source.map((int x) => x * 2);

      // Read once while detached, then update unobserved source.
      expect(derived.value, 2);
      source.value = 1; // identical -> skipped immediately
      source.value = int.parse('2'); // non-identical while unobserved
      expect(equalsCalls, 0);
      expect(source.version, 1);
      expect(derived.value, 4);

      // Once observed, custom equals IS invoked.
      var boxEquals = 0;
      final boxSource = MutableSignal<_Box>(
        const _Box(1, 'a'),
        equals: (_Box a, _Box b) {
          boxEquals++;
          return a.id == b.id;
        },
      );
      boxSource.value = const _Box(1, 'b'); // unobserved
      expect(boxEquals, 0);

      var boxEvents = 0;
      boxSource.addListener(() => boxEvents++);
      boxSource.value = const _Box(1, 'c'); // observed & equal id
      expect(boxEquals, 1);
      expect(boxEvents, 0);

      source.dispose();
      boxSource.dispose();
    });

    test('transform exceptions propagate without corrupting prior cache', () {
      final source = MutableSignal<int>(2);
      final safe = source.map((int x) {
        if (x == 0) throw ArgumentError('zero');
        return 100 ~/ x;
      });

      // Detached error isolation.
      expect(safe.value, 50);
      source.value = 0;
      expect(() => safe.value, throwsArgumentError);
      source.value = 4;
      expect(safe.value, 25);

      // Attached error isolation.
      var events = 0;
      void onSafe() => events++;
      safe.addListener(onSafe);
      expect(safe.value, 25);

      expect(() => source.value = 0, throwsArgumentError);
      // Prior valid cached value remains intact and subsequent updates recover.
      expect(safe.value, 25);
      expect(events, 0);

      source.value = 5;
      expect(safe.value, 20);
      expect(events, 1);

      safe.removeListener(onSafe);
      source.dispose();

      // Initial read throw leaves node uninitialized for subsequent retry.
      final freshSource = MutableSignal<int>(0);
      final freshDerived = freshSource.map((int x) {
        if (x == 0) throw ArgumentError('initial zero');
        return 10 ~/ x;
      });
      expect(() => freshDerived.value, throwsArgumentError);
      freshSource.value = 2;
      expect(freshDerived.value, 5);
      freshSource.dispose();
    });
  });
}
