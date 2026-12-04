import 'dart:convert';

import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';
import 'package:test/test.dart';

final class _CountingSource implements Signal<int> {
  _CountingSource(this._value);

  final int _value;
  int listenerAdds = 0;

  @override
  int get value => _value;

  @override
  void addListener(SignalListener listener) {
    listenerAdds++;
  }

  @override
  void removeListener(SignalListener listener) {}
}

void main() {
  group('V-T-RT-SG-005 SignalGraphShape static inspection', () {
    test('inspects topology with zero listeners and zero transform calls', () {
      final a = _CountingSource(1);
      final b = MutableSignal<int>(2, debugLabel: 'b');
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
      final root = CombiningSignal3<int, int, int, int>(
        source1: a,
        source2: m1,
        source3: m2,
        combiner: (int x, int y, int z) {
          combineCalls++;
          return x + y + z;
        },
        debugLabel: 'root',
      );

      final shape = SignalGraphShape.of(root);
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

      // readOnly view is never unwrapped to writable MutableSignal.
      for (final src in shape.sources) {
        expect(src is MutableSignal<Object?>, isFalse);
      }

      final mermaid = shape.toMermaid();
      expect(mermaid, startsWith('flowchart TD'));
      expect(mermaid, contains('root'));
      expect(mermaid, contains('-->'));

      final jsonObject = shape.toJsonObject();
      expect(jsonObject['format'], SignalGraphShape.format);
      expect(jsonObject['version'], SignalGraphShape.version);
      expect(jsonObject['depth'], 2);
      expect(jsonObject['nodeCount'], 5);
      expect(jsonObject['hasDiamond'], isTrue);
      expect(jsonDecode(shape.toJson()), jsonObject);

      b.dispose();
    });

    test('detects diamond across mixed MutableSignal and readOnly view', () {
      final b = MutableSignal<int>(1, debugLabel: 'b');
      final joined = CombiningSignal2<int, int, int>(
        source1: b.map((int x) => x + 1),
        source2: b.readOnly.map((int x) => x + 2),
        combiner: (int x, int y) => x + y,
      );

      final shape = SignalGraphShape.of(joined);
      expect(shape.hasDiamond, isTrue);
      expect(shape.sources.length, 1);
      expect(shape.nodeCount, 4);
      expect(shape.sources.single, same(b));

      // When readOnly is visited first, sources retains readOnly without
      // unwrapping to writable signal, while still deduplicating nodeCount.
      final readOnlyFirst = CombiningSignal2<int, int, int>(
        source1: b.readOnly.map((int x) => x + 1),
        source2: b.map((int x) => x + 2),
        combiner: (int x, int y) => x + y,
      );
      final roShape = SignalGraphShape.of(readOnlyFirst);
      expect(roShape.hasDiamond, isTrue);
      expect(roShape.sources.length, 1);
      expect(roShape.nodeCount, 4);
      expect(roShape.sources.single, same(b.readOnly));

      b.dispose();
    });

    test('zip.mapN has depth 2 while CombiningSignal2 has depth 1', () {
      final a = MutableSignal<int>(1);
      final b = MutableSignal<int>(2);

      final chained = (a, b).zip.mapN((int x, int y) => x + y);
      final fused = CombiningSignal2<int, int, int>(
        source1: a,
        source2: b,
        combiner: (int x, int y) => x + y,
      );

      expect(SignalGraphShape.of(chained).depth, 2);
      expect(SignalGraphShape.of(chained).hasDiamond, isFalse);
      expect(SignalGraphShape.of(fused).depth, 1);
      expect(SignalGraphShape.of(a).depth, 0);
      expect(SignalGraphShape.of(const ConstantSignal<int>(1)).depth, 0);

      a.dispose();
      b.dispose();
    });

    test('deep 70-layer diamond chain finishes without exponential blowup', () {
      final root = MutableSignal<int>(1);
      Signal<int> current = root;
      for (var i = 0; i < 70; i++) {
        final left = current.map((int x) => x + 1);
        final right = current.map((int x) => x + 2);
        current = CombiningSignal2<int, int, int>(
          source1: left,
          source2: right,
          combiner: (int l, int r) => l + r,
        );
      }

      final shape = SignalGraphShape.of(current);
      expect(shape.depth, 140);
      expect(shape.nodeCount, 211);
      expect(shape.hasDiamond, isTrue);

      root.dispose();
    });
  });
}
