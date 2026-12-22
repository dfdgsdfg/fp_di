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
  });
}
