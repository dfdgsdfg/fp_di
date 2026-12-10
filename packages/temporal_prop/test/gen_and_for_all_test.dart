import 'dart:convert';
import 'dart:math';

import 'package:temporal_prop/gen.dart';
import 'package:test/test.dart';

enum _Color { red, green, blue }

bool _isWellFormedUtf16(String s) {
  if (s.startsWith('\uFEFF')) return false;
  for (var i = 0; i < s.length; i++) {
    final unit = s.codeUnitAt(i);
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      if (i + 1 >= s.length) return false;
      final next = s.codeUnitAt(i + 1);
      if (next < 0xDC00 || next > 0xDFFF) return false;
      i++;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      return false;
    }
  }
  return true;
}

void main() {
  group('V-T-TP-GEN-001 Gen deterministic sampling and bounds', () {
    test('produces identical ShrinkTrees for identical seeds and sizes', () {
      final gen = Gen.combine4(
        Gen.integer(min: -50, max: 50),
        Gen.doubleValue(min: -10.0, max: 10.0),
        Gen.string(maxLength: 12),
        Gen.list(Gen.boolean(), maxLength: 8),
      );
      final a = gen.generate(Random(42), size: 32);
      final b = gen.generate(Random(42), size: 32);

      expect(a.value.$1, equals(b.value.$1));
      expect(a.value.$2, equals(b.value.$2));
      expect(a.value.$3, equals(b.value.$3));
      expect(a.value.$4, equals(b.value.$4));
      final aKids = a.children.take(5).toList();
      final bKids = b.children.take(5).toList();
      expect(aKids.length, bKids.length);
      for (var i = 0; i < aKids.length; i++) {
        expect(aKids[i].value.$1, equals(bKids[i].value.$1));
        expect(aKids[i].value.$2, equals(bKids[i].value.$2));
        expect(aKids[i].value.$3, equals(bKids[i].value.$3));
        expect(aKids[i].value.$4, equals(bKids[i].value.$4));
      }
    });

    test(
      'covers edge cases and emits well-formed UTF-16 strings by default',
      () {
        var sawZeroInt = false;
        var sawEmptyString = false;
        forAll(
          Gen.combine2(
            Gen.integer(min: -20, max: 20),
            Gen.string(maxLength: 20),
          ),
          ((int, String) pair) {
            final (n, s) = pair;
            expect(n, inInclusiveRange(-20, 20));
            expect(s.length, inInclusiveRange(0, 20));
            expect(_isWellFormedUtf16(s), isTrue);
            if (n == 0) sawZeroInt = true;
            if (s.isEmpty) sawEmptyString = true;
          },
          runs: 80,
          seed: 7,
        );
        expect(sawZeroInt, isTrue);
        expect(sawEmptyString, isTrue);
      },
    );

    test('supports bytes, enumValue, constantFrom, oneOf, frequency, '
        'nullable, sized, recursive, and combine2..combine8', () {
      forAll(
        Gen.combine8(
          Gen.constant('fixed'),
          Gen.bytes(minLength: 1, maxLength: 4),
          Gen.enumValue(_Color.values),
          Gen.oneOf([Gen.constant(1), Gen.constant(2)]),
          Gen.frequency([(3, Gen.constant('a')), (1, Gen.constant('b'))]),
          Gen.integer(min: 1, max: 5).nullable(),
          Gen.sized((size) => Gen.integer(min: 0, max: size)),
          Gen.recursive<int>(
            base: Gen.constant(0),
            step: (self, depth) => self.map((v) => v + 1),
            maxDepth: 3,
          ),
        ),
        (tuple) {
          expect(tuple.$1, 'fixed');
          expect(tuple.$2.length, inInclusiveRange(1, 4));
          for (final byte in tuple.$2) {
            expect(byte, inInclusiveRange(0, 255));
          }
          expect(_Color.values, contains(tuple.$3));
          expect([1, 2], contains(tuple.$4));
          expect(['a', 'b'], contains(tuple.$5));
          if (tuple.$6 != null) expect(tuple.$6, inInclusiveRange(1, 5));
          expect(tuple.$7, greaterThanOrEqualTo(0));
          expect(tuple.$8, inInclusiveRange(0, 3));
        },
        runs: 50,
        seed: 99,
      );
    });
  });

  group('V-T-TP-GEN-002 Integrated Rose-tree shrinking', () {
    test('shrinks integers toward 0 and lists to minimal failing items', () {
      StatelessPropertyFailure<int>? intFailure;
      try {
        forAll(Gen.integer(min: 0, max: 500), (n) {
          if (n >= 42) throw StateError('too big: $n');
        }, seed: 123);
      } on StatelessPropertyFailure<int> catch (f) {
        intFailure = f;
      }
      expect(intFailure, isNotNull);
      expect(intFailure!.shrunkValue, 42);

      StatelessPropertyFailure<List<int>>? listFailure;
      try {
        forAll(Gen.list(Gen.integer(min: 0, max: 20), maxLength: 12), (xs) {
          if (xs.where((e) => e >= 5).length >= 2) {
            throw StateError('two large items');
          }
        }, seed: 456);
      } on StatelessPropertyFailure<List<int>> catch (f) {
        listFailure = f;
      }
      expect(listFailure, isNotNull);
      expect(listFailure!.shrunkValue, [5, 5]);
    });

    test(
      'preserves flatMap and where invariants across all shrink candidates',
      () {
        // Dependent generator: (bound, index) where 0 <= index < bound.
        final dependentGen = Gen.integer(min: 1, max: 30).flatMap(
          (bound) =>
              Gen.integer(min: 0, max: bound - 1).map((idx) => (bound, idx)),
        );

        StatelessPropertyFailure<(int, int)>? depFailure;
        try {
          forAll(dependentGen, ((int, int) pair) {
            expect(pair.$2, lessThan(pair.$1));
            if (pair.$1 >= 8 && pair.$2 >= 3) {
              throw StateError('hit dependent threshold');
            }
          }, seed: 101);
        } on StatelessPropertyFailure<(int, int)> catch (f) {
          depFailure = f;
        }
        expect(depFailure, isNotNull);
        expect(depFailure!.shrunkValue.$2, lessThan(depFailure.shrunkValue.$1));
        expect(depFailure.shrunkValue.$1, greaterThanOrEqualTo(8));
        expect(depFailure.shrunkValue.$2, 3);

        // Filtered pair generator shrinks component-wise to exact (8, 3).
        final filteredPairGen = Gen.combine2(
          Gen.integer(min: 1, max: 30),
          Gen.integer(min: 0, max: 29),
        ).where((pair) => pair.$2 < pair.$1);

        StatelessPropertyFailure<(int, int)>? filteredFailure;
        try {
          forAll(filteredPairGen, ((int, int) pair) {
            expect(pair.$2, lessThan(pair.$1));
            if (pair.$1 >= 8 && pair.$2 >= 3) {
              throw StateError('hit filtered threshold');
            }
          }, seed: 101);
        } on StatelessPropertyFailure<(int, int)> catch (f) {
          filteredFailure = f;
        }
        expect(filteredFailure, isNotNull);
        expect(filteredFailure!.shrunkValue, (8, 3));

        // Filtered generator: even numbers >= 4.
        final evenGen = Gen.integer(min: 4, max: 40).where((n) => n.isEven);
        StatelessPropertyFailure<int>? whereFailure;
        try {
          forAll(evenGen, (n) {
            expect(n.isEven, isTrue);
            if (n >= 10) throw StateError('even >= 10');
          }, seed: 202);
        } on StatelessPropertyFailure<int> catch (f) {
          whereFailure = f;
        }
        expect(whereFailure, isNotNull);
        expect(whereFailure!.shrunkValue, 10);
      },
    );

    test('shrinks sets, maps, doubles, and strings cleanly', () {
      StatelessPropertyFailure<Set<int>>? setFail;
      try {
        forAll(Gen.set(Gen.integer(min: 1, max: 10), minLength: 1), (s) {
          if (s.length >= 2 && s.contains(4)) throw StateError('set hit');
        }, seed: 303);
      } on StatelessPropertyFailure<Set<int>> catch (f) {
        setFail = f;
      }
      expect(setFail, isNotNull);
      expect(setFail!.shrunkValue.length, 2);
      expect(setFail.shrunkValue, contains(4));

      StatelessPropertyFailure<Map<int, String>>? mapFail;
      try {
        forAll(
          Gen.mapOf(
            Gen.integer(min: 0, max: 10),
            Gen.string(minLength: 1, maxLength: 4, asciiOnly: true),
            minLength: 1,
          ),
          (m) {
            if (m.length >= 2) throw StateError('map >= 2');
          },
          seed: 404,
        );
      } on StatelessPropertyFailure<Map<int, String>> catch (f) {
        mapFail = f;
      }
      expect(mapFail, isNotNull);
      expect(mapFail!.shrunkValue.length, 2);

      StatelessPropertyFailure<double>? dblFail;
      try {
        forAll(Gen.doubleValue(min: 0.0, max: 50.0), (d) {
          if (d >= 7.5) throw StateError('double >= 7.5');
        }, seed: 505);
      } on StatelessPropertyFailure<double> catch (f) {
        dblFail = f;
      }
      expect(dblFail, isNotNull);
      expect(dblFail!.shrunkValue, inInclusiveRange(7.5, 10.0));
    });
  });

  group('V-T-TP-GEN-003 Stateless runners and vacuity checks', () {
    test('passes valid synchronous and async algebraic properties', () async {
      final syncReport = forAll(Gen.combine2(Gen.integer(), Gen.integer()), (
        (int, int) pair,
      ) {
        expect(pair.$1 + pair.$2, pair.$2 + pair.$1);
      }, seed: 11);
      expect(syncReport.runsCompleted, 100);

      final asyncReport = await forAllAsync(
        Gen.list(Gen.integer(min: -10, max: 10), maxLength: 6),
        (xs) async {
          await Future<void>.value();
          expect(xs.reversed.toList().reversed.toList(), xs);
        },
        runs: 40,
        seed: 22,
      );
      expect(asyncReport.runsCompleted, 40);
    });

    test('replays identical failure from seed and rejects exhausted where', () {
      StatelessPropertyFailure<int>? first;
      try {
        forAll(Gen.integer(min: 0, max: 200), (n) {
          if (n > 15) throw StateError('boom');
        }, seed: 777);
      } on StatelessPropertyFailure<int> catch (f) {
        first = f;
      }
      expect(first, isNotNull);

      StatelessPropertyFailure<int>? replayed;
      try {
        forAll(Gen.integer(min: 0, max: 200), (n) {
          if (n > 15) throw StateError('boom');
        }, seed: first!.seed);
      } on StatelessPropertyFailure<int> catch (f) {
        replayed = f;
      }
      expect(replayed, isNotNull);
      expect(replayed!.originalValue, first!.originalValue);
      expect(replayed.shrunkValue, first.shrunkValue);

      expect(
        () => forAll(
          Gen.integer(
            min: 1,
            max: 5,
          ).where((n) => n > 100, maxFilterAttempts: 10),
          (_) {},
          seed: 1,
        ),
        throwsA(isA<GeneratorFilterExhaustedError>()),
      );
    });

    test('forAllGuided enforces requireClassified vacuity checks', () async {
      final report = await forAllGuided(
        Gen.integer(min: -5, max: 5),
        (n, ctx) {
          ctx.tag('sign', n < 0 ? 'neg' : 'nonNeg');
          if (n == 0) ctx.classify('zero');
        },
        runs: 40,
        seed: 33,
        requireClassified: const ['zero'],
      );
      expect(report.classifications['zero'], greaterThan(0));
      expect(report.toJson()['seed'], 33);

      await expectLater(
        forAllGuided(
          Gen.integer(min: 1, max: 5),
          (n, ctx) {
            ctx.classify('positive');
          },
          runs: 20,
          seed: 44,
          requireClassified: const ['negative'],
        ),
        throwsA(isA<PropertyVacuityFailure>()),
      );
    });
  });

  group('Wave 1 Neon Gen hardening', () {
    test(
      'C1: set, mapOf, and where succeed at size 0 and in forAll trial 0',
      () {
        final rng = Random(7);
        expect(
          Gen.integer().where((n) => n > 0).generate(rng, size: 0).value,
          greaterThan(0),
        );
        expect(
          Gen.set(
            Gen.integer(),
            minLength: 3,
          ).generate(rng, size: 0).value.length,
          greaterThanOrEqualTo(3),
        );
        expect(
          Gen.mapOf(
            Gen.integer(),
            Gen.boolean(),
            minLength: 3,
          ).generate(rng, size: 0).value.length,
          greaterThanOrEqualTo(3),
        );

        forAll(
          Gen.combine3(
            Gen.integer().where((n) => n > 0),
            Gen.set(Gen.integer(), minLength: 3),
            Gen.mapOf(Gen.integer(), Gen.boolean(), minLength: 3),
          ),
          (tuple) {
            expect(tuple.$1, greaterThan(0));
            expect(tuple.$2.length, greaterThanOrEqualTo(3));
            expect(tuple.$3.length, greaterThanOrEqualTo(3));
          },
          runs: 15,
          seed: 11,
        );
      },
    );

    test('H1 & L1: rejects NaN probabilities and empty alphabet entries', () {
      expect(
        () => Gen.boolean(trueProbability: double.nan),
        throwsArgumentError,
      );
      expect(
        () => Gen.integer().nullable(nullProbability: double.nan),
        throwsArgumentError,
      );
      expect(() => Gen.string(alphabet: const ['']), throwsArgumentError);
      expect(() => Gen.string(alphabet: const ['a', '']), throwsArgumentError);
    });

    test(
      'H2: doubleValue validates finite bounds and shrinks special doubles',
      () {
        expect(
          () => Gen.doubleValue(min: double.negativeInfinity, max: 1.0),
          throwsArgumentError,
        );
        expect(
          () => Gen.doubleValue(min: 0.0, max: double.infinity),
          throwsArgumentError,
        );
        expect(
          () => Gen.doubleValue(min: double.nan, max: 1.0),
          throwsArgumentError,
        );

        final gen = Gen.doubleValue(
          min: -10.0,
          max: 10.0,
          allowNan: true,
          allowInfinity: true,
        );
        final rng = Random(3);
        for (var i = 0; i < 100; i++) {
          final tree = gen.generate(rng, size: 12);
          final shrunk = tree.children.take(20).toList();
          expect(shrunk.every((c) => c.value != tree.value), isTrue);
        }
      },
    );
  });

  group('V-T-TP-GEN-005 App-domain built-in Gen set', () {
    test('validates arguments eagerly across app-domain generators', () {
      expect(
        () => Gen.dateTime(
          min: DateTime.utc(2025, 1, 2),
          max: DateTime.utc(2025, 1, 1),
        ),
        throwsArgumentError,
      );
      expect(
        () => Gen.duration(
          min: const Duration(seconds: 5),
          max: const Duration(seconds: 1),
        ),
        throwsArgumentError,
      );
      expect(
        () => Gen.bigInt(min: BigInt.from(10), max: BigInt.from(5)),
        throwsArgumentError,
      );
      expect(() => Gen.identifier(minLength: 0), throwsArgumentError);
      expect(
        () => Gen.identifier(minLength: 5, maxLength: 3),
        throwsArgumentError,
      );
      expect(() => Gen.slug(minLength: 0), throwsArgumentError);
      expect(() => Gen.slug(minLength: 6, maxLength: 2), throwsArgumentError);
      expect(() => Gen.uri(schemes: const []), throwsArgumentError);
      expect(() => Gen.uri(schemes: const ['1bad']), throwsArgumentError);
      expect(() => Gen.jsonValue(maxDepth: -1), throwsArgumentError);
      expect(() => Gen.jsonValue(maxCollectionLength: -1), throwsArgumentError);
      expect(() => Gen.jsonObject(maxDepth: -1), throwsArgumentError);
      expect(() => Gen.jsonObject(maxEntries: -1), throwsArgumentError);
    });

    test('dateTime and duration cover >32-bit ranges and handle size 0', () {
      final minDt = DateTime.utc(2000);
      final maxDt = DateTime.utc(2050);
      final dtGen = Gen.dateTime(min: minDt, max: maxDt);
      expect(dtGen.generate(Random(1), size: 0).value, minDt);

      final minMicro = minDt.microsecondsSinceEpoch;
      final maxMicro = maxDt.microsecondsSinceEpoch;
      var maxDeltaFromMin = 0;
      for (var i = 0; i < 80; i++) {
        final v = dtGen.generate(Random(100 + i), size: 64).value;
        expect(v.isUtc, isTrue);
        expect(v.microsecondsSinceEpoch, greaterThanOrEqualTo(minMicro));
        expect(v.microsecondsSinceEpoch, lessThanOrEqualTo(maxMicro));
        final delta = v.microsecondsSinceEpoch - minMicro;
        if (delta > maxDeltaFromMin) maxDeltaFromMin = delta;
      }
      // Span exceeds 32-bit nextInt limit (~1e15 us vs 1e9 us).
      expect(maxDeltaFromMin, greaterThan(0x7fffffff));

      final localDt = Gen.dateTime(
        min: DateTime(2020),
        max: DateTime(2022),
        utc: false,
      ).generate(Random(7), size: 32).value;
      expect(localDt.isUtc, isFalse);

      final negDurGen = Gen.duration(
        min: const Duration(days: -10),
        max: const Duration(days: -2),
      );
      expect(
        negDurGen.generate(Random(3), size: 0).value,
        const Duration(days: -2),
      );

      final durGen = Gen.duration(
        min: const Duration(days: -5),
        max: const Duration(days: 100),
      );
      expect(durGen.generate(Random(5), size: 0).value, Duration.zero);
    });

    test('bigInt handles >64-bit spans and shrinks toward zero/bound', () {
      final huge = BigInt.parse('100000000000000000000000000000');
      final gen = Gen.bigInt(min: -huge, max: huge);
      expect(gen.generate(Random(1), size: 0).value, BigInt.zero);

      final rng = Random(42);
      var sawBeyond64Bit = false;
      for (var i = 0; i < 50; i++) {
        final v = gen.generate(rng, size: 64).value;
        expect(v >= -huge && v <= huge, isTrue);
        if (v.abs() > (BigInt.one << 64)) {
          sawBeyond64Bit = true;
        }
      }
      expect(sawBeyond64Bit, isTrue);

      final failure = () {
        try {
          forAll(
            Gen.bigInt(min: BigInt.zero, max: huge),
            (v) => expect(v < BigInt.from(123456), isTrue),
            runs: 80,
            seed: 9,
          );
          return null;
        } on StatelessPropertyFailure<BigInt> catch (e) {
          return e;
        }
      }();
      expect(failure, isNotNull);
      expect(failure!.shrunkValue, BigInt.from(123456));
    });

    test(
      'identifier, slug, uuid, email, and uri keep syntax on all shrink steps',
      () {
        final idRegex = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
        final slugRegex = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');
        final uuidRegex = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-'
          r'[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        );
        final emailRegex = RegExp(
          r'^[a-z0-9]+(-[a-z0-9]+)*@[a-z0-9]+(-[a-z0-9]+)*\.[a-z]+$',
        );

        final idTree = Gen.identifier(
          minLength: 2,
          maxLength: 10,
        ).generate(Random(11), size: 48);
        expect(idRegex.hasMatch(idTree.value), isTrue);
        for (final c in idTree.children.take(30)) {
          expect(c.value.length, inInclusiveRange(2, 10));
          expect(idRegex.hasMatch(c.value), isTrue);
        }

        final slugGen = Gen.slug(minLength: 3, maxLength: 16);
        for (var i = 0; i < 40; i++) {
          final tree = slugGen.generate(Random(200 + i), size: i);
          expect(tree.value.length, inInclusiveRange(3, 16));
          expect(slugRegex.hasMatch(tree.value), isTrue);
          for (final c in tree.children.take(20)) {
            expect(c.value.length, inInclusiveRange(3, 16));
            expect(slugRegex.hasMatch(c.value), isTrue);
          }
        }

        final uuidGen = Gen.uuid();
        expect(
          uuidGen.generate(Random(1), size: 0).value,
          '00000000-0000-4000-8000-000000000000',
        );
        for (var i = 0; i < 30; i++) {
          final tree = uuidGen.generate(Random(300 + i), size: 48);
          expect(uuidRegex.hasMatch(tree.value), isTrue);
          for (final c in tree.children.take(25)) {
            expect(uuidRegex.hasMatch(c.value), isTrue);
          }
        }

        final emailTree = Gen.email().generate(Random(17), size: 48);
        expect(emailRegex.hasMatch(emailTree.value), isTrue);
        for (final c in emailTree.children.take(20)) {
          expect(emailRegex.hasMatch(c.value), isTrue);
        }

        final uriGen = Gen.uri(
          schemes: const ['custom'],
          includeQuery: false,
          includeFragment: false,
        );
        for (var i = 0; i < 30; i++) {
          final u = uriGen.generate(Random(400 + i), size: i + 10).value;
          expect(u.scheme, 'custom');
          expect(u.hasQuery, isFalse);
          expect(u.hasFragment, isFalse);
          expect(Uri.parse(u.toString()), u);
        }

        final fullUriTree = Gen.uri().generate(Random(99), size: 64);
        expect(Uri.parse(fullUriTree.value.toString()), fullUriTree.value);
        for (final c in fullUriTree.children.take(20)) {
          expect(Uri.parse(c.value.toString()), c.value);
        }
      },
    );

    test('jsonValue and jsonObject round-trip jsonEncode/jsonDecode', () {
      final flatJson = Gen.jsonValue(maxDepth: 0).generate(Random(5), size: 32);
      expect(flatJson.value is! List && flatJson.value is! Map, isTrue);

      final valGen = Gen.jsonValue(maxDepth: 3, maxCollectionLength: 4);
      for (var i = 0; i < 50; i++) {
        final tree = valGen.generate(Random(500 + i), size: i + 1);
        final decoded = jsonDecode(jsonEncode(tree.value));
        expect(jsonEncode(decoded), jsonEncode(tree.value));
        for (final c in tree.children.take(15)) {
          expect(() => jsonDecode(jsonEncode(c.value)), returnsNormally);
        }
      }

      final objFailure = () {
        try {
          forAll(
            Gen.jsonObject(maxDepth: 2, maxEntries: 4),
            (m) => expect(m.length < 2, isTrue),
            runs: 100,
            seed: 14,
          );
          return null;
        } on StatelessPropertyFailure<Map<String, Object?>> catch (e) {
          return e;
        }
      }();
      expect(objFailure, isNotNull);
      expect(objFailure!.shrunkValue.length, 2);
      expect(() => jsonEncode(objFailure.shrunkValue), returnsNormally);
    });

    test(
      'forAll shrinks dateTime, duration, uri, and uuid counterexamples',
      () {
        StatelessPropertyFailure<DateTime>? dtFail;
        try {
          forAll(
            Gen.dateTime(min: DateTime.utc(2020), max: DateTime.utc(2040)),
            (dt) => expect(dt.year < 2030, isTrue),
            runs: 100,
            seed: 3,
          );
        } on StatelessPropertyFailure<DateTime> catch (e) {
          dtFail = e;
        }
        expect(dtFail, isNotNull);
        expect(dtFail!.shrunkValue.year, 2030);
        expect(dtFail.shrunkValue.isUtc, isTrue);

        StatelessPropertyFailure<Duration>? durFail;
        try {
          forAll(
            Gen.duration(min: Duration.zero, max: const Duration(hours: 24)),
            (d) => expect(d < const Duration(minutes: 5), isTrue),
            runs: 100,
            seed: 3,
          );
        } on StatelessPropertyFailure<Duration> catch (e) {
          durFail = e;
        }
        expect(durFail, isNotNull);
        expect(durFail!.shrunkValue, const Duration(minutes: 5));

        StatelessPropertyFailure<Uri>? uriFail;
        try {
          forAll(
            Gen.uri(),
            (u) => expect(u.pathSegments.length < 2, isTrue),
            runs: 120,
            seed: 7,
          );
        } on StatelessPropertyFailure<Uri> catch (e) {
          uriFail = e;
        }
        expect(uriFail, isNotNull);
        expect(uriFail!.shrunkValue.pathSegments.length, 2);
        expect(uriFail.shrunkValue.hasQuery, isFalse);
        expect(uriFail.shrunkValue.hasFragment, isFalse);

        StatelessPropertyFailure<String>? uuidFail;
        try {
          forAll(
            Gen.uuid(),
            (id) => expect(id.startsWith('0'), isFalse),
            runs: 80,
            seed: 12,
          );
        } on StatelessPropertyFailure<String> catch (e) {
          uuidFail = e;
        }
        expect(uuidFail, isNotNull);
        expect(uuidFail!.shrunkValue, '00000000-0000-4000-8000-000000000000');
      },
    );
  });
}
