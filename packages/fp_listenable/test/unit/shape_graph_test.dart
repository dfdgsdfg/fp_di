import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/tooling.dart';

final class _CountingSource extends ValueNotifier<int> {
  _CountingSource(super.value);

  int listenerAdds = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerAdds++;
    super.addListener(listener);
  }
}

void main() {
  group('V-T-RT-VL-005 ValueShapeGraph static inspection', () {
    test('inspects topology with zero listeners and zero transform calls', () {
      final a = _CountingSource(1);
      final b = BatchValueNotifier<int>(2, debugLabel: 'b');
      var mapCalls = 0;
      var combineCalls = 0;

      final m1 = b.readOnly.map((int x) {
        mapCalls++;
        return x + 1;
      }, debugLabel: 'm1');
      final m2 = b.readOnly.map((int x) {
        mapCalls++;
        return x * 2;
      }, debugLabel: 'm2');
      final root = CombiningValueListenable3<int, int, int, int>(
        source1: a,
        source2: m1,
        source3: m2,
        combiner: (int x, int y, int z) {
          combineCalls++;
          return x + y + z;
        },
        debugLabel: 'root',
      );

      final shape = ValueShapeGraph.of(root);
      expect(a.listenerAdds, 0);
      expect(b.hasListeners, isFalse);
      expect(mapCalls, 0);
      expect(combineCalls, 0);

      expect(shape.depth, 2);
      expect(shape.nodeCount, 5);
      expect(shape.hasDiamond, isTrue);
      expect(shape.root.label, 'root');
      expect(shape.root.rank, 2);
      expect(shape.sources.length, 2);
      expect(shape.sources, contains(a));
      expect(shape.sources, contains(b.readOnly));

      // readOnly view is never unwrapped to writable BatchValueNotifier.
      for (final src in shape.sources) {
        expect(src is BatchValueNotifier<Object?>, isFalse);
      }

      final mermaid = shape.toMermaid();
      expect(mermaid, startsWith('flowchart TD'));
      expect(mermaid, contains('root'));
      expect(mermaid, contains('-->'));

      final jsonObject = shape.toJsonObject();
      expect(jsonObject['format'], ValueShapeGraph.format);
      expect(jsonObject['version'], ValueShapeGraph.version);
      expect(jsonObject['depth'], 2);
      expect(jsonObject['nodeCount'], 5);
      expect(jsonObject['hasDiamond'], isTrue);
      expect(jsonDecode(shape.toJson()), jsonObject);

      final jsonNodes = (jsonObject['nodes']! as List)
          .cast<Map<String, Object?>>();
      expect(shape.nodes, hasLength(shape.nodeCount));
      expect(shape.nodes.last, same(shape.root));
      expect(
        [for (final n in shape.nodes) (n.label, n.rank)],
        [for (final n in jsonNodes) (n['label'], n['rank'])],
      );
      expect(() => shape.nodes.add(shape.root), throwsUnsupportedError);

      final plain = ValueNotifier<int>(0);
      final plainShape = ValueShapeGraph.of(plain);
      expect(plainShape.nodes, hasLength(1));
      expect(plainShape.nodes.single, same(plainShape.root));
      expect(
        () => plainShape.nodes.add(plainShape.root),
        throwsUnsupportedError,
      );
      plain.dispose();

      a.dispose();
      b.dispose();
    });

    test('detects diamond across mixed notifier and readOnly view', () {
      final b = BatchValueNotifier<int>(1, debugLabel: 'b');
      final joined = CombiningValueListenable2<int, int, int>(
        source1: b.map((int x) => x + 1),
        source2: b.readOnly.map((int x) => x + 2),
        combiner: (int x, int y) => x + y,
      );

      final shape = ValueShapeGraph.of(joined);
      expect(shape.hasDiamond, isTrue);
      expect(shape.sources.length, 1);
      expect(shape.nodeCount, 4);
      expect(shape.sources.single, same(b));

      // When readOnly is visited first, sources retains readOnly without
      // unwrapping to writable notifier, while still deduplicating nodeCount.
      final readOnlyFirst = CombiningValueListenable2<int, int, int>(
        source1: b.readOnly.map((int x) => x + 1),
        source2: b.map((int x) => x + 2),
        combiner: (int x, int y) => x + y,
      );
      final roShape = ValueShapeGraph.of(readOnlyFirst);
      expect(roShape.hasDiamond, isTrue);
      expect(roShape.sources.length, 1);
      expect(roShape.nodeCount, 4);
      expect(roShape.sources.single, same(b.readOnly));

      b.dispose();
    });

    test(
      'zip.mapN has depth 2 while CombiningValueListenable2 has depth 1',
      () {
        final a = BatchValueNotifier<int>(1);
        final b = BatchValueNotifier<int>(2);

        final chained = (a, b).zip.mapN((int x, int y) => x + y);
        final fused = CombiningValueListenable2<int, int, int>(
          source1: a,
          source2: b,
          combiner: (int x, int y) => x + y,
        );

        expect(ValueShapeGraph.of(chained).depth, 2);
        expect(ValueShapeGraph.of(chained).hasDiamond, isFalse);
        expect(ValueShapeGraph.of(fused).depth, 1);
        expect(ValueShapeGraph.of(a).depth, 0);
        expect(
          ValueShapeGraph.of(const ConstantValueListenable<int>(1)).depth,
          0,
        );

        a.dispose();
        b.dispose();
      },
    );

    test('deep 70-layer diamond chain finishes without exponential blowup', () {
      final root = BatchValueNotifier<int>(1);
      ValueListenable<int> current = root;
      for (var i = 0; i < 70; i++) {
        final left = current.map((int x) => x + 1);
        final right = current.map((int x) => x + 2);
        current = CombiningValueListenable2<int, int, int>(
          source1: left,
          source2: right,
          combiner: (int l, int r) => l + r,
        );
      }

      final shape = ValueShapeGraph.of(current);
      expect(shape.depth, 140);
      expect(shape.nodeCount, 211);
      expect(shape.hasDiamond, isTrue);

      root.dispose();
    });

    test(
      'N6: disjoint when() branches and shared constants do not form diamonds',
      () {
        final a = BatchValueNotifier<bool>(true, debugLabel: 'a');
        final b = BatchValueNotifier<bool>(false, debugLabel: 'b');
        final x = BatchValueNotifier<int>(1, debugLabel: 'x');
        final y = BatchValueNotifier<int>(2, debugLabel: 'y');

        final combinedWhen = CombiningValueListenable2<int?, int?, String>(
          source1: a.when(x),
          source2: b.when(y),
          combiner: (int? v1, int? v2) => '$v1:$v2',
        );
        expect(ValueShapeGraph.of(combinedWhen).hasDiamond, isFalse);

        const sharedZero = ConstantValueListenable<int>(0);
        final sharedConstantCombo = CombiningValueListenable2<int, int, int>(
          source1: a.choose(onTrue: x, onFalse: sharedZero),
          source2: b.choose(onTrue: y, onFalse: sharedZero),
          combiner: (int l, int r) => l + r,
        );
        expect(ValueShapeGraph.of(sharedConstantCombo).hasDiamond, isFalse);

        a.dispose();
        b.dispose();
        x.dispose();
        y.dispose();
      },
    );
  });
}
