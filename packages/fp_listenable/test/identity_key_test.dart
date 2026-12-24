import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/tooling.dart';

void main() {
  group('fp_listenable IdentityKey integration', () {
    test('external ValueNotifier covariant views share UniqueIdentityKey', () {
      final notifier = ValueNotifier<int>(7);
      final asInt = notifier.asSignal();
      final asObj = (notifier as ValueListenable<Object?>).asSignal();

      expect(
        (asInt as SignalBridge<int>).sourceIdentity,
        isA<UniqueIdentityKey>(),
      );
      expect(asInt.identityKey, same(asObj.identityKey));

      final plainGraph = ValueShapeGraph.of(notifier);
      final bridgedGraph = ValueShapeGraph.of(asInt.asValueListenable());
      expect(plainGraph.root.identityKey, same(asInt.identityKey));
      expect(bridgedGraph.root.identityKey, same(asInt.identityKey));

      notifier.dispose();
    });

    test('BatchValueNotifier identityKey round-trips through LocalKey', () {
      final counter = BatchValueNotifier<int>(10, debugLabel: 'counter');
      final mapped = counter.map((v) => v + 1, debugLabel: 'plusOne');

      expect(counter.identityKey, same(counter.readOnly.identityKey));
      expect(counter.identityKey, same(counter.asSignal().identityKey));

      final graph = ValueShapeGraph.of(mapped);
      expect(graph.root.identityKey, same(mapped.identityKey));
      expect(graph.nodes.first.identityKey, same(counter.identityKey));

      final roundTripped = counter.identityKey.toLocalKey().tryToIdentityKey();
      expect(roundTripped, same(counter.identityKey));

      counter.dispose();
    });
  });
}
