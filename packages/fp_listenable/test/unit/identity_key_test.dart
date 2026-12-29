import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/tooling.dart';
import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';

void main() {
  group('fp_listenable IdentityKey integration', () {
    test('external ValueNotifier covariant views share UniqueIdentityKey', () {
      final notifier = ValueNotifier<int>(7);
      final directKey = notifier.identityKey;
      final asInt = notifier.asSignal();
      final asObj = (notifier as ValueListenable<Object?>).asSignal();

      expect(
        (asInt as SignalBridge<int>).sourceIdentity,
        isA<UniqueIdentityKey>(),
      );
      expect(directKey, same(asInt.identityKey));
      expect(asInt.identityKey, same(asObj.identityKey));

      final plainGraph = ValueShapeGraph.of(notifier);
      final bridgedGraph = ValueShapeGraph.of(asInt.asValueListenable());
      final UniqueIdentityKey? nodeKey = plainGraph.root.identityKey;
      expect(nodeKey, same(directKey));
      expect(bridgedGraph.root.identityKey, same(asInt.identityKey));

      final roundTripped = directKey.toLocalKey().tryToIdentityKey();
      expect(roundTripped, same(directKey));

      notifier.dispose();
    });

    test(
      'plain ValueNotifier key matches regardless of asSignal call order',
      () {
        final notifier = ValueNotifier<int>(42);
        final asSignalKey = notifier.asSignal().identityKey;
        final directKey = notifier.identityKey;
        final graphKey = ValueShapeGraph.of(notifier).root.identityKey;

        expect(directKey, same(asSignalKey));
        expect(graphKey, same(asSignalKey));

        notifier.dispose();
      },
    );

    test('bridged Signal asValueListenable preserves backing identityKey', () {
      final mutable = MutableSignal<int>(1, debugLabel: 'domainCounter');
      final bridged = mutable.asValueListenable();
      final bridgedReadOnly = mutable.readOnly.asValueListenable();

      expect(bridged.identityKey, same(mutable.identityKey));
      expect(bridgedReadOnly.identityKey, same(mutable.readOnly.identityKey));
      expect(bridged.identityKey.debugLabel, 'domainCounter');

      mutable.dispose();
    });

    test('disambiguates identityKey with both fp_signal and fp_listenable', () {
      final counter = BatchValueNotifier<int>(10, debugLabel: 'counter');
      final SignalValueListenable<int> asInterface = counter.readOnly;
      final mapped = counter.map((v) => v + 1, debugLabel: 'plusOne');
      const constant = ConstantValueListenable<int>(3, debugLabel: 'const3');
      final pureSignal = Signals.constant<int>(5, debugLabel: 'pure5');

      expect(counter.identityKey, same(counter.readOnly.identityKey));
      expect(asInterface.identityKey, same(counter.identityKey));
      expect(counter.identityKey, same(counter.asSignal().identityKey));
      expect(mapped.identityKey, isA<UniqueIdentityKey>());
      expect(constant.identityKey.debugLabel, 'const3');
      expect(pureSignal.identityKey.debugLabel, 'pure5');
      expect(
        pureSignal.asValueListenable().identityKey,
        same(pureSignal.identityKey),
      );

      final graph = ValueShapeGraph.of(mapped);
      final UniqueIdentityKey? rootKey = graph.root.identityKey;
      expect(rootKey, same(mapped.identityKey));
      expect(graph.nodes.first.identityKey, same(counter.identityKey));

      final roundTripped = counter.identityKey.toLocalKey().tryToIdentityKey();
      expect(roundTripped, same(counter.identityKey));

      counter.dispose();
    });

    test('property: listenable/signal identityKey, covariant adapters, '
        'ShapeGraph, and LocalKey round-trip are order invariant', () {
      forAll(
        Gen.combine2(
          Gen.string(minLength: 1, maxLength: 8).nullable(),
          Gen.integer(min: 0, max: 119),
        ),
        ((String? label, int permSeed) input) {
          final (label, permSeed) = input;
          final plain = _TrackedNotifier<int>(7);
          final bvn = BatchValueNotifier<int>(10, debugLabel: label);
          final pure = MutableSignal<int>(20, debugLabel: label);
          final derived = bvn.map((v) => v + 1, debugLabel: label);

          late UniqueIdentityKey pDirect;
          late UniqueIdentityKey pAsInt;
          late UniqueIdentityKey pAsObj;
          late UniqueIdentityKey pGraph;

          final plainSteps = <void Function()>[
            () => pDirect = plain.identityKey,
            () => pAsInt = plain.asSignal().identityKey,
            () => pAsObj = (plain as ValueListenable<Object?>)
                .asSignal()
                .identityKey,
            () => pGraph = ValueShapeGraph.of(plain).root.identityKey!,
          ];

          final order = List<int>.generate(plainSteps.length, (i) => i);
          var s = permSeed + 1;
          for (var i = order.length - 1; i > 0; i--) {
            s = (s * 1103515245 + 12345) & 0x7fffffff;
            final j = s % (i + 1);
            final t = order[i];
            order[i] = order[j];
            order[j] = t;
          }
          for (final idx in order) {
            plainSteps[idx]();
          }

          expect(plain.isListened, isFalse);
          expect(pDirect, same(pAsInt));
          expect(pAsInt, same(pAsObj));
          expect(pGraph, same(pDirect));
          expect(pDirect.toLocalKey().tryToIdentityKey(), same(pDirect));

          expect(bvn.identityKey, same(bvn.readOnly.identityKey));
          expect(bvn.identityKey, same(bvn.asSignal().identityKey));
          expect(
            ValueShapeGraph.of(derived).root.identityKey,
            same(derived.identityKey),
          );
          expect(pure.asValueListenable().identityKey, same(pure.identityKey));
          expect(
            pure.readOnly.asValueListenable().identityKey,
            same(pure.identityKey),
          );
          expect(
            pure.identityKey.toLocalKey().tryToIdentityKey(),
            same(pure.identityKey),
          );
          expect(bvn.identityKey, isNot(equals(pDirect)));

          plain.dispose();
          bvn.dispose();
          pure.dispose();
        },
        runs: 100,
        seed: 20261224,
      );
    });
  });
}

final class _TrackedNotifier<T> extends ValueNotifier<T> {
  _TrackedNotifier(super.value);

  bool get isListened => hasListeners;
}
