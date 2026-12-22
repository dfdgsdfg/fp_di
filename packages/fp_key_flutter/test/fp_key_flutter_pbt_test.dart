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

final class _DomainPool {
  _DomainPool()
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

IdentityKey _genAtomicDomainKey(
  Random random,
  _DomainPool pool, {
  int depth = 0,
}) {
  switch (random.nextInt(5)) {
    case 0:
      return IdentityKey.root;
    case 1:
      // Keep ValueIdentityKey payloads disjoint from IdentityKey so
      // ValueKey<IdentityKey> unwrapping semantics do not apply here.
      return switch (random.nextInt(5)) {
        0 => ValueIdentityKey<int>(random.nextInt(6) - 2),
        1 => ValueIdentityKey<String>(
          _strings[random.nextInt(_strings.length)],
        ),
        2 => ValueIdentityKey<bool>(random.nextBool()),
        3 => ValueIdentityKey<String?>(
          random.nextBool() ? null : _strings[random.nextInt(_strings.length)],
        ),
        _ => ValueIdentityKey<_Box>(_Box(random.nextInt(pool.boxes.length))),
      };
    case 2:
      return switch (random.nextInt(3)) {
        0 => ObjectIdentityKey(pool.boxes[random.nextInt(pool.boxes.length)]),
        1 => const ObjectIdentityKey(null),
        _ => ObjectIdentityKey(
          pool.uniqueKeys[random.nextInt(pool.uniqueKeys.length)],
        ),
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
          : _genDomainKey(random, pool, depth: depth + 1);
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

IdentityKey _genDomainKey(Random random, _DomainPool pool, {int depth = 0}) {
  if (depth >= 3 || random.nextInt(3) != 0) {
    return _genAtomicDomainKey(random, pool, depth: depth);
  }
  final count = random.nextInt(4);
  final segments = List<IdentityKey>.generate(
    count,
    (_) => _genAtomicDomainKey(random, pool, depth: depth + 1),
  );
  return IdentityKey.fromSegments(segments);
}

void main() {
  group('fp_key_flutter LocalKey bridge properties (seed=$_seed)', () {
    test('IdentityKey -> LocalKey -> IdentityKey is lossless', () {
      final random = Random(_seed);
      final pool = _DomainPool();

      for (var i = 0; i < _trials; i++) {
        final key = _genDomainKey(random, pool);
        final localKey = key.toLocalKey();
        final roundTripped = localKey.toIdentityKey();

        expect(roundTripped, key);
        expect(roundTripped.hashCode, key.hashCode);
      }
    });

    test('toLocalKey preserves structural equivalence of IdentityKeys', () {
      final random = Random(_seed + 1);
      final pool = _DomainPool();

      for (var i = 0; i < _trials; i++) {
        final a = _genDomainKey(random, pool);
        final b = _genDomainKey(random, pool);
        final c = _genDomainKey(random, pool);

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

        final name = _strings[random.nextInt(_strings.length)];
        final namedLocal = TypedIdentityKey<int>.named(name).toLocalKey();
        final explicitLocal = TypedIdentityKey<int>(
          ValueIdentityKey<String>(name),
        ).toLocalKey();

        expect(namedLocal, explicitLocal);
        expect(namedLocal.hashCode, explicitLocal.hashCode);
      }
    });

    test('LocalKey -> IdentityKey -> LocalKey is lossless', () {
      final random = Random(_seed + 2);
      final pool = _DomainPool();

      for (var i = 0; i < _trials; i++) {
        switch (random.nextInt(6)) {
          case 0:
            final lk = ValueKey<int>(random.nextInt(20) - 10);
            expect(lk.toIdentityKey().toLocalKey(), lk);
          case 1:
            final lk = ValueKey<String>(
              _strings[random.nextInt(_strings.length)],
            );
            expect(lk.toIdentityKey().toLocalKey(), lk);
          case 2:
            final lk = ValueKey<String?>(
              random.nextBool()
                  ? null
                  : _strings[random.nextInt(_strings.length)],
            );
            expect(lk.toIdentityKey().toLocalKey(), lk);
          case 3:
            final lk = random.nextBool()
                ? ObjectKey(pool.boxes[random.nextInt(pool.boxes.length)])
                : const ObjectKey(null);
            expect(lk.toIdentityKey().toLocalKey(), lk);
          case 4:
            final lk = pool.uniqueKeys[random.nextInt(pool.uniqueKeys.length)];
            expect(lk.toIdentityKey().toLocalKey(), same(lk));
          default:
            final name = _strings[random.nextInt(_strings.length)];
            final inner = switch (random.nextInt(3)) {
              0 => IdentityKey.root,
              1 =>
                ValueIdentityKey<String>(name) /
                    ValueIdentityKey<int>(random.nextInt(5)),
              _ => TypedIdentityKey<int>.named(name),
            };
            final lk = ValueKey<IdentityKey>(inner);
            expect(lk.toIdentityKey().toLocalKey(), lk);
        }
      }
    });
  });
}
