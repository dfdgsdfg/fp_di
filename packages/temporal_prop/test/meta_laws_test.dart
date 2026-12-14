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
  _VmSpec get temporalSpec => _VmSpec.invariant(
    'nonNegative',
    holds: (x) => !x.hasState || x.state! >= 0,
  );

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
  _VmSpec get temporalSpec =>
      _VmSpec.transition('monotonic', (prev, next, _) => next >= prev);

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
  _VmSpec get temporalSpec => _VmSpec.leadsTo(
    'jobResolves',
    trigger: (x) => x.status.isBusy,
    target: (x) => x.status.isIdle,
  );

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
