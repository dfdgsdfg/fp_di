import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/tooling.dart';
import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';

final class _CountingNotifier<T> extends ValueNotifier<T> {
  _CountingNotifier(super.value);

  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

void main() {
  group('Signal <-> ValueListenable adapter bridge', () {
    test('coexists with fp_signal imports without extension ambiguity', () {
      final sig = MutableSignal<int>(1, debugLabel: 'sig');
      final bvn = BatchValueNotifier<int>(2, debugLabel: 'bvn');
      final ext = ValueNotifier<int>(3);

      final sigDerived = sig.map((int x) => x * 10).distinct();
      final bvnDerived = bvn.readOnly.map((int x) => x + 1);
      final extDerived = ext.map((int x) => x + 2);
      final combined = (
        bvn.readOnly,
        bvnDerived,
      ).zip.mapN((int a, int d) => a + d);
      final mixed = CombiningValueListenable3<int, int, int, int>(
        source1: sigDerived.asValueListenable(),
        source2: combined,
        source3: extDerived,
        combiner: (int x, int y, int z) => x + y + z,
      );

      final log = <int>[];
      void onMixed() => log.add(mixed.value);
      mixed.addListener(onMixed);
      expect(mixed.value, 10 + (2 + 3) + 5);

      SignalBatch.run(() {
        sig.value = 4;
        bvn.value = 5;
        ext.value = 6;
      });

      expect(mixed.value, 40 + (5 + 6) + 8);
      expect(log, <int>[59]);

      mixed.removeListener(onMixed);
      expect(sig.hasListeners, isFalse);
      expect(bvn.hasListeners, isFalse);
      sig.dispose();
      bvn.dispose();
      ext.dispose();
    });

    test(
      'round-trips preserve instance identity, ranks, and diamond dedupe',
      () {
        final ext = ValueNotifier<int>(1);
        final sig = MutableSignal<int>(10, debugLabel: 'pureSig');
        final mapSig = sig.map((int x) => x * 2);

        // Bridge caching & zero-hop unwrap.
        expect(identical(ext.asSignal(), ext.asSignal()), isTrue);
        expect(identical(ext.asSignal().asValueListenable(), ext), isTrue);

        final mapAsVl = mapSig.asValueListenable();
        expect(identical(mapSig.asValueListenable(), mapAsVl), isTrue);
        expect(identical(mapAsVl.asSignal(), mapSig), isTrue);

        // Diamond over bridged pure-Dart Signal evaluates once.
        final left = mapAsVl.map((int x) => x + 1);
        final right = sig.readOnly.asValueListenable().map((int x) => x + 2);
        var evals = 0;
        final join = (left, right).zip.mapN((int l, int r) {
          evals++;
          return l + r;
        });

        final seen = <int>[];
        void onJoin() => seen.add(join.value);
        join.addListener(onJoin);
        expect(evals, 1);
        expect(join.value, 21 + 12);

        ListenableBatch.run(() {
          sig.value = 20;
        });
        expect(evals, 2);
        expect(seen, <int>[41 + 22]);

        // ValueShapeGraph preserves readOnly encapsulation and finds diamond.
        final shape = ValueShapeGraph.of(join);
        expect(shape.hasDiamond, isTrue);
        expect(shape.sources.length, 1);
        expect(shape.sources.single is MutableSignal<Object?>, isFalse);
        expect(shape.sources.single is BatchSignalNotifiable<Object?>, isFalse);

        join.removeListener(onJoin);
        expect(sig.hasListeners, isFalse);
        sig.dispose();
        ext.dispose();
      },
    );

    test('readOnly views from MutableSignal and BatchValueNotifier reject '
        'writable casts', () {
      final pure = MutableSignal<int>(7);
      final bridgedReadOnly = pure.readOnly.asValueListenable();
      expect(bridgedReadOnly is MutableSignal<Object?>, isFalse);
      expect(bridgedReadOnly is BatchSignalNotifiable<Object?>, isFalse);
      expect(bridgedReadOnly is BatchValueNotifiable<Object?>, isFalse);
      expect(bridgedReadOnly is ValueNotifier<Object?>, isFalse);

      final shape = ValueShapeGraph.of(bridgedReadOnly.map((int x) => x + 1));
      expect(identical(shape.sources.single, bridgedReadOnly), isTrue);
      expect(shape.sources.single is MutableSignal<Object?>, isFalse);

      pure.dispose();
    });

    testWidgets(
      'Flutter widgets observe bridged pure-Dart Signal and clean up on '
      'dispose',
      (WidgetTester tester) async {
        final signal = MutableSignal<int>(1, debugLabel: 'count');
        final view = signal.readOnly.asValueListenable();
        var builds = 0;

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ValueListenableSelector<int, bool>(
              valueListenable: view,
              selector: (int x) => x.isEven,
              builder: (BuildContext context, bool isEven, Widget? child) {
                builds++;
                return Text('even:$isEven');
              },
            ),
          ),
        );

        expect(find.text('even:false'), findsOneWidget);
        expect(builds, 1);
        expect(signal.hasListeners, isTrue);

        // Odd -> odd suppresses widget rebuild.
        signal.value = 3;
        await tester.pump();
        expect(builds, 1);

        // Odd -> even rebuilds widget.
        signal.value = 4;
        await tester.pump();
        expect(find.text('even:true'), findsOneWidget);
        expect(builds, 2);

        // Unmounting detaches listeners cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        expect(signal.hasListeners, isFalse);
        signal.dispose();
      },
    );
  });
  group('V-T-RT-VL-004 covariant bridge views', () {
    test('asSignal at Object? then int keeps both cached views', () {
      final vn = ValueNotifier<int>(1);
      final ValueListenable<Object?> objView = vn;
      final asObj = objView.asSignal();
      final asInt = vn.asSignal();
      expect(identical(asObj, asInt), isFalse);
      expect(identical(objView.asSignal(), asObj), isTrue);
      expect(identical(vn.asSignal(), asInt), isTrue);
      vn.dispose();
    });

    test('asSignal at int then Object? reuses the int view', () {
      final vn = ValueNotifier<int>(1);
      final ValueListenable<Object?> objView = vn;
      final asInt = vn.asSignal();
      final asObj = objView.asSignal();
      expect(identical(asObj, asInt), isTrue);
      expect(identical(vn.asSignal(), asInt), isTrue);
      vn.dispose();
    });

    test('asSignal at num then int keeps both cached views', () {
      final vn = ValueNotifier<int>(1);
      final ValueListenable<num> numView = vn;
      final asNum = numView.asSignal();
      final asInt = vn.asSignal();
      expect(identical(asNum, asInt), isFalse);
      expect(identical(numView.asSignal(), asNum), isTrue);
      expect(identical(vn.asSignal(), asInt), isTrue);
      vn.dispose();
    });

    test('covariant views of one notifier share one backing source', () {
      final vn = _CountingNotifier<int>(1);
      final ValueListenable<Object?> objView = vn;
      final asObj = objView.asSignal();
      final asInt = vn.asSignal();
      expect(identical(asObj, asInt), isFalse);

      final identity = (asInt as SignalBridge<int>).sourceIdentity;
      expect(identity, isNot(isA<ValueListenable<Object?>>()));
      expect(
        identical((asObj as SignalBridge<Object?>).sourceIdentity, identity),
        isTrue,
      );

      final left = asObj.map((Object? x) => x! as int);
      final right = asInt.map((int x) => x + 1);
      final diamond = (left, right).zip.mapN((int a, int b) => a + b);

      final shape = ValueShapeGraph.of(diamond.asValueListenable());
      expect(shape.hasDiamond, isTrue);
      expect(shape.sources, hasLength(1));
      expect(identical(shape.sources.single, vn), isTrue);
      // The source, two maps, and the fused zip.mapN combine2.
      expect(shape.nodeCount, 4);
      final signalShape = SignalShapeGraph.of(diamond);
      expect(signalShape.hasDiamond, isTrue);
      expect(signalShape.sources, hasLength(1));
      expect(signalShape.nodeCount, 4);

      final seen = <int>[];
      void onDiamond() => seen.add(diamond.value);
      diamond.addListener(onDiamond);
      expect(vn.listenerCount, 1);

      vn.value = 2;
      expect(seen, <int>[5]);
      vn.value = 3;
      expect(seen, <int>[5, 7]);

      diamond.removeListener(onDiamond);
      expect(vn.listenerCount, 0);
      vn.dispose();
    });

    test('asValueListenable at Object? reuses the cached int view', () {
      final sig = MutableSignal<int>(1);
      final Signal<Object?> objView = sig;
      final asInt = sig.asValueListenable();
      expect(asInt, isA<ValueListenable<int>>());

      expect(identical(objView.asValueListenable(), asInt), isTrue);
      expect(identical(sig.asValueListenable(), asInt), isTrue);

      ValueShapeGraph.of(sig.asValueListenable());
      expect(identical(sig.asValueListenable(), asInt), isTrue);
      sig.dispose();
    });

    test('asValueListenable at Object? then int keeps both cached views', () {
      final sig = MutableSignal<int>(1);
      final Signal<Object?> objView = sig;
      final asObj = objView.asValueListenable();
      final asInt = sig.asValueListenable();
      expect(asInt, isA<ValueListenable<int>>());
      expect(identical(objView.asValueListenable(), asObj), isTrue);
      expect(identical(sig.asValueListenable(), asInt), isTrue);
      expect(identical(asInt.asSignal(), sig), isTrue);
      expect(identical(asObj.asSignal(), sig), isTrue);
      sig.dispose();
    });
  });
}
