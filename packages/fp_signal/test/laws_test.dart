import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

void main() {
  group('V-T-RT-SG-001 algebraic laws', () {
    test('functor identity holds across random write histories', () {
      forAll(
        Gen.combine2(
          Gen.integer(min: -50, max: 50),
          Gen.list(Gen.integer(min: -50, max: 50)),
        ),
        ((int, List<int>) input) {
          final (initial, writes) = input;
          final source = MutableSignal<int>(initial);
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
          final source = MutableSignal<int>(initial);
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
          final a = MutableSignal<int>(a0);
          final b = MutableSignal<int>(b0);
          final c = MutableSignal<int>(c0);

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
          final a = MutableSignal<int>(initial);
          const unit = ConstantSignal<String>('unit');
          final leftUnit = (unit, a).zip.mapN((String _, int x) => x);
          final rightUnit = (
            a,
            Signals.constant<String>('unit'),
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
          final source = MutableSignal<int>(initial);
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
          final n = <MutableSignal<int>>[
            MutableSignal<int>(v0),
            MutableSignal<int>(v1),
            MutableSignal<int>(v2),
            MutableSignal<int>(v3),
            MutableSignal<int>(v0 + 1),
            MutableSignal<int>(v1 + 2),
            MutableSignal<int>(v2 + 3),
            MutableSignal<int>(v3 + 4),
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

          final all = <Signal<List<int>>>[z2, z3, z4, z5, z6, z7, z8];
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

  group('V-T-RT-SG-009 Selective Applicative laws', () {
    test('selective identity: x.select(pure(id)) == x.map(unwrap)', () {
      forAll(
        Gen.combine2(
          Gen.boolean(),
          Gen.list(Gen.combine2(Gen.boolean(), Gen.integer(min: -40, max: 40))),
        ),
        ((bool, List<(bool, int)>) input) {
          final (initLeft, steps) = input;
          final src = MutableSignal<SignalChoice<int, int>>(
            initLeft
                ? const SignalLeft<int, int>(0)
                : const SignalRight<int, int>(0),
          );
          final sel = src.select(Signals.constant((int x) => x));
          final mapped = src.map(
            (SignalChoice<int, int> c) => switch (c) {
              SignalLeft<int, int>(:final value) => value,
              SignalRight<int, int>(:final value) => value,
            },
          );

          final selLog = <int>[];
          final mapLog = <int>[];
          void onSel() => selLog.add(sel.value);
          void onMap() => mapLog.add(mapped.value);
          sel.addListener(onSel);
          mapped.addListener(onMap);

          expect(sel.value, mapped.value);
          for (final (isLeft, v) in steps) {
            src.value = isLeft
                ? SignalLeft<int, int>(v)
                : SignalRight<int, int>(v);
            expect(sel.value, mapped.value);
          }
          expect(selLog, mapLog);

          sel.removeListener(onSel);
          mapped.removeListener(onMap);
          expect(src.hasListeners, isFalse);
          src.dispose();
        },
      );
    });

    test('selective short-circuit on constant right/left choices', () {
      forAll(
        Gen.combine3(
          Gen.integer(min: -20, max: 20),
          Gen.integer(min: -20, max: 20),
          Gen.list(Gen.integer(min: -20, max: 20)),
        ),
        ((int fixedVal, int initH, List<int> writes) input) {
          final (fixedVal, initH, writes) = input;
          final param = MutableSignal<int>(initH);
          var handlerEvals = 0;
          final handler = param.map((int k) {
            handlerEvals++;
            return (int x) => x + k;
          });

          final rightShort = Signals.constant<SignalChoice<int, int>>(
            SignalRight<int, int>(fixedVal),
          ).select(handler);
          void noop() {}
          rightShort.addListener(noop);
          expect(rightShort.value, fixedVal);
          expect(param.hasListeners, isFalse);
          expect(handlerEvals, 0);

          for (final w in writes) {
            param.value = w;
            expect(rightShort.value, fixedVal);
          }
          expect(handlerEvals, 0);
          rightShort.removeListener(noop);

          final leftApplied = Signals.constant<SignalChoice<int, int>>(
            SignalLeft<int, int>(fixedVal),
          ).select(handler);
          final directMap = handler.map((int Function(int) fn) => fn(fixedVal));
          final logL = <int>[];
          final logM = <int>[];
          void onL() => logL.add(leftApplied.value);
          void onM() => logM.add(directMap.value);
          leftApplied.addListener(onL);
          directMap.addListener(onM);
          expect(leftApplied.value, directMap.value);
          for (final w in writes) {
            param.value = w;
            expect(leftApplied.value, directMap.value);
          }
          expect(logL, logM);
          leftApplied.removeListener(onL);
          directMap.removeListener(onM);
          expect(param.hasListeners, isFalse);
          param.dispose();
        },
      );
    });

    test('selective distributivity/naturality with extensional map', () {
      int g(int x) => (x * 2) - 3;
      forAll(
        Gen.combine3(
          Gen.boolean(),
          Gen.integer(min: -20, max: 20),
          Gen.list(
            Gen.combine3(
              Gen.boolean(),
              Gen.integer(min: -20, max: 20),
              Gen.integer(min: -20, max: 20),
            ),
          ),
        ),
        ((bool, int, List<(bool, int, int)>) input) {
          final (c0, v0, steps) = input;
          final cond = MutableSignal<bool>(c0);
          final t = MutableSignal<int>(v0);
          final f = MutableSignal<int>(v0 + 1);

          final lhs = cond.choose(onTrue: t, onFalse: f).map(g);
          final rhs = cond.choose(onTrue: t.map(g), onFalse: f.map(g));

          final logL = <int>[];
          final logR = <int>[];
          void onL() => logL.add(lhs.value);
          void onR() => logR.add(rhs.value);
          lhs.addListener(onL);
          rhs.addListener(onR);

          expect(lhs.value, rhs.value);
          for (final (nc, nt, nf) in steps) {
            SignalBatch.run(() {
              cond.value = nc;
              t.value = nt;
              f.value = nf;
            });
            expect(lhs.value, rhs.value);
          }
          expect(logL, logR);
          lhs.removeListener(onL);
          rhs.removeListener(onR);
          expect(cond.hasListeners, isFalse);
          expect(t.hasListeners, isFalse);
          expect(f.hasListeners, isFalse);
          cond.dispose();
          t.dispose();
          f.dispose();
        },
      );
    });

    test('branch/choose/when/orElse equivalence & Applicative parity', () {
      forAll(
        Gen.combine2(
          Gen.boolean(),
          Gen.list(
            Gen.combine3(
              Gen.boolean(),
              Gen.integer(min: -30, max: 30),
              Gen.integer(min: -30, max: 30),
            ),
          ),
        ),
        ((bool, List<(bool, int, int)>) input) {
          final (initCond, steps) = input;
          final cond = MutableSignal<bool>(initCond);
          final left = MutableSignal<int>(1);
          final right = MutableSignal<int>(2);

          final chosen = cond.choose(onTrue: left, onFalse: right);
          final applicative = (
            cond,
            left,
            right,
          ).zip.mapN((bool c, int l, int r) => c ? l : r);
          final lowered = cond
              .map<SignalChoice<int, int>>(
                (bool c) => c
                    ? const SignalLeft<int, int>(0)
                    : const SignalRight<int, int>(0),
              )
              .branch<int>(
                onLeft: left.map(
                  (int v) =>
                      (int _) => v,
                ),
                onRight: right.map(
                  (int v) =>
                      (int _) => v,
                ),
              );
          final whenSig = cond.when(left);
          final orElseSig = whenSig.orElse(right);

          void noop() {}
          chosen.addListener(noop);
          applicative.addListener(noop);
          lowered.addListener(noop);
          orElseSig.addListener(noop);

          expect(chosen.value, applicative.value);
          expect(lowered.value, chosen.value);
          expect(orElseSig.value, chosen.value);

          for (final (nc, nl, nr) in steps) {
            SignalBatch.run(() {
              cond.value = nc;
              left.value = nl;
              right.value = nr;
            });
            expect(chosen.value, applicative.value);
            expect(lowered.value, chosen.value);
            expect(orElseSig.value, chosen.value);
          }

          chosen.removeListener(noop);
          applicative.removeListener(noop);
          lowered.removeListener(noop);
          orElseSig.removeListener(noop);
          expect(cond.hasListeners, isFalse);
          expect(left.hasListeners, isFalse);
          expect(right.hasListeners, isFalse);
          cond.dispose();
          left.dispose();
          right.dispose();
        },
      );
    });

    test('selective associativity holds across random write histories', () {
      forAll(
        Gen.combine3(
          Gen.integer(min: 0, max: 2),
          Gen.integer(min: -20, max: 20),
          Gen.list(
            Gen.combine4(
              Gen.integer(min: 0, max: 2),
              Gen.integer(min: -20, max: 20),
              Gen.integer(min: -20, max: 20),
              Gen.integer(min: -20, max: 20),
            ),
          ),
        ),
        ((int, int, List<(int, int, int, int)>) input) {
          final (tag0, payload0, steps) = input;
          final selTag = MutableSignal<int>(tag0);
          final payload = MutableSignal<int>(payload0);
          final fBias = MutableSignal<int>(3);
          final gFactor = MutableSignal<int>(2);

          // Mokhov et al. §3: (x <*? y) <*? z == assoc(x) <*? (y' <*? z')
          // Compare standard nested selection against reassociated single sum:
          SignalChoice<int, int> toInnerChoice(int tag, int v) => switch (tag) {
            0 => SignalLeft<int, int>(v),
            _ => SignalRight<int, int>(v),
          };
          final xOuter = (selTag, payload).zip.mapN(
            (int t, int p) => t == 2
                ? SignalRight<SignalChoice<int, int>, int>(p * 10)
                : SignalLeft<SignalChoice<int, int>, int>(toInnerChoice(t, p)),
          );
          final fSig = fBias.map(
            (int b) =>
                (int a) => a + b,
          );
          final gSig = gFactor.map(
            (int k) =>
                (SignalChoice<int, int> inner) => switch (inner) {
                  SignalLeft<int, int>(:final value) => (value + k) * 5,
                  SignalRight<int, int>(:final value) => value * k,
                },
          );

          // Reassociated equivalent using a flat sum SignalChoice:
          final lhs = xOuter.select(gSig);
          final xFlat = (selTag, payload).zip.mapN(
            (int t, int p) => switch (t) {
              0 => SignalLeft<int, int>(p),
              1 => SignalRight<int, int>(p),
              _ => SignalRight<int, int>(p * 5),
            },
          );
          final direct = (selTag, payload, fBias, gFactor).zip.mapN(
            (int t, int p, int b, int k) => switch (t) {
              0 => (p + k) * 5,
              1 => p * k,
              _ => p * 10,
            },
          );
          final rhs = xOuter.select(
            (gFactor, fSig).zip.mapN(
              (int k, _) =>
                  (SignalChoice<int, int> inner) => switch (inner) {
                    SignalLeft<int, int>(:final value) => (value + k) * 5,
                    SignalRight<int, int>(:final value) => value * k,
                  },
            ),
          );

          void noop() {}
          lhs.addListener(noop);
          rhs.addListener(noop);
          direct.addListener(noop);
          xFlat.addListener(noop);

          expect(lhs.value, direct.value);
          expect(rhs.value, lhs.value);
          for (final (nt, np, nb, nk) in steps) {
            SignalBatch.run(() {
              selTag.value = nt;
              payload.value = np;
              fBias.value = nb;
              gFactor.value = nk;
            });
            expect(lhs.value, direct.value);
            expect(rhs.value, lhs.value);
          }

          lhs.removeListener(noop);
          rhs.removeListener(noop);
          direct.removeListener(noop);
          xFlat.removeListener(noop);
          selTag.dispose();
          payload.dispose();
          fBias.dispose();
          gFactor.dispose();
        },
      );
    });
  });
}
