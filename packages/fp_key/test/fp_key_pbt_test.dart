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

void main() {
  group('IdentityKey property-based laws (seed=$_seed)', () {
    test('free monoid laws under / and IdentityKey.root', () {
      final random = Random(_seed);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final a = _genKey(random, ctx);
        final b = _genKey(random, ctx);
        final c = _genKey(random, ctx);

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
        }
      },
    );

    test('left and right cancellation hold under /', () {
      final random = Random(_seed + 2);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final a = _genKey(random, ctx);
        final b = _genKey(random, ctx);
        final c = i.isEven ? b : _genKey(random, ctx);

        expect((a / b) == (a / c), b == c);
        expect((b / a) == (c / a), b == c);
      }
    });

    test('hasPrefix and stripPrefix satisfy duality invariants', () {
      final random = Random(_seed + 3);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final p = _genKey(random, ctx);
        final s = _genKey(random, ctx);
        final combined = p / s;

        expect(combined.hasPrefix(p), isTrue);
        expect(combined.stripPrefix(p), s);

        final k = i.isEven ? combined : _genKey(random, ctx);
        final stripped = k.stripPrefix(p);
        expect(k.hasPrefix(p), stripped != null);
        if (stripped != null) {
          expect(p / stripped, k);
          expect((p / stripped).hashCode, k.hashCode);
        }

        expect(k.hasPrefix(IdentityKey.root), isTrue);
        expect(k.stripPrefix(IdentityKey.root), k);
        expect(k.hasPrefix(k), isTrue);
        expect(k.stripPrefix(k), IdentityKey.root);
      }
    });

    test('equality contract, hashCode, and Map/Set collapse invariants', () {
      final random = Random(_seed + 4);
      final ctx = _KeyGenContext();
      final pool = List<IdentityKey>.generate(24, (_) => _genKey(random, ctx));

      for (var i = 0; i < _trials; i++) {
        final x = pool[random.nextInt(pool.length)];
        final y = pool[random.nextInt(pool.length)];
        final z = pool[random.nextInt(pool.length)];

        // Reflexivity and symmetry.
        expect(x == x, isTrue);
        expect(x == y, y == x);
        if (x == y) {
          expect(x.hashCode, y.hashCode);
        }

        // Transitivity.
        if (x == y && y == z) {
          expect(x == z, isTrue);
          expect(x.hashCode, z.hashCode);
        }

        // Cross-construction TypedIdentityKey collapse in Set/Map.
        final name = _strings[random.nextInt(_strings.length)];
        final tNamed = TypedIdentityKey<int>.named(name);
        final tString = TypedIdentityKey<int>(ValueIdentityKey<String>(name));
        final tErased = TypedIdentityKey<int>(ValueIdentityKey<Object?>(name));
        expect(<IdentityKey>{tNamed, tString, tErased}, hasLength(1));
        final typedMap = <IdentityKey, int>{tNamed: 1};
        expect(typedMap[tString], 1);
        expect(typedMap[tErased], 1);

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
        expect(scopedMap[rightAssoc], i);
        expect(scopedMap[linear], i);
      }
    });

    test('TypedIdentityKey scoped, under, and typed satisfy bimodule '
        'monoid-action laws', () {
      final random = Random(_seed + 5);
      final ctx = _KeyGenContext();

      for (var i = 0; i < _trials; i++) {
        final inner = _genKey(random, ctx);
        final a = _genKey(random, ctx);
        final b = _genKey(random, ctx);
        final k = inner.typed<int>();

        expect(k.scoped(IdentityKey.root), k);
        expect(k.under(IdentityKey.root), k);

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
      }
    });
  });
}
