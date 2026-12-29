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
  final UniqueIdentityKey sourceIdentity;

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

/// Custom rank-0 source whose [commitBatch] can throw and counts discards.
final class _ThrowingCommitSource implements BatchSignalNotifiable<int> {
  _ThrowingCommitSource(this._committed);

  int _committed;
  int? _staged;
  bool _hasStaged = false;
  int _version = 0;
  bool throwOnCommit = false;
  int discardCalls = 0;
  final List<SignalListener> _listeners = <SignalListener>[];

  @override
  String? get debugLabel => 'throwingCommit';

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
    if (throwOnCommit) {
      throw StateError('commit failed');
    }
    if (!_hasStaged) return false;
    final next = _staged!;
    _staged = null;
    _hasStaged = false;
    if (next == _committed) return false;
    _committed = next;
    _version++;
    return _listeners.isNotEmpty;
  }

  @override
  void notifyBatchListeners() {
    for (final listener in List<SignalListener>.of(_listeners)) {
      listener();
    }
  }

  @override
  void discardStaged() {
    discardCalls++;
    _staged = null;
    _hasStaged = false;
  }
}

/// Plain external [Signal] without [BatchSignalNotifiable].
final class _PlainExternal implements Signal<int> {
  _PlainExternal(this._value);

  int _value;
  final List<SignalListener> _listeners = <SignalListener>[];

  @override
  int get value => _value;

  set value(int next) {
    _value = next;
    for (final listener in List<SignalListener>.of(_listeners)) {
      listener();
    }
  }

  @override
  void addListener(SignalListener listener) => _listeners.add(listener);

  @override
  void removeListener(SignalListener listener) => _listeners.remove(listener);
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

      final shape = SignalShapeGraph.of(tip);
      expect(shape.nodeCount, 10001);
      expect(shape.depth, 10000);
      expect(shape.hasDiamond, isFalse);
      sw.stop();

      print('regression.chain_10000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
      root.dispose();
    });
  });

  group('V-T-RT-SG-005 shape labels', () {
    test('a constant without debugLabel labels its type, not its value', () {
      final secret = Signals.constant(_Secret());
      final shape = SignalShapeGraph.of(secret);
      expect(shape.root.label, 'constant<_Secret>');

      final labelled = Signals.constant(_Secret(), debugLabel: 'secret');
      expect(SignalShapeGraph.of(labelled).root.label, 'secret');
    });

    test('an unlabelled readOnly view labels the type of its signal', () {
      final s = MutableSignal<int>(1);
      final shape = SignalShapeGraph.of(s.readOnly.map((int x) => x + 1));
      expect(shape.root.inputs.single.label, 'MutableSignal<int>.readOnly');

      final labelled = MutableSignal<int>(1, debugLabel: 'counter');
      final labelledShape = SignalShapeGraph.of(labelled.readOnly);
      expect(labelledShape.root.label, 'counter');
      s.dispose();
      labelled.dispose();
    });

    test('a bridge labels its debugLabel or its type', () {
      final observable = _CountingObservable(1);
      final identity = UniqueIdentityKey('ext');
      final labelled = _Bridge<int>(observable, identity, debugLabel: 'ext');
      expect(SignalShapeGraph.of(labelled).root.label, 'ext');
      final unlabelled = _Bridge<int>(observable, identity);
      expect(SignalShapeGraph.of(unlabelled).root.label, '_Bridge<int>');
    });
  });

  group('V-T-RT-SG-004 bridge identity', () {
    test('covariant bridges of one source share one rank-0 node', () {
      final observable = _CountingObservable(1);
      final identity = UniqueIdentityKey('shared');
      final asObj = _Bridge<Object?>(observable, identity);
      final asInt = _Bridge<int>(observable, identity);

      final left = asObj.map((Object? x) => x! as int);
      final right = asInt.map((int x) => x * 10);
      final diamond = (left, right).zip.mapN((int a, int b) => a + b);

      final shape = SignalShapeGraph.of(diamond);
      expect(shape.hasDiamond, isTrue);
      expect(shape.sources, hasLength(1));
      expect(identical(shape.sources.single, asObj), isTrue);
      // The source, two maps, and the fused zip.mapN combine2.
      expect(shape.nodeCount, 4);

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
      final a = _Bridge<int>(observable, UniqueIdentityKey('a'));
      final b = _Bridge<int>(observable, UniqueIdentityKey('b'));
      final sum = (a, b).zip.mapN((int x, int y) => x + y);
      final shape = SignalShapeGraph.of(sum);
      expect(shape.hasDiamond, isFalse);
      expect(shape.sources, hasLength(2));
    });
  });

  group('fast-path optimization regressions', () {
    test('detached global-version shortcut hits on repeated reads and '
        'invalidates on MutableSignal, readOnly, and re-entrant writes', () {
      final a = MutableSignal<int>(1);
      final b = MutableSignal<int>(10);
      var evals = 0;
      final derived = a.readOnly.map((int x) {
        evals++;
        return x + b.value;
      });

      expect(derived.value, 11);
      expect(evals, 1);

      // Repeated detached reads hit global-version O(1) cache.
      expect(derived.value, 11);
      expect(derived.value, 11);
      expect(evals, 1);

      // Unobserved write via MutableSignal invalidates global version.
      a.value = 2;
      expect(derived.value, 12);
      expect(evals, 2);

      // Repeated read after re-validation hits cache again.
      expect(derived.value, 12);
      expect(evals, 2);

      // Re-entrant MutableSignal mutation inside a detached transform bumps
      // global version after startGlobalVersion was captured, so the next
      // detached read must NOT hit stale validatedGlobalVersion.
      final trigger = MutableSignal<int>(0);
      final target = MutableSignal<int>(100);
      var targetReads = 0;
      final reentrant = trigger.map((int x) {
        if (x == 1) {
          target.value = 200;
        }
        targetReads++;
        return x + target.value;
      });
      final downstreamOfTarget = target.map((int v) => v * 2);

      expect(reentrant.value, 100);
      expect(downstreamOfTarget.value, 200);
      expect(targetReads, 1);

      trigger.value = 1;
      expect(reentrant.value, 201);
      expect(downstreamOfTarget.value, 400);

      a.dispose();
      b.dispose();
      trigger.dispose();
      target.dispose();
    });

    test('attach then detach inside a reverting SignalBatch.run does not '
        'cache staged value via validatedGlobalVersion', () {
      final source = MutableSignal<int>(1);
      final derived = source.map((int x) => x * 10);
      expect(derived.value, 10);

      void noop() {}
      SignalBatch.run(() {
        source.value = 2;
        derived.addListener(noop);
        derived.removeListener(noop);
        source.value = 1;
      });

      expect(derived.value, 10);
      source.dispose();
    });

    test('throwing custom equals during detached read does not stamp '
        'validatedGlobalVersion', () {
      final source = MutableSignal<int>(1);
      var throwInEquals = false;
      var evals = 0;
      final derived = source.map<int>(
        (int x) {
          evals++;
          return x * 2;
        },
        equals: (int prev, int next) {
          if (throwInEquals) {
            throw StateError('equals failed');
          }
          return prev == next;
        },
      );

      expect(derived.value, 2);
      expect(evals, 1);

      source.value = 2;
      throwInEquals = true;
      expect(() => derived.value, throwsStateError);
      expect(evals, 2);

      // Next read must retry rather than hitting validatedGlobalVersion cache.
      throwInEquals = false;
      expect(derived.value, 4);
      expect(evals, 3);
      expect(derived.value, 4);
      expect(evals, 3);

      source.dispose();
    });

    test('custom BatchSignalNotifiable and plain external Signal bypass '
        'global-version shortcutting when detached', () {
      final log = <String>[];
      final custom = _LoggingSource('custom', 1, log);
      final ext = _PlainExternal(10);
      var customEvals = 0;
      var extEvals = 0;

      final dCustom = custom.map((int x) {
        customEvals++;
        return x + 1;
      });
      final dExt = ext.map((int x) {
        extEvals++;
        return x + 1;
      });

      expect(dCustom.value, 2);
      expect(dExt.value, 11);
      expect(customEvals, 1);
      expect(extEvals, 1);

      // Writing directly to custom/external does not bump MutableSignal global
      // version, yet detached reads still pick up updates.
      custom.write(5);
      ext.value = 20;
      expect(dCustom.value, 6);
      expect(dExt.value, 21);
      expect(customEvals, 2);
      expect(extEvals, 2);

      // Cached when unchanged.
      expect(dCustom.value, 6);
      expect(dExt.value, 21);
      expect(customEvals, 2);
      expect(extEvals, 2);
    });

    test('single-source scheduler fast path recovers on commitBatch throw, '
        'dispose in batch, and async rejection', () async {
      // 1. commitBatch throws on sole pending source -> discardStaged called.
      final throwingSource = _ThrowingCommitSource(1);
      throwingSource.throwOnCommit = true;
      expect(() => throwingSource.write(2), throwsStateError);
      expect(throwingSource.discardCalls, 1);
      expect(throwingSource.hasStaged, isFalse);

      // Scheduler remains healthy after recovery.
      throwingSource.throwOnCommit = false;
      throwingSource.write(3);
      expect(throwingSource.value, 3);

      // 2. Disposing sole pending source inside SignalBatch.run clears it.
      final disposable = MutableSignal<int>(10);
      SignalBatch.run(() {
        disposable.value = 20;
        disposable.dispose();
      });
      expect(disposable.value, 10);
      expect(disposable.isDisposed, isTrue);

      // 3. Async callback rejection discards sole staged source.
      final s = MutableSignal<int>(1);
      expect(
        () => SignalBatch.run(() async {
          s.value = 99;
        }),
        throwsArgumentError,
      );
      expect(s.value, 1);

      // Subsequent normal write succeeds cleanly.
      s.value = 5;
      expect(s.value, 5);
      s.dispose();
    });

    test('multi-listener cached snapshot handles remove, dispose, and add '
        'during notification', () {
      // Remove sibling listener during notification skips it; add during
      // notification fires only on next wave.
      final source = MutableSignal<int>(0);
      final log = <String>[];
      late final void Function() l2;
      late final void Function() l3;
      l3 = () => log.add('l3:${source.value}');
      l2 = () => log.add('l2:${source.value}');
      void l1() {
        log.add('l1:${source.value}');
        if (source.value == 1) {
          source.removeListener(l2);
          source.addListener(l3);
        }
      }

      source.addListener(l1);
      source.addListener(l2);

      source.value = 1;
      expect(log, <String>['l1:1']);

      log.clear();
      source.value = 2;
      expect(log, <String>['l1:2', 'l3:2']);

      // Repeated notification with unchanged listener set reuses cached
      // snapshot cleanly.
      log.clear();
      source.value = 3;
      expect(log, <String>['l1:3', 'l3:3']);

      // dispose() during notification stops remaining listeners immediately.
      final dSource = MutableSignal<int>(0);
      final dLog = <String>[];
      void d1() {
        dLog.add('d1:${dSource.value}');
        dSource.dispose();
      }

      void d2() => dLog.add('d2:${dSource.value}');
      dSource.addListener(d1);
      dSource.addListener(d2);

      dSource.value = 1;
      expect(dLog, <String>['d1:1']);

      source.dispose();
    });
  });

  group('runtime fusion regressions', () {
    test('.zip.mapN fuses arities 2..8, falls back on non-zip tuples, and '
        'keeps reusable zip signal independent', () {
      final s = [for (var i = 0; i < 8; i++) MutableSignal<int>(i + 1)];

      final f2 = (s[0], s[1]).zip.mapN((a, b) => a + b);
      final f3 = (s[0], s[1], s[2]).zip.mapN((a, b, c) => a + b + c);
      final f4 = (
        s[0],
        s[1],
        s[2],
        s[3],
      ).zip.mapN((a, b, c, d) => a + b + c + d);
      final f5 = (
        s[0],
        s[1],
        s[2],
        s[3],
        s[4],
      ).zip.mapN((a, b, c, d, e) => a + b + c + d + e);
      final f6 = (
        s[0],
        s[1],
        s[2],
        s[3],
        s[4],
        s[5],
      ).zip.mapN((a, b, c, d, e, f) => a + b + c + d + e + f);
      final f7 = (
        s[0],
        s[1],
        s[2],
        s[3],
        s[4],
        s[5],
        s[6],
      ).zip.mapN((a, b, c, d, e, f, g) => a + b + c + d + e + f + g);
      final f8 = (
        s[0],
        s[1],
        s[2],
        s[3],
        s[4],
        s[5],
        s[6],
        s[7],
      ).zip.mapN((a, b, c, d, e, f, g, h) => a + b + c + d + e + f + g + h);

      final fused = [f2, f3, f4, f5, f6, f7, f8];
      for (var i = 0; i < fused.length; i++) {
        final arity = i + 2;
        final shape = SignalShapeGraph.of(fused[i]);
        expect(shape.depth, 1);
        expect(shape.nodeCount, arity + 1);
      }
      expect(f2.value, 3);
      expect(f8.value, 36);

      // Non-zip tuple falls back to MapSignal (depth 2).
      final nonZip = s[0].map((int x) => (x, x * 2));
      final nonZipMapped = nonZip.mapN((int a, int b) => a + b);
      expect(SignalShapeGraph.of(nonZipMapped).depth, 2);
      expect(nonZipMapped.value, 3);

      // Reusing `pair = (a, b).zip` directly and via `pair.mapN` stays valid.
      final pair = (s[0], s[1]).zip;
      final sum = pair.mapN((int a, int b) => a + b);
      expect(pair.value, (1, 2));
      expect(sum.value, 3);
      s[0].value = 10;
      expect(pair.value, (10, 2));
      expect(sum.value, 12);

      for (final m in s) {
        m.dispose();
      }
    });

    test('unexposed .map/.distinct chain stops at intermediate equality '
        'barriers', () {
      final source = MutableSignal<int>(1);
      var tailEvals = 0;
      var notifications = 0;

      final parity = source
          .map((int x) => x * 2)
          .map<int>(
            (int x) => x ~/ 4,
            equals: (int a, int b) => a.isEven == b.isEven,
          )
          .distinct()
          .map((int x) {
            tailEvals++;
            return x + 100;
          });

      void onTail() => notifications++;
      parity.addListener(onTail);
      expect(parity.value, 100);
      expect(tailEvals, 1);

      // 1 -> 2: (2*2)~/4 = 1 (odd), whereas (1*2)~/4 = 0 (even) -> notifies.
      source.value = 2;
      expect(parity.value, 101);
      expect(tailEvals, 2);
      expect(notifications, 1);

      // 2 -> 3: (3*2)~/4 = 1 (same as 1) -> stops at equality barrier.
      source.value = 3;
      expect(parity.value, 101);
      expect(tailEvals, 2);
      expect(notifications, 1);

      // 3 -> 7: (7*2)~/4 = 3 (both odd -> parity equals returns true) -> stops.
      source.value = 7;
      expect(parity.value, 101);
      expect(tailEvals, 2);
      expect(notifications, 1);

      parity.removeListener(onTail);
      expect(source.hasListeners, isFalse);
      source.dispose();
    });

    test('mid-chain attach or branch splits compression without duplicate '
        'evals', () {
      final source = MutableSignal<int>(1);
      var m1Evals = 0;
      var m2Evals = 0;
      var m3Evals = 0;

      final m1 = source.map((int x) {
        m1Evals++;
        return x + 1;
      });
      final m2 = m1.map((int x) {
        m2Evals++;
        return x * 2;
      });
      final m3 = m2.map((int x) {
        m3Evals++;
        return x + 10;
      });

      var m3Notifies = 0;
      void onM3() => m3Notifies++;
      m3.addListener(onM3);

      // Single-consumer chain fast path.
      m1Evals = m2Evals = m3Evals = 0;
      source.value = 2;
      expect((m1Evals, m2Evals, m3Evals), (1, 1, 1));
      expect(m3Notifies, 1);
      expect(m3.value, 16);

      // Adding an external listener to m1 splits compression cleanly.
      var m1Notifies = 0;
      void onM1() => m1Notifies++;
      m1.addListener(onM1);
      m1Evals = m2Evals = m3Evals = 0;
      source.value = 3;
      expect((m1Evals, m2Evals, m3Evals), (1, 1, 1));
      expect((m1Notifies, m3Notifies), (1, 2));

      // Removing external listener on m1 leaves chain single-consumer again?
      // Even better: adding a second derived branch on m2 splits m2 -> m3,
      // and removing both cleans up upstream listeners completely.
      final branch = m2.map((int x) => x - 1);
      var branchNotifies = 0;
      void onBranch() => branchNotifies++;
      branch.addListener(onBranch);

      m1Evals = m2Evals = m3Evals = 0;
      source.value = 4;
      expect((m1Evals, m2Evals, m3Evals), (1, 1, 1));
      expect((m1Notifies, m3Notifies, branchNotifies), (2, 3, 1));
      expect(branch.value, 9);
      expect(m3.value, 20);

      m1.removeListener(onM1);
      branch.removeListener(onBranch);
      m3.removeListener(onM3);
      expect(source.hasListeners, isFalse);
      source.dispose();
    });

    test('chained propagation yields to lower-rank nodes in dirtyHeap', () {
      final source = MutableSignal<int>(1);
      final order = <String>[];

      final x = source.map((int v) {
        order.add('x_r1');
        return v + 1;
      });
      final y = x.map((int v) {
        order.add('y_r2');
        return v + 1;
      });
      final z = y.map((int v) {
        order.add('z_r3');
        return v + 1;
      });

      final s1 = source.map((int v) {
        order.add('s1_r1');
        return v * 2;
      });
      final w = s1.map((int v) {
        order.add('w_r2');
        return v * 2;
      });

      void noop() {}
      z.addListener(noop);
      w.addListener(noop);

      order.clear();
      source.value = 2;

      // Every rank-1 node precedes rank-2, and rank-2 precedes rank-3.
      final idxX = order.indexOf('x_r1');
      final idxS1 = order.indexOf('s1_r1');
      final idxY = order.indexOf('y_r2');
      final idxW = order.indexOf('w_r2');
      final idxZ = order.indexOf('z_r3');
      expect(idxX, lessThan(idxY));
      expect(idxS1, lessThan(idxW));
      expect(idxY, lessThan(idxZ));
      expect(idxW, lessThan(idxZ));

      z.removeListener(noop);
      w.removeListener(noop);
      source.dispose();
    });

    test('re-entrant listener mutation and throw inside chained map '
        'recover cleanly', () {
      final source = MutableSignal<int>(2);
      late final Signal<int> mid;
      late final Signal<int> tail;
      var removeDuringMid = false;
      var throwAtZero = false;
      var tailNotifies = 0;

      void onTail() => tailNotifies++;

      mid = source.map((int x) {
        if (removeDuringMid) {
          tail.removeListener(onTail);
        }
        return x * 10;
      });
      tail = mid.map((int x) {
        if (throwAtZero && x == 0) {
          throw ArgumentError('zero');
        }
        return x + 1;
      });

      tail.addListener(onTail);
      expect(tail.value, 21);

      // Transform exception inside chained node preserves prior cache and
      // recovers on next write.
      throwAtZero = true;
      expect(() => source.value = 0, throwsArgumentError);
      expect(tail.value, 21);
      expect(tailNotifies, 0);

      throwAtZero = false;
      source.value = 3;
      expect(tail.value, 31);
      expect(tailNotifies, 1);

      // Removing last listener on tail from inside mid stops propagation and
      // detaches upstream cleanly.
      removeDuringMid = true;
      source.value = 4;
      expect(tailNotifies, 1);
      expect(source.hasListeners, isFalse);

      source.dispose();
    });
  });

  group('Adversarial P0 scheduler, selective, and async batch regressions', () {
    test('C1: nested SignalBatch.run inside flush listener never pulls '
        'Wave-2 staged values and defers batch attaches to Wave 2', () {
      final trigger = MutableSignal<int>(1);
      final a = MutableSignal<int>(10);
      final a2 = MutableSignal<int>(10);
      final b = MutableSignal<int>(5);
      final lowRank = trigger.map((int x) => x * 2);
      final highRank = (lowRank, a).zip.mapN((int l, int av) => l + av);
      final lateAttached = (b, a2).zip.mapN((int bv, int av) => bv + av);

      final seenHigh = <int>[];
      final seenLate = <int>[];
      void onHigh() => seenHigh.add(highRank.value);
      void onLate() => seenLate.add(lateAttached.value);
      highRank.addListener(onHigh);

      void onLow() {
        if (lowRank.value == 4) {
          SignalBatch.run(() {
            a.value = 999;
            // Inside nested batch while flushing: attached reads keep the
            // Wave-1 / committed snapshot instead of pulling Wave-2 staged 999.
            expect(highRank.value, 12);
            a2.value = 20;
            lateAttached.addListener(onLate);
            a.value = 10;
          });
        }
      }

      lowRank.addListener(onLow);
      trigger.value = 2;

      expect(highRank.value, 14);
      expect(seenHigh, <int>[14]);
      expect(lateAttached.value, 25);
      // Enqueued to Wave 2 (not Wave 1), so no 25 -> 15 -> 25 oscillation.
      expect(seenLate, isEmpty);

      lowRank.removeListener(onLow);
      highRank.removeListener(onHigh);
      lateAttached.removeListener(onLate);
      trigger.dispose();
      a.dispose();
      a2.dispose();
      b.dispose();
    });

    test('H1: Phase-2 re-entrant write to plain external Signal keeps '
        'downstream synced and settled rank-1 at most once per wave', () {
      // Case A: Re-entrant write + downstream read in Phase-2 listener.
      final extA = _FlakyExternal(1)..failNextAdd = false;
      final a = extA.map((int x) => x * 10);
      final b = a.map((int x) => x + 1);
      final bSeen = <int>[];
      var once = true;
      void onA() {
        final _ = b.value;
        if (once) {
          once = false;
          extA.value = 3;
        }
      }

      void onB() {
        final _ = a.value;
        bSeen.add(b.value);
      }

      a.addListener(onA);
      b.addListener(onB);
      extA.value = 2;
      expect(a.value, 30);
      expect(b.value, 31);
      expect(bSeen.last, 31);
      a.removeListener(onA);
      b.removeListener(onB);

      // Case B: Mid-flush pull after Phase-2 external write does not evaluate
      // already-settled rank-1 twice in Wave 1.
      final src = MutableSignal<int>(1);
      final extB = _FlakyExternal(10)..failNextAdd = false;
      var d1Evals = 0;
      final d1 = (src, extB).zip.mapN((int x, int e) {
        d1Evals++;
        return x + e;
      });
      final dOther = src.map((int x) => x * 2);
      // Attach dOther first so LIFO rank-1 bucket pops d1 before dOther.
      final d2 = (dOther, d1).zip.mapN((int x, int y) => x + y);

      int? evalsDuringWave1Pull;
      void onD2() {}
      void onDOther() {
        if (dOther.value == 4) {
          extB.value = 20;
          final _ = d2.value;
          evalsDuringWave1Pull = d1Evals;
        }
      }

      d2.addListener(onD2);
      dOther.addListener(onDOther);
      d1Evals = 0;
      src.value = 2;
      expect(evalsDuringWave1Pull, 1);
      expect(d1Evals, 2); // 1 for Wave 1 (src=2), 1 for Wave 2 (extB=20).
      expect(d2.value, 26);

      dOther.removeListener(onDOther);
      d2.removeListener(onD2);
      src.dispose();
    });

    test('O1: Phase-2 flush defers branch-only subgraphs so guarded '
        'selectives never evaluate switched-off branches', () {
      // 1-hop and 2-hop guarded choose.
      final opt = MutableSignal<String?>('abc');
      var branchEvals = 0;
      final len1 = opt.map((String? v) {
        branchEvals++;
        return v!.length;
      });
      final len2 = len1.map((int n) => n * 10);
      final chosen = opt
          .map((String? v) => v != null)
          .choose(onTrue: len2, onFalse: Signals.constant(-1));

      final seen = <int>[];
      void onChosen() => seen.add(chosen.value);
      chosen.addListener(onChosen);
      expect(chosen.value, 30);
      expect(branchEvals, 1);

      // Update while remaining on active branch -> deferred branch still pulls.
      opt.value = 'abcd';
      expect(chosen.value, 40);
      expect(branchEvals, 2);
      expect(seen, <int>[40]);

      // Switch off guarded branch -> must not throw on null.
      opt.value = null;
      expect(chosen.value, -1);
      expect(branchEvals, 2);
      expect(seen, <int>[40, -1]);

      // Nested selective: outer switches off inner whose inner branch guards.
      final gate = MutableSignal<bool>(true);
      final nestedInner = opt
          .map((String? v) => v != null)
          .choose(
            onTrue: opt.map((String? v) => v!.length),
            onFalse: Signals.constant(0),
          );
      final outer = gate.choose(
        onTrue: nestedInner,
        onFalse: Signals.constant(-99),
      );
      void noop() {}
      outer.addListener(noop);

      SignalBatch.run(() {
        gate.value = true;
        opt.value = 'hi';
      });
      expect(outer.value, 2);
      SignalBatch.run(() {
        gate.value = false;
        opt.value = null;
      });
      expect(outer.value, -99);

      // Guarded orElse over nullable shared source.
      final fallback = opt.map((String? v) => v ?? 'fallback');
      final nonNullStr = opt.orElse(
        opt.map(
          (String? v) =>
              throw StateError('must not evaluate when non-null: $v'),
        ),
      );
      final safeOrElse = opt.orElse(fallback);
      safeOrElse.addListener(noop);
      opt.value = null;
      expect(safeOrElse.value, 'fallback');
      expect(() => nonNullStr.hashCode, returnsNormally);

      chosen.removeListener(onChosen);
      outer.removeListener(noop);
      safeOrElse.removeListener(noop);
      opt.dispose();
      gate.dispose();
    });

    test('O3: attach and detach inside SignalBatch.run updates external '
        'snapshots cleanly for plain external sources and selectives', () {
      final ext = _FlakyExternal(1)..failNextAdd = false;
      final derived = ext.map((int x) => x * 10);
      void noop() {}

      expect(derived.value, 10);
      SignalBatch.run(() {
        ext.value = 2;
        derived.addListener(noop);
        derived.removeListener(noop);
      });
      ext.value = 1;
      expect(derived.value, 10);

      // Same check on a Selective over external selector and external branch.
      final extSel = _FlakyExternal(1)..failNextAdd = false;
      final extBranch = _FlakyExternal(1)..failNextAdd = false;
      final selDerived = extSel
          .map((int s) => s > 0)
          .choose(
            onTrue: extBranch.map((int b) => b * 10),
            onFalse: Signals.constant(-1),
          );
      expect(selDerived.value, 10);
      SignalBatch.run(() {
        extSel.value = 1;
        extBranch.value = 2;
        selDerived.addListener(noop);
        selDerived.removeListener(noop);
      });
      extBranch.value = 1;
      expect(selDerived.value, 10);
    });

    test('N1: nested async SignalBatch.run inside synchronous batch discards '
        'staged writes (both unhandled and caught)', () {
      final s = MutableSignal<int>(1);
      var notifications = 0;
      void onS() => notifications++;
      s.addListener(onS);

      expect(
        () => SignalBatch.run(() {
          return SignalBatch.run(() async {
            s.value = 2;
          });
        }),
        throwsArgumentError,
      );
      expect(s.value, 1);
      expect(notifications, 0);

      // Caught inside outer synchronous batch.
      SignalBatch.run(() {
        try {
          SignalBatch.run(() async {
            s.value = 3;
          });
        } on ArgumentError {
          // Outer batch should also discard the async-tainted pending writes.
        }
      });
      expect(s.value, 1);
      expect(notifications, 0);

      s.removeListener(onS);
      s.dispose();
    });
  });

  group('Adversarial P1 runtime regressions', () {
    test('O2: listener and Phase-2 exceptions isolate sibling listeners and '
        'derived nodes while discarding uncommitted next-wave writes', () {
      final a = MutableSignal<int>(1);
      final b = MutableSignal<int>(1);
      final nextWave = MutableSignal<int>(0);
      final dBad = a.map((int x) {
        if (x == 3) throw StateError('dBad failed');
        return x;
      });
      final dGood = b.map((int x) => x * 10);

      var aSecondRan = false;
      var aThirdRan = false;
      var bRan = 0;
      var dGoodRan = 0;
      void onAFail() {
        nextWave.value = 99;
        throw const _ListenerError();
      }

      void onASecond() => aSecondRan = true;
      void onAThird() => aThirdRan = true;
      void onB() => bRan++;
      void onDBad() {}
      void onDGood() => dGoodRan++;

      a.addListener(onAFail);
      a.addListener(onASecond);
      a.addListener(onAThird);
      b.addListener(onB);
      dBad.addListener(onDBad);
      dGood.addListener(onDGood);

      expect(
        () => SignalBatch.run(() {
          a.value = 2;
          b.value = 2;
        }),
        throwsA(isA<_ListenerError>()),
      );
      expect(aSecondRan, isTrue);
      expect(aThirdRan, isTrue);
      expect(bRan, 1);
      expect(dGoodRan, 1);
      expect(dGood.value, 20);
      expect(nextWave.value, 0);

      // Phase-2 error isolates sibling derived evaluation.
      a.removeListener(onAFail);
      dGoodRan = 0;
      expect(
        () => SignalBatch.run(() {
          a.value = 3; // Triggers dBad throw during Phase 2.
          b.value = 3; // Sibling derived dGood must still evaluate.
        }),
        throwsStateError,
      );
      expect(dGood.value, 30);
      expect(dGoodRan, 1);

      a.removeListener(onASecond);
      a.removeListener(onAThird);
      b.removeListener(onB);
      dBad.removeListener(onDBad);
      dGood.removeListener(onDGood);
      a.dispose();
      b.dispose();
      nextWave.dispose();
    });

    test('N2: re-entrant write and caught throw inside detached reads do not '
        'poison epochs or batch memo', () {
      final s = MutableSignal<int>(1);
      final target = MutableSignal<int>(1);
      final inner = target.map((int x) => x * 100);
      final mutator = s.map((int x) {
        if (x == 2) {
          target.value = 2;
        }
        return x + inner.value;
      });
      // Non-batch re-entrant write invalidates _activeDetachedReadEpoch.
      s.value = 2;
      expect(mutator.value, 202);

      // Batched re-entrant write invalidates _batchReadMemo.
      target.value = 1;
      expect(inner.value, 100);
      final batchedResult = SignalBatch.run(() {
        target.value = 3;
        expect(inner.value, 300);
        s.value = 4;
        final viaBatch = s.map((int x) {
          if (x == 4) {
            target.value = 5;
          }
          return x + inner.value;
        });
        return viaBatch.value;
      });
      expect(batchedResult, 504);

      // Caught exception inside outer detached compute clears child epoch.
      final flakyIn = MutableSignal<bool>(false);
      final base = MutableSignal<int>(1);
      final child = CombiningSignal2<bool, int, int>(
        source1: flakyIn,
        source2: base,
        combiner: (bool fail, int b) {
          if (fail) throw StateError('transient');
          return b * 10;
        },
      );
      final resilient = base.map((int b) {
        try {
          return child.value;
        } on StateError {
          flakyIn.value = false;
          return child.value;
        }
      });
      expect(resilient.value, 10);
      SignalBatch.run(() {
        flakyIn.value = true;
        base.value = 2;
      });
      expect(resilient.value, 20);

      s.dispose();
      target.dispose();
      flakyIn.dispose();
      base.dispose();
    });

    test(
      'N3: async batch discard isolates throwing discardStaged per source',
      () {
        final bad = _ThrowingDiscardSignal(1);
        final good = _CountingDiscardSignal(10);

        expect(
          () => SignalBatch.run(() async {
            bad.value = 2;
            good.value = 20;
          }),
          throwsArgumentError,
        );
        expect(good.discardCount, 1);
        expect(good.value, 10);
        expect(bad.value, 1);

        bad.dispose();
        good.dispose();
      },
    );

    test('N4: re-entrant addListener during failing 0 -> 1 attach leaves no '
        'zombie attachment', () {
      final s = MutableSignal<int>(0);
      var extEvaluations = 0;
      late Signal<int> derived;
      var fail = true;
      var injectReentrant = true;
      var reentrantNotifications = 0;
      void onReentrant() => reentrantNotifications++;

      final trigger = s.map((int v) {
        extEvaluations++;
        if (v > 0 && injectReentrant) {
          injectReentrant = false;
          derived.addListener(onReentrant);
          if (fail) {
            throw StateError('attach boom');
          }
        }
        return v;
      });
      derived = trigger.map((int v) => v * 2);

      s.value = 1;
      void primary() {}
      expect(() => derived.addListener(primary), throwsStateError);

      // Next updates must observe 0 active listeners on derived or trigger.
      final before = extEvaluations;
      s.value = 2;
      expect(extEvaluations, before);
      expect(reentrantNotifications, 0);

      // When attach succeeds, re-entrant listener also registers cleanly.
      fail = false;
      injectReentrant = true;
      derived.addListener(primary);
      expect(derived.value, 4);
      s.value = 3;
      expect(reentrantNotifications, 1);

      derived.removeListener(primary);
      derived.removeListener(onReentrant);
      s.dispose();
    });

    test(
      'M1: dispose inside equals and mid-flush dispose preserve consistency',
      () {
        late final MutableSignal<int> doomed;
        doomed = MutableSignal<int>(
          1,
          equals: (int prev, int next) {
            doomed.dispose();
            return false;
          },
        );
        void noop() {}
        doomed.addListener(noop);
        doomed.value = 2;
        expect(doomed.isDisposed, isTrue);
        expect(doomed.value, 1);

        // Mid-flush Phase-1b dispose of s2 still updates derived child of s2.
        final s1 = MutableSignal<int>(1);
        final s2 = MutableSignal<int>(10);
        final derived = s2.map((int x) => x * 2);
        var derivedNotified = 0;
        void onS1() => s2.dispose();
        void onDerived() => derivedNotified++;
        s1.addListener(onS1);
        derived.addListener(onDerived);

        SignalBatch.run(() {
          s1.value = 2;
          s2.value = 20;
        });
        expect(s2.isDisposed, isTrue);
        expect(s2.value, 20);
        expect(derived.value, 40);
        expect(derivedNotified, 1);

        s1.removeListener(onS1);
        derived.removeListener(onDerived);
        s1.dispose();
      },
    );
  });

  group('Adversarial P2 runtime regressions', () {
    test('N7: duplicate listener removal respects exact remaining count', () {
      // [fn, fn]: removing 1 registration during dispatch skips second run.
      final s1 = MutableSignal<int>(0);
      var fn1Calls = 0;
      late final void Function() fn1;
      fn1 = () {
        fn1Calls++;
        if (fn1Calls == 1) {
          s1.removeListener(fn1);
        }
      };
      s1.addListener(fn1);
      s1.addListener(fn1);
      s1.value = 1;
      expect(fn1Calls, 1);
      s1.removeListener(fn1);
      s1.dispose();

      // [a, fn, fn]: removing 1 copy of fn skips its duplicate second call.
      final s2 = MutableSignal<int>(0);
      var fn2Calls = 0;
      void fn2() => fn2Calls++;
      void remFromA() => s2.removeListener(fn2);
      s2.addListener(remFromA);
      s2.addListener(fn2);
      s2.addListener(fn2);
      s2.value = 1;
      expect(fn2Calls, 1);
      s2.removeListener(remFromA);
      s2.removeListener(fn2);
      s2.dispose();

      // [fn, fn, fn]: removing 1 copy still invokes remaining 2 copies.
      final s3 = MutableSignal<int>(0);
      var fn3Calls = 0;
      late final void Function() fn3;
      fn3 = () {
        fn3Calls++;
        if (fn3Calls == 1) {
          s3.removeListener(fn3);
        }
      };
      s3.addListener(fn3);
      s3.addListener(fn3);
      s3.addListener(fn3);
      s3.value = 1;
      expect(fn3Calls, 2);
      s3.removeListener(fn3);
      s3.removeListener(fn3);
      s3.dispose();
    });
  });
}

final class _ThrowingDiscardSignal extends MutableSignal<int> {
  _ThrowingDiscardSignal(super.initialValue);

  @override
  void discardStaged() {
    super.discardStaged();
    throw StateError('discardStaged failed');
  }
}

final class _CountingDiscardSignal extends MutableSignal<int> {
  _CountingDiscardSignal(super.initialValue);
  int discardCount = 0;

  @override
  void discardStaged() {
    discardCount++;
    super.discardStaged();
  }
}
