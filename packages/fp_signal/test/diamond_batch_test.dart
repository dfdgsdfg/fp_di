import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _CustomEmitter<T> implements BatchSignalNotifiable<T> {
  _CustomEmitter(this._committed, {this.debugLabel});

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  int _version = 0;
  bool throwOnFlush = false;
  final List<SignalListener> _listeners = <SignalListener>[];

  @override
  final String? debugLabel;

  @override
  int get version => _version;

  @override
  T get value => _hasStaged ? _staged as T : _committed;

  @override
  void addListener(SignalListener listener) => _listeners.add(listener);

  @override
  void removeListener(SignalListener listener) => _listeners.remove(listener);

  void write(T next) {
    _staged = next;
    _hasStaged = true;
    SignalBatch.schedule(this);
  }

  @override
  bool commitBatch() {
    if (!_hasStaged) return false;
    final next = _staged as T;
    _staged = null;
    _hasStaged = false;
    if (throwOnFlush) {
      throw StateError('flush error');
    }
    if (identical(_committed, next)) return false;
    if (_listeners.isNotEmpty && _committed == next) return false;
    _committed = next;
    _version++;
    return _listeners.isNotEmpty;
  }

  @override
  void notifyBatchListeners() {
    for (final listener in List<SignalListener>.of(_listeners)) {
      if (_listeners.contains(listener)) {
        listener();
      }
    }
  }

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }

  void dispose() => _listeners.clear();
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
  group('V-T-RT-SG-004 diamond glitch-freedom and SignalBatch.run', () {
    test('diamond over MutableSignal and readOnly evaluates once', () {
      final root = MutableSignal<int>(1);
      final left = root.readOnly.map((int x) => x + 10);
      final right = root.map((int x) => x * 10);

      var combinerCalls = 0;
      final join = (left, right).zip.mapN((int l, int r) {
        combinerCalls++;
        return l + r;
      });

      final seen = <int>[];
      void onJoin() => seen.add(join.value);
      join.addListener(onJoin);

      expect(join.value, 21);
      expect(combinerCalls, 1);

      root.value = 2;
      expect(join.value, 32);
      expect(combinerCalls, 2);
      expect(seen, <int>[32]);

      join.removeListener(onJoin);
      root.dispose();
    });

    test('diamond over plain external Signal evaluates once', () {
      final ext = _PlainExternalSignal<int>(1);
      final left = ext.map((int x) => x + 1);
      final right = ext.map((int x) => x * 3);
      var combineCount = 0;
      final join = CombiningSignal2<int, int, int>(
        source1: left,
        source2: right,
        combiner: (int a, int b) {
          combineCount++;
          return a + b;
        },
      );

      final seen = <int>[];
      void onJoin() => seen.add(join.value);
      join.addListener(onJoin);
      expect(combineCount, 1);
      expect(join.value, 5);

      ext.value = 4;
      expect(combineCount, 2);
      expect(seen, <int>[17]);

      join.removeListener(onJoin);
      ext.dispose();
    });

    test('SignalBatch.run read-your-own-writes, coalescing, and nesting', () {
      final a = MutableSignal<int>(1);
      final custom = _CustomEmitter<int>(10);
      final ext = _PlainExternalSignal<int>(100);
      var evals = 0;
      final sum = CombiningSignal3<int, int, int, int>(
        source1: a,
        source2: custom,
        source3: ext,
        combiner: (int x, int y, int z) {
          evals++;
          return x + y + z;
        },
      );

      final events = <int>[];
      void onSum() => events.add(sum.value);
      sum.addListener(onSum);
      expect(sum.value, 111);
      expect(evals, 1);
      expect(SignalBatch.isBatching, isFalse);

      SignalBatch.run(() {
        expect(SignalBatch.isBatching, isTrue);
        a.value = 2;
        expect(a.value, 2);
        a.value = a.value + 3; // 5 via read-your-own-writes
        expect(a.value, 5);

        SignalBatch.run(() {
          custom.write(20);
          expect(custom.value, 20);
          ext.value = 200;
          // Attached derived node does not recompute mid-batch.
          expect(evals, 1);
          expect(sum.value, 111);
        });

        // Inner batch exit does not flush outer batch yet.
        expect(evals, 1);
        expect(events, isEmpty);
      });

      expect(SignalBatch.isBatching, isFalse);
      expect(evals, 2);
      expect(events, <int>[225]);

      // A -> B -> A coalescing yields 0 notifications and 0 version bumps.
      final versionBefore = a.version;
      SignalBatch.run(() {
        a.value = 999;
        expect(a.value, 999);
        a.value = 5;
        expect(a.value, 5);
      });
      expect(a.version, versionBefore);
      expect(evals, 2);
      expect(events, <int>[225]);

      sum.removeListener(onSum);
      a.dispose();
      custom.dispose();
      ext.dispose();
    });

    test('SignalBatch.run flushes pending updates when callback throws', () {
      final a = MutableSignal<int>(1);
      final b = MutableSignal<int>(2);
      final sum = (a, b).zip.mapN((int x, int y) => x + y);
      final log = <int>[];
      void onSum() => log.add(sum.value);
      sum.addListener(onSum);

      expect(
        () => SignalBatch.run(() {
          a.value = 10;
          b.value = 20;
          throw StateError('callback error');
        }),
        throwsStateError,
      );

      expect(SignalBatch.isBatching, isFalse);
      expect(sum.value, 30);
      expect(log, <int>[30]);

      sum.removeListener(onSum);
      a.dispose();
      b.dispose();
    });

    test(
      'mid-flush read pulls on demand and avoids duplicate Phase-2 eval',
      () {
        final a = MutableSignal<int>(1);
        final b = a.map((int x) => x * 2);
        var cEvals = 0;
        final c = b.map((int y) {
          cEvals++;
          return y + 1;
        });

        int? readDuringRank0Listener;
        void onA() {
          readDuringRank0Listener = c.value;
        }

        // Attach listener on A BEFORE C attaches, so onA fires before B/C's
        // parent listeners in Phase 1.
        a.addListener(onA);
        final cEvents = <int>[];
        void onC() => cEvents.add(c.value);
        c.addListener(onC);
        expect(cEvals, 1);

        a.value = 5;
        expect(readDuringRank0Listener, 11);
        expect(cEvals, 2);
        expect(cEvents, <int>[11]);

        a.removeListener(onA);
        c.removeListener(onC);
        a.dispose();
      },
    );

    test('re-entrant writes queue to next wave and detached node skips', () {
      final a = MutableSignal<int>(1);
      final mirror = MutableSignal<int>(0);
      final b = a.map((int x) => x * 10);
      final c = a.map((int x) => x * 100);

      var cEvals = 0;
      final cWatched = c.map((int x) {
        cEvals++;
        return x + 1;
      });

      void onCWatched() {}
      void onB() {
        // Re-entrant write queues to next wave.
        if (b.value == 20) {
          mirror.value = 20;
        }
        // Detach cWatched before its rank runs in Phase 2.
        cWatched.removeListener(onCWatched);
      }

      b.addListener(onB);
      cWatched.addListener(onCWatched);
      expect(cEvals, 1);

      a.value = 2;
      expect(mirror.value, 20);
      // cWatched detached mid-flush before its rank executed.
      expect(cEvals, 1);

      b.removeListener(onB);
      a.dispose();
      mirror.dispose();
    });

    test('exceptions during flush reset scheduler state cleanly', () {
      final custom = _CustomEmitter<int>(1);
      custom.throwOnFlush = true;
      expect(() => custom.write(2), throwsStateError);

      custom.throwOnFlush = false;
      custom.write(3);
      expect(custom.value, 3);

      // Exception in listener during Phase 2.
      final src = MutableSignal<int>(1);
      final derived = src.map((int x) => x + 1);
      var shouldThrow = true;
      void badListener() {
        if (shouldThrow) throw StateError('listener boom');
      }

      derived.addListener(badListener);
      expect(() => src.value = 2, throwsStateError);
      expect(SignalBatch.isBatching, isFalse);

      shouldThrow = false;
      src.value = 10;
      expect(derived.value, 11);

      derived.removeListener(badListener);
      custom.dispose();
      src.dispose();
    });

    test('fuzz diamond DAGs remain glitch-free across mixed sources', () {
      forAll(
        Gen.combine3(
          Gen.integer(min: 1, max: 10),
          Gen.integer(min: 1, max: 10),
          Gen.list(
            Gen.combine4(
              Gen.boolean(),
              Gen.integer(min: 0, max: 3),
              Gen.integer(min: -20, max: 20),
              Gen.integer(min: -20, max: 20),
            ),
          ),
        ),
        ((int, int, List<(bool, int, int, int)>) input) {
          final (initA, initB, steps) = input;
          final a = MutableSignal<int>(initA);
          final b = _CustomEmitter<int>(initB);
          final ext = _PlainExternalSignal<int>(initA + initB);

          var joinEvals = 0;
          final left = a.readOnly.map((int x) => x * 2);
          final mid = (a, b).zip.mapN((int x, int y) => x + y);
          final right = (b, ext).zip.mapN((int y, int z) => y - z);
          final join = CombiningSignal3<int, int, int, int>(
            source1: left,
            source2: mid,
            source3: right,
            combiner: (int l, int m, int r) {
              joinEvals++;
              return l + m + r;
            },
          );

          int expectedJoin() =>
              (a.value * 2) + (a.value + b.value) + (b.value - ext.value);

          final observed = <int>[];
          void onJoin() => observed.add(join.value);
          join.addListener(onJoin);

          for (final (useBatch, target, v1, v2) in steps) {
            final evalsBefore = joinEvals;
            final obsBefore = observed.length;
            if (useBatch) {
              SignalBatch.run(() {
                a.value = v1;
                b.write(v2);
                if (target.isEven) {
                  ext.value = v1 + v2;
                }
              });
            } else {
              switch (target) {
                case 0:
                  a.value = v1;
                case 1:
                  b.write(v2);
                default:
                  ext.value = v1;
              }
            }
            expect(join.value, expectedJoin());
            expect(joinEvals - evalsBefore, lessThanOrEqualTo(1));
            expect(observed.length - obsBefore, lessThanOrEqualTo(1));
            if (observed.length > obsBefore) {
              expect(observed.last, expectedJoin());
            }
          }

          join.removeListener(onJoin);
          a.dispose();
          b.dispose();
          ext.dispose();
        },
      );
    });

    test(
      'TLC regression: Phase-1b listener pulls derived DAG without torn batch',
      () {
        final s1 = MutableSignal<int>(0);
        final s2 = MutableSignal<int>(0);
        final left = s1.map((int x) => x + 1);
        final right = (s1, s2).zip.mapN((int a, int b) => a + b);

        var zEvals = 0;
        final z = (left, right).zip.mapN((int l, int r) {
          zEvals++;
          return l + r;
        });

        // Register rank-0 listener on s2 BEFORE z attaches so s2's Phase-1b
        // listener fires before left/right/z Phase-2 notifications.
        int? observedDuringPhase1b;
        void onS2() {
          observedDuringPhase1b = z.value;
        }

        s2.addListener(onS2);
        final zEvents = <int>[];
        void onZ() => zEvents.add(z.value);
        z.addListener(onZ);
        expect(z.value, 1);
        expect(zEvals, 1);

        SignalBatch.run(() {
          s1.value = 1;
          s2.value = 1;
        });

        // (1 + 1) + (1 + 1) = 4, never torn 2 or 3.
        expect(observedDuringPhase1b, 4);
        expect(z.value, 4);
        expect(zEvals, 2);
        expect(zEvents, <int>[4]);

        s2.removeListener(onS2);
        z.removeListener(onZ);
        s1.dispose();
        s2.dispose();
      },
    );

    test('TLC regression: mid-batch attach and detached read with A->B->A '
        'coalesce', () {
      final s1 = MutableSignal<int>(0);
      final attachedLater = s1.map((int x) => x + 1);
      final detachedNode = s1.map((int x) => x * 10);

      // Pre-populate detachedNode at committed 0 -> 0.
      expect(detachedNode.value, 0);

      final attachedEvents = <int>[];
      void onAttached() => attachedEvents.add(attachedLater.value);

      int? midBatchDetachedRead;
      SignalBatch.run(() {
        s1.value = 1;
        midBatchDetachedRead = detachedNode.value;
        attachedLater.addListener(onAttached);
        expect(attachedLater.value, 2);
        s1.value = 0;
      });

      expect(midBatchDetachedRead, 10);
      expect(detachedNode.value, 0);
      expect(attachedLater.value, 1);
      expect(attachedEvents, <int>[1]);

      attachedLater.removeListener(onAttached);
      s1.dispose();
    });

    test(
      'nested SignalBatch.run inside Phase-2 listener merges into next wave',
      () {
        final a = MutableSignal<int>(1);
        final b = MutableSignal<int>(10);
        final c = MutableSignal<int>(100);
        final a1 = a.map((int x) => x * 2);
        final bc = (b, c).zip.mapN((int x, int y) => x + y);

        final bcLog = <int>[];
        void onBc() => bcLog.add(bc.value);
        void onA1() {
          if (a1.value == 4) {
            SignalBatch.run(() {
              b.value = 20;
              c.value = 200;
              // Still holds writes inside inner batch.
              expect(bc.value, 110);
            });
            // Still holds writes until outer wave completes current rank walk.
            expect(bc.value, 110);
          }
        }

        a1.addListener(onA1);
        bc.addListener(onBc);

        a.value = 2;
        expect(bc.value, 220);
        expect(bcLog, <int>[220]);

        a1.removeListener(onA1);
        bc.removeListener(onBc);
        a.dispose();
        b.dispose();
        c.dispose();
      },
    );

    test('exceeding 100 re-entrant waves throws StateError and resets', () {
      final a = MutableSignal<int>(0);
      final derived = a.map((int x) => x);
      var loopEnabled = true;
      void onDerived() {
        if (loopEnabled && a.value < 200) {
          a.value = a.value + 1;
        }
      }

      derived.addListener(onDerived);
      expect(() => a.value = 1, throwsStateError);
      expect(SignalBatch.isBatching, isFalse);

      loopEnabled = false;
      a.value = 500;
      expect(derived.value, 500);

      derived.removeListener(onDerived);
      a.dispose();
    });

    test('re-entrant write in rank-1 listener does not leak staged value into '
        'sibling rank-1 node of same wave', () {
      final s = MutableSignal<int>(1);
      final left = s.map((int x) => x + 1);
      final right = s.map((int x) => x * 10);
      final joinLog = <(int, int)>[];
      final join = (left, right).zip.mapN((int l, int r) => (l, r));

      var triggered = false;
      void onLeft() {
        if (!triggered && left.value == 4) {
          triggered = true;
          s.value = 12;
        }
      }

      void onJoin() => joinLog.add(join.value);

      left.addListener(onLeft);
      join.addListener(onJoin);

      s.value = 3;
      expect(joinLog, <(int, int)>[(4, 30), (13, 120)]);
      expect(join.value, (13, 120));

      left.removeListener(onLeft);
      join.removeListener(onJoin);
      s.dispose();
    });

    test(
      '100-layer attached and detached diamond evaluates in O(V+E) linear time',
      () {
        final root = MutableSignal<int>(1);
        Signal<int> cur = root;
        var mapEvals = 0;
        var combineEvals = 0;
        for (var i = 0; i < 100; i++) {
          final l = cur.map((int x) {
            mapEvals++;
            return x + 1;
          });
          final r = cur.map((int x) {
            mapEvals++;
            return x + 2;
          });
          cur = CombiningSignal2<int, int, int>(
            source1: l,
            source2: r,
            combiner: (int a, int b) {
              combineEvals++;
              return (a * 3 - b * 2) & 0x3fffffff;
            },
          );
        }

        // Detached initial read: 200 map + 100 combine evaluations.
        final initial = cur.value;
        expect(mapEvals, 200);
        expect(combineEvals, 100);
        expect(cur.value, initial);
        expect(mapEvals, 200);
        expect(combineEvals, 100);

        // Attach + root write: 1 notification and 1 linear pass.
        final log = <int>[];
        void onEnd() => log.add(cur.value);
        cur.addListener(onEnd);
        expect(mapEvals, 200);
        expect(combineEvals, 100);

        root.value = 2;
        expect(log, <int>[cur.value]);
        expect(mapEvals, 400);
        expect(combineEvals, 200);

        cur.removeListener(onEnd);
        expect(root.hasListeners, isFalse);
        root.dispose();
      },
    );
  });
}
