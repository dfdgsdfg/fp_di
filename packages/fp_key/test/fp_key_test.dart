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

final class _TypedChild<T> extends TypedIdentityKey<T> {
  const _TypedChild([super.key]);

  const _TypedChild.named(super.name) : super.named();
}

Type _typeOf<T>() => T;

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

    test('IdentityKey.fromSegments builds canonical keys in linear pass', () {
      const a = ValueIdentityKey('a');
      const b = ValueIdentityKey('b');
      const c = ValueIdentityKey('c');

      expect(IdentityKey.fromSegments(const []), IdentityKey.root);
      expect(
        IdentityKey.fromSegments(const [IdentityKey.root, IdentityKey.root]),
        IdentityKey.root,
      );
      expect(
        IdentityKey.fromSegments(const [IdentityKey.root, a, IdentityKey.root]),
        same(a),
      );
      final chained = a / b / c;
      final linear = IdentityKey.fromSegments([
        IdentityKey.root,
        a / b,
        IdentityKey.root,
        c,
      ]);
      expect(linear, chained);
      expect(linear.hashCode, chained.hashCode);
      expect(linear.hasPrefix(a / b), isTrue);
      expect(linear.stripPrefix(a / b), c);
    });

    test('ValueIdentityKey.mapValue and TypedIdentityKey.mapType preserve '
        'reified types', () {
      final typedInt = const ValueIdentityKey<int>(
        7,
      ).mapValue(<T>(T v) => (T, v));
      expect(typedInt, (int, 7));

      final typedNull = const ValueIdentityKey<String?>(
        null,
      ).mapValue(<T>(T v) => (T, v));
      expect(typedNull, (_typeOf<String?>(), null));

      final typedObj = const ValueIdentityKey<Object?>(
        7,
      ).mapValue(<T>(T v) => (T, v));
      expect(typedObj, (_typeOf<Object?>(), 7));

      expect(
        const TypedIdentityKey<int>.named('port').mapType(<T>() => T),
        int,
      );
      expect(
        const TypedIdentityKey<List<String>>().mapType(<T>() => T),
        _typeOf<List<String>>(),
      );
      expect(
        const TypedIdentityKey<String?>.named('opt').mapType(<T>() => T),
        _typeOf<String?>(),
      );
    });

    test('null payloads maintain equality and species disjointness', () {
      const valStringNull = ValueIdentityKey<String?>(null);
      const valObjNull = ValueIdentityKey<Object?>(null);
      const objNullA = ObjectIdentityKey(null);
      const objNullB = ObjectIdentityKey(null);

      expect(valStringNull, valObjNull);
      expect(valStringNull.hashCode, valObjNull.hashCode);
      expect(objNullA, objNullB);
      expect(objNullA.hashCode, objNullB.hashCode);
      expect(valObjNull == objNullA, isFalse);
      expect(objNullA == valObjNull, isFalse);
    });

    test('TypedIdentityKey subclass disjointness and nested inner keys', () {
      const childNamed = _TypedChild<int>.named('x');
      const childVal = _TypedChild<int>(ValueIdentityKey('x'));
      const baseNamed = TypedIdentityKey<int>.named('x');
      const childNum = _TypedChild<num>.named('x');

      expect(childNamed, childVal);
      expect(childNamed.hashCode, childVal.hashCode);
      expect(childNamed == baseNamed, isFalse);
      expect(baseNamed == childNamed, isFalse);
      expect(childNamed == childNum, isFalse);

      const a = ValueIdentityKey('a');
      const b = ValueIdentityKey('b');
      final scopedA = TypedIdentityKey<int>(a / b);
      final scopedB = TypedIdentityKey<int>(a / b);
      expect(scopedA, scopedB);
      expect(scopedA.hashCode, scopedB.hashCode);
      expect(scopedA.key, a / b);

      final unique = UniqueIdentityKey('u');
      final uniqueKeyA = TypedIdentityKey<int>(unique);
      final uniqueKeyB = TypedIdentityKey<int>(unique);
      final otherUniqueKey = TypedIdentityKey<int>(UniqueIdentityKey('u'));
      expect(uniqueKeyA, uniqueKeyB);
      expect(uniqueKeyA.hashCode, uniqueKeyB.hashCode);
      expect(uniqueKeyA == otherUniqueKey, isFalse);
    });

    test('toString formats all six species', () {
      final box = _Box(1);
      final unlabeled = UniqueIdentityKey();
      final labeled = UniqueIdentityKey('auth');
      const a = ValueIdentityKey('a');
      const b = ValueIdentityKey('b');

      expect(IdentityKey.root.toString(), 'IdentityKey.root');
      expect(a.toString(), 'ValueIdentityKey(a)');
      expect(
        ObjectIdentityKey(box).toString(),
        'ObjectIdentityKey(#${identityHashCode(box)})',
      );
      expect(
        unlabeled.toString(),
        'UniqueIdentityKey#${identityHashCode(unlabeled)}',
      );
      expect(labeled.toString(), 'UniqueIdentityKey(auth)');
      expect((a / b).toString(), 'ValueIdentityKey(a) / ValueIdentityKey(b)');
      expect(const TypedIdentityKey<int>().toString(), 'TypedIdentityKey<int>');
      expect(
        const TypedIdentityKey<int>.named('port').toString(),
        'TypedIdentityKey<int>(port)',
      );
      expect(
        TypedIdentityKey<int>(a / b).toString(),
        'TypedIdentityKey<int>(ValueIdentityKey(a) / ValueIdentityKey(b))',
      );
    });

    test(
      'segments returns canonical unmodifiable lists across all six species',
      () {
        const a = ValueIdentityKey('a');
        const b = ValueIdentityKey('b');
        final obj = ObjectIdentityKey(_Box(1));
        final uniq = UniqueIdentityKey('u');
        final scoped = a / b;
        const typed = TypedIdentityKey<int>.named('port');

        expect(IdentityKey.root.segments, isEmpty);
        expect(a.segments, [a]);
        expect(obj.segments, [obj]);
        expect(uniq.segments, [uniq]);
        expect(scoped.segments, [a, b]);
        expect(typed.segments, [typed]);

        for (final key in <IdentityKey>[
          IdentityKey.root,
          a,
          obj,
          uniq,
          scoped,
          typed,
        ]) {
          expect(() => key.segments.add(a), throwsUnsupportedError);
        }
      },
    );

    test(
      'IdentityKey.fromSegments accepts lazy iterables with mixed species',
      () {
        final box = _Box(9);
        final uniq = UniqueIdentityKey('tok');
        const a = ValueIdentityKey('a');
        const b = ValueIdentityKey('b');
        const typed = TypedIdentityKey<int>.named('p');

        Iterable<IdentityKey> lazy() sync* {
          yield IdentityKey.root;
          yield ObjectIdentityKey(box);
          yield uniq;
          yield typed;
          yield IdentityKey.root;
          yield a / b;
        }

        final actual = IdentityKey.fromSegments(lazy());
        final folded = lazy().fold(IdentityKey.root, (acc, next) => acc / next);

        expect(actual, folded);
        expect(actual.hashCode, folded.hashCode);
        expect(() => actual.segments.add(a), throwsUnsupportedError);
      },
    );

    test(
      'IdentityKey.typed, TypedIdentityKey.scoped, and '
      'TypedIdentityKey.under preserve phantom type under monoid actions',
      () {
        const payments = ValueIdentityKey('payments');
        const primary = ValueIdentityKey('primary');
        const port = ValueIdentityKey('port');

        expect(IdentityKey.root.typed<int>(), const TypedIdentityKey<int>());
        expect(port.typed<int>(), const TypedIdentityKey<int>.named('port'));

        const base = TypedIdentityKey<int>.named('port');
        expect(base.scoped(IdentityKey.root), same(base));
        expect(base.under(IdentityKey.root), same(base));

        final rightNested = base.scoped(payments).scoped(primary);
        final rightDirect = base.scoped(payments / primary);
        expect(rightNested, rightDirect);
        expect(rightNested.hashCode, rightDirect.hashCode);

        final leftNested = base.under(payments).under(primary);
        final leftDirect = base.under(primary / payments);
        expect(leftNested, leftDirect);
        expect(leftNested.hashCode, leftDirect.hashCode);

        expect(
          base.under(payments).scoped(primary),
          base.scoped(primary).under(payments),
        );

        final fromNamespace = (payments / primary).typed<int>();
        final fromScoped = const TypedIdentityKey<int>()
            .scoped(payments)
            .scoped(primary);
        final fromUnder = const TypedIdentityKey<int>.named(
          'primary',
        ).under(payments);
        expect(fromNamespace, fromScoped);
        expect(fromScoped, fromUnder);
        expect(fromNamespace.hashCode, fromScoped.hashCode);
        expect(fromScoped.hashCode, fromUnder.hashCode);

        expect(fromNamespace.valueType, int);
        expect(fromNamespace == (payments / primary).typed<num>(), isFalse);
        expect(fromNamespace == (payments / primary).typed<Object?>(), isFalse);
      },
    );

    test(
      'TypedIdentityKey subclass overriding scoped and under preserves carrier '
      'closure and faithfulness',
      () {
        const tenant = ValueIdentityKey('acme');
        const region = ValueIdentityKey('eu');
        const sub = _SubTypedKey<int>.named('port');
        const plain = TypedIdentityKey<int>.named('port');

        expect(sub == plain, isFalse);
        final scopedSub = sub.scoped(tenant);
        final underSub = sub.under(region);
        final scopedPlain = plain.scoped(tenant);
        final underPlain = plain.under(region);

        expect(scopedSub, isA<_SubTypedKey<int>>());
        expect(underSub, isA<_SubTypedKey<int>>());
        expect(scopedSub, isNot(equals(scopedPlain)));
        expect(underSub, isNot(equals(underPlain)));
        expect(
          sub.under(region).scoped(tenant),
          sub.scoped(tenant).under(region),
        );
      },
    );
  });
}

final class _SubTypedKey<T> extends TypedIdentityKey<T> {
  const _SubTypedKey([super.key]);

  const _SubTypedKey.named(super.name) : super.named();

  @override
  _SubTypedKey<T> scoped(IdentityKey qualifier) =>
      qualifier is RootIdentityKey ? this : _SubTypedKey<T>(key / qualifier);

  @override
  _SubTypedKey<T> under(IdentityKey prefix) =>
      prefix is RootIdentityKey ? this : _SubTypedKey<T>(prefix / key);
}
