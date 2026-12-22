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
      final sharedRaw = Object();
      final rawInt = _Bridge<int>(1, sharedRaw);
      final rawNum = _Bridge<num>(1, sharedRaw);
      final sharedKey = UniqueIdentityKey('shared');
      final keyedInt = _Bridge<int>(1, sharedKey);
      final keyedNum = _Bridge<num>(1, sharedKey);

      expect(rawInt.identityKey, same(rawNum.identityKey));
      expect(keyedInt.identityKey, same(sharedKey));
      expect(keyedNum.identityKey, same(sharedKey));
      expect(rawInt.identityKey, isNot(equals(keyedInt.identityKey)));
    });

    test('supports const ConstantSignal instances stably', () {
      final constantA = Signals.constant<int>(1, debugLabel: 'one');
      final constantB = Signals.constant<int>(2, debugLabel: 'two');

      expect(constantA.identityKey, same(constantA.identityKey));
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
      final graph = SignalShapeGraph.of(mapped);
      final nodeIds = graph.nodes.map((n) => n.identityKey).toList();
      expect(nodeIds, everyElement(isA<UniqueIdentityKey>()));
      expect(graph.root.identityKey, same(mapped.identityKey));
      expect(
        nodeIds,
        containsAll([left.identityKey, right.identityKey, sum.identityKey]),
      );
    });
  });
}

final class _Bridge<T> implements SignalBridge<T> {
  _Bridge(this.value, this.sourceIdentity);

  @override
  final T value;

  @override
  final Object sourceIdentity;

  @override
  String? get debugLabel => 'bridge';

  @override
  void addListener(SignalListener listener) {}

  @override
  void removeListener(SignalListener listener) {}
}
