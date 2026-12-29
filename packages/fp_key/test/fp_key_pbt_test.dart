import 'package:fp_key/fp_key.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

const _seed = 0x4b455901;
const _runs = 250;
const _strings = <String>['', '/', 'a', 'b', 'port', '한글', '🔑', 'scope/item'];

final class _Box {
  _Box(this.value);
  final int value;

  @override
  bool operator ==(Object other) => other is _Box && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '_Box($value)';
}

final class _NominalChild extends UniqueIdentityKey {
  _NominalChild([super.debugLabel]);
}

final class _TypedChild<T> extends TypedIdentityKey<T> {
  const _TypedChild([super.key]);

  const _TypedChild.named(super.name) : super.named();
}

final class _KeyGenContext {
  _KeyGenContext()
    : boxes = List<_Box>.generate(4, _Box.new),
      uniques = <UniqueIdentityKey>[
        UniqueIdentityKey('u0'),
        UniqueIdentityKey('u0'),
        UniqueIdentityKey(),
        _NominalChild('n0'),
      ];

  final List<_Box> boxes;
  final List<UniqueIdentityKey> uniques;
}

Gen<String> _genString() => Gen.constantFrom(_strings);

Gen<Object?> _genPayload(_KeyGenContext ctx) => Gen.frequency<Object?>([
  (2, Gen.integer(min: -2, max: 3)),
  (2, _genString()),
  (1, Gen.boolean()),
  (1, Gen.constant<Object?>(null)),
  (2, Gen.constantFrom(ctx.boxes)),
]);

Gen<IdentityKey> _genValueKey(_KeyGenContext ctx) =>
    Gen.frequency<IdentityKey>([
      (2, Gen.integer(min: -2, max: 3).map(ValueIdentityKey<int>.new)),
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
          max: ctx.boxes.length - 1,
        ).map((i) => ValueIdentityKey<_Box>(_Box(i))),
      ),
      (2, _genPayload(ctx).map(ValueIdentityKey<Object?>.new)),
    ]);

Gen<IdentityKey> _genObjectKey(_KeyGenContext ctx) =>
    Gen.frequency<IdentityKey>([
      (3, Gen.constantFrom(ctx.boxes).map(ObjectIdentityKey.new)),
      (1, Gen.constant<IdentityKey>(const ObjectIdentityKey(null))),
      (1, Gen.integer(min: 0, max: 2).map((i) => ObjectIdentityKey(_Box(i)))),
    ]);

Gen<IdentityKey> _genUniqueKey(_KeyGenContext ctx) =>
    Gen.frequency<IdentityKey>([
      (4, Gen.constantFrom<IdentityKey>(ctx.uniques)),
      (
        1,
        Gen.combine2(
          Gen.boolean(),
          _genString(),
        ).map((t) => UniqueIdentityKey(t.$1 ? t.$2 : null)),
      ),
    ]);

IdentityKey _buildTyped({
  required int typeTag,
  required bool useChild,
  required bool useNamed,
  required String name,
  required IdentityKey inner,
}) => switch (typeTag) {
  0 =>
    useChild
        ? (useNamed ? _TypedChild<int>.named(name) : _TypedChild<int>(inner))
        : (useNamed
              ? TypedIdentityKey<int>.named(name)
              : TypedIdentityKey<int>(inner)),
  1 =>
    useChild
        ? (useNamed
              ? _TypedChild<String>.named(name)
              : _TypedChild<String>(inner))
        : (useNamed
              ? TypedIdentityKey<String>.named(name)
              : TypedIdentityKey<String>(inner)),
  2 =>
    useChild
        ? (useNamed ? _TypedChild<num>.named(name) : _TypedChild<num>(inner))
        : (useNamed
              ? TypedIdentityKey<num>.named(name)
              : TypedIdentityKey<num>(inner)),
  3 =>
    useChild
        ? (useNamed
              ? _TypedChild<Object?>.named(name)
              : _TypedChild<Object?>(inner))
        : (useNamed
              ? TypedIdentityKey<Object?>.named(name)
              : TypedIdentityKey<Object?>(inner)),
  _ =>
    useChild
        ? (useNamed
              ? _TypedChild<List<int>>.named(name)
              : _TypedChild<List<int>>(inner))
        : (useNamed
              ? TypedIdentityKey<List<int>>.named(name)
              : TypedIdentityKey<List<int>>(inner)),
};

Gen<IdentityKey> _genLeafAtomic(_KeyGenContext ctx) =>
    Gen.frequency<IdentityKey>([
      (1, Gen.constant<IdentityKey>(IdentityKey.root)),
      (3, _genValueKey(ctx)),
      (2, _genObjectKey(ctx)),
      (2, _genUniqueKey(ctx)),
      (
        2,
        Gen.combine4(
          Gen.integer(min: 0, max: 4),
          Gen.boolean(),
          Gen.boolean(),
          _genString(),
        ).map(
          (t) => _buildTyped(
            typeTag: t.$1,
            useChild: t.$2,
            useNamed: t.$3,
            name: t.$4,
            inner: ValueIdentityKey<String>(t.$4),
          ),
        ),
      ),
    ]);

Gen<IdentityKey> _genKey(_KeyGenContext ctx, {int maxDepth = 3}) {
  final leaf = _genLeafAtomic(ctx);
  return Gen.recursive<IdentityKey>(
    base: leaf,
    maxDepth: maxDepth,
    step: (self, _) => Gen.frequency<IdentityKey>([
      (4, leaf),
      (
        2,
        Gen.combine4(
          Gen.integer(min: 0, max: 4),
          Gen.boolean(),
          _genString(),
          self,
        ).map(
          (t) => _buildTyped(
            typeTag: t.$1,
            useChild: t.$2,
            useNamed: false,
            name: t.$3,
            inner: t.$4,
          ),
        ),
      ),
      (
        3,
        Gen.combine2(
          Gen.boolean(),
          Gen.list<IdentityKey>(self, minLength: 0, maxLength: 3),
        ).map(
          (t) => t.$1
              ? IdentityKey.fromSegments(t.$2)
              : t.$2.fold<IdentityKey>(
                  IdentityKey.root,
                  (acc, next) => acc / next,
                ),
        ),
      ),
    ]),
  );
}

Gen<IdentityKey> _genNonRootAtomic(_KeyGenContext ctx) =>
    _genLeafAtomic(ctx).where((k) => k is! RootIdentityKey);

Gen<IdentityKey> _genNonRootKey(_KeyGenContext ctx) =>
    _genKey(ctx).where((k) => k is! RootIdentityKey);

/// Constructs an equal but differently constructed representation of [key]
/// deterministically according to [variantBits].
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
    final ScopedIdentityKey s => () {
      final rebuilt = <IdentityKey>[
        for (var i = 0; i < s.segments.length; i++)
          _rebuildEquivalent(s.segments[i], nextBits ^ i),
      ];
      return flip
          ? IdentityKey.fromSegments(<IdentityKey>[
              IdentityKey.root,
              ...rebuilt,
              IdentityKey.root,
            ])
          : rebuilt.reversed.fold<IdentityKey>(
              IdentityKey.root,
              (acc, next) => next / acc,
            );
    }(),
    final _TypedChild<Object?> child => child.mapType<IdentityKey>(<T>() {
      final inner = child.key;
      if (inner is ValueIdentityKey<Object?> && inner.value is String && flip) {
        return _TypedChild<T>.named(inner.value! as String);
      }
      return _TypedChild<T>(_rebuildEquivalent(inner, nextBits));
    }),
    final TypedIdentityKey<Object?> typed => typed.mapType<IdentityKey>(<T>() {
      final inner = typed.key;
      if (inner is ValueIdentityKey<Object?> && inner.value is String && flip) {
        return TypedIdentityKey<T>.named(inner.value! as String);
      }
      return TypedIdentityKey<T>(_rebuildEquivalent(inner, nextBits));
    }),
  };
}

bool _refHasPrefix(IdentityKey key, IdentityKey prefix) {
  final ps = prefix.segments;
  final ks = key.segments;
  if (ps.length > ks.length) return false;
  for (var i = 0; i < ps.length; i++) {
    if (ks[i] != ps[i]) return false;
  }
  return true;
}

IdentityKey? _refStripPrefix(IdentityKey key, IdentityKey prefix) {
  if (!_refHasPrefix(key, prefix)) return null;
  return IdentityKey.fromSegments(key.segments.sublist(prefix.segments.length));
}

void main() {
  group('IdentityKey property-based laws (forAll, seed=$_seed)', () {
    test('free monoid laws under / and IdentityKey.root', () {
      final ctx = _KeyGenContext();
      final keyGen = _genKey(ctx);

      forAll(
        Gen.combine3(keyGen, keyGen, keyGen),
        (triple) {
          final (a, b, c) = triple;
          expect(IdentityKey.root / a, a);
          expect((IdentityKey.root / a).hashCode, a.hashCode);
          expect(a / IdentityKey.root, a);
          expect((a / IdentityKey.root).hashCode, a.hashCode);

          final left = (a / b) / c;
          final right = a / (b / c);
          expect(left, right);
          expect(left.hashCode, right.hashCode);

          final ab = a / b;
          expect(ab.segments, <IdentityKey>[...a.segments, ...b.segments]);
          for (final seg in ab.segments) {
            expect(seg, isNot(isA<RootIdentityKey>()));
            expect(seg, isNot(isA<ScopedIdentityKey>()));
          }
        },
        runs: _runs,
        seed: _seed,
      );
    });

    test(
      'IdentityKey.fromSegments matches fold over / for eager and lazy inputs',
      () {
        final ctx = _KeyGenContext();
        final listGen = Gen.list<IdentityKey>(
          _genKey(ctx),
          minLength: 0,
          maxLength: 6,
        );

        forAll(
          listGen,
          (xs) {
            Iterable<IdentityKey> lazy() sync* {
              for (final item in xs) {
                yield item;
              }
            }

            final folded = xs.fold<IdentityKey>(
              IdentityKey.root,
              (acc, next) => acc / next,
            );
            final eagerBuilt = IdentityKey.fromSegments(xs);
            final lazyBuilt = IdentityKey.fromSegments(lazy());

            expect(eagerBuilt, folded);
            expect(eagerBuilt.hashCode, folded.hashCode);
            expect(eagerBuilt.segments, folded.segments);

            expect(lazyBuilt, folded);
            expect(lazyBuilt.hashCode, folded.hashCode);
            expect(lazyBuilt.segments, folded.segments);
          },
          runs: _runs,
          seed: _seed + 1,
        );
      },
    );

    test('left and right cancellation hold under /', () {
      final ctx = _KeyGenContext();
      final keyGen = _genKey(ctx);

      forAll(
        Gen.combine4(
          keyGen,
          keyGen,
          Gen.combine2(Gen.boolean(), Gen.integer(min: 0, max: 255)),
          keyGen,
        ),
        (quad) {
          final (a, b, (useEq, bits), other) = quad;
          final c = useEq ? _rebuildEquivalent(b, bits) : other;
          expect((a / b) == (a / c), b == c);
          expect((b / a) == (c / a), b == c);
        },
        runs: _runs,
        seed: _seed + 2,
      );
    });

    test('hasPrefix and stripPrefix match segment oracle, duality, near-miss '
        'negatives, and partial-order laws', () {
      final ctx = _KeyGenContext();
      final keyGen = _genKey(ctx);
      final nonRootAtomic = _genNonRootAtomic(ctx);
      final nonRootKey = _genNonRootKey(ctx);

      forAll(
        Gen.combine4(
          Gen.combine3(keyGen, keyGen, keyGen),
          Gen.combine2(keyGen, Gen.boolean()),
          Gen.combine3(nonRootAtomic, nonRootAtomic, nonRootKey),
          Gen.integer(min: 0, max: 255),
        ),
        (data) {
          final ((p, s, r), (altK, useCombined), (a, rawB, nonRootS), bits) =
              data;
          final combined = p / s;
          final pEq = _rebuildEquivalent(p, bits);

          expect(combined.hasPrefix(p), isTrue);
          expect(combined.hasPrefix(pEq), isTrue);
          expect(combined.stripPrefix(p), s);
          expect(combined.stripPrefix(pEq), s);

          final k = useCombined ? combined : altK;
          final stripped = k.stripPrefix(p);
          expect(k.hasPrefix(p), _refHasPrefix(k, p));
          expect(stripped, _refStripPrefix(k, p));
          expect(k.hasPrefix(p), stripped != null);
          if (stripped != null) {
            expect(p / stripped, k);
            expect((p / stripped).hashCode, k.hashCode);
          }

          // Two-sided identity and reflexivity on prefix.
          expect(k.hasPrefix(IdentityKey.root), isTrue);
          expect(k.stripPrefix(IdentityKey.root), k);
          expect(k.hasPrefix(k), isTrue);
          expect(k.stripPrefix(k), IdentityKey.root);

          // Near-miss negatives against fast-path branches.
          final b = a == rawB ? UniqueIdentityKey('distinct') : rawB;
          expect((p / a).hasPrefix(p / b), isFalse);
          expect((p / a).stripPrefix(p / b), isNull);
          expect((a / b).hasPrefix(b), isFalse);
          expect((a / b).stripPrefix(b), isNull);

          expect(p.hasPrefix(p / nonRootS), isFalse);
          expect(p.stripPrefix(p / nonRootS), isNull);

          // Partial-order laws: antisymmetry and transitivity.
          final kEq = _rebuildEquivalent(k, bits ^ 0x55);
          expect(k.hasPrefix(kEq) && kEq.hasPrefix(k), isTrue);
          expect(k == kEq, isTrue);
          if (k.hasPrefix(p) && p.hasPrefix(k)) {
            expect(k, p);
          }
          final pqr = (p / s) / r;
          expect(pqr.hasPrefix(p), isTrue);
          expect(pqr.stripPrefix(p), s / r);
        },
        runs: _runs,
        seed: _seed + 3,
      );
    });

    test('equality contract, non-vacuous transitivity, hashCode, and '
        'Map/Set collapse invariants', () {
      final ctx = _KeyGenContext();
      final keyGen = _genKey(ctx);

      forAll(
        Gen.combine4(
          Gen.combine3(keyGen, keyGen, keyGen),
          Gen.combine2(
            Gen.integer(min: 0, max: 255),
            Gen.integer(min: 0, max: 255),
          ),
          _genString(),
          Gen.integer(min: 0, max: 1000),
        ),
        (data) {
          final ((a, b, c), (bits1, bits2), name, tag) = data;

          // Non-vacuous equal triple across distinct constructors/groupings.
          final eq1 = _rebuildEquivalent(a, bits1);
          final eq2 = _rebuildEquivalent(eq1, bits2);

          expect(a, a);
          expect(a == eq1, isTrue);
          expect(eq1 == a, isTrue);
          expect(eq1 == eq2, isTrue);
          expect(a == eq2, isTrue);
          expect(a.hashCode, eq1.hashCode);
          expect(eq1.hashCode, eq2.hashCode);
          expect(<IdentityKey>{a, eq1, eq2}, hasLength(1));
          final eqMap = <IdentityKey, int>{a: tag};
          expect(eqMap[eq1], tag);
          expect(eqMap[eq2], tag);

          // Arbitrary triple verifies symmetry/transitivity/hash consistency.
          expect(a == b, b == a);
          if (a == b) {
            expect(a.hashCode, b.hashCode);
          }
          if (a == b && b == c) {
            expect(a == c, isTrue);
            expect(a.hashCode, c.hashCode);
          }

          // Cross-construction TypedIdentityKey collapse in Set/Map.
          final tNamed = TypedIdentityKey<int>.named(name);
          final tString = TypedIdentityKey<int>(ValueIdentityKey<String>(name));
          final tErased = TypedIdentityKey<int>(
            ValueIdentityKey<Object?>(name),
          );
          expect(<IdentityKey>{tNamed, tString, tErased}, hasLength(1));
          final typedMap = <IdentityKey, int>{tNamed: 1};
          expect(typedMap[tString], 1);
          expect(typedMap[tErased], 1);

          // Cross-construction ScopedIdentityKey collapse in Set/Map.
          final leftAssoc = (a / b) / c;
          final rightAssoc = a / (b / c);
          final linear = IdentityKey.fromSegments(<IdentityKey>[
            IdentityKey.root,
            a,
            b,
            IdentityKey.root,
            c,
          ]);
          expect(<IdentityKey>{leftAssoc, rightAssoc, linear}, hasLength(1));
          final scopedMap = <IdentityKey, int>{leftAssoc: tag};
          expect(scopedMap[rightAssoc], tag);
          expect(scopedMap[linear], tag);
        },
        runs: _runs,
        seed: _seed + 4,
      );
    });

    test('all six species remain pairwise disjoint on shared payloads', () {
      final ctx = _KeyGenContext();

      forAll(
        _genPayload(ctx),
        (payload) {
          final vKey = ValueIdentityKey<Object?>(payload);
          final species = <IdentityKey>[
            IdentityKey.root,
            vKey,
            ObjectIdentityKey(payload),
            UniqueIdentityKey(payload is String ? payload : null),
            TypedIdentityKey<Object?>(vKey),
            vKey / vKey,
          ];

          for (var j = 0; j < species.length; j++) {
            for (var k = 0; k < species.length; k++) {
              expect(species[j] == species[k], j == k);
            }
          }
          expect(Set<IdentityKey>.of(species), hasLength(6));
        },
        runs: _runs,
        seed: _seed + 5,
      );
    });

    test('TypedIdentityKey scoped, under, and typed satisfy bimodule '
        'monoid-action laws', () {
      final ctx = _KeyGenContext();
      final keyGen = _genKey(ctx);

      forAll(
        Gen.combine4(keyGen, keyGen, keyGen, _genString()),
        (quad) {
          final (inner, a, b, name) = quad;
          final k = inner.typed<int>();
          final kNamed = TypedIdentityKey<int>.named(name);

          expect(k.scoped(IdentityKey.root), same(k));
          expect(k.under(IdentityKey.root), same(k));
          expect(kNamed.scoped(IdentityKey.root), same(kNamed));
          expect(kNamed.under(IdentityKey.root), same(kNamed));

          final rightNested = k.scoped(a).scoped(b);
          final rightFlat = k.scoped(a / b);
          expect(rightNested, rightFlat);
          expect(rightNested.hashCode, rightFlat.hashCode);

          final leftNested = k.under(a).under(b);
          final leftFlat = k.under(b / a);
          expect(leftNested, leftFlat);
          expect(leftNested.hashCode, leftFlat.hashCode);

          expect(k.under(a).scoped(b), k.scoped(b).under(a));
          expect((a / b).typed<int>(), a.typed<int>().scoped(b));
          expect((a / b).typed<int>(), b.typed<int>().under(a));

          // Exercise the _key == null inline .named(...) branch too.
          final namedScoped = kNamed.scoped(a).scoped(b);
          final namedScopedFlat = kNamed.scoped(a / b);
          final namedScopedExplicit = TypedIdentityKey<int>(
            ValueIdentityKey<String>(name) / a / b,
          );
          expect(namedScoped, namedScopedFlat);
          expect(namedScoped, namedScopedExplicit);
          expect(namedScoped.hashCode, namedScopedExplicit.hashCode);

          final namedUnder = kNamed.under(a).under(b);
          final namedUnderFlat = kNamed.under(b / a);
          final namedUnderExplicit = TypedIdentityKey<int>(
            b / a / ValueIdentityKey<String>(name),
          );
          expect(namedUnder, namedUnderFlat);
          expect(namedUnder, namedUnderExplicit);
          expect(namedUnder.hashCode, namedUnderExplicit.hashCode);
          expect(kNamed.under(a).scoped(b), kNamed.scoped(b).under(a));

          // Phantom type isolation preserved across monoid actions.
          expect(k.scoped(a) == inner.typed<num>().scoped(a), isFalse);
          expect(k.under(a) == inner.typed<Object?>().under(a), isFalse);
        },
        runs: _runs,
        seed: _seed + 6,
      );
    });
  });
}
