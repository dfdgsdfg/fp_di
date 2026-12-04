import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_signal/fp_signal.dart';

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

      // ignore: avoid_print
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

      // ignore: avoid_print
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
        // ignore: avoid_print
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
  });
}
