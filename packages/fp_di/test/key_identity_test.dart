import 'package:fp_di/contract.dart' as contract;
import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

void main() {
  group('DiKeyBase.identityKey', () {
    test('preserves equality and phantom type semantics', () {
      const plainInt = DiKey<int>();
      const plainNum = DiKey<num>();
      const namedInt = DiKey<int>(name: 'a');
      const namedString = DiKey<String>(name: 'a');

      expect(plainInt.identityKey, const DiKey<int>().identityKey);
      expect(plainInt.identityKey, isA<TypedIdentityKey<int>>());
      expect(plainInt.identityKey, isNot(equals(plainNum.identityKey)));
      expect(namedInt.identityKey, const DiKey<int>(name: 'a').identityKey);
      expect(namedInt.identityKey, isNot(equals(namedString.identityKey)));
      expect(namedInt.identityKey, isNot(equals(plainInt.identityKey)));
    });

    test('separates all four public DI key kinds even with matching names', () {
      const plainKey = DiKey<int>(name: 'set');
      const setKey = DiSetKey<int>(name: 'set');
      const mapKey = DiMapKey<int>(name: 'set');
      final entryKey = mapKey.entryKey('set');

      final keys = <IdentityKey>{
        plainKey.identityKey,
        setKey.identityKey,
        mapKey.identityKey,
        entryKey.identityKey,
      };
      expect(keys, hasLength(4));

      const mapKeyOther = DiMapKey<int>(name: 'other');
      expect(entryKey.identityKey, mapKey.entryKey('set').identityKey);
      expect(
        entryKey.identityKey,
        isNot(equals(mapKeyOther.entryKey('set').identityKey)),
      );
      expect(
        setKey.identityKey,
        isNot(equals(const DiSetKey<num>(name: 'set').identityKey)),
      );
      expect(
        mapKey.identityKey,
        isNot(equals(const DiMapKey<num>(name: 'set').identityKey)),
      );
    });

    test('fp_di/contract.dart re-exports IdentityKey and TypedIdentityKey', () {
      const contract.IdentityKey idKey = contract.TypedIdentityKey<int>(
        contract.IdentityKey.root,
      );
      expect(idKey, const DiKey<int>().identityKey);
    });
  });
}
