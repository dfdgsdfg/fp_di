import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/tooling.dart';

final class _CallbackError implements Exception {
  const _CallbackError();
}

final class _ListenerError implements Exception {
  const _ListenerError();
}

final class _Secret {
  @override
  String toString() => throw StateError('toString must not run');
}

/// Custom host source that records commit and notify events in [log].
final class _LoggingHost
    with ChangeNotifier
    implements BatchValueNotifiable<int> {
  _LoggingHost(this.name, this._committed, this.log);

  final String name;
  final List<String> log;
  int _committed;
  int? _staged;
  bool _hasStaged = false;
  int _version = 0;

  /// Runs inside Phase 1b before [notifyListeners], outside the error
  /// handling of [ChangeNotifier].
  void Function()? beforeNotify;

  @override
  String? get debugLabel => name;

  @override
  int get version => _version;

  bool get hasStaged => _hasStaged;

  @override
  int get value =>
      (ListenableBatch.isBatching && _hasStaged) ? _staged! : _committed;

  void write(int next) {
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this);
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
    return hasListeners;
  }

  @override
  void notifyBatchListeners() {
    log.add('notify $name');
    beforeNotify?.call();
    notifyListeners();
  }

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }
}

/// Custom host whose [value] changes only when [commitBatch] runs.
final class _CommitOnlyHost
    with ChangeNotifier
    implements BatchValueNotifiable<int> {
  _CommitOnlyHost(this._committed);

  int _committed;
  int? _staged;
  bool _hasStaged = false;
  int _version = 0;

  @override
  String? get debugLabel => null;

  @override
  int get version => _version;

  @override
  int get value => _committed;

  void write(int next) {
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this);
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
    return hasListeners;
  }

  @override
  void notifyBatchListeners() => notifyListeners();

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }
}

/// Subclass that calls the protected [notifyListeners] hook.
base class _PingNotifier extends BatchValueNotifier<int> {
  _PingNotifier(super.initialValue);

  void ping() => notifyListeners();
}

void main() {
  group('V-T-RT-VL-004 flush and batch regressions', () {
    test('a detached read inside a source listener keeps the attached '
        'parent notification', () {
      final base = BatchValueNotifier<int>(1);
      final watched = base.map((int x) => x * 2);
      final detached = watched.map((int x) => x + 1);

      final reads = <int>[];
      void onBase() => reads.add(detached.value);
      base.addListener(onBase);

      var fires = 0;
      void onWatched() => fires++;
      watched.addListener(onWatched);

      base.value = 2;
      expect(reads, <int>[5]);
      expect(fires, 1);

      watched.removeListener(onWatched);
      base.removeListener(onBase);
      base.dispose();
    });

    test('a listener exception discards staged values of next-wave '
        'sources', () {
      final a = BatchValueNotifier<int>(1);
      final c = BatchValueNotifier<int>(100);
      void onA() {
        c.value = 200;
        throw const _ListenerError();
      }

      a.addListener(onA);
      expect(() => a.value = 2, throwsA(isA<_ListenerError>()));
      expect(c.value, 100);
      expect(ListenableBatch.run(() => c.value), 100);

      a.removeListener(onA);
      a.dispose();
      c.dispose();
    });

    test('a callback exception is not masked by a listener exception', () {
      final s = BatchValueNotifier<int>(1);
      void onS() => throw const _ListenerError();
      s.addListener(onS);

      expect(
        () => ListenableBatch.run<void>(() {
          s.value = 2;
          throw const _CallbackError();
        }),
        throwsA(isA<_CallbackError>()),
      );
      expect(s.value, 2);
      expect(ListenableBatch.isBatching, isFalse);

      s.removeListener(onS);
      s.dispose();
    });

    test('an async callback is rejected and leaves no staged state', () {
      final s = BatchValueNotifier<int>(1);
      expect(
        () => ListenableBatch.run(() async {
          s.value = 2;
        }),
        throwsArgumentError,
      );
      expect(ListenableBatch.isBatching, isFalse);
      expect(s.value, 1);
      expect(ListenableBatch.run(() => s.value), 1);
      s.dispose();
    });

    test('custom hosts all commit in Phase 1a before Phase 1b notifies', () {
      final log = <String>[];
      final a = _LoggingHost('a', 1, log);
      final b = _LoggingHost('b', 10, log);
      void onA() => log.add('a sees b=v${b.version}');
      void onB() => log.add('b sees a=v${a.version}');
      a.addListener(onA);
      b.addListener(onB);

      ListenableBatch.run(() {
        a.write(2);
        b.write(20);
      });

      expect(log, <String>[
        'commit a',
        'commit b',
        'notify a',
        'a sees b=v1',
        'notify b',
        'b sees a=v1',
      ]);

      a.beforeNotify = () {
        b.write(99);
        throw const _ListenerError();
      };
      expect(() => a.write(3), throwsA(isA<_ListenerError>()));
      expect(b.hasStaged, isFalse);
      expect(ListenableBatch.run(() => b.value), 20);

      a.beforeNotify = null;
      a.removeListener(onA);
      b.removeListener(onB);
      a.dispose();
      b.dispose();
    });

    test('a direct listener of one custom host reads the committed value '
        'of another host of the same batch', () {
      final custom1 = _CommitOnlyHost(1);
      final custom2 = _CommitOnlyHost(10);
      final seen = <(int, int)>[];
      void onCustom1() => seen.add((custom1.value, custom2.value));
      custom1.addListener(onCustom1);

      ListenableBatch.run(() {
        custom1.write(2);
        custom2.write(20);
        expect(custom2.value, 10);
      });

      expect(seen, <(int, int)>[(2, 20)]);
      custom1.removeListener(onCustom1);
      custom1.dispose();
      custom2.dispose();
    });

    test('the protected notifyListeners hook still notifies listeners', () {
      final n = _PingNotifier(1);
      var fires = 0;
      void onN() => fires++;
      n.addListener(onN);
      n.ping();
      expect(fires, 1);
      n.removeListener(onN);
      n.dispose();
    });
  });

  group('V-T-RT-VL-002 attach rollback', () {
    test('a failed multi-parent attach rolls back and a retry succeeds', () {
      final base1 = BatchValueNotifier<int>(1);
      final base2 = BatchValueNotifier<int>(2);
      final healthy = base1.map((int x) => x + 1);
      var fail = true;
      final failingParent = base2.map((int x) {
        if (fail) throw StateError('parent failed');
        return x * 10;
      });
      final joined = (healthy, failingParent).zip.mapN((int h, int f) => h + f);
      void noop() {}

      expect(() => joined.addListener(noop), throwsStateError);
      expect(base1.hasListeners, isFalse);
      expect(base2.hasListeners, isFalse);

      fail = false;
      joined.addListener(noop);
      expect(joined.value, 22);
      joined.removeListener(noop);
      expect(base1.hasListeners, isFalse);
      base1.dispose();
      base2.dispose();
    });
  });

  group('V-T-RT-VL-009 detached batch reads and deep chains', () {
    test('a 12-layer detached diamond read in a batch computes each layer '
        'once', () {
      final root = BatchValueNotifier<int>(1);
      var calls = 0;
      ValueListenable<int> current = root;
      for (var i = 0; i < 12; i++) {
        final parent = current;
        current = CombiningValueListenable2<int, int, int>(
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
      ListenableBatch.run(() {
        root.value = 2;
        expect(top.value, 8192);
      });
      expect(calls, lessThanOrEqualTo(12));
      root.dispose();
    });

    test('a 10,000-hop chain supports reads, attach, writes, detach, and '
        'shape inspection', () {
      final root = BatchValueNotifier<int>(0);
      ValueListenable<int> current = root;
      for (var i = 0; i < 10000; i++) {
        current = current.map((int x) => x + 1);
      }
      final tip = current;
      void noop() {}

      expect(tip.value, 10000);
      expect(ListenableBatch.run(() => tip.value), 10000);
      tip.addListener(noop);
      root.value = 5;
      expect(tip.value, 10005);
      tip.removeListener(noop);
      expect(root.hasListeners, isFalse);

      final shape = ValueShapeGraph.of(tip);
      expect(shape.nodeCount, 10001);
      expect(shape.depth, 10000);
      root.dispose();
    });
  });

  group('V-T-RT-VL-005 shape labels', () {
    test('a constant without debugLabel labels its type, not its value', () {
      final secret = ValueListenables.constant(_Secret());
      final mapped = secret.map((_Secret s) => 1);
      final shape = ValueShapeGraph.of(mapped);
      expect(shape.root.inputs.single.label, 'constant<_Secret>');
    });

    test('an external notifier labels its own type, not the adapter', () {
      final vn = ValueNotifier<int>(1);
      final shape = ValueShapeGraph.of(vn.map((int x) => x + 1));
      expect(shape.root.inputs.single.label, 'ValueNotifier<int>');
      expect(shape.toMermaid(), contains('ValueNotifier#lt;int#gt;'));
      expect(
        shape.toMermaid(),
        isNot(contains('_ValueListenableSignalAdapter')),
      );
      expect(shape.toJson(), contains('"ValueNotifier<int>"'));
      expect(shape.toJson(), isNot(contains('_ValueListenableSignalAdapter')));
      vn.dispose();
    });

    test('an unlabelled readOnly view labels the type of its notifier', () {
      final n = BatchValueNotifier<int>(1);
      final shape = ValueShapeGraph.of(n.readOnly.map((int x) => x + 1));
      expect(
        shape.root.inputs.single.label,
        'BatchValueNotifier<int>.readOnly',
      );

      final labelled = BatchValueNotifier<int>(1, debugLabel: 'counter');
      final labelledShape = ValueShapeGraph.of(
        labelled.readOnly.map((int x) => x + 1),
      );
      expect(labelledShape.root.inputs.single.label, 'counter');
      n.dispose();
      labelled.dispose();
    });
  });

  group('Adversarial P0 adapter regressions', () {
    test('H1: Phase-2 re-entrant write to plain ValueNotifier keeps '
        'downstream derived listenable synced', () {
      final vn = ValueNotifier<int>(1);
      final a = vn.map((int x) => x * 10);
      final b = a.map((int x) => x + 1);
      final bSeen = <int>[];
      var once = true;

      void onA() {
        final _ = b.value;
        if (once) {
          once = false;
          vn.value = 3;
        }
      }

      void onB() {
        final _ = a.value;
        bSeen.add(b.value);
      }

      a.addListener(onA);
      b.addListener(onB);
      vn.value = 2;
      expect(a.value, 30);
      expect(b.value, 31);
      expect(bSeen.last, 31);

      a.removeListener(onA);
      b.removeListener(onB);
      vn.dispose();
    });

    test('O1: guarded selective ValueListenable skips switched-off branch on '
        'batch transition', () {
      final opt = BatchValueNotifier<String?>('abc');
      final chosen = opt
          .map((String? s) => s != null)
          .choose(
            onTrue: opt.map((String? s) => s!.length),
            onFalse: ValueListenables.constant(-1),
          );
      void noop() {}
      chosen.addListener(noop);
      expect(chosen.value, 3);

      opt.value = null;
      expect(chosen.value, -1);

      chosen.removeListener(noop);
      opt.dispose();
    });

    test('O3: attach/detach in ListenableBatch.run over plain ValueNotifier '
        'does not leave stale external snapshots', () {
      final vn = ValueNotifier<int>(1);
      final derived = vn.map((int x) => x * 10);
      void noop() {}

      expect(derived.value, 10);
      ListenableBatch.run(() {
        vn.value = 2;
        derived.addListener(noop);
        derived.removeListener(noop);
      });
      vn.value = 1;
      expect(derived.value, 10);

      vn.dispose();
    });
  });

  group('Adversarial P1 adapter regressions', () {
    test('H2: BatchValueNotifier notifyListeners defers in ListenableBatch.run '
        'and flushes two-phase outside batch', () {
      final listNotifier = _ListBatchNotifier(<int>[1]);
      final length = listNotifier.map((List<int> items) => items.length);
      var notifierEvents = 0;
      var derivedEvents = 0;
      void onList() {
        notifierEvents++;
        expect(length.value, isPositive);
      }

      void onLength() => derivedEvents++;
      listNotifier.addListener(onList);
      length.addListener(onLength);
      expect(length.value, 1);

      // Inside ListenableBatch.run, notifyListeners coalesces until batch exit.
      ListenableBatch.run(() {
        listNotifier.addItem(2);
        expect(notifierEvents, 0);
        listNotifier.addItem(3);
        expect(notifierEvents, 0);
      });
      expect(notifierEvents, 1);
      expect(derivedEvents, 1);
      expect(length.value, 3);

      // Outside batch, notifyListeners flushes two-phase immediately.
      listNotifier.addItem(4);
      expect(notifierEvents, 2);
      expect(derivedEvents, 2);
      expect(length.value, 4);

      listNotifier.removeListener(onList);
      length.removeListener(onLength);
      listNotifier.dispose();
    });

    test('O2: listener exception in ListenableBatch isolates sibling derived '
        'listenables', () {
      final a = BatchValueNotifier<int>(1);
      final b = BatchValueNotifier<int>(1);
      final dA = a.map((int x) => x * 2);
      final dB = b.map((int x) => x * 10);
      var dBNotified = 0;

      void onABoom() => throw StateError('listener boom');
      void onDA() {}
      void onDB() => dBNotified++;

      a.addListener(onABoom);
      dA.addListener(onDA);
      dB.addListener(onDB);

      expect(
        () => ListenableBatch.run(() {
          a.value = 2;
          b.value = 2;
        }),
        throwsStateError,
      );
      expect(dA.value, 4);
      expect(dB.value, 20);
      expect(dBNotified, 1);

      a.removeListener(onABoom);
      dA.removeListener(onDA);
      dB.removeListener(onDB);
      a.dispose();
      b.dispose();
    });
  });
}

final class _ListBatchNotifier extends BatchValueNotifier<List<int>> {
  _ListBatchNotifier(super.initialValue);

  void addItem(int item) {
    value.add(item);
    notifyListeners();
  }
}
