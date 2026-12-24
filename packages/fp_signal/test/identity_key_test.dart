import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';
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
