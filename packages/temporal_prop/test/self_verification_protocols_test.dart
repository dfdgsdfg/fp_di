import 'dart:collection';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Suite 1: Parallel Isolate Coordinator handshake model
// ---------------------------------------------------------------------------

enum _WorkerPhase { running, failureDetected, donePass, doneFail, cancelled }

final class _CoordState {
  final _WorkerPhase w0;
  final _WorkerPhase w1;
  final _WorkerPhase w2;
  final int? winnerWorker;
  final bool finished;
  final bool preempted;
  final bool lowerCancelledWhileHigherWon;

  const _CoordState({
    required this.w0,
    required this.w1,
    required this.w2,
    required this.winnerWorker,
    required this.finished,
    required this.preempted,
    required this.lowerCancelledWhileHigherWon,
  });

  factory _CoordState.initial() => const _CoordState(
    w0: _WorkerPhase.running,
    w1: _WorkerPhase.running,
    w2: _WorkerPhase.running,
    winnerWorker: null,
    finished: false,
    preempted: false,
    lowerCancelledWhileHigherWon: false,
  );

  _WorkerPhase worker(int i) => switch (i) {
    0 => w0,
    1 => w1,
    _ => w2,
  };

  _CoordState copyWith({
    _WorkerPhase? w0,
    _WorkerPhase? w1,
    _WorkerPhase? w2,
    int? winnerWorker,
    bool clearWinner = false,
    bool? finished,
    bool? preempted,
    bool? lowerCancelledWhileHigherWon,
  }) => _CoordState(
    w0: w0 ?? this.w0,
    w1: w1 ?? this.w1,
    w2: w2 ?? this.w2,
    winnerWorker: clearWinner ? null : (winnerWorker ?? this.winnerWorker),
    finished: finished ?? this.finished,
    preempted: preempted ?? this.preempted,
    lowerCancelledWhileHigherWon:
        lowerCancelledWhileHigherWon ?? this.lowerCancelledWhileHigherWon,
  );

  _CoordState withWorker(int i, _WorkerPhase phase) => switch (i) {
    0 => copyWith(w0: phase),
    1 => copyWith(w1: phase),
    _ => copyWith(w2: phase),
  };

  static bool isSettled(_WorkerPhase p) =>
      p == _WorkerPhase.donePass ||
      p == _WorkerPhase.doneFail ||
      p == _WorkerPhase.cancelled;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CoordState &&
          w0 == other.w0 &&
          w1 == other.w1 &&
          w2 == other.w2 &&
          winnerWorker == other.winnerWorker &&
          finished == other.finished &&
          preempted == other.preempted &&
          lowerCancelledWhileHigherWon == other.lowerCancelledWhileHigherWon;

  @override
  int get hashCode => Object.hash(
    w0,
    w1,
    w2,
    winnerWorker,
    finished,
    preempted,
    lowerCancelledWhileHigherWon,
  );

  @override
  String toString() =>
      'Coord($w0,$w1,$w2,win=$winnerWorker,done=$finished,pre=$preempted)';
}

TemporalModel<_CoordState> _buildCoordinatorModel({
  required String name,
  required bool lowestPolicy,
  bool bugUseFailFastInLowest = false,
  bool bugSkipCancelSiblings = false,
}) {
  final effectiveFailFast = !lowestPolicy || bugUseFailFastInLowest;

  _CoordState onDetectFailure(_CoordState s, int w) {
    if (effectiveFailFast) {
      if (s.winnerWorker == null) {
        var next = s
            .withWorker(w, _WorkerPhase.failureDetected)
            .copyWith(winnerWorker: w);
        if (!bugSkipCancelSiblings) {
          var lowerCancelled = s.lowerCancelledWhileHigherWon;
          for (var j = 0; j < 3; j++) {
            if (j == w) continue;
            final p = next.worker(j);
            if (p == _WorkerPhase.running ||
                p == _WorkerPhase.failureDetected) {
              next = next.withWorker(j, _WorkerPhase.cancelled);
              if (lowestPolicy && j < w) {
                lowerCancelled = true;
              }
            }
          }
          next = next.copyWith(lowerCancelledWhileHigherWon: lowerCancelled);
        }
        return next;
      }
      return s.withWorker(w, _WorkerPhase.cancelled);
    }

    // Two-stage lowestRunIndex policy: only shards > winner are cancelled.
    final prevWinner = s.winnerWorker;
    if (prevWinner == null || w < prevWinner) {
      var next = s
          .withWorker(w, _WorkerPhase.failureDetected)
          .copyWith(
            winnerWorker: w,
            preempted: s.preempted || (prevWinner != null && w < prevWinner),
          );
      if (!bugSkipCancelSiblings) {
        if (prevWinner != null) {
          final prevPhase = next.worker(prevWinner);
          if (prevPhase == _WorkerPhase.running ||
              prevPhase == _WorkerPhase.failureDetected ||
              prevPhase == _WorkerPhase.doneFail) {
            next = next.withWorker(prevWinner, _WorkerPhase.cancelled);
          }
        }
        for (var j = w + 1; j < 3; j++) {
          final p = next.worker(j);
          if (p == _WorkerPhase.running || p == _WorkerPhase.failureDetected) {
            next = next.withWorker(j, _WorkerPhase.cancelled);
          }
        }
      }
      return next;
    }
    return s.withWorker(w, _WorkerPhase.cancelled);
  }

  final actions = <ModelAction<_CoordState>>[
    for (var w = 0; w < 3; w++) ...[
      ModelAction<_CoordState>.deterministic(
        name: 'DetectFailure_$w',
        guard: (s) => !s.finished && s.worker(w) == _WorkerPhase.running,
        step: (s) => onDetectFailure(s, w),
      ),
      ModelAction<_CoordState>.deterministic(
        name: 'DeliverFailure_$w',
        guard: (s) =>
            !s.finished && s.worker(w) == _WorkerPhase.failureDetected,
        step: (s) => s.withWorker(w, _WorkerPhase.doneFail),
      ),
      ModelAction<_CoordState>.deterministic(
        name: 'FinishPass_$w',
        guard: (s) => !s.finished && s.worker(w) == _WorkerPhase.running,
        step: (s) => s.withWorker(w, _WorkerPhase.donePass),
      ),
    ],
    ModelAction<_CoordState>.deterministic(
      name: 'CoordinatorComplete',
      guard: (s) {
        if (s.finished) return false;
        final win = s.winnerWorker;
        if (win == null) {
          return _CoordState.isSettled(s.w0) &&
              _CoordState.isSettled(s.w1) &&
              _CoordState.isSettled(s.w2);
        }
        if (s.worker(win) != _WorkerPhase.doneFail) return false;
        if (bugSkipCancelSiblings) return true;
        for (var j = 0; j < 3; j++) {
          if (j != win && !_CoordState.isSettled(s.worker(j))) return false;
        }
        return true;
      },
      step: (s) => s.copyWith(finished: true),
    ),
  ];

  return TemporalModel<_CoordState>(
    name: name,
    initialStates: [_CoordState.initial()],
    actions: actions,
    invariants: [
      TemporalProperty.invariant(
        'AllWorkersTerminatedAtEnd',
        (s) =>
            !s.finished ||
            (_CoordState.isSettled(s.w0) &&
                _CoordState.isSettled(s.w1) &&
                _CoordState.isSettled(s.w2)),
      ),
      if (lowestPolicy)
        TemporalProperty.invariant(
          'LowestRunNeverCancelled',
          (s) => !s.lowerCancelledWhileHigherWon,
        ),
      TemporalProperty.invariant(
        'SingleDoneFail',
        (s) =>
            [
              s.w0,
              s.w1,
              s.w2,
            ].where((p) => p == _WorkerPhase.doneFail).length <=
            1,
      ),
    ],
    fairness: [for (final a in actions) FairnessConstraint.weakFair(a.name)],
    liveness: [
      TemporalProperty.eventually(
        'CoordinatorTerminates',
        prop<_CoordState>((s) => s.finished, label: 'finished'),
      ),
    ],
    witnesses: [
      ModelWitness<_CoordState>(
        name: 'EarlierPreemptsLater',
        predicate: (s) => s.finished && s.preempted && s.winnerWorker == 0,
      ),
    ],
    isTerminalState: (s) => s.finished,
    checkDeadlock: true,
  );
}

// ---------------------------------------------------------------------------
// Suite 2: TemporalMonitor obligation & timer lifecycle model
// ---------------------------------------------------------------------------

enum _ObligationPhase { idle, pending, fulfilled, timedOut }

enum _TimerPhase { off, armed, fired, cancelled }

final class _MonitorState {
  final bool disposed;
  final _ObligationPhase obligation;
  final _TimerPhase timer;
  final bool cleanFulfilledAndDisposed;

  const _MonitorState({
    required this.disposed,
    required this.obligation,
    required this.timer,
    required this.cleanFulfilledAndDisposed,
  });

  factory _MonitorState.initial() => const _MonitorState(
    disposed: false,
    obligation: _ObligationPhase.idle,
    timer: _TimerPhase.off,
    cleanFulfilledAndDisposed: false,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _MonitorState &&
          disposed == other.disposed &&
          obligation == other.obligation &&
          timer == other.timer &&
          cleanFulfilledAndDisposed == other.cleanFulfilledAndDisposed;

  @override
  int get hashCode =>
      Object.hash(disposed, obligation, timer, cleanFulfilledAndDisposed);

  @override
  String toString() =>
      'Monitor(disp=$disposed,obl=$obligation,tmr=$timer,'
      'clean=$cleanFulfilledAndDisposed)';
}

TemporalModel<_MonitorState> _buildMonitorModel({
  required String name,
  bool bugLeakTimerOnDispose = false,
  bool bugTimerFiresAfterFulfilled = false,
}) {
  final actions = <ModelAction<_MonitorState>>[
    ModelAction<_MonitorState>.deterministic(
      name: 'TriggerObligation',
      guard: (s) => !s.disposed && s.obligation == _ObligationPhase.idle,
      step: (s) => _MonitorState(
        disposed: false,
        obligation: _ObligationPhase.pending,
        timer: _TimerPhase.armed,
        cleanFulfilledAndDisposed: false,
      ),
    ),
    ModelAction<_MonitorState>.deterministic(
      name: 'FulfillObligation',
      guard: (s) => !s.disposed && s.obligation == _ObligationPhase.pending,
      step: (s) => _MonitorState(
        disposed: false,
        obligation: _ObligationPhase.fulfilled,
        timer: bugTimerFiresAfterFulfilled
            ? _TimerPhase.armed
            : _TimerPhase.cancelled,
        cleanFulfilledAndDisposed: false,
      ),
    ),
    ModelAction<_MonitorState>.deterministic(
      name: 'TimerFire',
      guard: (s) =>
          s.timer == _TimerPhase.armed &&
          (s.obligation == _ObligationPhase.pending ||
              (bugTimerFiresAfterFulfilled &&
                  s.obligation == _ObligationPhase.fulfilled)),
      step: (s) => _MonitorState(
        disposed: s.disposed,
        obligation: s.obligation == _ObligationPhase.pending
            ? _ObligationPhase.timedOut
            : s.obligation,
        timer: _TimerPhase.fired,
        cleanFulfilledAndDisposed: s.cleanFulfilledAndDisposed,
      ),
    ),
    ModelAction<_MonitorState>.deterministic(
      name: 'DisposeMonitor',
      guard: (s) => !s.disposed,
      step: (s) {
        final nextObl = s.obligation == _ObligationPhase.pending
            ? _ObligationPhase.timedOut
            : s.obligation;
        final nextTimer =
            (!bugLeakTimerOnDispose && s.timer == _TimerPhase.armed)
            ? _TimerPhase.cancelled
            : s.timer;
        return _MonitorState(
          disposed: true,
          obligation: nextObl,
          timer: nextTimer,
          cleanFulfilledAndDisposed:
              nextObl == _ObligationPhase.fulfilled &&
              nextTimer == _TimerPhase.cancelled,
        );
      },
    ),
  ];

  return TemporalModel<_MonitorState>(
    name: name,
    initialStates: [_MonitorState.initial()],
    actions: actions,
    invariants: [
      TemporalProperty.invariant(
        'NoArmedTimerAfterDispose',
        (s) => !s.disposed || s.timer != _TimerPhase.armed,
      ),
      TemporalProperty.invariant(
        'NoFalseTimeoutAfterFulfilled',
        (s) =>
            !(s.obligation == _ObligationPhase.fulfilled &&
                s.timer == _TimerPhase.fired),
      ),
      TemporalProperty.invariant(
        'NoPendingAfterDispose',
        (s) => !s.disposed || s.obligation != _ObligationPhase.pending,
      ),
    ],
    fairness: [
      FairnessConstraint.weakFair('FulfillObligation'),
      FairnessConstraint.weakFair('TimerFire'),
      FairnessConstraint.weakFair('DisposeMonitor'),
    ],
    liveness: [
      TemporalProperty.leadsTo(
        'PendingEventuallyResolves',
        prop<_MonitorState>(
          (s) => s.obligation == _ObligationPhase.pending,
          label: 'pending',
        ),
        prop<_MonitorState>(
          (s) => s.obligation != _ObligationPhase.pending,
          label: 'resolved',
        ),
      ),
    ],
    witnesses: [
      ModelWitness<_MonitorState>(
        name: 'TriggerFulfillCleanDispose',
        predicate: (s) => s.disposed && s.cleanFulfilledAndDisposed,
      ),
    ],
    isTerminalState: (s) => s.disposed,
    checkDeadlock: true,
  );
}

// ---------------------------------------------------------------------------
// Suite 3: TemporalSpecBridge.lift product vs offline denotational ptLTL
// ---------------------------------------------------------------------------

typedef _BitSnap = TemporalSnapshot<int, void, void, void, void>;

bool _evalOffline(
  TemporalExpr<List<bool>> expr,
  List<List<bool>> trace,
  int i, {
  bool weakPreviously = false,
}) => switch (expr) {
  ConstExpr<List<bool>>(:final value) => value,
  AtomExpr<List<bool>>(:final predicate) => predicate(trace[i]),
  NotExpr<List<bool>>(:final inner) => !_evalOffline(
    inner,
    trace,
    i,
    weakPreviously: weakPreviously,
  ),
  AndExpr<List<bool>>(:final left, :final right) =>
    _evalOffline(left, trace, i, weakPreviously: weakPreviously) &&
        _evalOffline(right, trace, i, weakPreviously: weakPreviously),
  OrExpr<List<bool>>(:final left, :final right) =>
    _evalOffline(left, trace, i, weakPreviously: weakPreviously) ||
        _evalOffline(right, trace, i, weakPreviously: weakPreviously),
  ImpliesExpr<List<bool>>(:final antecedent, :final consequent) =>
    !_evalOffline(antecedent, trace, i, weakPreviously: weakPreviously) ||
        _evalOffline(consequent, trace, i, weakPreviously: weakPreviously),
  IffExpr<List<bool>>(:final left, :final right) =>
    _evalOffline(left, trace, i, weakPreviously: weakPreviously) ==
        _evalOffline(right, trace, i, weakPreviously: weakPreviously),
  OnceExpr<List<bool>>(:final inner) => [
    for (var j = 0; j <= i; j++) j,
  ].any((j) => _evalOffline(inner, trace, j, weakPreviously: weakPreviously)),
  HistoricallyExpr<List<bool>>(:final inner) => [
    for (var j = 0; j <= i; j++) j,
  ].every((j) => _evalOffline(inner, trace, j, weakPreviously: weakPreviously)),
  PreviouslyExpr<List<bool>>(:final inner) =>
    i > 0
        ? _evalOffline(inner, trace, i - 1, weakPreviously: weakPreviously)
        : weakPreviously,
  SinceExpr<List<bool>>(:final ongoing, :final trigger) =>
    [for (var j = 0; j <= i; j++) j].any(
      (j) =>
          _evalOffline(trigger, trace, j, weakPreviously: weakPreviously) &&
          [for (var k = j + 1; k <= i; k++) k].every(
            (k) =>
                _evalOffline(ongoing, trace, k, weakPreviously: weakPreviously),
          ),
    ),
};

TemporalExpr<List<bool>> _buildPastExpr(int opCode, int atomA, int atomB) {
  final a = prop<List<bool>>((bits) => bits[atomA % 3], label: 'p${atomA % 3}');
  final b = prop<List<bool>>((bits) => bits[atomB % 3], label: 'p${atomB % 3}');
  return switch (opCode) {
    0 => OnceExpr<List<bool>>(a).implies(b),
    1 => HistoricallyExpr<List<bool>>(a).not(),
    2 => PreviouslyExpr<List<bool>>(a).implies(b),
    3 => SinceExpr<List<bool>>(a, b).not(),
    4 => a.implies(OnceExpr<List<bool>>(PreviouslyExpr<List<bool>>(b))),
    _ => HistoricallyExpr<List<bool>>(a.or(b)),
  };
}

List<int>? _bfsOfflineViolation({
  required List<List<bool>> stateBits,
  required List<List<int>> transitions,
  required TemporalExpr<List<bool>> expr,
  required int maxDepth,
}) {
  final queue = Queue<List<int>>()..add(const [0]);
  while (queue.isNotEmpty) {
    final path = queue.removeFirst();
    final trace = [for (final s in path) stateBits[s]];
    if (!_evalOffline(expr, trace, trace.length - 1)) {
      return path;
    }
    if (path.length >= maxDepth) continue;
    for (final next in transitions[path.last]) {
      queue.add([...path, next]);
    }
  }
  return null;
}

void main() {
  group('Self-verification Suite 1: Parallel Isolate Coordinator protocol', () {
    test('Pass, Negative Control, and Witness scenarios all match', () {
      const checker = ModelChecker(maxStates: 5000);
      final scenarios = [
        ModelScenario<_CoordState>.pass(
          name: 'ParallelFailFastConforming',
          buildModel: () => _buildCoordinatorModel(
            name: 'ParallelFailFastConforming',
            lowestPolicy: false,
          ),
        ),
        ModelScenario<_CoordState>.pass(
          name: 'ParallelLowestRunConforming',
          buildModel: () => _buildCoordinatorModel(
            name: 'ParallelLowestRunConforming',
            lowestPolicy: true,
          ),
        ),
        ModelScenario<_CoordState>.negative(
          name: 'ParallelNegLowestUsesFailFast',
          buildModel: () => _buildCoordinatorModel(
            name: 'ParallelNegLowestUsesFailFast',
            lowestPolicy: true,
            bugUseFailFastInLowest: true,
          ),
          expectation: ModelExpectation.violatesInvariant(
            'LowestRunNeverCancelled',
          ),
        ),
        ModelScenario<_CoordState>.negative(
          name: 'ParallelNegForgotCancelSiblings',
          buildModel: () => _buildCoordinatorModel(
            name: 'ParallelNegForgotCancelSiblings',
            lowestPolicy: false,
            bugSkipCancelSiblings: true,
          ),
          expectation: ModelExpectation.violatesInvariant(
            'AllWorkersTerminatedAtEnd',
          ),
        ),
        ModelScenario<_CoordState>.witness(
          name: 'ParallelWitnessEarlierPreemptsLater',
          buildModel: () => _buildCoordinatorModel(
            name: 'ParallelWitnessEarlierPreemptsLater',
            lowestPolicy: true,
          ),
          witnessName: 'EarlierPreemptsLater',
        ),
      ];

      final suite = checker.verifySuite<_CoordState>(
        'SelfVerify_ParallelCoordinator',
        scenarios,
      );
      expect(suite.allMatched, isTrue, reason: suite.formatSummary());
    });
  });

  group('Self-verification Suite 2: TemporalMonitor & timer protocol', () {
    test('Pass, Negative Control, and Witness scenarios all match', () {
      const checker = ModelChecker(maxStates: 5000);
      final scenarios = [
        ModelScenario<_MonitorState>.pass(
          name: 'MonitorObligationConforming',
          buildModel: () =>
              _buildMonitorModel(name: 'MonitorObligationConforming'),
        ),
        ModelScenario<_MonitorState>.negative(
          name: 'MonitorNegTimerLeaksAfterDispose',
          buildModel: () => _buildMonitorModel(
            name: 'MonitorNegTimerLeaksAfterDispose',
            bugLeakTimerOnDispose: true,
          ),
          expectation: ModelExpectation.violatesInvariant(
            'NoArmedTimerAfterDispose',
          ),
        ),
        ModelScenario<_MonitorState>.negative(
          name: 'MonitorNegTimerFiresAfterFulfilled',
          buildModel: () => _buildMonitorModel(
            name: 'MonitorNegTimerFiresAfterFulfilled',
            bugTimerFiresAfterFulfilled: true,
          ),
          expectation: ModelExpectation.violatesInvariant(
            'NoFalseTimeoutAfterFulfilled',
          ),
        ),
        ModelScenario<_MonitorState>.witness(
          name: 'MonitorWitnessTriggerFulfillDispose',
          buildModel: () =>
              _buildMonitorModel(name: 'MonitorWitnessTriggerFulfillDispose'),
          witnessName: 'TriggerFulfillCleanDispose',
        ),
      ];

      final suite = checker.verifySuite<_MonitorState>(
        'SelfVerify_MonitorObligation',
        scenarios,
      );
      expect(suite.allMatched, isTrue, reason: suite.formatSummary());
    });
  });

  group('Self-verification Suite 3: Bridge product vs offline ptLTL', () {
    test('TemporalSpecBridge.lift agrees with offline denotational ptLTL', () {
      final graphGen = Gen.combine5(
        Gen.integer(min: 4, max: 5),
        Gen.list<int>(Gen.integer(min: 0, max: 7), minLength: 5, maxLength: 5),
        Gen.list<List<int>>(
          Gen.list<int>(
            Gen.integer(min: 0, max: 4),
            minLength: 1,
            maxLength: 3,
          ),
          minLength: 5,
          maxLength: 5,
        ),
        Gen.integer(min: 0, max: 5),
        Gen.combine2(Gen.integer(min: 0, max: 2), Gen.integer(min: 0, max: 2)),
      );

      forAll(
        graphGen,
        (cfg) {
          final n = cfg.$1;
          final bitMasks = cfg.$2;
          final rawSuccs = cfg.$3;
          final opCode = cfg.$4;
          final atomA = cfg.$5.$1;
          final atomB = cfg.$5.$2;

          final stateBits = <List<bool>>[
            for (var s = 0; s < n; s++)
              [
                (bitMasks[s] & 1) != 0,
                (bitMasks[s] & 2) != 0,
                (bitMasks[s] & 4) != 0,
              ],
          ];
          final transitions = <List<int>>[
            for (var s = 0; s < n; s++)
              {for (final t in rawSuccs[s]) t % n}.toList(),
          ];

          final refExpr = _buildPastExpr(opCode, atomA, atomB);
          final snapExpr = refExpr.contramap<_BitSnap>(
            (snap) => stateBits[snap.state!],
          );
          final spec = TemporalSpec<int, void, void, void, void>.always(
            'pastProp',
            (_) => snapExpr,
          );

          final baseModel = TemporalModel<int>(
            name: 'BridgeDiff_$n',
            initialStates: const [0],
            actions: [
              for (var s = 0; s < n; s++)
                ModelAction<int>(
                  name: 'StepFrom_$s',
                  guard: (cur) => cur == s,
                  step: (_) => transitions[s],
                ),
            ],
            checkDeadlock: false,
          );
          final lifted = TemporalSpecBridge.lift(
            baseModel,
            spec,
            project: (int state, {int? prevState, String? actionName}) =>
                TemporalSnapshot<int, void, void, void, void>(
                  stepIndex: 0,
                  kind: prevState == null
                      ? TemporalStepKind.create
                      : TemporalStepKind.stateChange,
                  state: state,
                  hasState: true,
                  prevState: prevState,
                  label: actionName,
                ),
          );

          final checkerRes = const ModelChecker(maxStates: 4000).verify(lifted);
          expect(checkerRes.truncated, isFalse);

          if (!checkerRes.passed) {
            final ceTrace = [
              for (final step in checkerRes.counterexample)
                stateBits[step.state],
            ];
            expect(
              _evalOffline(refExpr, ceTrace, ceTrace.length - 1),
              isFalse,
              reason: 'ModelChecker reported spurious past-time counterexample',
            );
          }

          final offlineCe = _bfsOfflineViolation(
            stateBits: stateBits,
            transitions: transitions,
            expr: refExpr,
            maxDepth: 6,
          );
          if (offlineCe != null) {
            expect(
              checkerRes.passed,
              isFalse,
              reason:
                  'Independent offline BFS found violation $offlineCe '
                  'missed by TemporalSpecBridge product',
            );
          }
        },
        runs: 60,
        seed: 0xB81D6E,
      );
    });

    test('negative control catches buggy weakPreviously reference oracle', () {
      // At step 0, previously(true) is strictly false by ptLTL semantics,
      // whereas weakPreviously=true wrongly returns true at step 0.
      final refExpr = PreviouslyExpr<List<bool>>(const ConstExpr(true));
      final snapExpr = refExpr.contramap<_BitSnap>((snap) => [snap.state == 0]);
      final model = TemporalModel<int>(
        name: 'NegPreviouslyAtZero',
        initialStates: const [0],
        actions: [
          ModelAction<int>.deterministic(
            name: 'Tick',
            guard: (s) => s == 0,
            step: (_) => 1,
          ),
        ],
        checkDeadlock: false,
      );
      final lifted = TemporalSpecBridge.lift(
        model,
        TemporalSpec<int, void, void, void, void>.always(
          'prevTrueAtStart',
          (_) => snapExpr,
        ),
        project: (int state, {int? prevState, String? actionName}) =>
            TemporalSnapshot<int, void, void, void, void>(
              stepIndex: 0,
              kind: prevState == null
                  ? TemporalStepKind.create
                  : TemporalStepKind.stateChange,
              state: state,
              hasState: true,
              prevState: prevState,
              label: actionName,
            ),
      );

      final res = const ModelChecker().verify(lifted);
      expect(res.passed, isFalse);
      final ceTrace = [
        for (final step in res.counterexample) [step.state == 0],
      ];
      expect(_evalOffline(refExpr, ceTrace, 0, weakPreviously: false), isFalse);
      expect(_evalOffline(refExpr, ceTrace, 0, weakPreviously: true), isTrue);
    });
  });
}
