// Seeded randomized meta-PBT law suite for temporal_prop_core internals.
//
// Covers V-T-VR-QL-001 (PastEvaluator vs. denotational ptLTL reference) and
// V-T-VR-QL-002 (TemporalSpec algebra). See specs/verification/quality/spec.md.
import 'dart:math';

import 'package:temporal_prop_core/temporal_prop_core.dart';
import 'package:test/test.dart';

// ===========================================================================
// 1. PastEvaluator vs. denotational reference (V-T-VR-QL-001)
// ===========================================================================

typedef _Ctx = List<bool>;
typedef _Expr = TemporalExpr<_Ctx>;

const int _atomCount = 3;

/// Deterministic random nested ptLTL AST generator over [_atomCount] atoms.
_Expr _genExpr(Random rng, int depth) {
  if (depth <= 0 || rng.nextInt(6) == 0) {
    if (rng.nextInt(6) == 0) return ConstExpr<_Ctx>(rng.nextBool());
    final k = rng.nextInt(_atomCount);
    return AtomExpr<_Ctx>((ctx) => ctx[k], label: 'p$k');
  }
  final d = depth - 1;
  return switch (rng.nextInt(9)) {
    0 => NotExpr<_Ctx>(_genExpr(rng, d)),
    1 => AndExpr<_Ctx>(_genExpr(rng, d), _genExpr(rng, d)),
    2 => OrExpr<_Ctx>(_genExpr(rng, d), _genExpr(rng, d)),
    3 => ImpliesExpr<_Ctx>(_genExpr(rng, d), _genExpr(rng, d)),
    4 => IffExpr<_Ctx>(_genExpr(rng, d), _genExpr(rng, d)),
    5 => OnceExpr<_Ctx>(_genExpr(rng, d)),
    6 => HistoricallyExpr<_Ctx>(_genExpr(rng, d)),
    7 => PreviouslyExpr<_Ctx>(_genExpr(rng, d)),
    _ => SinceExpr<_Ctx>(_genExpr(rng, d), _genExpr(rng, d)),
  };
}

List<_Ctx> _genTrace(Random rng, int length) => [
  for (var i = 0; i < length; i++)
    [for (var k = 0; k < _atomCount; k++) rng.nextBool()],
];

/// Independent offline denotational ptLTL reference, written directly from the
/// mathematical definitions over the whole prefix `trace[0..i]`.
///
/// Results are memoized per (node identity, i) so deep nested `since`/`once`
/// stay polynomial. [weakPreviously] is a deliberately wrong mutant used as a
/// negative control (`previously(P)` is `true` at step 0).
final class _OfflineRef {
  final List<_Ctx> trace;
  final bool weakPreviously;
  final Map<_Expr, List<bool?>> _memo = Map<_Expr, List<bool?>>.identity();

  _OfflineRef(this.trace, {this.weakPreviously = false});

  bool eval(_Expr e, int i) {
    final row = _memo.putIfAbsent(
      e,
      () => List<bool?>.filled(trace.length, null),
    );
    return row[i] ??= _evalUncached(e, i);
  }

  bool _evalUncached(_Expr e, int i) => switch (e) {
    ConstExpr<_Ctx>(:final value) => value,
    AtomExpr<_Ctx>(:final predicate) => predicate(trace[i]),
    NotExpr<_Ctx>(:final inner) => !eval(inner, i),
    AndExpr<_Ctx>(:final left, :final right) => eval(left, i) & eval(right, i),
    OrExpr<_Ctx>(:final left, :final right) => eval(left, i) | eval(right, i),
    ImpliesExpr<_Ctx>(:final antecedent, :final consequent) =>
      !eval(antecedent, i) | eval(consequent, i),
    IffExpr<_Ctx>(:final left, :final right) => eval(left, i) == eval(right, i),
    // once(P) at i: ∃ j ∈ [0..i]. P(j)
    OnceExpr<_Ctx>(:final inner) => [
      for (var j = 0; j <= i; j++) j,
    ].any((j) => eval(inner, j)),
    // historically(P) at i: ∀ j ∈ [0..i]. P(j)
    HistoricallyExpr<_Ctx>(:final inner) => [
      for (var j = 0; j <= i; j++) j,
    ].every((j) => eval(inner, j)),
    // previously(P) at i: i > 0 ∧ P(i - 1)
    PreviouslyExpr<_Ctx>(:final inner) =>
      i > 0 ? eval(inner, i - 1) : weakPreviously,
    // since(P, Q) at i: ∃ j ∈ [0..i]. Q(j) ∧ ∀ k ∈ (j..i]. P(k)
    SinceExpr<_Ctx>(:final ongoing, :final trigger) =>
      [for (var j = 0; j <= i; j++) j].any(
        (j) =>
            eval(trigger, j) &&
            [for (var k = j + 1; k <= i; k++) k].every((k) => eval(ongoing, k)),
      ),
  };
}

final Expando<_OfflineRef> _refByTrace = Expando<_OfflineRef>();

/// Denotational ptLTL value of [expr] at step [i] of [trace] (spec.md
/// "Denotational Reference"), memoized per trace object.
bool evalOffline(
  TemporalExpr<List<bool>> expr,
  List<List<bool>> trace,
  int i,
) => (_refByTrace[trace] ??= _OfflineRef(trace)).eval(expr, i);

bool _throwingPredicate(_Ctx _) =>
    throw StateError('guarded right branch must not be evaluated');

_Expr _boom() => AtomExpr<_Ctx>(_throwingPredicate, label: 'boom');

_Expr _atom(int k) => AtomExpr<_Ctx>((ctx) => ctx[k], label: 'p$k');

/// Random purely propositional subtree that contains a throwing atom.
_Expr _genPropositionalWithBoom(Random rng, int depth) {
  if (depth <= 0) return _boom();
  final other = rng.nextBool() ? _atom(rng.nextInt(_atomCount)) : _boom();
  final sub = _genPropositionalWithBoom(rng, depth - 1);
  return switch (rng.nextInt(5)) {
    0 => NotExpr<_Ctx>(sub),
    1 => AndExpr<_Ctx>(sub, other),
    2 => OrExpr<_Ctx>(other, sub),
    3 => ImpliesExpr<_Ctx>(sub, other),
    _ => IffExpr<_Ctx>(sub, other),
  };
}

// ===========================================================================
// 2. TemporalSpec algebra (V-T-VR-QL-002)
// ===========================================================================

typedef _Snap = TemporalSnapshot<int, String, String, void, void>;
typedef _Spec = TemporalSpec<int, String, String, void, void>;
typedef _Prop = SnapshotProperty<int, String, String, void, void>;

int _nameCounter = 0;

_Prop _genProperty(Random rng, String name) => switch (rng.nextInt(4)) {
  0 => TemporalProperty.always<_Snap>(name, literal<_Snap>(true)),
  1 => TemporalProperty.transition<_Snap>(name, literal<_Snap>(true)),
  2 => TemporalProperty.leadsTo<_Snap>(
    name,
    prop<_Snap>((s) => s.status.isBusy, label: 'busy'),
    prop<_Snap>((s) => s.status.isIdle, label: 'idle'),
  ),
  _ => TemporalProperty.eventually<_Snap>(name, literal<_Snap>(true)),
};

const List<int> _historySizes = [8, 16, 32, 64, 128];

_Spec _genSpec(Random rng, {int maxLength = 6}) {
  final n = rng.nextInt(maxLength + 1);
  return _Spec(
    properties: [
      for (var i = 0; i < n; i++) _genProperty(rng, 'p${_nameCounter++}'),
    ],
    debugLabel: 'spec${_nameCounter++}',
    maxTraceHistory: _historySizes[rng.nextInt(_historySizes.length)],
  );
}

/// Exact identity of the property sequence (TemporalSpec defines no `==`).
void _expectSameSequence(
  List<_Prop> actual,
  List<_Prop> expected, {
  required String reason,
}) {
  expect(actual.length, expected.length, reason: '$reason (length)');
  for (var i = 0; i < actual.length; i++) {
    expect(
      identical(actual[i], expected[i]),
      isTrue,
      reason: '$reason (index $i: ${actual[i].name} vs ${expected[i].name})',
    );
  }
}

void main() {
  group('V-T-VR-QL-001 PastEvaluator vs. denotational ptLTL reference', () {
    const seed = 20261205;
    const formulaCount = 300;

    test('matches evalOffline at every step on $formulaCount random '
        'formulas, and again after reset()', () {
      final rng = Random(seed);
      var pastFormulas = 0;
      var stepsChecked = 0;
      for (var f = 0; f < formulaCount; f++) {
        final expr = _genExpr(rng, 1 + rng.nextInt(5));
        if (expr.hasPastOperators) pastFormulas++;
        final evaluator = PastEvaluator.compile(expr);

        for (var round = 0; round < 2; round++) {
          if (round == 1) evaluator.reset();
          final trace = _genTrace(rng, 1 + rng.nextInt(25));
          for (var i = 0; i < trace.length; i++) {
            final online = evaluator.step(trace[i]);
            expect(
              online,
              evalOffline(expr, trace, i),
              reason:
                  'seed=$seed formula#$f round=$round step=$i\n'
                  '  expr=${expr.describe()}\n  trace=$trace',
            );
            stepsChecked++;
          }
        }
      }
      // Guard against a degenerate generator.
      expect(pastFormulas, greaterThan(formulaCount ~/ 2));
      expect(stepsChecked, greaterThan(formulaCount * 2));
    });

    test(
      'negative control: a mutant reference (weak previously) is detected',
      () {
        final rng = Random(seed + 1);
        var mismatches = 0;
        for (var f = 0; f < 200; f++) {
          final expr = _genExpr(rng, 1 + rng.nextInt(5));
          final evaluator = PastEvaluator.compile(expr);
          final trace = _genTrace(rng, 1 + rng.nextInt(25));
          final mutant = _OfflineRef(trace, weakPreviously: true);
          for (var i = 0; i < trace.length; i++) {
            if (evaluator.step(trace[i]) != mutant.eval(expr, i)) {
              mismatches++;
              break;
            }
          }
        }
        expect(mismatches, greaterThan(0));
      },
    );

    test(
      'purely propositional right branches short-circuit without throwing',
      () {
        final rng = Random(seed + 2);
        final ctx = <bool>[false, true, false];
        final f = ConstExpr<_Ctx>(false);
        final t = ConstExpr<_Ctx>(true);
        for (var n = 0; n < 50; n++) {
          final guarded = _genPropositionalWithBoom(rng, rng.nextInt(4));
          expect(guarded.hasPastOperators, isFalse);
          final cases = <(_Expr, bool)>[
            (ImpliesExpr<_Ctx>(f, guarded), true),
            (ImpliesExpr<_Ctx>(_atom(0), guarded), true),
            (AndExpr<_Ctx>(f, guarded), false),
            (AndExpr<_Ctx>(_atom(2), guarded), false),
            (OrExpr<_Ctx>(t, guarded), true),
            (OrExpr<_Ctx>(_atom(1), guarded), true),
            // Short-circuit inside a past operator stays safe too.
            (OnceExpr<_Ctx>(AndExpr<_Ctx>(f, guarded)), false),
          ];
          for (final (expr, expected) in cases) {
            final ev = PastEvaluator.compile(expr);
            for (var step = 0; step < 3; step++) {
              expect(ev.step(ctx), expected, reason: expr.describe());
            }
          }
        }
      },
    );

    test(
      'control: the throwing branch is evaluated when not short-circuited',
      () {
        final ctx = <bool>[true, true, true];
        for (final expr in <_Expr>[
          ImpliesExpr<_Ctx>(ConstExpr<_Ctx>(true), _boom()),
          AndExpr<_Ctx>(ConstExpr<_Ctx>(true), _boom()),
          OrExpr<_Ctx>(ConstExpr<_Ctx>(false), _boom()),
          IffExpr<_Ctx>(ConstExpr<_Ctx>(false), _boom()),
        ]) {
          expect(
            () => PastEvaluator.compile(expr).step(ctx),
            throwsStateError,
            reason: expr.describe(),
          );
        }
      },
    );

    test(
      'past-time right branches advance state while the left short-circuits',
      () {
        final a = _atom(0);
        final b = _atom(1);
        // ctx = [a, b, unused]
        bool run(_Expr expr, List<List<bool>> trace) {
          final ev = PastEvaluator.compile(expr);
          var last = false;
          for (final c in trace) {
            last = ev.step(c);
          }
          return last;
        }

        // a && once(b): b seen while a is false must still count later.
        expect(
          run(AndExpr<_Ctx>(a, OnceExpr<_Ctx>(b)), [
            [false, true, false],
            [true, false, false],
          ]),
          isTrue,
        );
        // a || previously(b): b at step 0 recorded while a short-circuits true.
        expect(
          run(OrExpr<_Ctx>(a, PreviouslyExpr<_Ctx>(b)), [
            [true, true, false],
            [false, false, false],
          ]),
          isTrue,
        );
        // a => previously(b): consequent advances while antecedent is false.
        expect(
          run(ImpliesExpr<_Ctx>(a, PreviouslyExpr<_Ctx>(b)), [
            [false, true, false],
            [true, false, false],
          ]),
          isTrue,
        );
        // a => historically(b): a broken b while a is false is remembered.
        expect(
          run(ImpliesExpr<_Ctx>(a, HistoricallyExpr<_Ctx>(b)), [
            [false, false, false],
            [true, true, false],
          ]),
          isFalse,
        );
        // a && since(a, b): trigger seen while the left branch is false.
        expect(
          run(AndExpr<_Ctx>(a, SinceExpr<_Ctx>(a, b)), [
            [false, true, false],
            [true, false, false],
          ]),
          isTrue,
        );
      },
    );
  });

  group('V-T-VR-QL-002 TemporalSpec algebraic laws', () {
    const seed = 4242;
    const specCount = 120;

    test('identity, associativity, and duplicate rejection over $specCount '
        'random specs', () {
      final rng = Random(seed);
      const empty = _Spec.empty();
      var nonEmpty = 0;
      for (var n = 0; n < specCount; n++) {
        final a = _genSpec(rng);
        final b = _genSpec(rng);
        final c = _genSpec(rng);
        final ctx = 'seed=$seed spec#$n';

        final leftId = empty + a;
        final rightId = a + empty;
        _expectSameSequence(
          leftId.properties,
          a.properties,
          reason: '$ctx empty + A',
        );
        _expectSameSequence(
          rightId.properties,
          a.properties,
          reason: '$ctx A + empty',
        );
        expect(
          leftId.maxTraceHistory,
          a.maxTraceHistory,
          reason: '$ctx empty + A history',
        );
        expect(
          rightId.maxTraceHistory,
          a.maxTraceHistory,
          reason: '$ctx A + empty history',
        );

        final left = (a + b) + c;
        final right = a + (b + c);
        final concat = [...a.properties, ...b.properties, ...c.properties];
        _expectSameSequence(left.properties, concat, reason: '$ctx (A+B)+C');
        _expectSameSequence(right.properties, concat, reason: '$ctx A+(B+C)');
        expect(
          left.maxTraceHistory,
          right.maxTraceHistory,
          reason: '$ctx history associativity',
        );

        if (a.isEmpty) {
          expect((a + a).isEmpty, isTrue, reason: ctx);
        } else {
          nonEmpty++;
          expect(() => a + a, throwsArgumentError, reason: '$ctx A + A');
          // Any single overlapping name is rejected too.
          final clash = _Spec(
            properties: [...b.properties, a.properties[rng.nextInt(a.length)]],
          );
          expect(() => a + clash, throwsArgumentError, reason: ctx);
          expect(() => clash + a, throwsArgumentError, reason: ctx);
        }
      }
      expect(nonEmpty, greaterThan(specCount ~/ 2));
    });

    test(
      'without(S) and where(...) preserve relative order and immutability',
      () {
        final rng = Random(seed + 1);
        for (var n = 0; n < specCount; n++) {
          final a = _genSpec(rng, maxLength: 8);
          final before = List<_Prop>.of(a.properties);
          final ctx = 'seed=$seed spec#$n names=${a.propertyNames}';

          final removed = <String>{
            for (final p in a.properties)
              if (rng.nextBool()) p.name,
            'unknown${_nameCounter++}',
          };
          final w = a.without(removed);
          _expectSameSequence(w.properties, [
            for (final p in before)
              if (!removed.contains(p.name)) p,
          ], reason: '$ctx without');

          final keepKinds = {
            for (final k in ['Always', 'Transition', 'LeadsTo', 'Eventually'])
              if (rng.nextBool()) k,
          };
          bool predicate(_Prop p) => keepKinds.contains(p.kindLabel);
          final filtered = a.where(predicate);
          _expectSameSequence(filtered.properties, [
            for (final p in before)
              if (predicate(p)) p,
          ], reason: '$ctx where');

          // Source spec is unchanged and every result is unmodifiable.
          _expectSameSequence(a.properties, before, reason: '$ctx source');
          expect(w.maxTraceHistory, a.maxTraceHistory, reason: ctx);
          expect(filtered.maxTraceHistory, a.maxTraceHistory, reason: ctx);
          for (final spec in [a, w, filtered]) {
            expect(
              () => spec.properties.add(_genProperty(rng, 'x')),
              throwsUnsupportedError,
              reason: ctx,
            );
          }
        }
      },
    );

    test('constructor copies its input list', () {
      final rng = Random(seed + 2);
      for (var n = 0; n < 20; n++) {
        final input = [
          for (var i = 0; i < 3; i++) _genProperty(rng, 'p${_nameCounter++}'),
        ];
        final spec = _Spec(properties: input);
        final snapshot = List<_Prop>.of(input);
        input
          ..clear()
          ..add(_genProperty(rng, 'p${_nameCounter++}'));
        _expectSameSequence(spec.properties, snapshot, reason: 'copy #$n');
      }
    });

    test('overriddenBy(O) replaces matching names in place and rejects '
        'unknown names', () {
      final rng = Random(seed + 3);
      var overrides = 0;
      for (var n = 0; n < specCount; n++) {
        final a = _genSpec(rng, maxLength: 8);
        final before = List<_Prop>.of(a.properties);
        final ctx = 'seed=$seed spec#$n names=${a.propertyNames}';

        final chosen = [
          for (final p in a.properties)
            if (rng.nextBool()) p.name,
        ]..shuffle(rng);
        final replacements = <String, _Prop>{
          for (final name in chosen) name: _genProperty(rng, name),
        };
        final o = _Spec(properties: replacements.values.toList());
        final result = a.overriddenBy(o);
        overrides += replacements.length;

        _expectSameSequence(result.properties, [
          for (final p in before) replacements[p.name] ?? p,
        ], reason: '$ctx overriddenBy');
        _expectSameSequence(a.properties, before, reason: '$ctx source');
        expect(result.propertyNames, a.propertyNames, reason: ctx);

        // Unknown names are rejected, even when mixed with known ones.
        final unknown = _Spec(
          properties: [
            ...replacements.values,
            _genProperty(rng, 'unknown${_nameCounter++}'),
          ],
        );
        expect(() => a.overriddenBy(unknown), throwsArgumentError, reason: ctx);
        _expectSameSequence(a.properties, before, reason: '$ctx after throw');
      }
      expect(overrides, greaterThan(specCount));
    });
  });
}
