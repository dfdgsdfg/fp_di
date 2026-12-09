import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';
import 'package:test/test.dart';

Signal<int> _buildBalancedTree(List<Signal<int>> leaves) {
  var layer = leaves;
  while (layer.length > 1) {
    final next = <Signal<int>>[];
    for (var i = 0; i < layer.length; i += 2) {
      if (i + 1 < layer.length) {
        next.add(
          CombiningSignal2<int, int, int>(
            source1: layer[i],
            source2: layer[i + 1],
            combiner: (int a, int b) => a + b,
          ),
        );
      } else {
        next.add(layer[i]);
      }
    }
    layer = next;
  }
  return layer.single;
}

void main() {
  group('signal cost', () {
    // Bounds are generous: they separate linear/near-linear scaling from
    // quadratic or exponential blowup, not one machine from another.
    const bound = Duration(seconds: 1);

    test('construct.chain_10000 within 1 s', () {
      final sw = Stopwatch()..start();
      final root = MutableSignal<int>(1);
      Signal<int> current = root;
      for (var i = 0; i < 10000; i++) {
        current = current.map((int x) => x + 1);
      }
      sw.stop();

      // ignore: avoid_print
      print('construct.chain_10000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(current, isA<Signal<int>>());
      expect(root.hasListeners, isFalse);
      expect(sw.elapsed, lessThan(bound));
      root.dispose();
    });

    test('lifecycle.fanout_1000 within 1 s', () {
      final root = MutableSignal<int>(0);
      final deps = <Signal<int>>[
        for (var i = 0; i < 1000; i++) root.map((int x) => x + i),
      ];
      void noop() {}

      final sw = Stopwatch()..start();
      for (final d in deps) {
        d.addListener(noop);
      }
      for (final d in deps) {
        d.removeListener(noop);
      }
      sw.stop();

      // ignore: avoid_print
      print('lifecycle.fanout_1000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(root.hasListeners, isFalse);
      expect(sw.elapsed, lessThan(bound));
      root.dispose();
    });

    test('lifecycle.chain_1000 within 1 s', () {
      final root = MutableSignal<int>(0);
      Signal<int> cur = root;
      for (var i = 0; i < 1000; i++) {
        cur = cur.map((int x) => x + 1);
      }
      void noop() {}

      final sw = Stopwatch()..start();
      cur.addListener(noop);
      final value = cur.value;
      cur.removeListener(noop);
      sw.stop();

      // ignore: avoid_print
      print('lifecycle.chain_1000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(value, 1000);
      expect(root.hasListeners, isFalse);
      expect(sw.elapsed, lessThan(bound));
      root.dispose();
    });

    test('propagate.chain_1000 within 1 s', () {
      final root = MutableSignal<int>(0);
      Signal<int> tail = root;
      for (var i = 0; i < 1000; i++) {
        tail = tail.map((int x) => x + 1);
      }
      var notifications = 0;
      void onTail() => notifications++;
      tail.addListener(onTail);

      final sw = Stopwatch()..start();
      for (var w = 1; w <= 100; w++) {
        root.value = w;
      }
      sw.stop();

      // ignore: avoid_print
      print('propagate.chain_1000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(tail.value, 1100);
      expect(notifications, 100);
      expect(sw.elapsed, lessThan(bound));
      tail.removeListener(onTail);
      root.dispose();
    });

    test('propagate.fanout_1000 within 1 s', () {
      final root = MutableSignal<int>(0);
      final deps = <Signal<int>>[
        for (var i = 0; i < 1000; i++) root.map((int x) => x + i),
      ];
      var notifications = 0;
      void onDep() => notifications++;
      for (final d in deps) {
        d.addListener(onDep);
      }

      final sw = Stopwatch()..start();
      for (var w = 1; w <= 100; w++) {
        root.value = w;
      }
      sw.stop();

      // ignore: avoid_print
      print('propagate.fanout_1000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(notifications, 100000);
      expect(sw.elapsed, lessThan(bound));
      for (final d in deps) {
        d.removeListener(onDep);
      }
      expect(root.hasListeners, isFalse);
      root.dispose();
    });

    test('propagate.selector_fanout_1000_hit_1 within 1 s', () {
      final root = MutableSignal<int>(-1);
      final deps = <Signal<bool>>[
        for (var i = 0; i < 1000; i++) root.map((int x) => x == i),
      ];
      var notifications = 0;
      void onDep() => notifications++;
      for (final d in deps) {
        d.addListener(onDep);
      }

      final sw = Stopwatch()..start();
      for (var w = 0; w < 100; w++) {
        root.value = w;
      }
      sw.stop();

      // ignore: avoid_print
      print(
        'propagate.selector_fanout_1000_hit_1: '
        '${sw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(notifications, 199);
      expect(sw.elapsed, lessThan(bound));
      for (final d in deps) {
        d.removeListener(onDep);
      }
      expect(root.hasListeners, isFalse);
      root.dispose();
    });

    test('propagate.diamond_100_layers within 1 s', () {
      final root = MutableSignal<int>(1);
      Signal<int> cur = root;
      var tipEvals = 0;
      for (var layer = 0; layer < 100; layer++) {
        final l = cur.map((int x) => x + 1);
        final r = cur.map((int x) => x + 2);
        final isTip = layer == 99;
        cur = CombiningSignal2<int, int, int>(
          source1: l,
          source2: r,
          combiner: (int a, int b) {
            if (isTip) tipEvals++;
            return (a * 3 - b * 2) & 0x3fffffff;
          },
        );
      }

      // Detached phase: 200 updates + reads
      final detachedSw = Stopwatch()..start();
      for (var w = 2; w <= 201; w++) {
        root.value = w;
        expect(cur.value, (w - 100) & 0x3fffffff);
      }
      detachedSw.stop();
      // ignore: avoid_print
      print(
        'propagate.diamond_100_layers.detached: '
        '${detachedSw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(tipEvals, 200);
      expect(root.hasListeners, isFalse);
      expect(detachedSw.elapsed, lessThan(bound));

      // Attached phase: cache is already warm at w = 201, so attach reuses
      // it with 0 recomputation and 200 writes yield 200 evaluations.
      tipEvals = 0;
      var notifications = 0;
      void onTip() => notifications++;
      cur.addListener(onTip);
      expect(tipEvals, 0);

      final attachedSw = Stopwatch()..start();
      for (var w = 202; w <= 401; w++) {
        root.value = w;
      }
      attachedSw.stop();
      // ignore: avoid_print
      print(
        'propagate.diamond_100_layers.attached: '
        '${attachedSw.elapsedMicroseconds / 1000.0} ms',
      );

      expect(tipEvals, 200);
      expect(notifications, 200);
      expect(cur.value, (401 - 100) & 0x3fffffff);
      expect(attachedSw.elapsed, lessThan(bound));
      cur.removeListener(onTip);
      root.dispose();
    });

    test('propagate.dense_ranks_200 within 1 s', () {
      final root = MutableSignal<int>(1);
      final nodes = <Signal<int>>[root.map((int x) => x + 1)];
      var sinkEvals = 0;
      for (var i = 1; i < 200; i++) {
        final prev = nodes[i - 1];
        final isLast = i == 199;
        nodes.add(
          CombiningSignal2<int, int, int>(
            source1: root,
            source2: prev,
            combiner: (int a, int b) {
              if (isLast) sinkEvals++;
              return a + b;
            },
          ),
        );
      }
      void noop() {}
      for (final n in nodes) {
        n.addListener(noop);
      }
      expect(sinkEvals, 1);

      final sw = Stopwatch()..start();
      for (var w = 2; w <= 101; w++) {
        root.value = w;
      }
      sw.stop();

      // ignore: avoid_print
      print('propagate.dense_ranks_200: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(sinkEvals, 101);
      expect(sw.elapsed, lessThan(bound));
      for (final n in nodes) {
        n.removeListener(noop);
      }
      root.dispose();
    });

    test('batch.multi_source_100 within 1 s', () {
      final sources = <MutableSignal<int>>[
        for (var i = 0; i < 100; i++) MutableSignal<int>(i),
      ];
      final root = _buildBalancedTree(sources);
      var notifications = 0;
      void onRoot() => notifications++;
      root.addListener(onRoot);

      final sw = Stopwatch()..start();
      for (var step = 1; step <= 200; step++) {
        SignalBatch.run(() {
          for (var i = 0; i < sources.length; i++) {
            sources[i].value = step + i;
          }
        });
      }
      sw.stop();

      // ignore: avoid_print
      print('batch.multi_source_100: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(notifications, 200);
      expect(sw.elapsed, lessThan(bound));
      root.removeListener(onRoot);
      for (final s in sources) {
        s.dispose();
      }
    });

    test('batch.coalesce_noop_1000 within 1 s', () {
      final source = MutableSignal<int>(1);
      final derived = source.map((int x) => x * 2);
      var notifications = 0;
      void onDerived() => notifications++;
      derived.addListener(onDerived);

      final sw = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        SignalBatch.run(() {
          source.value = 99;
          source.value = 1;
        });
      }
      sw.stop();

      // ignore: avoid_print
      print('batch.coalesce_noop_1000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(notifications, 0);
      expect(derived.value, 2);
      expect(sw.elapsed, lessThan(bound));
      derived.removeListener(onDerived);
      source.dispose();
    });

    test('read.attached_1000000 within 1 s', () {
      final source = MutableSignal<int>(7);
      final derived = source.map((int x) => x * 3);
      void noop() {}
      derived.addListener(noop);

      final sw = Stopwatch()..start();
      var sum = 0;
      for (var i = 0; i < 1000000; i++) {
        sum += derived.value;
      }
      sw.stop();

      // ignore: avoid_print
      print('read.attached_1000000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(sum, 21000000);
      expect(sw.elapsed, lessThan(bound));
      derived.removeListener(noop);
      source.dispose();
    });

    test('read.detached_10hop_100000 within 1 s', () {
      final source = MutableSignal<int>(5);
      Signal<int> cur = source;
      for (var i = 0; i < 10; i++) {
        cur = cur.map((int x) => x + 1);
      }

      final sw = Stopwatch()..start();
      var sum = 0;
      for (var i = 0; i < 100000; i++) {
        sum += cur.value;
      }
      sw.stop();

      // ignore: avoid_print
      print(
        'read.detached_10hop_100000: ${sw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(sum, 1500000);
      expect(cur, isA<Signal<int>>());
      expect(sw.elapsed, lessThan(bound));
      source.dispose();
    });

    test('shape.diamond_100_layers within 1 s', () {
      final root = MutableSignal<int>(1);
      Signal<int> cur = root;
      var evals = 0;
      for (var layer = 0; layer < 100; layer++) {
        final l = cur.map((int x) {
          evals++;
          return x + 1;
        });
        final r = cur.map((int x) {
          evals++;
          return x + 2;
        });
        cur = CombiningSignal2<int, int, int>(
          source1: l,
          source2: r,
          combiner: (int a, int b) {
            evals++;
            return a + b;
          },
        );
      }

      final sw = Stopwatch()..start();
      var totalNodes = 0;
      late SignalShapeGraph lastShape;
      for (var i = 0; i < 100; i++) {
        lastShape = SignalShapeGraph.of(cur);
        totalNodes += lastShape.nodeCount;
      }
      sw.stop();

      // ignore: avoid_print
      print('shape.diamond_100_layers: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(lastShape.nodeCount, 301);
      expect(lastShape.depth, 200);
      expect(lastShape.hasDiamond, isTrue);
      expect(totalNodes, 30100);
      expect(root.hasListeners, isFalse);
      expect(evals, 0);
      expect(sw.elapsed, lessThan(bound));
      root.dispose();
    });

    test('deep.chain_10000 read, lifecycle, write, and shape within 1 s', () {
      final root = MutableSignal<int>(0);
      Signal<int> current = root;
      for (var i = 0; i < 10000; i++) {
        current = current.map((int x) => x + 1);
      }
      final tip = current;
      void noop() {}

      // Every traversal is iterative: no step may overflow the stack.
      final sw = Stopwatch()..start();
      final detached = tip.value;
      final staged = SignalBatch.run(() {
        root.value = 1;
        return tip.value;
      });
      tip.addListener(noop);
      root.value = 2;
      final attached = tip.value;
      tip.removeListener(noop);
      final shape = SignalShapeGraph.of(tip);
      sw.stop();

      // ignore: avoid_print
      print('deep.chain_10000: ${sw.elapsedMicroseconds / 1000.0} ms');
      expect(detached, 10000);
      expect(staged, 10001);
      expect(attached, 10002);
      expect(root.hasListeners, isFalse);
      expect(shape.nodeCount, 10001);
      expect(shape.depth, 10000);
      expect(sw.elapsed, lessThan(bound));
      root.dispose();
    });
  });
}
