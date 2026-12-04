import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';
import 'package:test/test.dart';

final class _CallbackError implements Exception {
  const _CallbackError();
}

final class _ListenerError implements Exception {
  const _ListenerError();
}

/// External [Signal] whose first [addListener] call throws.
final class _FlakyExternal implements Signal<int> {
  _FlakyExternal(this._value);

  int _value;
  bool failNextAdd = true;
  final List<SignalListener> _listeners = <SignalListener>[];

  int get listenerCount => _listeners.length;

  @override
  int get value => _value;

  set value(int next) {
    _value = next;
    for (final listener in List<SignalListener>.of(_listeners)) {
      listener();
    }
  }

  @override
  void addListener(SignalListener listener) {
    if (failNextAdd) {
      failNextAdd = false;
      throw StateError('subscribe failed');
    }
    _listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) => _listeners.remove(listener);
}

final class _Secret {
  @override
  String toString() => throw StateError('toString must not run');
}

/// Plain external observable that counts its listeners.
final class _CountingObservable {
  _CountingObservable(this._value);

  int _value;
  final List<SignalListener> _listeners = <SignalListener>[];

  int get listenerCount => _listeners.length;

  int get value => _value;

  set value(int next) {
    _value = next;
    for (final listener in List<SignalListener>.of(_listeners)) {
      listener();
    }
  }
}

/// Covariant [SignalBridge] view of one [_CountingObservable].
final class _Bridge<T> implements SignalBridge<T> {
  _Bridge(this._observable, this.sourceIdentity, {this.debugLabel});

  final _CountingObservable _observable;

  @override
  final Object sourceIdentity;

  @override
  final String? debugLabel;

  @override
  T get value => _observable.value as T;

  @override
  void addListener(SignalListener listener) =>
      _observable._listeners.add(listener);

  @override
  void removeListener(SignalListener listener) =>
      _observable._listeners.remove(listener);
}

/// Custom rank-0 source that records commit and notify events in [log].
final class _LoggingSource implements BatchSignalNotifiable<int> {
  _LoggingSource(this.name, this._committed, this.log);

  final String name;
  final List<String> log;
  int _committed;
  int? _staged;
  bool _hasStaged = false;
  int _version = 0;
  final List<SignalListener> _listeners = <SignalListener>[];

  @override
  String? get debugLabel => name;

  @override
  int get version => _version;

  bool get hasStaged => _hasStaged;

  @override
  int get value =>
      (SignalBatch.isBatching && _hasStaged) ? _staged! : _committed;

  @override
  void addListener(SignalListener listener) => _listeners.add(listener);

  @override
  void removeListener(SignalListener listener) => _listeners.remove(listener);

  void write(int next) {
    _staged = next;
    _hasStaged = true;
    SignalBatch.schedule(this);
  }

  @override
  bool commitBatch() {
    if (!_hasStaged) return false;
    final next = _staged!;
    _staged = null;
    _hasStaged = false;
    if (next == _committed) return false;
    _committed = next;
    _version++;
    log.add('commit $name');
    return _listeners.isNotEmpty;
  }

  @override
  void notifyBatchListeners() {
    log.add('notify $name');
    for (final listener in List<SignalListener>.of(_listeners)) {
      listener();
    }
  }

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }
}

void main() {
  group('V-T-RT-SG-004 flush and batch regressions', () {
    test('a detached read inside a source listener keeps the attached '
        'parent notification', () {
      final base = MutableSignal<int>(1);
      final watched = base.map((int x) => x * 2);
      final detached = watched.map((int x) => x + 1);

      // The direct listener registers before `watched` attaches, so it runs
      // first in Phase 1b.
      final reads = <int>[];
      void onBase() => reads.add(detached.value);
      base.addListener(onBase);

      var fires = 0;
      void onWatched() => fires++;
      watched.addListener(onWatched);

      base.value = 2;
      expect(reads, <int>[5]);
      expect(fires, 1);
      expect(watched.value, 4);

      base.value = 3;
      expect(reads, <int>[5, 7]);
      expect(fires, 2);

      watched.removeListener(onWatched);
      base.removeListener(onBase);
      base.dispose();
    });

    test('a listener exception discards staged values of next-wave '
        'sources', () {
      final a = MutableSignal<int>(1);
      final c = MutableSignal<int>(100);
      void onA() {
        c.value = 200;
        throw const _ListenerError();
      }

      a.addListener(onA);

      expect(() => a.value = 2, throwsA(isA<_ListenerError>()));
      expect(a.value, 2);
      expect(c.value, 100);
      // No ghost staged value resurrects inside a later batch.
      expect(SignalBatch.run(() => c.value), 100);
      SignalBatch.run(() {});
      expect(c.value, 100);
      expect(c.version, 0);

      a.removeListener(onA);
      a.dispose();
      c.dispose();
    });

    test('a commit exception discards staged values of pending sources', () {
      final x = MutableSignal<int>(
        1,
        equals: (int previous, int next) => throw const _ListenerError(),
      );
      final y = MutableSignal<int>(10);
      void noop() {}
      // `equals` runs only while the source has listeners.
      x.addListener(noop);

      expect(
        () => SignalBatch.run(() {
          x.value = 2;
          y.value = 20;
        }),
        throwsA(isA<_ListenerError>()),
      );
      expect(y.value, 10);
      expect(SignalBatch.run(() => y.value), 10);
      expect(SignalBatch.isBatching, isFalse);

      y.value = 30;
      expect(y.value, 30);

      x.removeListener(noop);
      x.dispose();
      y.dispose();
    });

    test('a callback exception is not masked by a listener exception', () {
      final s = MutableSignal<int>(1);
      void onS() => throw const _ListenerError();
      s.addListener(onS);

      expect(
        () => SignalBatch.run<void>(() {
          s.value = 2;
          throw const _CallbackError();
        }),
        throwsA(isA<_CallbackError>()),
      );
      // The batch flushes without rollback, and the scheduler recovers.
      expect(s.value, 2);
      expect(SignalBatch.isBatching, isFalse);

      s.removeListener(onS);
      s.value = 3;
      expect(s.value, 3);
      s.dispose();
    });

    test('a listener exception still propagates when the callback '
        'returns', () {
      final s = MutableSignal<int>(1);
      void onS() => throw const _ListenerError();
      s.addListener(onS);

      expect(
        () => SignalBatch.run(() => s.value = 2),
        throwsA(isA<_ListenerError>()),
      );
      expect(s.value, 2);

      s.removeListener(onS);
      s.dispose();
    });

    test('an async callback is rejected and leaves no staged state', () {
      final s = MutableSignal<int>(1);
      var notified = 0;
      void onS() => notified++;
      s.addListener(onS);

      expect(
        () => SignalBatch.run(() async {
          s.value = 2;
        }),
        throwsArgumentError,
      );
      expect(SignalBatch.isBatching, isFalse);
      expect(s.value, 1);
      expect(s.version, 0);
      expect(notified, 0);
      expect(SignalBatch.run(() => s.value), 1);

      s.value = 3;
      expect(s.value, 3);
      expect(notified, 1);

      s.removeListener(onS);
      s.dispose();
    });

    test('an async callback still flushes derived nodes queued by external '
        'changes', () {
      final s = MutableSignal<int>(1);
      final doubled = s.map((int x) => x * 2);
      final seen = <int>[];
      void onDoubled() => seen.add(doubled.value);
      doubled.addListener(onDoubled);

      final late = MutableSignal<int>(5);
      final lateMapped = late.map((int x) => x + 1);
      var lateFires = 0;
      void onLate() => lateFires++;

      expect(
        () => SignalBatch.run(() async {
          s.value = 2;
          // An attach inside the batch queues the node in the derived heap.
          lateMapped.addListener(onLate);
        }),
        throwsArgumentError,
      );
      expect(doubled.value, 2);
      expect(lateMapped.value, 6);

      late.value = 6;
      expect(lateMapped.value, 7);
      expect(lateFires, 1);
      s.value = 4;
      expect(seen, <int>[8]);

      lateMapped.removeListener(onLate);
      doubled.removeListener(onDoubled);
      s.dispose();
      late.dispose();
    });
  });

  group('V-T-RT-SG-004 two-phase custom sources', () {
    test('custom sources all commit in Phase 1a before Phase 1b notifies', () {
      final log = <String>[];
      final a = _LoggingSource('a', 1, log);
      final b = _LoggingSource('b', 10, log);
      final m = MutableSignal<int>(100);
      void onA() => log.add('a sees b=v${b.version} m=v${m.version}');
      void onB() => log.add('b sees a=v${a.version} m=v${m.version}');
      a.addListener(onA);
      b.addListener(onB);

      final sum = (a, b).zip.mapN((int x, int y) => x + y);
      final sums = <int>[];
      void onSum() => sums.add(sum.value);
      sum.addListener(onSum);

      SignalBatch.run(() {
        a.write(2);
        m.value = 200;
        b.write(20);
      });

      expect(log, <String>[
        'commit a',
        'commit b',
        'notify a',
        'a sees b=v1 m=v1',
        'notify b',
        'b sees a=v1 m=v1',
      ]);
      expect(sums, <int>[22]);

      sum.removeListener(onSum);
      a.removeListener(onA);
      b.removeListener(onB);
      m.dispose();
    });

    test('an aborted flush discards the staged value of a custom source', () {
      final log = <String>[];
      final a = _LoggingSource('a', 1, log);
      final b = _LoggingSource('b', 10, log);
      void onA() {
        b.write(99);
        throw const _ListenerError();
      }

      a.addListener(onA);
      expect(() => a.write(2), throwsA(isA<_ListenerError>()));
      expect(b.hasStaged, isFalse);
      expect(SignalBatch.run(() => b.value), 10);
      a.removeListener(onA);
    });

    test('a disposed signal leaves the scheduler queues', () {
      final s = MutableSignal<int>(1);
      final other = MutableSignal<int>(5);
      var fires = 0;
      void onOther() => fires++;
      other.addListener(onOther);

      SignalBatch.run(() {
        s.value = 2;
        s.dispose();
        other.value = 6;
      });
      expect(s.value, 1);
      expect(s.version, 0);
      expect(other.value, 6);
      expect(fires, 1);

      other.removeListener(onOther);
      other.dispose();
    });
  });

  group('V-T-RT-SG-002 attach rollback', () {
    test('a failed multi-parent attach rolls back and a retry succeeds', () {
      final base1 = MutableSignal<int>(1);
      final base2 = MutableSignal<int>(2);
      final healthy = base1.map((int x) => x + 1);
      var fail = true;
      final failingParent = base2.map((int x) {
        if (fail) throw StateError('parent failed');
        return x * 10;
      });
      final joined = (healthy, failingParent).zip.mapN((int h, int f) => h + f);

      var fires = 0;
      void onJoined() => fires++;

      expect(() => joined.addListener(onJoined), throwsStateError);
      expect(base1.hasListeners, isFalse);
      expect(base2.hasListeners, isFalse);

      fail = false;
      joined.addListener(onJoined);
      expect(joined.value, 22);
      expect(base1.hasListeners, isTrue);
      expect(base2.hasListeners, isTrue);

      base1.value = 5;
      expect(joined.value, 26);
      expect(fires, 1);

      joined.removeListener(onJoined);
      expect(base1.hasListeners, isFalse);
      expect(base2.hasListeners, isFalse);
      base1.dispose();
      base2.dispose();
    });

    test('a failed external subscribe rolls back and a retry notifies', () {
      final base = MutableSignal<int>(1);
      final external = _FlakyExternal(10);
      final sum = (base, external).zip.mapN((int a, int b) => a + b);
      var fires = 0;
      void onSum() => fires++;

      expect(() => sum.addListener(onSum), throwsStateError);
      expect(base.hasListeners, isFalse);
      expect(external.listenerCount, 0);

      sum.addListener(onSum);
      expect(external.listenerCount, 1);
      expect(sum.value, 11);

      external.value = 20;
      expect(fires, 1);
      expect(sum.value, 21);

      sum.removeListener(onSum);
      expect(external.listenerCount, 0);
      expect(base.hasListeners, isFalse);
      base.dispose();
    });

    test('a failed attach of the node itself rolls back every parent', () {
      final base = MutableSignal<int>(1);
      final shared = base.map((int x) => x + 1);
      var fail = true;
      final node = (shared, shared.map((int x) => x * 2)).zip.mapN((
        int a,
        int b,
      ) {
        if (fail) throw StateError('node failed');
        return a + b;
      });
      void noop() {}

      expect(() => node.addListener(noop), throwsStateError);
      expect(base.hasListeners, isFalse);

      fail = false;
      node.addListener(noop);
      expect(node.value, 6);
      base.value = 2;
      expect(node.value, 9);
      node.removeListener(noop);
      expect(base.hasListeners, isFalse);
      base.dispose();
    });
  });

  group('V-T-RT-SG-008 detached batch reads and deep chains', () {
    test('a 12-layer detached diamond read in a batch computes each layer '
        'once', () {
      final root = MutableSignal<int>(1);
      var calls = 0;
      Signal<int> current = root;
      for (var i = 0; i < 12; i++) {
        final parent = current;
        current = CombiningSignal2<int, int, int>(
          source1: parent,
          source2: parent,
          combiner: (int a, int b) {
            calls++;
            return a + b;
          },
        );
      }
      final top = current;

      expect(top.value, 4096);
      calls = 0;

      SignalBatch.run(() {
        root.value = 2;
        expect(top.value, 8192);
        expect(calls, lessThanOrEqualTo(12));
        root.value = 1;
      });
      expect(calls, lessThanOrEqualTo(12));

      // The staged read did not poison the detached cache (`1 -> 2 -> 1`).
      calls = 0;
      expect(top.value, 4096);
      expect(calls, 0);
      root.dispose();
    });

    test('a 10,000-hop chain supports reads, attach, writes, detach, and '
        'shape inspection', () {
      final sw = Stopwatch()..start();
      final root = MutableSignal<int>(0);
      Signal<int> current = root;
      for (var i = 0; i < 10000; i++) {
        current = current.map((int x) => x + 1);
      }
      final tip = current;

      expect(tip.value, 10000);
      expect(SignalBatch.run(() => tip.value), 10000);
      SignalBatch.run(() {
        root.value = 1;
        expect(tip.value, 10001);
        root.value = 0;
      });

      var fires = 0;
      void onTip() => fires++;
      tip.addListener(onTip);
      expect(root.hasListeners, isTrue);

      root.value = 5;
      expect(fires, 1);
      expect(tip.value, 10005);

      tip.removeListener(onTip);
      expect(root.hasListeners, isFalse);

      root.value = 6;
      expect(tip.value, 10006);

      final shape = SignalGraphShape.of(tip);
      expect(shape.nodeCount, 10001);
      expect(shape.depth, 10000);
      expect(shape.hasDiamond, isFalse);
      sw.stop();

      // ignore: avoid_print
      print('regression.chain_10000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
      root.dispose();
    });
  });

  group('V-T-RT-SG-005 shape labels', () {
    test('a constant without debugLabel labels its type, not its value', () {
      final secret = Signals.constant(_Secret());
      final shape = SignalGraphShape.of(secret);
      expect(shape.root.label, 'constant<_Secret>');

      final labelled = Signals.constant(_Secret(), debugLabel: 'secret');
      expect(SignalGraphShape.of(labelled).root.label, 'secret');
    });

    test('an unlabelled readOnly view labels the type of its signal', () {
      final s = MutableSignal<int>(1);
      final shape = SignalGraphShape.of(s.readOnly.map((int x) => x + 1));
      expect(shape.root.inputs.single.label, 'MutableSignal<int>.readOnly');

      final labelled = MutableSignal<int>(1, debugLabel: 'counter');
      final labelledShape = SignalGraphShape.of(labelled.readOnly);
      expect(labelledShape.root.label, 'counter');
      s.dispose();
      labelled.dispose();
    });

    test('a bridge labels its debugLabel or its type', () {
      final observable = _CountingObservable(1);
      final identity = Object();
      final labelled = _Bridge<int>(observable, identity, debugLabel: 'ext');
      expect(SignalGraphShape.of(labelled).root.label, 'ext');
      final unlabelled = _Bridge<int>(observable, identity);
      expect(SignalGraphShape.of(unlabelled).root.label, '_Bridge<int>');
    });
  });

  group('V-T-RT-SG-004 bridge identity', () {
    test('covariant bridges of one source share one rank-0 node', () {
      final observable = _CountingObservable(1);
      final identity = Object();
      final asObj = _Bridge<Object?>(observable, identity);
      final asInt = _Bridge<int>(observable, identity);

      final left = asObj.map((Object? x) => x! as int);
      final right = asInt.map((int x) => x * 10);
      final diamond = (left, right).zip.mapN((int a, int b) => a + b);

      final shape = SignalGraphShape.of(diamond);
      expect(shape.hasDiamond, isTrue);
      expect(shape.sources, hasLength(1));
      expect(identical(shape.sources.single, asObj), isTrue);
      // The source, two maps, the zip, and the mapN.
      expect(shape.nodeCount, 5);

      final seen = <int>[];
      void onDiamond() => seen.add(diamond.value);
      diamond.addListener(onDiamond);
      expect(observable.listenerCount, 1);

      observable.value = 2;
      expect(seen, <int>[22]);
      SignalBatch.run(() => observable.value = 3);
      expect(seen, <int>[22, 33]);

      diamond.removeListener(onDiamond);
      expect(observable.listenerCount, 0);
    });

    test('bridges with distinct identities stay distinct sources', () {
      final observable = _CountingObservable(1);
      final a = _Bridge<int>(observable, Object());
      final b = _Bridge<int>(observable, Object());
      final sum = (a, b).zip.mapN((int x, int y) => x + y);
      final shape = SignalGraphShape.of(sum);
      expect(shape.hasDiamond, isFalse);
      expect(shape.sources, hasLength(2));
    });
  });
}
