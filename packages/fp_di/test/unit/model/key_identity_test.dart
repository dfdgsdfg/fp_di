import 'package:fp_di/contract.dart' as contract;
import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

void main() {
  group('fp_di direct IdentityKey hierarchy', () {
    test('TypedIdentityKey preserves equality and phantom type semantics', () {
      const plainInt = TypedIdentityKey<int>();
      const plainNum = TypedIdentityKey<num>();
      const namedInt = TypedIdentityKey<int>.named('a');
      const namedString = TypedIdentityKey<String>.named('a');
      const scopedInt = TypedIdentityKey<int>(ValueIdentityKey<String>('a'));

      expect(plainInt, const TypedIdentityKey<int>());
      expect(plainInt, isNot(equals(plainNum)));
      expect(namedInt, scopedInt);
      expect(namedInt, isNot(equals(namedString)));
      expect(namedInt, isNot(equals(plainInt)));
      expect(plainInt.needsName, isTrue);
      expect(namedInt.needsName, isFalse);
      expect(const TypedIdentityKey<Future<int>>().isUnreachable, isTrue);
      expect(plainInt.isUnreachable, isFalse);
    });

    test('separates all four public DI key kinds even with matching names', () {
      const plainKey = TypedIdentityKey<int>.named('set');
      const setKey = DiSetKey<int>(name: 'set');
      const mapKey = DiMapKey<int>(name: 'set');
      final entryKey = mapKey.entryKey('set');

      final keys = <IdentityKey>{plainKey, setKey, mapKey, entryKey};
      expect(keys, hasLength(4));

      const mapKeyOther = DiMapKey<int>(name: 'other');
      expect(entryKey, mapKey.entryKey('set'));
      expect(entryKey.key.hasPrefix(mapKey), isTrue);
      expect(
        entryKey.key.stripPrefix(mapKey),
        const ValueIdentityKey<String>('set'),
      );
      expect(entryKey, isNot(equals(mapKeyOther.entryKey('set'))));
      expect(setKey, isNot(equals(const DiSetKey<num>(name: 'set'))));
      expect(mapKey, isNot(equals(const DiMapKey<num>(name: 'set'))));
    });

    test(
      'supports non-String IdentityKey qualifiers directly in Scope',
      () async {
        final token = UniqueIdentityKey('tenant');
        final keyA = TypedIdentityKey<int>(
          token / const ValueIdentityKey('id'),
        );
        final keyB = TypedIdentityKey<int>(
          UniqueIdentityKey('tenant') / const ValueIdentityKey('id'),
        );

        final scope = Scope(
          module: Module(
            components: [
              Component<int>.value(value: 1, key: keyA),
              Component<int>.value(value: 2, key: keyB),
            ],
          ),
        );
        await scope.initialize();
        expect(scope.get<int>(key: keyA), 1);
        expect(scope.get<int>(key: keyB), 2);
        await scope.dispose();
      },
    );

    test('fp_di/contract.dart re-exports IdentityKey and TypedIdentityKey', () {
      const contract.IdentityKey idKey = contract.TypedIdentityKey<int>();
      expect(idKey, const TypedIdentityKey<int>(IdentityKey.root));
    });

    test(
      'resolves hierarchical instance names via typed<T>(), scoped, and under',
      () async {
        const payments = ValueIdentityKey('payments');
        const analytics = ValueIdentityKey('analytics');
        const primary = ValueIdentityKey('primary');

        final viaPath = (payments / primary).typed<String>();
        final viaScoped = const TypedIdentityKey<String>()
            .scoped(payments)
            .scoped(primary);
        final viaUnder = const TypedIdentityKey<String>.named(
          'primary',
        ).under(payments);
        final analyticsKey = (analytics / primary).typed<String>();
        final intKey = (payments / primary).typed<int>();

        expect(viaPath, viaScoped);
        expect(viaScoped, viaUnder);
        expect(intKey.needsName, isFalse);

        final consumerKey = (payments / const ValueIdentityKey('consumer'))
            .typed<String>();

        final scope = Scope(
          module: Module(
            components: [
              Component<String>.value(value: 'pay-endpoint', key: viaPath),
              Component<String>.value(
                value: 'analytics-endpoint',
                key: analyticsKey,
              ),
              Component<String>(
                key: consumerKey,
                dependency: Dependency.require<String>(
                  key: viaUnder,
                ).map((endpoint) => 'client($endpoint)'),
              ),
            ],
          ),
        );
        await scope.initialize();
        expect(scope.get<String>(key: viaScoped), 'pay-endpoint');
        expect(scope.get<String>(key: analyticsKey), 'analytics-endpoint');
        expect(scope.get<String>(key: consumerKey), 'client(pay-endpoint)');
        await scope.dispose();
      },
    );
  });
}
