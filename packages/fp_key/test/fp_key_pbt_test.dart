import 'dart:math';

import 'package:fp_key/fp_key.dart';
import 'package:test/test.dart';

const _seed = 0x4b455901;
const _trials = 500;
const _strings = <String>['', '/', 'a', 'b', 'port', '한글', '🔑', 'scope/item'];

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

Object? _genPayload(Random random, _KeyGenContext ctx) =>
    switch (random.nextInt(5)) {
      0 => random.nextInt(6) - 2,
      1 => _strings[random.nextInt(_strings.length)],
      2 => random.nextBool(),
      3 => null,
      _ => ctx.boxes[random.nextInt(ctx.boxes.length)],
    };

IdentityKey _genAtomic(Random random, _KeyGenContext ctx, {int depth = 0}) {
  switch (random.nextInt(5)) {
    case 0:
      return IdentityKey.root;
    case 1:
      return switch (random.nextInt(6)) {
        0 => ValueIdentityKey<int>(random.nextInt(6) - 2),
        1 => ValueIdentityKey<String>(
          _strings[random.nextInt(_strings.length)],
        ),
        2 => ValueIdentityKey<bool>(random.nextBool()),
        3 => ValueIdentityKey<String?>(
          random.nextBool() ? null : _strings[random.nextInt(_strings.length)],
        ),
        4 => ValueIdentityKey<_Box>(_Box(random.nextInt(ctx.boxes.length))),
        _ => ValueIdentityKey<Object?>(switch (random.nextInt(3)) {
          0 => random.nextInt(4),
          1 => null,
          _ => _strings[random.nextInt(_strings.length)],
        }),
      };
    case 2:
      return switch (random.nextInt(3)) {
        0 => ObjectIdentityKey(ctx.boxes[random.nextInt(ctx.boxes.length)]),
        1 => const ObjectIdentityKey(null),
        _ => ObjectIdentityKey(_Box(0)),
      };
    case 3:
      if (random.nextInt(4) == 0) {
        return UniqueIdentityKey(
          random.nextBool() ? _strings[random.nextInt(_strings.length)] : null,
        );
      }
      return ctx.uniques[random.nextInt(ctx.uniques.length)];
    default:
      final useChild = random.nextBool();
      final name = _strings[random.nextInt(_strings.length)];
      final inner = depth >= 2
          ? ValueIdentityKey<String>(name)
          : _genKey(random, ctx, depth: depth + 1);
      final useNamed = random.nextBool();
      return switch (random.nextInt(5)) {
        0 =>
          useChild
              ? (useNamed
                    ? _TypedChild<int>.named(name)
                    : _TypedChild<int>(inner))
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
              ? (useNamed
                    ? _TypedChild<num>.named(name)
                    : _TypedChild<num>(inner))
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
  }
}

IdentityKey _genNonRootAtomic(Random random, _KeyGenContext ctx) {
  while (true) {
    final candidate = _genAtomic(random, ctx);
    if (candidate is! RootIdentityKey) return candidate;
  }
}

IdentityKey _genKey(Random random, _KeyGenContext ctx, {int depth = 0}) {
  if (depth >= 3 || random.nextInt(3) != 0) {
    return _genAtomic(random, ctx, depth: depth);
  }
  final count = random.nextInt(4);
  final segments = List<IdentityKey>.generate(
    count,
    (_) => _genAtomic(random, ctx, depth: depth + 1),
  );
  if (random.nextBool()) {
    return IdentityKey.fromSegments(segments);
  }
  return segments.fold<IdentityKey>(
    IdentityKey.root,
    (acc, next) => acc / next,
  );
}

IdentityKey _genNonRootKey(Random random, _KeyGenContext ctx) {
  while (true) {
    final candidate = _genKey(random, ctx);
    if (candidate is! RootIdentityKey) return candidate;
  }
}

/// Constructs an equal but non-identical (where applicable) representation of
/// [key] by varying constructors, static `ValueIdentityKey<V>`, or grouping.
IdentityKey _rebuildEquivalent(IdentityKey key, Random random) => switch (key) {
  RootIdentityKey() => IdentityKey.root,
  final ValueIdentityKey<Object?> v =>
    random.nextBool()
        ? ValueIdentityKey<Object?>(v.value)
        : v.mapValue<IdentityKey>(<V>(V raw) => ValueIdentityKey<V>(raw)),
  final ObjectIdentityKey o => ObjectIdentityKey(o.value),
  final UniqueIdentityKey u => u,
  final ScopedIdentityKey s => () {
    final rebuilt = <IdentityKey>[
      for (final seg in s.segments) _rebuildEquivalent(seg, random),
    ];
    return random.nextBool()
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
    if (inner is ValueIdentityKey<Object?> &&
        inner.value is String &&
        random.nextBool()) {
      return _TypedChild<T>.named(inner.value! as String);
    }
    return _TypedChild<T>(_rebuildEquivalent(inner, random));
  }),
  final TypedIdentityKey<Object?> typed => typed.mapType<IdentityKey>(<T>() {
    final inner = typed.key;
    if (inner is ValueIdentityKey<Object?> &&
        inner.value is String &&
        random.nextBool()) {
      return TypedIdentityKey<T>.named(inner.value! as String);
    }
    return TypedIdentityKey<T>(_rebuildEquivalent(inner, random));
  }),
};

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
  group('IdentityKey property-based laws (seed=$_seed)', () {
    test('free monoid laws under / and IdentityKey.root', () {
      final random = Random(_seed);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final a = _genKey(random, ctx);
        final b = _genKey(random, ctx);
        final c = _genKey(random, ctx);
        final info = 'trial=$i a=$a b=$b c=$c';

        expect(IdentityKey.root / a, a, reason: info);
        expect((IdentityKey.root / a).hashCode, a.hashCode, reason: info);
        expect(a / IdentityKey.root, a, reason: info);
        expect((a / IdentityKey.root).hashCode, a.hashCode, reason: info);

        final left = (a / b) / c;
        final right = a / (b / c);
        expect(left, right, reason: info);
        expect(left.hashCode, right.hashCode, reason: info);

        final ab = a / b;
        expect(ab.segments, <IdentityKey>[
          ...a.segments,
          ...b.segments,
        ], reason: info);
        for (final seg in ab.segments) {
          expect(seg, isNot(isA<RootIdentityKey>()), reason: info);
          expect(seg, isNot(isA<ScopedIdentityKey>()), reason: info);
        }
      }
    });

    test(
      'IdentityKey.fromSegments matches fold over / for eager and lazy inputs',
      () {
        final random = Random(_seed + 1);
        final ctx = _KeyGenContext();

        for (var i = 0; i < _trials; i++) {
          final length = random.nextInt(7);
          final xs = List<IdentityKey>.generate(
            length,
            (_) => _genKey(random, ctx),
          );
          final info = 'trial=$i xs=$xs';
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

          expect(eagerBuilt, folded, reason: info);
          expect(eagerBuilt.hashCode, folded.hashCode, reason: info);
          expect(eagerBuilt.segments, folded.segments, reason: info);

          expect(lazyBuilt, folded, reason: info);
          expect(lazyBuilt.hashCode, folded.hashCode, reason: info);
          expect(lazyBuilt.segments, folded.segments, reason: info);
        }
      },
    );

    test('left and right cancellation hold under /', () {
      final random = Random(_seed + 2);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final a = _genKey(random, ctx);
        final b = _genKey(random, ctx);
        final c = i.isEven
            ? _rebuildEquivalent(b, random)
            : _genKey(random, ctx);
        final info = 'trial=$i a=$a b=$b c=$c';

        expect((a / b) == (a / c), b == c, reason: info);
        expect((b / a) == (c / a), b == c, reason: info);
      }
    });

    test('hasPrefix and stripPrefix match segment oracle, duality, near-miss '
        'negatives, and partial-order laws', () {
      final random = Random(_seed + 3);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final p = _genKey(random, ctx);
        final s = _genKey(random, ctx);
        final combined = p / s;
        final pEq = _rebuildEquivalent(p, random);

        expect(combined.hasPrefix(p), isTrue, reason: 'trial=$i');
        expect(combined.hasPrefix(pEq), isTrue, reason: 'trial=$i');
        expect(combined.stripPrefix(p), s, reason: 'trial=$i');
        expect(combined.stripPrefix(pEq), s, reason: 'trial=$i');

        final k = i.isEven ? combined : _genKey(random, ctx);
        final info = 'trial=$i k=$k p=$p';
        final stripped = k.stripPrefix(p);
        expect(k.hasPrefix(p), _refHasPrefix(k, p), reason: info);
        expect(stripped, _refStripPrefix(k, p), reason: info);
        expect(k.hasPrefix(p), stripped != null, reason: info);
        if (stripped != null) {
          expect(p / stripped, k, reason: info);
          expect((p / stripped).hashCode, k.hashCode, reason: info);
        }

        // Two-sided identity and reflexivity on prefix.
        expect(k.hasPrefix(IdentityKey.root), isTrue, reason: info);
        expect(k.stripPrefix(IdentityKey.root), k, reason: info);
        expect(k.hasPrefix(k), isTrue, reason: info);
        expect(k.stripPrefix(k), IdentityKey.root, reason: info);

        // Near-miss negatives against fast-path branches.
        final a = _genNonRootAtomic(random, ctx);
        var b = _genNonRootAtomic(random, ctx);
        if (a == b) {
          b = UniqueIdentityKey('distinct');
        }
        expect((p / a).hasPrefix(p / b), isFalse, reason: 'trial=$i');
        expect((p / a).stripPrefix(p / b), isNull, reason: 'trial=$i');
        expect((a / b).hasPrefix(b), isFalse, reason: 'trial=$i');
        expect((a / b).stripPrefix(b), isNull, reason: 'trial=$i');

        final nonRootS = _genNonRootKey(random, ctx);
        expect(p.hasPrefix(p / nonRootS), isFalse, reason: 'trial=$i');
        expect(p.stripPrefix(p / nonRootS), isNull, reason: 'trial=$i');

        // Partial-order laws: antisymmetry and transitivity.
        final kEq = _rebuildEquivalent(k, random);
        expect(k.hasPrefix(kEq) && kEq.hasPrefix(k), isTrue, reason: info);
        expect(k == kEq, isTrue, reason: info);
        if (k.hasPrefix(p) && p.hasPrefix(k)) {
          expect(k, p, reason: info);
        }
        final r = _genKey(random, ctx);
        final pqr = (p / s) / r;
        expect(pqr.hasPrefix(p), isTrue, reason: 'trial=$i');
        expect(pqr.stripPrefix(p), s / r, reason: 'trial=$i');
      }
    });

    test('equality contract, non-vacuous transitivity, hashCode, and '
        'Map/Set collapse invariants', () {
      final random = Random(_seed + 4);
      final ctx = _KeyGenContext();
      final pool = List<IdentityKey>.generate(24, (_) => _genKey(random, ctx));

      for (var i = 0; i < _trials; i++) {
        // Non-vacuous equal triple across distinct constructors/groupings.
        final base = _genKey(random, ctx);
        final eq1 = _rebuildEquivalent(base, random);
        final eq2 = _rebuildEquivalent(eq1, random);
        final eqInfo = 'trial=$i base=$base eq1=$eq1 eq2=$eq2';

        expect(base, base, reason: eqInfo);
        expect(base == eq1, isTrue, reason: eqInfo);
        expect(eq1 == base, isTrue, reason: eqInfo);
        expect(eq1 == eq2, isTrue, reason: eqInfo);
        expect(base == eq2, isTrue, reason: eqInfo);
        expect(base.hashCode, eq1.hashCode, reason: eqInfo);
        expect(eq1.hashCode, eq2.hashCode, reason: eqInfo);
        expect(<IdentityKey>{base, eq1, eq2}, hasLength(1), reason: eqInfo);
        final eqMap = <IdentityKey, int>{base: i};
        expect(eqMap[eq1], i, reason: eqInfo);
        expect(eqMap[eq2], i, reason: eqInfo);

        // Pool pairs test negative symmetry/transitivity too.
        final x = pool[random.nextInt(pool.length)];
        final y = pool[random.nextInt(pool.length)];
        final z = pool[random.nextInt(pool.length)];
        expect(x == y, y == x, reason: 'trial=$i');
        if (x == y) {
          expect(x.hashCode, y.hashCode, reason: 'trial=$i');
        }
        if (x == y && y == z) {
          expect(x == z, isTrue, reason: 'trial=$i');
          expect(x.hashCode, z.hashCode, reason: 'trial=$i');
        }

        // Cross-construction TypedIdentityKey collapse in Set/Map.
        final name = _strings[random.nextInt(_strings.length)];
        final tNamed = TypedIdentityKey<int>.named(name);
        final tString = TypedIdentityKey<int>(ValueIdentityKey<String>(name));
        final tErased = TypedIdentityKey<int>(ValueIdentityKey<Object?>(name));
        expect(<IdentityKey>{tNamed, tString, tErased}, hasLength(1));
        final typedMap = <IdentityKey, int>{tNamed: 1};
        expect(typedMap[tString], 1, reason: 'trial=$i');
        expect(typedMap[tErased], 1, reason: 'trial=$i');

        // Cross-construction ScopedIdentityKey collapse in Set/Map.
        final a = _genKey(random, ctx);
        final b = _genKey(random, ctx);
        final c = _genKey(random, ctx);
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
        final scopedMap = <IdentityKey, int>{leftAssoc: i};
        expect(scopedMap[rightAssoc], i, reason: 'trial=$i');
        expect(scopedMap[linear], i, reason: 'trial=$i');
      }
    });

    test('all six species remain pairwise disjoint on shared payloads', () {
      final random = Random(_seed + 5);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final payload = _genPayload(random, ctx);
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
            expect(
              species[j] == species[k],
              j == k,
              reason: 'trial=$i j=$j k=$k',
            );
          }
        }
        expect(Set<IdentityKey>.of(species), hasLength(6), reason: 'trial=$i');
      }
    });

    test('TypedIdentityKey scoped, under, and typed satisfy bimodule '
        'monoid-action laws', () {
      final random = Random(_seed + 6);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final inner = _genKey(random, ctx);
        final a = _genKey(random, ctx);
        final b = _genKey(random, ctx);
        final name = _strings[random.nextInt(_strings.length)];
        final k = inner.typed<int>();
        final kNamed = TypedIdentityKey<int>.named(name);
        final info = 'trial=$i inner=$inner a=$a b=$b name=$name';

        expect(k.scoped(IdentityKey.root), same(k), reason: info);
        expect(k.under(IdentityKey.root), same(k), reason: info);
        expect(kNamed.scoped(IdentityKey.root), same(kNamed), reason: info);
        expect(kNamed.under(IdentityKey.root), same(kNamed), reason: info);

        final rightNested = k.scoped(a).scoped(b);
        final rightFlat = k.scoped(a / b);
        expect(rightNested, rightFlat, reason: info);
        expect(rightNested.hashCode, rightFlat.hashCode, reason: info);

        final leftNested = k.under(a).under(b);
        final leftFlat = k.under(b / a);
        expect(leftNested, leftFlat, reason: info);
        expect(leftNested.hashCode, leftFlat.hashCode, reason: info);

        expect(k.under(a).scoped(b), k.scoped(b).under(a), reason: info);
        expect((a / b).typed<int>(), a.typed<int>().scoped(b), reason: info);
        expect((a / b).typed<int>(), b.typed<int>().under(a), reason: info);

        // Exercise the _key == null inline .named(...) branch too.
        final namedScoped = kNamed.scoped(a).scoped(b);
        final namedScopedFlat = kNamed.scoped(a / b);
        final namedScopedExplicit = TypedIdentityKey<int>(
          ValueIdentityKey<String>(name) / a / b,
        );
        expect(namedScoped, namedScopedFlat, reason: info);
        expect(namedScoped, namedScopedExplicit, reason: info);
        expect(
          namedScoped.hashCode,
          namedScopedExplicit.hashCode,
          reason: info,
        );

        final namedUnder = kNamed.under(a).under(b);
        final namedUnderFlat = kNamed.under(b / a);
        final namedUnderExplicit = TypedIdentityKey<int>(
          b / a / ValueIdentityKey<String>(name),
        );
        expect(namedUnder, namedUnderFlat, reason: info);
        expect(namedUnder, namedUnderExplicit, reason: info);
        expect(namedUnder.hashCode, namedUnderExplicit.hashCode, reason: info);
        expect(
          kNamed.under(a).scoped(b),
          kNamed.scoped(b).under(a),
          reason: info,
        );

        // Phantom type isolation preserved across monoid actions.
        expect(
          k.scoped(a) == inner.typed<num>().scoped(a),
          isFalse,
          reason: info,
        );
        expect(
          k.under(a) == inner.typed<Object?>().under(a),
          isFalse,
          reason: info,
        );
      }
    });
  });
}
