import 'package:fp_key/fp_key.dart';
import 'package:test/test.dart';

final class _Box {
  _Box(this.value);
  final int value;

  @override
  bool operator ==(Object other) => other is _Box && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

final class _NominalChild extends UniqueIdentityKey {
  _NominalChild([super.debugLabel]);
}

void main() {
  group('IdentityKey algebraic laws', () {
    test('free monoid laws under / and IdentityKey.root', () {
      const a = ValueIdentityKey('a');
      const b = ValueIdentityKey('b');
      const c = ValueIdentityKey('c');

      expect(IdentityKey.root / a, a);
      expect(a / IdentityKey.root, a);
      expect(IdentityKey.root / IdentityKey.root, same(IdentityKey.root));

      final left = (a / b) / c;
      final right = a / (b / c);
      expect(left, right);
      expect(left.hashCode, right.hashCode);
      expect(left.segments, [a, b, c]);

      expect(() => left.segments.add(a), throwsUnsupportedError);
    });

    test('hasPrefix and stripPrefix invert / composition', () {
      const a = ValueIdentityKey('a');
      const b = ValueIdentityKey('b');
      const c = ValueIdentityKey('c');
      const d = ValueIdentityKey('d');

      final full = a / b / c;
      expect(full.hasPrefix(IdentityKey.root), isTrue);
      expect(full.hasPrefix(a), isTrue);
      expect(full.hasPrefix(a / b), isTrue);
      expect(full.hasPrefix(full), isTrue);
      expect(full.hasPrefix(b), isFalse);
      expect(full.hasPrefix(a / d), isFalse);
      expect(full.hasPrefix(a / b / c / d), isFalse);

      expect(full.stripPrefix(IdentityKey.root), full);
      expect(full.stripPrefix(a), b / c);
      expect(full.stripPrefix(a / b), c);
      expect(full.stripPrefix(full), IdentityKey.root);
      expect(full.stripPrefix(b), isNull);
    });

    test('disjoint key species and identity semantics', () {
      final box1 = _Box(1);
      final box2 = _Box(1);
      expect(box1, box2);
      expect(identical(box1, box2), isFalse);

      // ValueIdentityKey uses == and ignores static type parameter variance.
      const ValueIdentityKey<int> typedInt = ValueIdentityKey<int>(7);
      const ValueIdentityKey<Object?> erasedInt = ValueIdentityKey<Object?>(7);
      expect(typedInt, erasedInt);
      expect(typedInt.hashCode, erasedInt.hashCode);

      // ObjectIdentityKey uses identical().
      expect(ObjectIdentityKey(box1), ObjectIdentityKey(box1));
      expect(ObjectIdentityKey(box1) == ObjectIdentityKey(box2), isFalse);

      // UniqueIdentityKey is nominal per instance even with identical labels.
      final u1 = UniqueIdentityKey('auth');
      final u2 = UniqueIdentityKey('auth');
      expect(u1, u1);
      expect(u1 == u2, isFalse);

      final n1 = _NominalChild('lane');
      final n2 = _NominalChild('lane');
      expect(n1 == n2, isFalse);

      // Disjointness across species even wrapping the same value.
      expect(const ValueIdentityKey('x') == ObjectIdentityKey('x'), isFalse);
      expect(const ValueIdentityKey('x') == UniqueIdentityKey('x'), isFalse);
      expect(ObjectIdentityKey(u1) == u1, isFalse);
    });

    test('TypedIdentityKey preserves exact phantom type identity', () {
      const k1 = TypedIdentityKey<int>(ValueIdentityKey('port'));
      const k2 = TypedIdentityKey<int>.named('port');
      const k2b = TypedIdentityKey<int>.named('port');
      const kOtherName = TypedIdentityKey<int>.named('host');
      const kObj = TypedIdentityKey<int>(ObjectIdentityKey('port'));
      const kDefault = TypedIdentityKey<int>();
      const kNum = TypedIdentityKey<num>.named('port');
      const kDyn = TypedIdentityKey<Object?>.named('port');

      expect(k1, k2);
      expect(k2, k1);
      expect(k2, k2b);
      expect(k1.hashCode, k2.hashCode);
      expect(k2.hashCode, k2b.hashCode);
      expect(k1.valueType, int);
      expect(k1.toString(), 'TypedIdentityKey<int>(port)');
      expect(kDefault.toString(), 'TypedIdentityKey<int>');
      expect(kDefault, const TypedIdentityKey<int>(IdentityKey.root));
      expect(k2 == kOtherName, isFalse);
      expect(k2 == kObj, isFalse);
      expect(kObj == k2, isFalse);
      expect(k1 == kNum, isFalse);
      expect(k1 == kDyn, isFalse);
      expect(k1 == kDefault, isFalse);
      expect(k1 == const ValueIdentityKey('port'), isFalse);
    });
  });
}
