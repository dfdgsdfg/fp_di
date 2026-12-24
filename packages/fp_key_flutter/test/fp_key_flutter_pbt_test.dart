import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

const _seed = 0x4b455902;
const _trials = 500;
const _strings = <String>['', '/', 'a', 'port', '한글', '🔑'];

final class _Box {
  _Box(this.id);
  final int id;

  @override
  bool operator ==(Object other) => other is _Box && other.id == id;

  @override
  int get hashCode => id.hashCode;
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

  LocalKey genExternalLocalKey(Random random) {
    final s = _strings[random.nextInt(_strings.length)];
    final n = random.nextInt(4);
    return switch (random.nextInt(7)) {
      0 => ValueKey<int>(n),
      1 => ValueKey<Object?>(n),
      2 => ValueKey<String>(s),
      3 => ValueKey<String?>(random.nextBool() ? null : s),
      4 => ObjectKey(boxes[random.nextInt(boxes.length)]),
      5 => uniqueKeys[random.nextInt(uniqueKeys.length)],
      _ => _CustomLocalKey(n),
    };
  }
}

IdentityKey _genAtomic(Random random, _Pool pool, {int depth = 0}) {
  switch (random.nextInt(5)) {
    case 0:
      return IdentityKey.root;
    case 1:
      return switch (random.nextInt(9)) {
        0 => ValueIdentityKey<int>(random.nextInt(5) - 1),
        1 => ValueIdentityKey<Object?>(random.nextInt(5) - 1),
        2 => ValueIdentityKey<String>(
          _strings[random.nextInt(_strings.length)],
        ),
        3 => ValueIdentityKey<bool>(random.nextBool()),
        4 => ValueIdentityKey<String?>(
          random.nextBool() ? null : _strings[random.nextInt(_strings.length)],
        ),
        5 => ValueIdentityKey<_Box>(_Box(random.nextInt(pool.boxes.length))),
        6 => ValueIdentityKey<LocalKey>(pool.genExternalLocalKey(random)),
        7 => ValueIdentityKey<IdentityKey>(
          depth >= 2
              ? IdentityKey.root
              : _genKey(random, pool, depth: depth + 1),
        ),
        _ => ValueIdentityKey<LocalKey>(
          (depth >= 2
                  ? IdentityKey.root
                  : _genKey(random, pool, depth: depth + 1))
              .toLocalKey(),
        ),
      };
    case 2:
      return switch (random.nextInt(4)) {
        0 => ObjectIdentityKey(pool.boxes[random.nextInt(pool.boxes.length)]),
        1 => const ObjectIdentityKey(null),
        2 => ObjectIdentityKey(pool.genExternalLocalKey(random)),
        _ => ObjectIdentityKey(pool.tokens[random.nextInt(pool.tokens.length)]),
      };
    case 3:
      if (random.nextInt(4) == 0) {
        return UniqueIdentityKey(
          random.nextBool() ? _strings[random.nextInt(_strings.length)] : null,
        );
      }
      return pool.tokens[random.nextInt(pool.tokens.length)];
    default:
      final name = _strings[random.nextInt(_strings.length)];
      final inner = depth >= 2
          ? ValueIdentityKey<String>(name)
          : _genKey(random, pool, depth: depth + 1);
      final useNamed = random.nextBool();
      return switch (random.nextInt(3)) {
        0 =>
          useNamed
              ? TypedIdentityKey<int>.named(name)
              : TypedIdentityKey<int>(inner),
        1 =>
          useNamed
              ? TypedIdentityKey<String>.named(name)
              : TypedIdentityKey<String>(inner),
        _ =>
          useNamed
              ? TypedIdentityKey<Object?>.named(name)
              : TypedIdentityKey<Object?>(inner),
      };
  }
}

IdentityKey _genKey(Random random, _Pool pool, {int depth = 0}) {
  if (depth >= 3 || random.nextInt(3) != 0) {
    return _genAtomic(random, pool, depth: depth);
  }
  final count = random.nextInt(4);
  final segments = List<IdentityKey>.generate(
    count,
    (_) => _genAtomic(random, pool, depth: depth + 1),
  );
  return IdentityKey.fromSegments(segments);
}

IdentityKey _rebuildEquivalent(IdentityKey key, Random random) => switch (key) {
  RootIdentityKey() => IdentityKey.root,
  final ValueIdentityKey<Object?> v =>
    random.nextBool()
        ? ValueIdentityKey<Object?>(v.value)
        : v.mapValue<IdentityKey>(<V>(V raw) => ValueIdentityKey<V>(raw)),
  final ObjectIdentityKey o => ObjectIdentityKey(o.value),
  final UniqueIdentityKey u => u,
  final ScopedIdentityKey s => IdentityKey.fromSegments(<IdentityKey>[
    IdentityKey.root,
    for (final seg in s.segments) _rebuildEquivalent(seg, random),
  ]),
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

void main() {
  group('fp_key_flutter LocalKey bridge properties (seed=$_seed)', () {
    test(
      'universal congruence holds: a == b <=> a.toLocalKey() == b.toLocalKey()',
      () {
        final random = Random(_seed);
        final pool = _Pool();
        final generated = List<IdentityKey>.generate(
          32,
          (_) => _genKey(random, pool),
        );

        for (var i = 0; i < _trials; i++) {
          final base = generated[random.nextInt(generated.length)];
          final eq = _rebuildEquivalent(base, random);
          final eqInfo = 'trial=$i base=$base eq=$eq';

          expect(base, eq, reason: eqInfo);
          expect(base.toLocalKey(), eq.toLocalKey(), reason: eqInfo);
          expect(
            base.toLocalKey().hashCode,
            eq.toLocalKey().hashCode,
            reason: eqInfo,
          );

          final b = generated[random.nextInt(generated.length)];
          final la = base.toLocalKey();
          final lb = b.toLocalKey();
          final pairInfo = 'trial=$i a=$base b=$b';

          expect(la == lb, base == b, reason: pairInfo);
          if (base == b) {
            expect(la.hashCode, lb.hashCode, reason: pairInfo);
          }

          // Parity between ValueIdentityKey<int> and ValueIdentityKey<Object?>.
          final n = random.nextInt(10) - 5;
          final covA = ValueIdentityKey<int>(n).toLocalKey();
          final covB = ValueIdentityKey<Object?>(n).toLocalKey();
          expect(covA, covB, reason: 'trial=$i n=$n');
          expect(covA.hashCode, covB.hashCode, reason: 'trial=$i n=$n');

          // Nested carrier inside ValueIdentityKey<LocalKey> never collides.
          final wrappedMeta = ValueIdentityKey<LocalKey>(covA);
          expect(wrappedMeta.toLocalKey() == covA, isFalse, reason: 'trial=$i');
          expect(
            wrappedMeta.toLocalKey().tryToIdentityKey(),
            wrappedMeta,
            reason: 'trial=$i',
          );
        }
      },
    );

    test('IdentityKey -> LocalKey -> tryToIdentityKey is lossless', () {
      final random = Random(_seed + 1);
      final pool = _Pool();

      for (var i = 0; i < _trials; i++) {
        final key = _genKey(random, pool);
        final localKey = key.toLocalKey();
        final unwrapped = localKey.tryToIdentityKey();
        final info = 'trial=$i key=$key';

        expect(localKey, isNot(isA<GlobalKey>()), reason: info);
        expect(unwrapped, key, reason: info);
        expect(unwrapped.hashCode, key.hashCode, reason: info);
      }
    });

    test('toLocalKey preserves structural equivalence of IdentityKeys', () {
      final random = Random(_seed + 2);
      final pool = _Pool();

      for (var i = 0; i < _trials; i++) {
        final a = _genKey(random, pool);
        final b = _genKey(random, pool);
        final c = _genKey(random, pool);
        final info = 'trial=$i a=$a b=$b c=$c';

        final leftLocal = ((a / b) / c).toLocalKey();
        final rightLocal = (a / (b / c)).toLocalKey();
        final linearLocal = IdentityKey.fromSegments(<IdentityKey>[
          a,
          IdentityKey.root,
          b,
          c,
        ]).toLocalKey();

        expect(leftLocal, rightLocal, reason: info);
        expect(leftLocal, linearLocal, reason: info);
        expect(leftLocal.hashCode, rightLocal.hashCode, reason: info);
        expect(leftLocal.hashCode, linearLocal.hashCode, reason: info);

        final name = _strings[random.nextInt(_strings.length)];
        final namedLocal = TypedIdentityKey<int>.named(name).toLocalKey();
        final explicitLocal = TypedIdentityKey<int>(
          ValueIdentityKey<String>(name),
        ).toLocalKey();

        expect(namedLocal, explicitLocal, reason: info);
        expect(namedLocal.hashCode, explicitLocal.hashCode, reason: info);
      }
    });

    test(
      'external Flutter LocalKey instances stay isolated from domain keys',
      () {
        final random = Random(_seed + 3);
        final pool = _Pool();

        for (var i = 0; i < _trials; i++) {
          final LocalKey ext = pool.genExternalLocalKey(random);
          final domainLocal = _genKey(random, pool).toLocalKey();
          final info = 'trial=$i ext=$ext domainLocal=$domainLocal';

          expect(ext.tryToIdentityKey(), isNull, reason: info);
          expect(domainLocal == ext, isFalse, reason: info);
          expect(ext == domainLocal, isFalse, reason: info);
        }
      },
    );
  });
}
