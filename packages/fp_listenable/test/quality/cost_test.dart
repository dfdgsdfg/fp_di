import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/gen.dart';

int _measureMicroseconds(void Function() fn) {
  final sw = Stopwatch()..start();
  fn();
  sw.stop();
  return sw.elapsedMicroseconds;
}

void main() {
  group('adapter cost', () {
    // Bounds are generous: they separate linear/near-linear scaling from
    // quadratic or exponential blowup, not one machine from another.
    const bound = Duration(seconds: 1);
    const widgetBound = Duration(seconds: 5);

    test('adapter.10hop_10000_writes within 1 s per variant', () {
      const writes = 10000;
      const expectedSum = (writes * (writes + 1)) ~/ 2 + writes * 10;

      final pureUs = _measureMicroseconds(() {
        final root = MutableSignal<int>(0);
        Signal<int> cur = root;
        for (var i = 0; i < 10; i++) {
          cur = cur.map((int x) => x + 1);
        }
        var sum = 0;
        void onEnd() => sum += cur.value;
        cur.addListener(onEnd);
        for (var w = 1; w <= writes; w++) {
          root.value = w;
        }
        cur.removeListener(onEnd);
        root.dispose();
        expect(sum, expectedSum);
      });

      final batchUs = _measureMicroseconds(() {
        final root = BatchValueNotifier<int>(0);
        ValueListenable<int> cur = root;
        for (var i = 0; i < 10; i++) {
          cur = cur.map((int x) => x + 1);
        }
        var sum = 0;
        void onEnd() => sum += cur.value;
        cur.addListener(onEnd);
        for (var w = 1; w <= writes; w++) {
          root.value = w;
        }
        cur.removeListener(onEnd);
        root.dispose();
        expect(sum, expectedSum);
      });

      final plainUs = _measureMicroseconds(() {
        final root = ValueNotifier<int>(0);
        ValueListenable<int> cur = root;
        for (var i = 0; i < 10; i++) {
          cur = cur.map((int x) => x + 1);
        }
        var sum = 0;
        void onEnd() => sum += cur.value;
        cur.addListener(onEnd);
        for (var w = 1; w <= writes; w++) {
          root.value = w;
        }
        cur.removeListener(onEnd);
        root.dispose();
        expect(sum, expectedSum);
      });

      final bridgedUs = _measureMicroseconds(() {
        final root = MutableSignal<int>(0);
        ValueListenable<int> cur = root.readOnly.asValueListenable();
        for (var i = 0; i < 10; i++) {
          cur = cur.map((int x) => x + 1);
        }
        var sum = 0;
        void onEnd() => sum += cur.value;
        cur.addListener(onEnd);
        for (var w = 1; w <= writes; w++) {
          root.value = w;
        }
        cur.removeListener(onEnd);
        root.dispose();
        expect(sum, expectedSum);
      });

      print(
        'adapter.10hop_10000_writes: '
        'MutableSignal=${pureUs / 1000.0} ms, '
        'BatchValueNotifier=${batchUs / 1000.0} ms, '
        'PlainValueNotifier=${plainUs / 1000.0} ms, '
        'BridgedSignal=${bridgedUs / 1000.0} ms',
      );

      expect(Duration(microseconds: pureUs), lessThan(bound));
      expect(Duration(microseconds: batchUs), lessThan(bound));
      expect(Duration(microseconds: plainUs), lessThan(bound));
      expect(Duration(microseconds: bridgedUs), lessThan(bound));
    });

    test('adapter.diamond_50_layers_200_writes within 1 s per variant', () {
      const writes = 200;

      late int signalFinal;
      final signalUs = _measureMicroseconds(() {
        final root = MutableSignal<int>(1);
        Signal<int> cur = root;
        for (var layer = 0; layer < 50; layer++) {
          final l = cur.map((int x) => x + 1);
          final r = cur.map((int x) => x + 2);
          cur = CombiningSignal2<int, int, int>(
            source1: l,
            source2: r,
            combiner: (int a, int b) => (a * 3 - b * 2) & 0x3fffffff,
          );
        }
        var checksum = 0;
        void onEnd() => checksum += cur.value;
        cur.addListener(onEnd);
        for (var w = 1; w <= writes; w++) {
          root.value = w;
        }
        signalFinal = cur.value;
        cur.removeListener(onEnd);
        root.dispose();
        expect(checksum, isNonZero);
      });

      late int listenableFinal;
      final listenableUs = _measureMicroseconds(() {
        final root = BatchValueNotifier<int>(1);
        ValueListenable<int> cur = root;
        for (var layer = 0; layer < 50; layer++) {
          final l = cur.map((int x) => x + 1);
          final r = cur.map((int x) => x + 2);
          cur = CombiningValueListenable2<int, int, int>(
            source1: l,
            source2: r,
            combiner: (int a, int b) => (a * 3 - b * 2) & 0x3fffffff,
          );
        }
        var checksum = 0;
        void onEnd() => checksum += cur.value;
        cur.addListener(onEnd);
        for (var w = 1; w <= writes; w++) {
          root.value = w;
        }
        listenableFinal = cur.value;
        cur.removeListener(onEnd);
        root.dispose();
        expect(checksum, isNonZero);
      });

      print(
        'adapter.diamond_50_layers_200_writes: '
        'fp_signal=${signalUs / 1000.0} ms, '
        'fp_listenable=${listenableUs / 1000.0} ms',
      );

      expect(listenableFinal, signalFinal);
      expect(Duration(microseconds: signalUs), lessThan(bound));
      expect(Duration(microseconds: listenableUs), lessThan(bound));
    });

    testWidgets(
      'adapter.widget_selector_100_rows_50_updates triggers 1 rebuild per row',
      (WidgetTester tester) async {
        final listNotifier = BatchValueNotifier<List<int>>(
          List<int>.generate(100, (int i) => i),
        );
        final rowRebuilds = List<int>.filled(100, 0);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  for (var i = 0; i < 100; i++)
                    ValueListenableSelector<List<int>, int>(
                      valueListenable: listNotifier.readOnly,
                      selector: (List<int> list) => list[i],
                      builder: (BuildContext context, int val, Widget? child) {
                        rowRebuilds[i]++;
                        return Text('$i:$val');
                      },
                    ),
                ],
              ),
            ),
          ),
        );

        expect(rowRebuilds.every((int c) => c == 1), isTrue);

        final sw = Stopwatch()..start();
        for (var step = 1; step <= 50; step++) {
          final target = step % 100;
          final next = List<int>.of(listNotifier.value);
          next[target] = next[target] + 1000;
          listNotifier.value = next;
          await tester.pump();
        }
        sw.stop();

        final extraRebuilds = rowRebuilds.fold<int>(
          0,
          (int acc, int c) => acc + (c - 1),
        );
        print(
          'adapter.widget_selector_100_rows_50_updates: '
          '${sw.elapsedMicroseconds / 1000.0} ms '
          '(extraRebuilds=$extraRebuilds)',
        );
        expect(extraRebuilds, 50);
        expect(sw.elapsed, lessThan(widgetBound));

        await tester.pumpWidget(const SizedBox.shrink());
        expect(listNotifier.hasListeners, isFalse);
        listNotifier.dispose();
      },
    );

    test('adapter.gen_random_dag_32_1000_batches within 1 s', () {
      const rootCount = 4;
      const derivedCount = 28;
      const batches = 1000;
      final rng = Random(0xF01101);

      final tupleGen = Gen.list<int>(
        Gen.integer(min: -1000, max: 1000),
        minLength: rootCount,
        maxLength: rootCount,
      );
      final nodeSpecGen = Gen.combine4(
        Gen.boolean(),
        Gen.integer(min: 0, max: rootCount + derivedCount),
        Gen.integer(min: 0, max: rootCount + derivedCount),
        Gen.integer(min: 1, max: 9),
      );
      final pool = List<List<int>>.generate(
        128,
        (_) => tupleGen.generate(rng, size: 48).value,
        growable: false,
      );

      final roots = [
        for (var i = 0; i < rootCount; i++) BatchValueNotifier<int>(i),
      ];
      final nodes = <ValueListenable<int>>[...roots];
      for (var i = 0; i < derivedCount; i++) {
        final spec = nodeSpecGen.generate(rng, size: 48).value;
        final poolLen = nodes.length;
        if (spec.$1 && poolLen >= 2) {
          final a = nodes[spec.$2 % poolLen];
          final b = nodes[spec.$3 % poolLen];
          nodes.add(
            CombiningValueListenable2<int, int, int>(
              source1: a,
              source2: b,
              combiner: (x, y) => (x * 3 + y) & 0x3fffffff,
            ),
          );
        } else {
          final src = nodes[spec.$2 % poolLen];
          nodes.add(src.map((x) => (x + spec.$4) & 0x3fffffff));
        }
      }

      final sink = nodes.last;
      var checksum = 0;
      void onSink() => checksum = (checksum + sink.value) & 0x3fffffff;
      sink.addListener(onSink);

      for (var i = 0; i < 40; i++) {
        final row = pool[i & 127];
        ListenableBatch.run(() {
          for (var r = 0; r < rootCount; r++) {
            roots[r].value = row[r];
          }
        });
      }
      checksum = 0;

      final us = _measureMicroseconds(() {
        for (var i = 0; i < batches; i++) {
          final row = pool[i & 127];
          ListenableBatch.run(() {
            for (var r = 0; r < rootCount; r++) {
              roots[r].value = row[r];
            }
          });
        }
      });

      print('adapter.gen_random_dag_32_1000_batches: ${us / 1000.0} ms');
      expect(checksum, isNonZero);
      expect(Duration(microseconds: us), lessThan(bound));

      sink.removeListener(onSink);
      for (final r in roots) {
        expect(r.hasListeners, isFalse);
        r.dispose();
      }
    });

    testWidgets(
      'adapter.gen_widget_selector_64_rows_40_updates isolates rebuilds',
      (WidgetTester tester) async {
        // Setup only: pre-generate 40 (rowIndex, delta) mutations with Gen.
        final rng = Random(0xF01102);
        final mutationGen = Gen.combine2(
          Gen.integer(min: 0, max: 63),
          Gen.integer(min: 1, max: 500),
        );
        final mutations = List<(int, int)>.generate(
          40,
          (_) => mutationGen.generate(rng, size: 32).value,
          growable: false,
        );

        final listNotifier = BatchValueNotifier<List<int>>(
          List<int>.generate(64, (int i) => i),
        );
        final rowRebuilds = List<int>.filled(64, 0);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  for (var i = 0; i < 64; i++)
                    ValueListenableSelector<List<int>, int>(
                      valueListenable: listNotifier.readOnly,
                      selector: (List<int> list) => list[i],
                      builder: (BuildContext context, int val, Widget? child) {
                        rowRebuilds[i]++;
                        return Text('$i:$val');
                      },
                    ),
                ],
              ),
            ),
          ),
        );

        expect(rowRebuilds.every((int c) => c == 1), isTrue);

        final sw = Stopwatch()..start();
        for (final (rowIdx, delta) in mutations) {
          final next = List<int>.of(listNotifier.value);
          next[rowIdx] = next[rowIdx] + delta;
          listNotifier.value = next;
          await tester.pump();
        }
        sw.stop();

        final extraRebuilds = rowRebuilds.fold<int>(
          0,
          (int acc, int c) => acc + (c - 1),
        );
        print(
          'adapter.gen_widget_selector_64_rows_40_updates: '
          '${sw.elapsedMicroseconds / 1000.0} ms '
          '(extraRebuilds=$extraRebuilds)',
        );
        expect(extraRebuilds, mutations.length);
        expect(sw.elapsed, lessThan(widgetBound));

        await tester.pumpWidget(const SizedBox.shrink());
        expect(listNotifier.hasListeners, isFalse);
        listNotifier.dispose();
      },
    );
  });
}
