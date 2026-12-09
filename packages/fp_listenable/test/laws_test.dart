import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:temporal_prop/temporal_prop.dart';

void main() {
  group('V-T-RT-VL-001 algebraic laws', () {
    test('functor identity holds across random write histories', () {
      forAll(
        Gen.combine2(
          Gen.integer(min: -50, max: 50),
          Gen.list(Gen.integer(min: -50, max: 50)),
        ),
        ((int, List<int>) input) {
          final (initial, writes) = input;
          final source = BatchValueNotifier<int>(initial);
          final idDerived = source.map((int x) => x);

          final directLog = <int>[];
          final idLog = <int>[];
          void onDirect() => directLog.add(source.value);
          void onId() => idLog.add(idDerived.value);

          source.addListener(onDirect);
          idDerived.addListener(onId);

          expect(idDerived.value, source.value);
          for (final w in writes) {
            source.value = w;
            expect(idDerived.value, source.value);
          }

          expect(idLog, directLog);

          source.removeListener(onDirect);
          idDerived.removeListener(onId);

          // Detached parity after more writes.
          for (final w in writes.reversed) {
            source.value = w;
            expect(idDerived.value, source.value);
          }
          expect(source.hasListeners, isFalse);
          source.dispose();
        },
      );
    });

    test('functor composition holds for extensional transforms', () {
      int f(int x) => x * 3 + 1;
      int g(int y) => (y ~/ 2) - 5;

      forAll(
        Gen.combine2(
          Gen.integer(min: -40, max: 40),
          Gen.list(Gen.integer(min: -40, max: 40)),
        ),
        ((int, List<int>) input) {
          final (initial, writes) = input;
          final source = BatchValueNotifier<int>(initial);
          final chained = source.map(f).map(g);
          final composed = source.map((int x) => g(f(x)));

          final chainedLog = <int>[];
          final composedLog = <int>[];
          void onChained() => chainedLog.add(chained.value);
          void onComposed() => composedLog.add(composed.value);

          chained.addListener(onChained);
          composed.addListener(onComposed);

          expect(chained.value, composed.value);
          for (final w in writes) {
            source.value = w;
            expect(chained.value, composed.value);
          }

          expect(chainedLog, composedLog);

          chained.removeListener(onChained);
          composed.removeListener(onComposed);
          expect(source.hasListeners, isFalse);
          source.dispose();
        },
      );
    });

    test('product associativity holds modulo tuple nesting', () {
      forAll(
        Gen.combine4(
          Gen.integer(min: -20, max: 20),
          Gen.integer(min: -20, max: 20),
          Gen.integer(min: -20, max: 20),
          Gen.list(
            Gen.combine2(
              Gen.integer(min: 0, max: 2),
              Gen.integer(min: -20, max: 20),
            ),
          ),
        ),
        ((int, int, int, List<(int, int)>) input) {
          final (a0, b0, c0, writes) = input;
          final a = BatchValueNotifier<int>(a0);
          final b = BatchValueNotifier<int>(b0);
          final c = BatchValueNotifier<int>(c0);

          final left = (
            (a, b).zip,
            c,
          ).zip.mapN(((int, int) ab, int cv) => (ab.$1, ab.$2, cv));
          final right = (
            a,
            (b, c).zip,
          ).zip.mapN((int av, (int, int) bc) => (av, bc.$1, bc.$2));

          final leftLog = <(int, int, int)>[];
          final rightLog = <(int, int, int)>[];
          void onLeft() => leftLog.add(left.value);
          void onRight() => rightLog.add(right.value);

          left.addListener(onLeft);
          right.addListener(onRight);

          expect(left.value, right.value);
          for (final (target, val) in writes) {
            switch (target) {
              case 0:
                a.value = val;
              case 1:
                b.value = val;
              default:
                c.value = val;
            }
            expect(left.value, right.value);
          }
          expect(leftLog, rightLog);

          left.removeListener(onLeft);
          right.removeListener(onRight);
          a.dispose();
          b.dispose();
          c.dispose();
        },
      );
    });

    test('left and right constant units act as algebraic identities', () {
      forAll(
        Gen.combine2(
          Gen.integer(min: -50, max: 50),
          Gen.list(Gen.integer(min: -50, max: 50)),
        ),
        ((int, List<int>) input) {
          final (initial, writes) = input;
          final a = BatchValueNotifier<int>(initial);
          const unit = ConstantValueListenable<String>('unit');
          final leftUnit = (unit, a).zip.mapN((String _, int x) => x);
          final rightUnit = (
            a,
            ValueListenables.constant<String>('unit'),
          ).zip.mapN((int x, String _) => x);

          final aLog = <int>[];
          final lLog = <int>[];
          final rLog = <int>[];
          void onA() => aLog.add(a.value);
          void onL() => lLog.add(leftUnit.value);
          void onR() => rLog.add(rightUnit.value);

          a.addListener(onA);
          leftUnit.addListener(onL);
          rightUnit.addListener(onR);

          expect(leftUnit.value, a.value);
          expect(rightUnit.value, a.value);
          for (final w in writes) {
            a.value = w;
            expect(leftUnit.value, a.value);
            expect(rightUnit.value, a.value);
          }

          expect(lLog, aLog);
          expect(rLog, aLog);

          a.removeListener(onA);
          leftUnit.removeListener(onL);
          rightUnit.removeListener(onR);
          expect(a.hasListeners, isFalse);
          a.dispose();
        },
      );
    });

    test('distinct is idempotent', () {
      forAll(
        Gen.combine2(
          Gen.integer(min: 0, max: 10),
          Gen.list(Gen.integer(min: 0, max: 10)),
        ),
        ((int, List<int>) input) {
          final (initial, writes) = input;
          final source = BatchValueNotifier<int>(initial);
          bool sameParity(int p, int n) => p.isEven == n.isEven;

          final single = source.distinct(equals: sameParity);
          final doubleDistinct = single.distinct(equals: sameParity);

          final sLog = <int>[];
          final dLog = <int>[];
          void onS() => sLog.add(single.value);
          void onD() => dLog.add(doubleDistinct.value);

          single.addListener(onS);
          doubleDistinct.addListener(onD);

          expect(doubleDistinct.value, single.value);
          for (final w in writes) {
            source.value = w;
            expect(doubleDistinct.value, single.value);
          }
          expect(dLog, sLog);

          single.removeListener(onS);
          doubleDistinct.removeListener(onD);
          expect(source.hasListeners, isFalse);
          source.dispose();
        },
      );
    });

    test('arity 2 through 8 zip and mapN preserve element order', () {
      forAll(
        Gen.combine5(
          Gen.integer(min: 1, max: 9),
          Gen.integer(min: 1, max: 9),
          Gen.integer(min: 1, max: 9),
          Gen.integer(min: 1, max: 9),
          Gen.list(Gen.integer(min: 0, max: 7)),
        ),
        ((int, int, int, int, List<int>) input) {
          final (v0, v1, v2, v3, indices) = input;
          final n = <BatchValueNotifier<int>>[
            BatchValueNotifier<int>(v0),
            BatchValueNotifier<int>(v1),
            BatchValueNotifier<int>(v2),
            BatchValueNotifier<int>(v3),
            BatchValueNotifier<int>(v0 + 1),
            BatchValueNotifier<int>(v1 + 2),
            BatchValueNotifier<int>(v2 + 3),
            BatchValueNotifier<int>(v3 + 4),
          ];

          final z2 = (n[0], n[1]).zip.mapN((int a, int b) => <int>[a, b]);
          final z3 = (
            n[0],
            n[1],
            n[2],
          ).zip.mapN((int a, int b, int c) => <int>[a, b, c]);
          final z4 = (
            n[0],
            n[1],
            n[2],
            n[3],
          ).zip.mapN((int a, int b, int c, int d) => <int>[a, b, c, d]);
          final z5 = (n[0], n[1], n[2], n[3], n[4]).zip.mapN(
            (int a, int b, int c, int d, int e) => <int>[a, b, c, d, e],
          );
          final z6 = (n[0], n[1], n[2], n[3], n[4], n[5]).zip.mapN(
            (int a, int b, int c, int d, int e, int f) => <int>[
              a,
              b,
              c,
              d,
              e,
              f,
            ],
          );
          final z7 = (n[0], n[1], n[2], n[3], n[4], n[5], n[6]).zip.mapN(
            (int a, int b, int c, int d, int e, int f, int g) => <int>[
              a,
              b,
              c,
              d,
              e,
              f,
              g,
            ],
          );
          final z8 = (n[0], n[1], n[2], n[3], n[4], n[5], n[6], n[7]).zip.mapN(
            (int a, int b, int c, int d, int e, int f, int g, int h) => <int>[
              a,
              b,
              c,
              d,
              e,
              f,
              g,
              h,
            ],
          );

          final all = <ValueListenable<List<int>>>[z2, z3, z4, z5, z6, z7, z8];
          void noop() {}
          for (final item in all) {
            item.addListener(noop);
          }

          for (final idx in indices) {
            n[idx].value = n[idx].value + 10;
            for (var arity = 2; arity <= 8; arity++) {
              final expected = <int>[
                for (var k = 0; k < arity; k++) n[k].value,
              ];
              expect(all[arity - 2].value, expected);
            }
          }

          for (final item in all) {
            item.removeListener(noop);
          }
          for (final item in n) {
            expect(item.hasListeners, isFalse);
            item.dispose();
          }
        },
      );
    });
  });
}
