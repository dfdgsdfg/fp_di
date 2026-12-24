import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

void main() {
  group('Signal.identityKey', () {
    test(
      'shares opaque UniqueIdentityKey between MutableSignal and readOnly',
      () {
        final a = MutableSignal<int>(1, debugLabel: 'counter');
        final b = MutableSignal<int>(1, debugLabel: 'counter');

        expect(a.identityKey, same(a.readOnly.identityKey));
        expect(a.identityKey, isNot(equals(b.identityKey)));
        expect(a.identityKey, isA<UniqueIdentityKey>());
        expect(a.identityKey, isNot(same(a)));
      },
    );

    test('deduplicates covariant SignalBridge views by sourceIdentity', () {
      final sharedKeyA = UniqueIdentityKey('sharedA');
      final sharedKeyB = UniqueIdentityKey('sharedB');
      final viewA1 = _Bridge<int>(1, sharedKeyA);
      final viewA2 = _Bridge<num>(1, sharedKeyA);
      final viewB1 = _Bridge<int>(1, sharedKeyB);
      final viewB2 = _Bridge<num>(1, sharedKeyB);

      expect(viewA1.identityKey, same(sharedKeyA));
      expect(viewA2.identityKey, same(sharedKeyA));
      expect(viewB1.identityKey, same(sharedKeyB));
      expect(viewB2.identityKey, same(sharedKeyB));
      expect(viewA1.identityKey, isNot(equals(viewB1.identityKey)));
    });

    test(
      'preserves debugLabel regardless of readOnly vs mutable call order',
      () {
        final counter = MutableSignal<int>(1, debugLabel: 'counter');
        final readOnlyKey = counter.readOnly.identityKey;
        final mutableKey = counter.identityKey;

        expect(readOnlyKey, same(mutableKey));
        expect(readOnlyKey.debugLabel, 'counter');
      },
    );

    test('supports const ConstantSignal instances stably', () {
      const constantA = ConstantSignal<int>(1, debugLabel: 'one');
      const constantB = ConstantSignal<int>(2, debugLabel: 'two');

      expect(constantA.identityKey, same(constantA.identityKey));
      expect(constantA.identityKey.debugLabel, 'one');
      expect(constantA.identityKey, isNot(equals(constantB.identityKey)));
    });

    test('aligns derived signal identityKey with SignalShapeGraph nodes', () {
      final left = MutableSignal<int>(1, debugLabel: 'left');
      final right = MutableSignal<int>(2, debugLabel: 'right');
      final sum = (
        left,
        right,
      ).zip.map((pair) => pair.$1 + pair.$2, debugLabel: 'sum');
      final mapped = sum.map((value) => value * 2, debugLabel: 'mapped');

      expect(mapped.identityKey, same(mapped.identityKey));
      expect(mapped.identityKey.debugLabel, 'mapped');
      final graph = SignalShapeGraph.of(mapped);
      final UniqueIdentityKey? rootKey = graph.root.identityKey;
      expect(rootKey?.debugLabel, 'mapped');
      final List<UniqueIdentityKey?> nodeIds = graph.nodes
          .map((n) => n.identityKey)
          .toList();
      expect(nodeIds, everyElement(isA<UniqueIdentityKey>()));
      expect(rootKey, same(mapped.identityKey));
      expect(
        nodeIds,
        containsAll([left.identityKey, right.identityKey, sum.identityKey]),
      );
    });

    test(
      'keeps derived and readOnly labels confluent regardless of call order',
      () {
        final unlabeled = MutableSignal<int>(1);
        final derived = unlabeled.map((v) => v + 1, debugLabel: 'derivedLabel');
        final derivedGraphFirst = SignalShapeGraph.of(derived);
        expect(derived.identityKey, same(derivedGraphFirst.root.identityKey));
        expect(derived.identityKey.debugLabel, 'derivedLabel');

        final readOnlyGraphFirst = SignalShapeGraph.of(unlabeled.readOnly);
        expect(readOnlyGraphFirst.root.label, 'MutableSignal<int>.readOnly');
        expect(
          readOnlyGraphFirst.root.identityKey,
          same(unlabeled.identityKey),
        );
        expect(unlabeled.identityKey.debugLabel, 'MutableSignal<int>');
      },
    );

    test('property: identityKey and debugLabel are invariant under arbitrary '
        'access and ShapeGraph order permutations', () {
      forAll(
        Gen.combine3(
          Gen.string(minLength: 1, maxLength: 8).nullable(),
          Gen.string(minLength: 1, maxLength: 8).nullable(),
          Gen.integer(min: 0, max: 119),
        ),
        ((String? srcLabel, String? derivedLabel, int permSeed) input) {
          final (srcLabel, derivedLabel, permSeed) = input;
          final a = MutableSignal<int>(1, debugLabel: srcLabel);
          final b = MutableSignal<int>(1, debugLabel: srcLabel);
          final derived = a.map((v) => v + 1, debugLabel: derivedLabel);
          final sharedKey = UniqueIdentityKey('bridgePerm');
          final bridgeInt = _Bridge<int>(1, sharedKey);
          final bridgeNum = _Bridge<num>(1, sharedKey);

          final expectedSrcLabel = srcLabel ?? 'MutableSignal<int>';
          final expectedDerivedLabel = derivedLabel ?? 'map<int, int>';

          late UniqueIdentityKey kMut;
          late UniqueIdentityKey kRo;
          late UniqueIdentityKey kDer;
          late UniqueIdentityKey kGraphRo;
          late UniqueIdentityKey kGraphDer;
          late UniqueIdentityKey kGraphDerSrc;

          final probes = <void Function()>[
            () => kMut = a.identityKey,
            () => kRo = a.readOnly.identityKey,
            () => kDer = derived.identityKey,
            () {
              final g = SignalShapeGraph.of(a.readOnly);
              expect(g.root.label, srcLabel ?? 'MutableSignal<int>.readOnly');
              kGraphRo = g.root.identityKey!;
            },
            () {
              final g = SignalShapeGraph.of(derived);
              kGraphDerSrc = g.nodes.first.identityKey!;
              kGraphDer = g.root.identityKey!;
            },
          ];

          final order = List<int>.generate(probes.length, (i) => i);
          var state = permSeed + 1;
          for (var i = order.length - 1; i > 0; i--) {
            state = (state * 1103515245 + 12345) & 0x7fffffff;
            final j = state % (i + 1);
            final tmp = order[i];
            order[i] = order[j];
            order[j] = tmp;
          }
          for (final idx in order) {
            probes[idx]();
          }

          expect(kRo, same(kMut));
          expect(kGraphRo, same(kMut));
          expect(kGraphDerSrc, same(kMut));
          expect(kGraphDer, same(kDer));
          expect(kMut.debugLabel, expectedSrcLabel);
          expect(kDer.debugLabel, expectedDerivedLabel);
          expect(a.identityKey, isNot(equals(b.identityKey)));
          expect(bridgeInt.identityKey, same(sharedKey));
          expect(bridgeNum.identityKey, same(sharedKey));

          a.dispose();
          b.dispose();
        },
        runs: 120,
        seed: 20261224,
      );
    });
  });
}

final class _Bridge<T> implements SignalBridge<T> {
  _Bridge(this.value, this.sourceIdentity);

  @override
  final T value;

  @override
  final UniqueIdentityKey sourceIdentity;

  @override
  String? get debugLabel => 'bridge';

  @override
  void addListener(SignalListener listener) {}

  @override
  void removeListener(SignalListener listener) {}
}
