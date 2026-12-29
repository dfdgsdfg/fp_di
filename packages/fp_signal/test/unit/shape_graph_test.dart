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
  group('V-T-RT-SG-005 SignalShapeGraph static inspection', () {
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

      final shape = SignalShapeGraph.of(root);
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
      expect(jsonObject['format'], SignalShapeGraph.format);
      expect(jsonObject['version'], SignalShapeGraph.version);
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

      b.dispose();
    });

    test('detects diamond across mixed MutableSignal and readOnly view', () {
      final b = MutableSignal<int>(1, debugLabel: 'b');
      final joined = CombiningSignal2<int, int, int>(
        source1: b.map((int x) => x + 1),
        source2: b.readOnly.map((int x) => x + 2),
        combiner: (int x, int y) => x + y,
      );

      final shape = SignalShapeGraph.of(joined);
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
      final roShape = SignalShapeGraph.of(readOnlyFirst);
      expect(roShape.hasDiamond, isTrue);
      expect(roShape.sources.length, 1);
      expect(roShape.nodeCount, 4);
      expect(roShape.sources.single, same(b.readOnly));

      b.dispose();
    });

    test('zip.mapN fuses to depth 1 while non-zip tuple mapN has depth 2', () {
      final a = MutableSignal<int>(1);
      final b = MutableSignal<int>(2);

      final zippedFused = (a, b).zip.mapN((int x, int y) => x + y);
      final nonZipTuple = a.map((int x) => (x, x + 1));
      final chained = nonZipTuple.mapN((int x, int y) => x + y);
      final direct = CombiningSignal2<int, int, int>(
        source1: a,
        source2: b,
        combiner: (int x, int y) => x + y,
      );

      expect(SignalShapeGraph.of(zippedFused).depth, 1);
      expect(SignalShapeGraph.of(zippedFused).nodeCount, 3);
      expect(SignalShapeGraph.of(zippedFused).hasDiamond, isFalse);
      expect(SignalShapeGraph.of(chained).depth, 2);
      expect(SignalShapeGraph.of(chained).nodeCount, 3);
      expect(SignalShapeGraph.of(direct).depth, 1);
      expect(SignalShapeGraph.of(a).depth, 0);
      expect(SignalShapeGraph.of(const ConstantSignal<int>(1)).depth, 0);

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

      final shape = SignalShapeGraph.of(current);
      expect(shape.depth, 140);
      expect(shape.nodeCount, 211);
      expect(shape.hasDiamond, isTrue);

      root.dispose();
    });

    test(
      'M3: dual SignalBridge and BatchSignalNotifiable uses sourceIdentity',
      () {
        final raw = MutableSignal<int>(1, debugLabel: 'raw');
        final sharedKey = UniqueIdentityKey('dualBridge');
        final bridgeA = _DualBridgeNotifiable(
          raw,
          sourceIdentity: sharedKey,
          label: 'bridgeA',
        );
        final bridgeB = _DualBridgeNotifiable(
          raw,
          sourceIdentity: sharedKey,
          label: 'bridgeB',
        );
        final combined = CombiningSignal2<int, int, int>(
          source1: bridgeA.map((int x) => x + 1),
          source2: bridgeB.map((int x) => x + 2),
          combiner: (int l, int r) => l + r,
        );

        final shape = SignalShapeGraph.of(combined);
        expect(shape.hasDiamond, isTrue);
        expect(shape.sources, hasLength(1));

        raw.dispose();
      },
    );

    test(
      'N6: disjoint when() branches and shared constants do not form diamonds',
      () {
        final a = MutableSignal<bool>(true, debugLabel: 'a');
        final b = MutableSignal<bool>(false, debugLabel: 'b');
        final x = MutableSignal<int>(1, debugLabel: 'x');
        final y = MutableSignal<int>(2, debugLabel: 'y');

        final combinedWhen = CombiningSignal2<int?, int?, String>(
          source1: a.when(x),
          source2: b.when(y),
          combiner: (int? v1, int? v2) => '$v1:$v2',
        );
        expect(SignalShapeGraph.of(combinedWhen).hasDiamond, isFalse);

        const sharedZero = ConstantSignal<int>(0);
        final sharedConstantCombo = CombiningSignal2<int, int, int>(
          source1: a.choose(onTrue: x, onFalse: sharedZero),
          source2: b.choose(onTrue: y, onFalse: sharedZero),
          combiner: (int l, int r) => l + r,
        );
        expect(SignalShapeGraph.of(sharedConstantCombo).hasDiamond, isFalse);

        a.dispose();
        b.dispose();
        x.dispose();
        y.dispose();
      },
    );
  });
}

final class _DualBridgeNotifiable
    implements SignalBridge<int>, BatchSignalNotifiable<int> {
  _DualBridgeNotifiable(
    this._backing, {
    required this.sourceIdentity,
    required String label,
  }) : debugLabel = label;

  final MutableSignal<int> _backing;

  @override
  final UniqueIdentityKey sourceIdentity;

  @override
  final String? debugLabel;

  @override
  int get version => _backing.version;

  @override
  int get value => _backing.value;

  @override
  void addListener(SignalListener listener) => _backing.addListener(listener);

  @override
  void removeListener(SignalListener listener) =>
      _backing.removeListener(listener);

  @override
  bool commitBatch() => _backing.commitBatch();

  @override
  void notifyBatchListeners() => _backing.notifyBatchListeners();

  @override
  void discardStaged() => _backing.discardStaged();
}
