import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';
import 'package:temporal_prop/temporal_prop.dart';

const _seed = 0x4b455902;
const _runs = 250;
const _strings = <String>['', '/', 'a', 'port', '한글', '🔑'];

final class _Box {
  _Box(this.id);
  final int id;

  @override
  bool operator ==(Object other) => other is _Box && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => '_Box($id)';
}

final class _Token extends UniqueIdentityKey {
  _Token([super.debugLabel]);
}

final class _CustomLocalKey extends LocalKey {
  const _CustomLocalKey(this.code);
  final int code;

  @override
  bool operator ==(Object other) =>
      other is _CustomLocalKey && other.code == code;

  @override
  int get hashCode => code.hashCode;

  @override
  String toString() => '_CustomLocalKey($code)';
}

final class _Pool {
  _Pool()
    : boxes = List<_Box>.generate(4, _Box.new),
      uniqueKeys = List<UniqueKey>.generate(4, (_) => UniqueKey()),
      tokens = <UniqueIdentityKey>[
        UniqueIdentityKey('t0'),
        UniqueIdentityKey(),
        _Token('tok'),
      ];

  final List<_Box> boxes;
  final List<UniqueKey> uniqueKeys;
  final List<UniqueIdentityKey> tokens;
}

Gen<String> _genString() => Gen.constantFrom(_strings);

Gen<LocalKey> _genExternalLocalKey(_Pool pool) => Gen.frequency<LocalKey>([
  (2, Gen.integer(min: 0, max: 3).map(ValueKey<int>.new)),
  (2, Gen.integer(min: 0, max: 3).map(ValueKey<Object?>.new)),
  (2, _genString().map(ValueKey<String>.new)),
  (
    1,
    Gen.combine2(
      Gen.boolean(),
      _genString(),
    ).map((t) => ValueKey<String?>(t.$1 ? null : t.$2)),
  ),
  (2, Gen.constantFrom(pool.boxes).map(ObjectKey.new)),
  (2, Gen.constantFrom<LocalKey>(pool.uniqueKeys)),
  (2, Gen.integer(min: 0, max: 3).map(_CustomLocalKey.new)),
]);

IdentityKey _buildTyped({
  required int typeTag,
  required bool useNamed,
  required String name,
  required IdentityKey inner,
}) => switch (typeTag) {
  0 =>
    useNamed ? TypedIdentityKey<int>.named(name) : TypedIdentityKey<int>(inner),
  1 =>
    useNamed
        ? TypedIdentityKey<String>.named(name)
        : TypedIdentityKey<String>(inner),
  _ =>
    useNamed
        ? TypedIdentityKey<Object?>.named(name)
        : TypedIdentityKey<Object?>(inner),
};

Gen<IdentityKey> _genLeafAtomic(_Pool pool) => Gen.frequency<IdentityKey>([
  (1, Gen.constant<IdentityKey>(IdentityKey.root)),
  (2, Gen.integer(min: -1, max: 3).map(ValueIdentityKey<int>.new)),
  (2, Gen.integer(min: -1, max: 3).map(ValueIdentityKey<Object?>.new)),
  (2, _genString().map(ValueIdentityKey<String>.new)),
  (1, Gen.boolean().map(ValueIdentityKey<bool>.new)),
  (
    1,
    Gen.combine2(
      Gen.boolean(),
      _genString(),
    ).map((t) => ValueIdentityKey<String?>(t.$1 ? null : t.$2)),
  ),
  (
    1,
    Gen.integer(
      min: 0,
      max: pool.boxes.length - 1,
    ).map((i) => ValueIdentityKey<_Box>(_Box(i))),
  ),
  (2, _genExternalLocalKey(pool).map(ValueIdentityKey<LocalKey>.new)),
  (2, Gen.constantFrom(pool.boxes).map(ObjectIdentityKey.new)),
  (1, Gen.constant<IdentityKey>(const ObjectIdentityKey(null))),
  (1, _genExternalLocalKey(pool).map(ObjectIdentityKey.new)),
  (1, Gen.constantFrom(pool.tokens).map(ObjectIdentityKey.new)),
  (3, Gen.constantFrom<IdentityKey>(pool.tokens)),
  (
    1,
    Gen.combine2(
      Gen.boolean(),
      _genString(),
    ).map((t) => UniqueIdentityKey(t.$1 ? t.$2 : null)),
  ),
  (
    2,
    Gen.combine3(Gen.integer(min: 0, max: 2), Gen.boolean(), _genString()).map(
      (t) => _buildTyped(
        typeTag: t.$1,
        useNamed: t.$2,
        name: t.$3,
        inner: ValueIdentityKey<String>(t.$3),
      ),
    ),
  ),
]);

Gen<IdentityKey> _genKey(_Pool pool, {int maxDepth = 3}) {
  final leaf = _genLeafAtomic(pool);
  return Gen.recursive<IdentityKey>(
    base: leaf,
    maxDepth: maxDepth,
    step: (self, _) => Gen.frequency<IdentityKey>([
      (4, leaf),
      (1, self.map(ValueIdentityKey<IdentityKey>.new)),
      (1, self.map((k) => ValueIdentityKey<LocalKey>(k.toLocalKey()))),
      (
        2,
        Gen.combine3(Gen.integer(min: 0, max: 2), _genString(), self).map(
          (t) => _buildTyped(
            typeTag: t.$1,
            useNamed: false,
            name: t.$2,
            inner: t.$3,
          ),
        ),
      ),
      (
        3,
        Gen.list<IdentityKey>(
          self,
          minLength: 0,
          maxLength: 3,
        ).map(IdentityKey.fromSegments),
      ),
    ]),
  );
}

IdentityKey _rebuildEquivalent(IdentityKey key, int variantBits) {
  final flip = (variantBits & 1) != 0;
  final nextBits = variantBits >> 1;
  return switch (key) {
    RootIdentityKey() => IdentityKey.root,
    final ValueIdentityKey<Object?> v =>
      flip
          ? ValueIdentityKey<Object?>(v.value)
          : v.mapValue<IdentityKey>(<V>(V raw) => ValueIdentityKey<V>(raw)),
    final ObjectIdentityKey o => ObjectIdentityKey(o.value),
    final UniqueIdentityKey u => u,
    final ScopedIdentityKey s => IdentityKey.fromSegments(<IdentityKey>[
      IdentityKey.root,
      for (var i = 0; i < s.segments.length; i++)
        _rebuildEquivalent(s.segments[i], nextBits ^ i),
    ]),
    final TypedIdentityKey<Object?> typed => typed.mapType<IdentityKey>(<T>() {
      final inner = typed.key;
      if (inner is ValueIdentityKey<Object?> && inner.value is String && flip) {
        return TypedIdentityKey<T>.named(inner.value! as String);
      }
      return TypedIdentityKey<T>(_rebuildEquivalent(inner, nextBits));
    }),
  };
}

void main() {
  group('fp_key_flutter LocalKey bridge properties (forAll, seed=$_seed)', () {
    test(
      'universal congruence holds: a == b <=> a.toLocalKey() == b.toLocalKey()',
      () {
        final pool = _Pool();
        final keyGen = _genKey(pool);

        forAll(
          Gen.combine4(
            keyGen,
            keyGen,
            Gen.integer(min: 0, max: 255),
            Gen.integer(min: -5, max: 4),
          ),
          (quad) {
            final (base, other, bits, n) = quad;
            final eq = _rebuildEquivalent(base, bits);

            expect(base, eq);
            expect(base.toLocalKey(), eq.toLocalKey());
            expect(base.toLocalKey().hashCode, eq.toLocalKey().hashCode);

            final la = base.toLocalKey();
            final lb = other.toLocalKey();
            expect(la == lb, base == other);
            if (base == other) {
              expect(la.hashCode, lb.hashCode);
            }

            // Parity: ValueIdentityKey<int> vs ValueIdentityKey<Object?>.
            final covA = ValueIdentityKey<int>(n).toLocalKey();
            final covB = ValueIdentityKey<Object?>(n).toLocalKey();
            expect(covA, covB);
            expect(covA.hashCode, covB.hashCode);

            // Nested carrier inside ValueIdentityKey<LocalKey> never collides.
            final wrappedMeta = ValueIdentityKey<LocalKey>(covA);
            expect(wrappedMeta.toLocalKey() == covA, isFalse);
            expect(wrappedMeta.toLocalKey().tryToIdentityKey(), wrappedMeta);
          },
          runs: _runs,
          seed: _seed,
        );
      },
    );

    test('IdentityKey -> LocalKey -> tryToIdentityKey is lossless', () {
      final pool = _Pool();

      forAll(
        _genKey(pool),
        (key) {
          final localKey = key.toLocalKey();
          final unwrapped = localKey.tryToIdentityKey();

          expect(localKey, isNot(isA<GlobalKey>()));
          expect(unwrapped, key);
          expect(unwrapped.hashCode, key.hashCode);
        },
        runs: _runs,
        seed: _seed + 1,
      );
    });

    test('toLocalKey preserves structural equivalence of IdentityKeys', () {
      final pool = _Pool();
      final keyGen = _genKey(pool);

      forAll(
        Gen.combine4(keyGen, keyGen, keyGen, _genString()),
        (quad) {
          final (a, b, c, name) = quad;
          final leftLocal = ((a / b) / c).toLocalKey();
          final rightLocal = (a / (b / c)).toLocalKey();
          final linearLocal = IdentityKey.fromSegments(<IdentityKey>[
            a,
            IdentityKey.root,
            b,
            c,
          ]).toLocalKey();

          expect(leftLocal, rightLocal);
          expect(leftLocal, linearLocal);
          expect(leftLocal.hashCode, rightLocal.hashCode);
          expect(leftLocal.hashCode, linearLocal.hashCode);

          final namedLocal = TypedIdentityKey<int>.named(name).toLocalKey();
          final explicitLocal = TypedIdentityKey<int>(
            ValueIdentityKey<String>(name),
          ).toLocalKey();

          expect(namedLocal, explicitLocal);
          expect(namedLocal.hashCode, explicitLocal.hashCode);
        },
        runs: _runs,
        seed: _seed + 2,
      );
    });

    test(
      'external Flutter LocalKey instances stay isolated from domain keys',
      () {
        final pool = _Pool();

        forAll(
          Gen.combine2(_genExternalLocalKey(pool), _genKey(pool)),
          (pair) {
            final (ext, domainKey) = pair;
            final domainLocal = domainKey.toLocalKey();

            expect(ext.tryToIdentityKey(), isNull);
            expect(domainLocal == ext, isFalse);
            expect(ext == domainLocal, isFalse);
          },
          runs: _runs,
          seed: _seed + 3,
        );
      },
    );
  });
}
