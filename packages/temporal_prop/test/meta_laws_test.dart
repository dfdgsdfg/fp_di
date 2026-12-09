// Seeded randomized meta-PBT law suite for temporal_prop's own internals.
//
// Covers V-T-VR-QL-001 (PastEvaluator vs. denotational ptLTL reference) and
// V-T-VR-QL-002 (TemporalSpec algebra, ModelChecker graph laws, and DDMin
// shrinker 1-minimality). See specs/verification/quality/spec.md.
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:temporal_prop/temporal_prop.dart';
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

// ===========================================================================
// 3. ModelChecker graph laws (V-T-VR-QL-002)
// ===========================================================================

const List<String> _labels = ['a', 'b', 'c'];

final class _Graph {
  final int nodeCount;
  final List<int> initials;
  final List<List<(String, int)>> edges;
  final Set<int> bad;
  final Set<int> p;
  final Set<int> q;

  _Graph({
    required this.nodeCount,
    required this.initials,
    required this.edges,
    required this.bad,
    required this.p,
    required this.q,
  });

  factory _Graph.random(Random rng) {
    final n = 4 + rng.nextInt(9); // 4..12
    final edges = [
      for (var u = 0; u < n; u++)
        [
          for (var e = rng.nextInt(4); e > 0; e--)
            (_labels[rng.nextInt(_labels.length)], rng.nextInt(n)),
        ],
    ];
    Set<int> subset(double prob) => {
      for (var u = 0; u < n; u++)
        if (rng.nextDouble() < prob) u,
    };
    return _Graph(
      nodeCount: n,
      initials: rng.nextInt(4) == 0 ? [0, 1 + rng.nextInt(n - 1)] : [0],
      edges: edges,
      bad: subset(0.2),
      p: subset(0.35),
      q: subset(0.3),
    );
  }

  bool hasEdge(int from, String label, int to) =>
      edges[from].any((e) => e.$1 == label && e.$2 == to);

  List<ModelAction<int>> get actions => [
    for (final l in _labels)
      ModelAction<int>(
        name: l,
        guard: (s) => edges[s].any((e) => e.$1 == l),
        step: (s) => [
          for (final e in edges[s])
            if (e.$1 == l) e.$2,
        ],
      ),
  ];

  /// Independent multi-source BFS distances from the initial states.
  Map<int, int> bfsDistances() {
    final dist = <int, int>{};
    final queue = Queue<int>();
    for (final i in initials) {
      if (dist.containsKey(i)) continue;
      dist[i] = 0;
      queue.add(i);
    }
    while (queue.isNotEmpty) {
      final u = queue.removeFirst();
      for (final (_, v) in edges[u]) {
        if (!dist.containsKey(v)) {
          dist[v] = dist[u]! + 1;
          queue.add(v);
        }
      }
    }
    return dist;
  }

  TemporalModel<int> safetyModel() => TemporalModel<int>(
    name: 'safety',
    initialStates: initials,
    actions: actions,
    invariants: [
      TemporalProperty.invariant<int>('safe', (s) => !bad.contains(s)),
    ],
  );

  TemporalModel<int> livenessModel(List<FairnessConstraint> fairness) =>
      TemporalModel<int>(
        name: 'liveness',
        initialStates: initials,
        actions: actions,
        fairness: fairness,
        liveness: [
          TemporalProperty.leadsTo<int>(
            'response',
            prop<int>(p.contains, label: 'P'),
            prop<int>(q.contains, label: 'Q'),
          ),
        ],
      );

  @override
  String toString() =>
      '_Graph(n=$nodeCount, init=$initials, edges=$edges, '
      'bad=$bad, P=$p, Q=$q)';
}

void _expectValidPath(
  _Graph g,
  List<ModelTraceStep<int>> cex, {
  required String reason,
}) {
  expect(cex, isNotEmpty, reason: reason);
  expect(g.initials, contains(cex.first.state), reason: '$reason (init)');
  expect(cex.first.actionName, isNull, reason: '$reason (init action)');
  for (var i = 0; i < cex.length; i++) {
    expect(cex[i].index, i, reason: '$reason (index field $i)');
  }
  for (var i = 1; i < cex.length; i++) {
    final from = cex[i - 1].state;
    final to = cex[i].state;
    final label = cex[i].actionName;
    expect(label, isNotNull, reason: '$reason (action at $i)');
    expect(
      g.hasEdge(from, label!, to),
      isTrue,
      reason: '$reason (edge $from -$label-> $to at $i is not in the model)',
    );
  }
}

// ===========================================================================
// 4. DDMin shrinker laws (V-T-VR-QL-002)
// ===========================================================================

typedef _VmSpec = TemporalSpec<int, void, String, void, void>;

/// Hidden safety bug: `arm`, then two `charge`, then `fire` drives the state
/// negative. `reset` disarms; `noop` is noise.
final class _ComboVM with TemporalHostMixin<int, void, String, void, void> {
  final bool buggy;
  int _value = 0;
  bool _armed = false;
  int _charges = 0;

  _ComboVM({this.buggy = true}) {
    initTemporalMonitor(initialState: _value);
  }

  @override
  _VmSpec get temporalSpec => _VmSpec.build((s) {
    s.invariant('nonNegative', holds: (x) => !x.hasState || x.state! >= 0);
  });

  void _emit(String event) {
    _value++;
    recordTemporal((m) => m.onStateChange(_value, event: event));
  }

  void arm() {
    _armed = true;
    _emit('arm');
  }

  void charge() {
    if (_armed) _charges++;
    _emit('charge');
  }

  void fire() {
    if (buggy && _armed && _charges >= 2) {
      _value = -1;
      recordTemporal((m) => m.onStateChange(_value, event: 'fire'));
      return;
    }
    _emit('fire');
  }

  void reset() {
    _armed = false;
    _charges = 0;
    _emit('reset');
  }

  void noop() => recordTemporal((m) => m.onEvent('noop'));

  void dispose() => disposeTemporalMonitor();
}

/// Hidden transition bug: after three `inc`, `wrap` resets the counter to 0,
/// violating monotonicity.
final class _CounterVM with TemporalHostMixin<int, void, String, void, void> {
  final bool buggy;
  int _value = 0;

  _CounterVM({this.buggy = true}) {
    initTemporalMonitor(initialState: _value);
  }

  @override
  _VmSpec get temporalSpec => _VmSpec.build((s) {
    s.transition('monotonic', (prev, next, _) => next >= prev);
  });

  void inc() {
    _value++;
    recordTemporal((m) => m.onStateChange(_value, event: 'inc'));
  }

  void wrap() {
    if (buggy && _value >= 3) {
      _value = 0;
    }
    recordTemporal((m) => m.onStateChange(_value, event: 'wrap'));
  }

  void noop() => recordTemporal((m) => m.onEvent('noop'));

  void dispose() => disposeTemporalMonitor();
}

/// Hidden liveness bug: a job started while both `setA` and `setB` are active
/// stays busy forever. `clear` resets both flags.
final class _JobVM with TemporalHostMixin<int, void, String, void, void> {
  final bool buggy;
  bool _a = false;
  bool _b = false;
  bool _stuck = false;

  _JobVM({this.buggy = true}) {
    initTemporalMonitor(initialState: 0);
  }

  @override
  _VmSpec get temporalSpec => _VmSpec.build((s) {
    s.leadsTo(
      'jobResolves',
      trigger: (x) => x.status.isBusy,
      target: (x) => x.status.isIdle,
    );
  });

  void setA() {
    _a = true;
    recordTemporal((m) => m.onEvent('setA'));
  }

  void setB() {
    _b = true;
    recordTemporal((m) => m.onEvent('setB'));
  }

  void clear() {
    _a = false;
    _b = false;
    recordTemporal((m) => m.onEvent('clear'));
  }

  void startJob() {
    if (_stuck) return;
    recordTemporal((m) => m.onTransitionStatus(TemporalTransitionStatus.busy));
    if (buggy && _a && _b) {
      _stuck = true;
      return;
    }
    recordTemporal((m) => m.onTransitionStatus(TemporalTransitionStatus.idle));
  }

  void dispose() => disposeTemporalMonitor();
}

final class _ShrinkCase<VM> {
  final TemporalGenerator<VM> Function({required bool buggy}) generator;
  final String expectedProperty;

  /// Multiset of action descriptions in the unique 1-minimal counterexample.
  final List<String> expectedMinimal;

  /// Action description expected as the last step of the minimal sequence.
  final String expectedLast;

  const _ShrinkCase({
    required this.generator,
    required this.expectedProperty,
    required this.expectedMinimal,
    required this.expectedLast,
  });
}

TemporalGenerator<_ComboVM> _comboGenerator({required bool buggy}) =>
    TemporalGenerator<_ComboVM>(
      name: 'combo',
      create: (_, _) => _ComboVM(buggy: buggy),
      actions: [
        PbtAction.sync('arm', (vm) => vm.arm(), weight: 2),
        PbtAction.sync('charge', (vm) => vm.charge(), weight: 3),
        PbtAction.sync('fire', (vm) => vm.fire(), weight: 2),
        PbtAction.sync('reset', (vm) => vm.reset()),
        PbtAction.sync('noop', (vm) => vm.noop(), weight: 2),
      ],
      dispose: (vm) => vm.dispose(),
      interleaving: AsyncInterleavingMode.sequential,
      defaultRuns: 200,
      defaultMaxSteps: 30,
    );

TemporalGenerator<_CounterVM> _counterGenerator({required bool buggy}) =>
    TemporalGenerator<_CounterVM>(
      name: 'counter',
      create: (_, _) => _CounterVM(buggy: buggy),
      actions: [
        PbtAction.sync('inc', (vm) => vm.inc(), weight: 3),
        PbtAction.sync('wrap', (vm) => vm.wrap()),
        PbtAction.sync('noop', (vm) => vm.noop(), weight: 2),
      ],
      dispose: (vm) => vm.dispose(),
      interleaving: AsyncInterleavingMode.sequential,
      defaultRuns: 200,
      defaultMaxSteps: 30,
    );

TemporalGenerator<_JobVM> _jobGenerator({required bool buggy}) =>
    TemporalGenerator<_JobVM>(
      name: 'job',
      create: (_, _) => _JobVM(buggy: buggy),
      actions: [
        PbtAction.sync('setA', (vm) => vm.setA()),
        PbtAction.sync('setB', (vm) => vm.setB()),
        PbtAction.sync('clear', (vm) => vm.clear()),
        PbtAction.sync('startJob', (vm) => vm.startJob(), weight: 2),
      ],
      dispose: (vm) => vm.dispose(),
      interleaving: AsyncInterleavingMode.sequential,
      defaultRuns: 200,
      defaultMaxSteps: 30,
    );

TemporalCounterexampleRecord _withSteps(
  TemporalCounterexampleRecord record,
  List<RecordedPbtStep> steps,
) => TemporalCounterexampleRecord(
  generatorName: record.generatorName,
  seed: record.seed,
  createSeed: record.createSeed,
  runIndex: record.runIndex,
  propertyName: record.propertyName,
  propertyKind: record.propertyKind,
  reason: record.reason,
  originalStepCount: steps.length,
  steps: steps,
  formattedTrace: record.formattedTrace,
);

String _stepKey(RecordedPbtStep s) => jsonEncode(s.toJson());

bool _isSubsequence(List<RecordedPbtStep> sub, List<RecordedPbtStep> full) {
  var j = 0;
  for (final s in full) {
    if (j < sub.length && _stepKey(sub[j]) == _stepKey(s)) j++;
  }
  return j == sub.length;
}

Future<bool> _reproduces<VM>(
  TemporalGenerator<VM> gen,
  TemporalCounterexampleRecord record,
  List<RecordedPbtStep> steps,
  String propertyName,
) async {
  final v = await replayCounterexample<VM>(gen, _withSteps(record, steps));
  return v != null && v.propertyName == propertyName;
}

Future<void> _checkShrinkLaws<VM>(_ShrinkCase<VM> c, int seed) async {
  final gen = c.generator(buggy: true);
  final ctx = '${gen.name} seed=$seed';

  final shrunk = await runTemporalGenerator<VM>(gen, seed: seed, shrink: true);
  expect(shrunk.passed, isFalse, reason: '$ctx: hidden bug not found');
  final failure = shrunk.failure!;
  expect(failure.violation.propertyName, c.expectedProperty, reason: ctx);

  // Same seed without shrinking reproduces the original failing history.
  final raw = await runTemporalGenerator<VM>(gen, seed: seed, shrink: false);
  final original = raw.failure!;
  expect(original.runIndex, failure.runIndex, reason: ctx);
  expect(original.minimalSteps.length, failure.originalStepCount, reason: ctx);

  final minimal = failure.minimalSteps;
  final describe = minimal.map((s) => s.description).toList();
  final ctxMin = '$ctx minimal=$describe';

  // Law: length never grows, and minimal is a subsequence of the original.
  expect(
    minimal.length,
    lessThanOrEqualTo(failure.originalStepCount),
    reason: ctxMin,
  );
  expect(
    _isSubsequence(minimal, original.minimalSteps),
    isTrue,
    reason: '$ctxMin is not a subsequence of the original history',
  );

  // Law: replaying the minimal steps reproduces the exact property.
  final record = failure.toCounterexampleRecord(generatorName: gen.name);
  final replayed = await replayCounterexample<VM>(gen, record);
  expect(replayed, isNotNull, reason: '$ctxMin replay did not fail');
  expect(
    replayed!.propertyName,
    failure.violation.propertyName,
    reason: ctxMin,
  );

  // Law: 1-minimality — removing any single step loses the target violation.
  for (var i = 0; i < minimal.length; i++) {
    final candidate = List<RecordedPbtStep>.of(minimal)..removeAt(i);
    expect(
      await _reproduces<VM>(
        gen,
        record,
        candidate,
        failure.violation.propertyName,
      ),
      isFalse,
      reason: '$ctxMin is not 1-minimal: removing step $i still reproduces',
    );
  }

  // The hidden bug has a unique 1-minimal shape.
  expect(
    describe.toList()..sort(),
    c.expectedMinimal.toList()..sort(),
    reason: ctxMin,
  );
  expect(describe.last, c.expectedLast, reason: ctxMin);
}

// ===========================================================================
// Tests
// ===========================================================================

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

  group('V-T-VR-QL-002 ModelChecker graph laws', () {
    const seed = 777001;
    const graphCount = 150;
    const checker = ModelChecker();

    test('safety counterexamples are BFS-shortest valid paths over '
        '$graphCount random graphs', () {
      final rng = Random(seed);
      var failing = 0;
      var passing = 0;
      for (var n = 0; n < graphCount; n++) {
        final g = _Graph.random(rng);
        final ctx = 'seed=$seed graph#$n $g';
        final dist = g.bfsDistances();
        final reachableBad = [
          for (final e in dist.entries)
            if (g.bad.contains(e.key)) e.value,
        ];

        final result = checker.verify(g.safetyModel());
        expect(result.truncated, isFalse, reason: ctx);

        if (reachableBad.isEmpty) {
          passing++;
          expect(result.passed, isTrue, reason: '$ctx false positive');
          expect(result.counterexample, isEmpty, reason: ctx);
          continue;
        }
        failing++;
        final shortest = reachableBad.reduce(min);
        expect(result.passed, isFalse, reason: ctx);
        expect(result.violatedProperty, 'safe', reason: ctx);
        expect(result.violationKind, 'Invariant', reason: ctx);
        expect(
          result.counterexample.length,
          shortest + 1,
          reason: '$ctx cex=${result.counterexample}',
        );
        _expectValidPath(g, result.counterexample, reason: ctx);
        expect(g.bad, contains(result.counterexample.last.state), reason: ctx);
        for (final step in result.counterexample.take(shortest)) {
          expect(g.bad, isNot(contains(step.state)), reason: ctx);
        }
      }
      expect(failing, greaterThan(10));
      expect(passing, greaterThan(10));
    });

    test('liveness verdicts are monotone (none => WF => SF) and every lasso '
        'is valid over $graphCount random graphs', () {
      final rng = Random(seed + 1);
      final weak = [for (final l in _labels) FairnessConstraint.weakFair(l)];
      final strong = [
        for (final l in _labels) FairnessConstraint.strongFair(l),
      ];
      var noneFailWfPass = 0;
      var wfFailSfPass = 0;
      var cycleLassos = 0;
      var stutterLassos = 0;
      var allPass = 0;

      for (var n = 0; n < graphCount; n++) {
        final g = _Graph.random(rng);
        final ctx = 'seed=$seed graph#$n $g';
        final dist = g.bfsDistances();

        final none = checker.verify(g.livenessModel(const []));
        final wf = checker.verify(g.livenessModel(weak));
        final sf = checker.verify(g.livenessModel(strong));

        // Without fairness every reachable P ∧ ¬Q state may stutter forever.
        final reachableTrigger = dist.keys.any(
          (u) => g.p.contains(u) && !g.q.contains(u),
        );
        expect(none.passed, !reachableTrigger, reason: '$ctx none');

        if (none.passed) {
          expect(wf.passed, isTrue, reason: '$ctx none => WF');
        }
        if (wf.passed) {
          expect(sf.passed, isTrue, reason: '$ctx WF => SF');
        }
        if (!none.passed && wf.passed) noneFailWfPass++;
        if (!wf.passed && sf.passed) wfFailSfPass++;
        if (none.passed) allPass++;

        for (final (label, r, fairnessConstraints) in [
          ('none', none, const <FairnessConstraint>[]),
          ('WF', wf, weak),
          ('SF', sf, strong),
        ]) {
          expect(r.truncated, isFalse, reason: '$ctx $label');
          if (r.passed) continue;
          final lctx =
              '$ctx [$label] cex=${r.counterexample} '
              'loop=${r.lassoLoopStartIndex}';
          expect(r.violatedProperty, 'response', reason: lctx);
          final loop = r.lassoLoopStartIndex;
          expect(loop, isNotNull, reason: lctx);
          final cex = r.counterexample;
          expect(loop, inInclusiveRange(0, cex.length - 1), reason: lctx);
          _expectValidPath(g, cex, reason: lctx);

          // Maximal ¬Q suffix contains a trigger (P ∧ ¬Q) at or before loop.
          var t = cex.length;
          while (t > 0 && !g.q.contains(cex[t - 1].state)) {
            t--;
          }
          expect(t, lessThanOrEqualTo(loop!), reason: '$lctx ¬Q suffix');
          expect(
            [for (var k = t; k <= loop; k++) cex[k].state].any(g.p.contains),
            isTrue,
            reason: '$lctx no trigger in ¬Q suffix',
          );

          if (loop == cex.length - 1) {
            stutterLassos++;
            // Under TLA+ <<A>>_s fairness on every action, only states with no
            // state-changing outgoing transition (e.$2 != s) may stutter.
            if (fairnessConstraints.isNotEmpty) {
              final s = cex.last.state;
              expect(g.edges[s].where((e) => e.$2 != s), isEmpty, reason: lctx);
            }
          } else {
            cycleLassos++;
            expect(
              cex.last.state,
              cex[loop].state,
              reason: '$lctx cycle does not close at loop start',
            );
            // The extracted cycle itself must witness every WF/SF constraint
            // under TLA+ <<A>>_s (state-changing) fairness semantics.
            final cycleActions = {
              for (var k = loop + 1; k < cex.length; k++)
                if (cex[k].state != cex[k - 1].state) cex[k].actionName!,
            };
            final cycleStates = {
              for (var k = loop; k < cex.length; k++) cex[k].state,
            };
            for (final f in fairnessConstraints) {
              if (cycleActions.any(f.matchesAction)) continue;
              if (f.kind == FairnessKind.weak) {
                expect(
                  cycleStates.any(
                    (s) => !g.edges[s].any(
                      (e) => e.$2 != s && f.matchesAction(e.$1),
                    ),
                  ),
                  isTrue,
                  reason: '$lctx extracted cycle violates $f',
                );
              } else {
                expect(
                  cycleStates.every(
                    (s) => !g.edges[s].any(
                      (e) => e.$2 != s && f.matchesAction(e.$1),
                    ),
                  ),
                  isTrue,
                  reason: '$lctx extracted cycle violates $f',
                );
              }
            }
          }
        }
      }

      expect(allPass, greaterThan(0), reason: 'no violation-free graphs');
      expect(noneFailWfPass, greaterThan(0), reason: 'none-fail/WF-pass');
      expect(wfFailSfPass, greaterThan(0), reason: 'WF-fail/SF-pass');
      expect(cycleLassos, greaterThan(0), reason: 'cycle lassos');
      expect(stutterLassos, greaterThan(0), reason: 'stutter lassos');
    });

    test(
      'extracted fair cycle avoids unfair self-loop and witnesses WF/SF',
      () {
        // SCC {0, 1}: 0 has an unfair self-loop `idle`, while `step` (WF) moves
        // 0 -> 1 and `back` (SF) moves 1 -> 0. Neither state satisfies target.
        final model = TemporalModel<int>(
          name: 'FairCycleWitnessRegression',
          initialStates: const [0],
          actions: [
            ModelAction<int>(
              name: 'idle',
              guard: (s) => s == 0,
              step: (_) => const [0],
            ),
            ModelAction<int>(
              name: 'step',
              guard: (s) => s == 0,
              step: (_) => const [1],
            ),
            ModelAction<int>(
              name: 'back',
              guard: (s) => s == 1,
              step: (_) => const [0],
            ),
          ],
          liveness: [
            TemporalProperty.leadsTo(
              'reaches2',
              prop<int>((s) => s == 0),
              prop<int>((s) => s == 2),
            ),
          ],
          fairness: [
            FairnessConstraint.weakFair('step'),
            FairnessConstraint.strongFair('back'),
          ],
        );

        final result = checker.verify(model);
        expect(result.passed, isFalse);
        final loop = result.lassoLoopStartIndex!;
        final cycleActions = {
          for (var i = loop + 1; i < result.counterexample.length; i++)
            result.counterexample[i].actionName!,
        };
        expect(cycleActions, containsAll(<String>['step', 'back']));
        expect(
          result.counterexample.last.state,
          result.counterexample[loop].state,
        );
      },
    );
  });

  group('V-T-VR-QL-002 DDMin shrinker laws', () {
    const seeds = [11, 22, 33, 44, 55, 66];
    final combo = _ShrinkCase<_ComboVM>(
      generator: _comboGenerator,
      expectedProperty: 'nonNegative',
      expectedMinimal: const ['arm', 'charge', 'charge', 'fire'],
      expectedLast: 'fire',
    );
    final counter = _ShrinkCase<_CounterVM>(
      generator: _counterGenerator,
      expectedProperty: 'monotonic',
      expectedMinimal: const ['inc', 'inc', 'inc', 'wrap'],
      expectedLast: 'wrap',
    );
    final job = _ShrinkCase<_JobVM>(
      generator: _jobGenerator,
      expectedProperty: 'jobResolves',
      expectedMinimal: const ['setA', 'setB', 'startJob'],
      expectedLast: 'startJob',
    );

    for (final s in seeds) {
      test('combo VM (safety) seed=$s', () => _checkShrinkLaws(combo, s));
      test(
        'counter VM (transition) seed=$s',
        () => _checkShrinkLaws(counter, s),
      );
      test('job VM (liveness) seed=$s', () => _checkShrinkLaws(job, s));
    }

    test('negative control: fixed VMs pass the same seeds', () async {
      for (final s in seeds) {
        expect(
          (await runTemporalGenerator(
            _comboGenerator(buggy: false),
            seed: s,
          )).passed,
          isTrue,
        );
        expect(
          (await runTemporalGenerator(
            _counterGenerator(buggy: false),
            seed: s,
          )).passed,
          isTrue,
        );
        expect(
          (await runTemporalGenerator(
            _jobGenerator(buggy: false),
            seed: s,
          )).passed,
          isTrue,
        );
      }
    });

    test(
      'negative control: a padded sequence is detected as not 1-minimal',
      () async {
        final gen = _comboGenerator(buggy: true);
        final result = await runTemporalGenerator(gen, seed: seeds.first);
        final failure = result.failure!;
        final record = failure.toCounterexampleRecord(generatorName: gen.name);
        final padded = [
          RecordedActionStep(actionIndex: 4, stepSeed: 1, description: 'noop'),
          ...failure.minimalSteps,
        ];
        expect(
          await _reproduces(
            gen,
            record,
            padded,
            failure.violation.propertyName,
          ),
          isTrue,
        );
        // Removing the padding step still reproduces, so the 1-minimality check
        // above would flag this sequence.
        expect(
          await _reproduces(
            gen,
            record,
            padded.sublist(1),
            failure.violation.propertyName,
          ),
          isTrue,
        );
      },
    );
  });
}
