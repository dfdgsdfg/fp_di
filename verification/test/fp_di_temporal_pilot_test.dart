// Real-world pilot validating temporal_prop against fp_di across 4 pillars:
// - Pilot A: Reentrancy.tla (all 5 scenarios via verifySuiteParallel)
// - Pilot B: Teardown.tla (all 12 scenarios via verifySuiteParallel)
// - Pilot C: fp_di algebraic functor/shape/rollback laws via temporal_prop/gen
// - Pilot D: Live fp_di Scope + DisposeHold stateful temporal PBT
import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ===========================================================================
// Pilot A: Reentrancy.tla (5 scenarios)
// ===========================================================================

enum _ReentrancyFault { none, runtimeIdentity, noCheck, runNow }

enum _TxPhase { unused, queued, running, finished }

enum _CbPhase { none, registered, fired }

enum _FiredIn { none, own, later, during }

enum _CbResult { none, rejected, queued }

final class _ReentrancyState {
  final List<_TxPhase> tx;
  final List<int> queue; // 1-based tx ids
  final List<_CbPhase> cb;
  final List<_FiredIn> firedIn;
  final List<_CbResult> result;
  final List<int> awaits; // 0 = None, else 1..maxTx
  final int nextTx;
  final String _key;

  _ReentrancyState({
    required List<_TxPhase> tx,
    required List<int> queue,
    required List<_CbPhase> cb,
    required List<_FiredIn> firedIn,
    required List<_CbResult> result,
    required List<int> awaits,
    required this.nextTx,
  }) : tx = List<_TxPhase>.unmodifiable(tx),
       queue = List<int>.unmodifiable(queue),
       cb = List<_CbPhase>.unmodifiable(cb),
       firedIn = List<_FiredIn>.unmodifiable(firedIn),
       result = List<_CbResult>.unmodifiable(result),
       awaits = List<int>.unmodifiable(awaits),
       _key = _buildKey(tx, queue, cb, firedIn, result, awaits, nextTx);

  factory _ReentrancyState.initial(int maxTx) => _ReentrancyState(
    tx: List.filled(maxTx, _TxPhase.unused),
    queue: const [],
    cb: List.filled(maxTx, _CbPhase.none),
    firedIn: List.filled(maxTx, _FiredIn.none),
    result: List.filled(maxTx, _CbResult.none),
    awaits: List.filled(maxTx, 0),
    nextTx: 1,
  );

  static String _buildKey(
    List<_TxPhase> tx,
    List<int> queue,
    List<_CbPhase> cb,
    List<_FiredIn> firedIn,
    List<_CbResult> result,
    List<int> awaits,
    int nextTx,
  ) =>
      '${tx.map((e) => e.index).join(',')}|'
      '${queue.join(',')}|'
      '${cb.map((e) => e.index).join(',')}|'
      '${firedIn.map((e) => e.index).join(',')}|'
      '${result.map((e) => e.index).join(',')}|'
      '${awaits.join(',')}|$nextTx';

  int get runningCount => tx.where((p) => p == _TxPhase.running).length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _ReentrancyState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => _key;
}

TemporalModel<_ReentrancyState> _buildReentrancyModel({
  required String name,
  required _ReentrancyFault fault,
  int maxTx = 3,
  bool checkWitnessDuring = false,
  Set<String>? onlyInvariants,
}) {
  _ReentrancyState enqueue(_ReentrancyState s, int n, {required bool now}) {
    final nextTxList = List<_TxPhase>.of(s.tx);
    nextTxList[n - 1] = now ? _TxPhase.running : _TxPhase.queued;
    final nextQueue = now ? s.queue : [...s.queue, n];
    return _ReentrancyState(
      tx: nextTxList,
      queue: nextQueue,
      cb: s.cb,
      firedIn: s.firedIn,
      result: s.result,
      awaits: s.awaits,
      nextTx: s.nextTx + 1,
    );
  }

  return TemporalModel<_ReentrancyState>(
    name: name,
    initialStates: [_ReentrancyState.initial(maxTx)],
    actions: [
      ModelAction.deterministic(
        name: 'HostRequest',
        guard: (s) => s.nextTx <= maxTx,
        step: (s) => enqueue(s, s.nextTx, now: false),
      ),
      ModelAction.deterministic(
        name: 'Start',
        guard: (s) => s.runningCount == 0 && s.queue.isNotEmpty,
        step: (s) {
          final nextTxList = List<_TxPhase>.of(s.tx);
          nextTxList[s.queue.first - 1] = _TxPhase.running;
          return _ReentrancyState(
            tx: nextTxList,
            queue: s.queue.sublist(1),
            cb: s.cb,
            firedIn: s.firedIn,
            result: s.result,
            awaits: s.awaits,
            nextTx: s.nextTx,
          );
        },
      ),
      for (var t = 1; t <= maxTx; t++) ...[
        ModelAction.deterministic(
          name: 'Register_$t',
          guard: (s) =>
              s.tx[t - 1] == _TxPhase.running && s.cb[t - 1] == _CbPhase.none,
          step: (s) {
            final nextCb = List<_CbPhase>.of(s.cb);
            nextCb[t - 1] = _CbPhase.registered;
            return _ReentrancyState(
              tx: s.tx,
              queue: s.queue,
              cb: nextCb,
              firedIn: s.firedIn,
              result: s.result,
              awaits: s.awaits,
              nextTx: s.nextTx,
            );
          },
        ),
        ModelAction<_ReentrancyState>(
          name: 'Fire_$t',
          guard: (s) {
            if (s.cb[t - 1] != _CbPhase.registered) return false;
            final own = s.tx[t - 1] == _TxPhase.running;
            final reentrant = switch (fault) {
              _ReentrancyFault.runtimeIdentity => true,
              _ReentrancyFault.noCheck => false,
              _ReentrancyFault.none || _ReentrancyFault.runNow => own,
            };
            return reentrant || s.nextTx <= maxTx;
          },
          step: (s) {
            final own = s.tx[t - 1] == _TxPhase.running;
            final reentrant = switch (fault) {
              _ReentrancyFault.runtimeIdentity => true,
              _ReentrancyFault.noCheck => false,
              _ReentrancyFault.none || _ReentrancyFault.runNow => own,
            };
            final nextCb = List<_CbPhase>.of(s.cb)..[t - 1] = _CbPhase.fired;
            final nextFiredIn = List<_FiredIn>.of(s.firedIn)
              ..[t - 1] = own
                  ? _FiredIn.own
                  : (s.runningCount > 0 ? _FiredIn.during : _FiredIn.later);
            final nextResult = List<_CbResult>.of(s.result)
              ..[t - 1] = reentrant ? _CbResult.rejected : _CbResult.queued;

            if (reentrant) {
              return [
                _ReentrancyState(
                  tx: s.tx,
                  queue: s.queue,
                  cb: nextCb,
                  firedIn: nextFiredIn,
                  result: nextResult,
                  awaits: s.awaits,
                  nextTx: s.nextTx,
                ),
              ];
            }

            final runImmediate =
                fault == _ReentrancyFault.runNow && s.runningCount > 0;
            final enqueued = enqueue(s, s.nextTx, now: runImmediate);
            final out = <_ReentrancyState>[];
            for (final wait in const [false, true]) {
              final nextAwaits = List<int>.of(s.awaits)
                ..[t - 1] = (own && wait) ? s.nextTx : 0;
              out.add(
                _ReentrancyState(
                  tx: enqueued.tx,
                  queue: enqueued.queue,
                  cb: nextCb,
                  firedIn: nextFiredIn,
                  result: nextResult,
                  awaits: nextAwaits,
                  nextTx: enqueued.nextTx,
                ),
              );
            }
            return out;
          },
        ),
        ModelAction.deterministic(
          name: 'Finish_$t',
          guard: (s) =>
              s.tx[t - 1] == _TxPhase.running &&
              (s.awaits[t - 1] == 0 ||
                  s.tx[s.awaits[t - 1] - 1] == _TxPhase.finished),
          step: (s) {
            final nextTxList = List<_TxPhase>.of(s.tx)
              ..[t - 1] = _TxPhase.finished;
            return _ReentrancyState(
              tx: nextTxList,
              queue: s.queue,
              cb: s.cb,
              firedIn: s.firedIn,
              result: s.result,
              awaits: s.awaits,
              nextTx: s.nextTx,
            );
          },
        ),
      ],
    ],
    invariants: [
      for (final inv in [
        TemporalProperty.invariant('RunningRejected', (_ReentrancyState s) {
          for (var i = 0; i < maxTx; i++) {
            if (s.firedIn[i] == _FiredIn.own &&
                s.result[i] != _CbResult.rejected) {
              return false;
            }
          }
          return true;
        }),
        TemporalProperty.invariant('FinishedMayMutate', (_ReentrancyState s) {
          for (var i = 0; i < maxTx; i++) {
            if ((s.firedIn[i] == _FiredIn.later ||
                    s.firedIn[i] == _FiredIn.during) &&
                s.result[i] != _CbResult.queued) {
              return false;
            }
          }
          return true;
        }),
        TemporalProperty.invariant(
          'OneRunning',
          (_ReentrancyState s) => s.runningCount <= 1,
        ),
        TemporalProperty.invariant('NoSelfWait', (_ReentrancyState s) {
          for (var i = 0; i < maxTx; i++) {
            if (s.tx[i] == _TxPhase.running &&
                s.awaits[i] != 0 &&
                s.tx[s.awaits[i] - 1] == _TxPhase.queued) {
              return false;
            }
          }
          return true;
        }),
      ])
        if (onlyInvariants == null || onlyInvariants.contains(inv.name)) inv,
    ],
    witnesses: checkWitnessDuring
        ? [
            ModelWitness<_ReentrancyState>(
              name: 'WitnessDuring',
              predicate: (s) => s.firedIn.contains(_FiredIn.during),
            ),
          ]
        : const [],
  );
}

TemporalModel<_ReentrancyState> _reentrancyConforming() =>
    _buildReentrancyModel(
      name: 'ReentrancyConforming',
      fault: _ReentrancyFault.none,
    );

TemporalModel<_ReentrancyState> _reentrancyWitnessDuring() =>
    _buildReentrancyModel(
      name: 'ReentrancyWitnessDuring',
      fault: _ReentrancyFault.none,
      checkWitnessDuring: true,
      onlyInvariants: const {},
    );

TemporalModel<_ReentrancyState> _reentrancyNegRuntimeIdentity() =>
    _buildReentrancyModel(
      name: 'ReentrancyNegRuntimeIdentity',
      fault: _ReentrancyFault.runtimeIdentity,
      onlyInvariants: const {'FinishedMayMutate'},
    );

TemporalModel<_ReentrancyState> _reentrancyNegNoCheck() =>
    _buildReentrancyModel(
      name: 'ReentrancyNegNoCheck',
      fault: _ReentrancyFault.noCheck,
      onlyInvariants: const {'NoSelfWait'},
    );

TemporalModel<_ReentrancyState> _reentrancyNegRunNow() => _buildReentrancyModel(
  name: 'ReentrancyNegRunNow',
  fault: _ReentrancyFault.runNow,
  onlyInvariants: const {'OneRunning'},
);

// ===========================================================================
// Pilot B: Teardown.tla (all 12 scenarios)
// ===========================================================================

enum _TeardownGraph { diamond, cycle, lowReadsHigh }

enum _TeardownFault {
  none,
  noWait,
  anyFallback,
  noFallback,
  parallelSteps,
  completionOrder,
}

enum _NodePhase { live, releasing, released }

final class _GraphTopology {
  final int nodeCount;
  final List<Set<int>> reads; // 1-based node ids
  final List<Set<int>> dependents;
  final List<Set<int>> scc;

  _GraphTopology._({
    required this.nodeCount,
    required this.reads,
    required this.dependents,
    required this.scc,
  });

  factory _GraphTopology.from(_TeardownGraph graph) {
    final int n;
    final List<Set<int>> r;
    switch (graph) {
      case _TeardownGraph.diamond:
        n = 5;
        r = [
          {}, // unused 0
          {},
          {1},
          {1},
          {2, 3},
          {},
        ];
      case _TeardownGraph.cycle:
        n = 4;
        r = [
          {},
          {2, 4},
          {1},
          {1},
          {},
        ];
      case _TeardownGraph.lowReadsHigh:
        n = 3;
        r = [
          {},
          {3},
          {},
          {},
        ];
    }
    final deps = List<Set<int>>.generate(n + 1, (_) => <int>{});
    for (var m = 1; m <= n; m++) {
      for (final p in r[m]) {
        deps[p].add(m);
      }
    }

    Set<int> reach(int start) {
      final seen = <int>{};
      final stack = [for (final d in deps[start]) d];
      while (stack.isNotEmpty) {
        final cur = stack.removeLast();
        if (seen.add(cur)) {
          stack.addAll(deps[cur]);
        }
      }
      return seen;
    }

    final reaches = [for (var m = 0; m <= n; m++) m == 0 ? <int>{} : reach(m)];
    final sccs = [
      <int>{},
      for (var m = 1; m <= n; m++)
        {
          m,
          for (var o = 1; o <= n; o++)
            if (reaches[m].contains(o) && reaches[o].contains(m)) o,
        },
    ];
    return _GraphTopology._(
      nodeCount: n,
      reads: r,
      dependents: deps,
      scc: sccs,
    );
  }
}

final _topologies = <_TeardownGraph, _GraphTopology>{
  for (final g in _TeardownGraph.values) g: _GraphTopology.from(g),
};

final class _TeardownState {
  final List<_NodePhase> state; // index 0..n-1
  final List<int> done;
  final List<int> running;
  final List<int> failed; // node ids in order failed
  final int disposeFailures;
  final List<int> path; // node ids
  final List<int> owner; // 0 or node id
  final List<List<int>> bucket; // per node 0..n-1 failed ids owned
  final List<int> order; // node ids in own release begin order
  final List<int> report; // failure report
  final String _key;

  _TeardownState({
    required List<_NodePhase> state,
    required List<int> done,
    required List<int> running,
    required List<int> failed,
    required this.disposeFailures,
    required List<int> path,
    required List<int> owner,
    required List<List<int>> bucket,
    required List<int> order,
    required List<int> report,
  }) : state = List<_NodePhase>.unmodifiable(state),
       done = List<int>.unmodifiable(done),
       running = List<int>.unmodifiable(running),
       failed = List<int>.unmodifiable(failed),
       path = List<int>.unmodifiable(path),
       owner = List<int>.unmodifiable(owner),
       bucket = List<List<int>>.unmodifiable([
         for (final b in bucket) List<int>.unmodifiable(b),
       ]),
       order = List<int>.unmodifiable(order),
       report = List<int>.unmodifiable(report),
       _key = _buildKey(
         state,
         done,
         running,
         failed,
         disposeFailures,
         path,
         owner,
         bucket,
         order,
         report,
       );

  factory _TeardownState.initial(int nodeCount) => _TeardownState(
    state: List.filled(nodeCount, _NodePhase.live),
    done: List.filled(nodeCount, 0),
    running: List.filled(nodeCount, 0),
    failed: const [],
    disposeFailures: 0,
    path: const [],
    owner: List.filled(nodeCount, 0),
    bucket: List.generate(nodeCount, (_) => const []),
    order: const [],
    report: const [],
  );

  static String _buildKey(
    List<_NodePhase> state,
    List<int> done,
    List<int> running,
    List<int> failed,
    int disposeFailures,
    List<int> path,
    List<int> owner,
    List<List<int>> bucket,
    List<int> order,
    List<int> report,
  ) =>
      '${state.map((e) => e.index).join()}|'
      '${done.join(',')}|${running.join(',')}|'
      '${failed.join(',')}|$disposeFailures|${path.join(',')}|'
      '${owner.join(',')}|${bucket.map((b) => b.join('.')).join(';')}|'
      '${order.join(',')}|${report.join(',')}';

  bool get allReleased => state.every((p) => p == _NodePhase.released);
  int get releasingCount =>
      state.where((p) => p == _NodePhase.releasing).length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _TeardownState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => _key;
}

bool _listEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

TemporalModel<_TeardownState> _buildTeardownModel({
  required String name,
  required _TeardownGraph graph,
  required _TeardownFault fault,
  int steps = 2,
  int maxDisposeFailures = 2,
  bool withLiveness = false,
  bool checkCycleSchedule = false,
  List<AlwaysProperty<_TeardownState>> Function(_GraphTopology topo)?
  invariantsBuilder,
  List<ModelWitness<_TeardownState>> witnesses = const [],
}) {
  final topo = _topologies[graph]!;
  final nCount = topo.nodeCount;

  bool ready(_TeardownState s, int n) {
    for (final d in topo.dependents[n]) {
      final phase = s.state[d - 1];
      if (fault == _TeardownFault.noWait) {
        if (phase == _NodePhase.live) return false;
      } else {
        if (phase != _NodePhase.released) return false;
      }
    }
    return true;
  }

  List<int> liveNodes(_TeardownState s) => [
    for (var n = 1; n <= nCount; n++)
      if (s.state[n - 1] == _NodePhase.live) n,
  ];

  bool isStuck(_TeardownState s) {
    if (s.path.isNotEmpty || s.releasingCount > 0) return false;
    final live = liveNodes(s);
    if (live.isEmpty) return false;
    return live.every((m) => !ready(s, m));
  }

  Set<int> offPath(_TeardownState s, int top) => {
    for (final d in topo.dependents[top])
      if (s.state[d - 1] == _NodePhase.live && !s.path.contains(d)) d,
  };

  _TeardownState begin(_TeardownState s, int n, int by) => _TeardownState(
    state: List<_NodePhase>.of(s.state)..[n - 1] = _NodePhase.releasing,
    done: s.done,
    running: s.running,
    failed: s.failed,
    disposeFailures: s.disposeFailures,
    path: s.path,
    owner: List<int>.of(s.owner)..[n - 1] = by,
    bucket: s.bucket,
    order: [...s.order, n],
    report: s.report,
  );

  List<int> groupedReport(_TeardownState s) => [
    for (var m = nCount; m >= 1; m--) ...s.bucket[m - 1],
  ];

  final defaultInvariants = <AlwaysProperty<_TeardownState>>[
    TemporalProperty.invariant('DependentsFirst', (s) {
      for (var n = 1; n <= nCount; n++) {
        if (s.state[n - 1] == _NodePhase.live) continue;
        for (final d in topo.dependents[n]) {
          if (topo.scc[n].contains(d)) continue;
          if (s.state[d - 1] != _NodePhase.released) return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant('ValuesAlive', (s) {
      for (var n = 1; n <= nCount; n++) {
        if (s.state[n - 1] != _NodePhase.releasing) continue;
        for (final p in topo.reads[n]) {
          if (topo.scc[n].contains(p)) continue;
          if (s.state[p - 1] != _NodePhase.live) return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant(
      'OneStepPerNode',
      (s) => s.running.every((r) => r <= 1),
    ),
    TemporalProperty.invariant('EachStepOnce', (s) {
      for (var n = 1; n <= nCount; n++) {
        if (s.state[n - 1] == _NodePhase.released && s.done[n - 1] != steps) {
          return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant('ReportOrder', (s) {
      if (!s.allReleased) return true;
      final expected = groupedReport(s);
      if (!_listEq(s.report, expected)) return false;
      final rSet = s.report.toSet();
      final fSet = s.failed.toSet();
      return rSet.length == fSet.length && rSet.containsAll(fSet);
    }),
    if (checkCycleSchedule)
      TemporalProperty.invariant('CycleSchedule', (s) {
        if (!(graph == _TeardownGraph.cycle && s.allReleased)) return true;
        if (!_listEq(s.order, const [3, 2, 1, 4])) return false;
        final fSet = s.failed.toSet();
        if (fSet.length == 2 && fSet.containsAll(const [1, 4])) {
          return _listEq(s.report, const [1, 4]);
        }
        return true;
      }),
  ];

  return TemporalModel<_TeardownState>(
    name: name,
    initialStates: [_TeardownState.initial(nCount)],
    actions: [
      ModelAction.deterministic(
        name: 'FallbackRoot',
        guard: (s) =>
            fault != _TeardownFault.noFallback &&
            fault != _TeardownFault.anyFallback &&
            isStuck(s),
        step: (s) {
          final top = liveNodes(s).reduce((a, b) => a > b ? a : b);
          return _TeardownState(
            state: s.state,
            done: s.done,
            running: s.running,
            failed: s.failed,
            disposeFailures: s.disposeFailures,
            path: [top],
            owner: s.owner,
            bucket: s.bucket,
            order: s.order,
            report: s.report,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'Walk',
        guard: (s) =>
            s.path.isNotEmpty &&
            s.state[s.path.last - 1] == _NodePhase.live &&
            offPath(s, s.path.last).isNotEmpty,
        step: (s) {
          final nextMax = offPath(
            s,
            s.path.last,
          ).reduce((a, b) => a > b ? a : b);
          return _TeardownState(
            state: s.state,
            done: s.done,
            running: s.running,
            failed: s.failed,
            disposeFailures: s.disposeFailures,
            path: [...s.path, nextMax],
            owner: s.owner,
            bucket: s.bucket,
            order: s.order,
            report: s.report,
          );
        },
      ),
      ModelAction.deterministic(
        name: 'BeginOwn',
        guard: (s) =>
            s.path.isNotEmpty &&
            s.state[s.path.last - 1] == _NodePhase.live &&
            offPath(s, s.path.last).isEmpty,
        step: (s) => begin(s, s.path.last, s.path.first),
      ),
      for (var n = 1; n <= nCount; n++) ...[
        ModelAction.deterministic(
          name: 'Start_$n',
          guard: (s) =>
              s.path.isEmpty &&
              s.state[n - 1] == _NodePhase.live &&
              ready(s, n),
          step: (s) => begin(s, n, n),
        ),
        if (fault == _TeardownFault.anyFallback)
          ModelAction.deterministic(
            name: 'AnyFallback_$n',
            guard: (s) => isStuck(s) && s.state[n - 1] == _NodePhase.live,
            step: (s) => begin(s, n, n),
          ),
        ModelAction.deterministic(
          name: 'BeginStep_$n',
          guard: (s) =>
              s.state[n - 1] == _NodePhase.releasing &&
              s.done[n - 1] + s.running[n - 1] < steps &&
              (fault == _TeardownFault.parallelSteps || s.running[n - 1] == 0),
          step: (s) => _TeardownState(
            state: s.state,
            done: s.done,
            running: List<int>.of(s.running)..[n - 1] = s.running[n - 1] + 1,
            failed: s.failed,
            disposeFailures: s.disposeFailures,
            path: s.path,
            owner: s.owner,
            bucket: s.bucket,
            order: s.order,
            report: s.report,
          ),
        ),
        ModelAction<_TeardownState>(
          name: 'EndStep_$n',
          guard: (s) => s.running[n - 1] > 0,
          step: (s) {
            final nextRunning = List<int>.of(s.running)
              ..[n - 1] = s.running[n - 1] - 1;
            final nextDone = List<int>.of(s.done)..[n - 1] = s.done[n - 1] + 1;
            final ok = _TeardownState(
              state: s.state,
              done: nextDone,
              running: nextRunning,
              failed: s.failed,
              disposeFailures: s.disposeFailures,
              path: s.path,
              owner: s.owner,
              bucket: s.bucket,
              order: s.order,
              report: s.report,
            );
            if (s.disposeFailures >= maxDisposeFailures) {
              return [ok];
            }
            final nextFailed = s.failed.contains(n)
                ? s.failed
                : [...s.failed, n];
            final ownerId = s.owner[n - 1];
            final nextBucket = [
              for (var i = 0; i < nCount; i++) List<int>.of(s.bucket[i]),
            ];
            if (!nextBucket[ownerId - 1].contains(n)) {
              nextBucket[ownerId - 1].add(n);
            }
            final thrown = _TeardownState(
              state: s.state,
              done: nextDone,
              running: nextRunning,
              failed: nextFailed,
              disposeFailures: s.disposeFailures + 1,
              path: s.path,
              owner: s.owner,
              bucket: nextBucket,
              order: s.order,
              report: s.report,
            );
            return [ok, thrown];
          },
        ),
        ModelAction.deterministic(
          name: 'Finish_$n',
          guard: (s) =>
              s.state[n - 1] == _NodePhase.releasing &&
              s.done[n - 1] == steps &&
              s.running[n - 1] == 0,
          step: (s) {
            final nextState = List<_NodePhase>.of(s.state)
              ..[n - 1] = _NodePhase.released;
            final nextPath = (s.path.isNotEmpty && s.path.last == n)
                ? s.path.sublist(0, s.path.length - 1)
                : s.path;
            final everyoneDone = nextState.every(
              (p) => p == _NodePhase.released,
            );
            final nextReport = everyoneDone
                ? (fault == _TeardownFault.completionOrder
                      ? s.failed
                      : groupedReport(s))
                : s.report;
            return _TeardownState(
              state: nextState,
              done: s.done,
              running: s.running,
              failed: s.failed,
              disposeFailures: s.disposeFailures,
              path: nextPath,
              owner: s.owner,
              bucket: s.bucket,
              order: s.order,
              report: nextReport,
            );
          },
        ),
      ],
    ],
    fairness: withLiveness
        ? [FairnessConstraint.weakFairMatching('Next', (_) => true)]
        : const [],
    invariants: invariantsBuilder != null
        ? invariantsBuilder(topo)
        : defaultInvariants,
    liveness: withLiveness
        ? [
            TemporalProperty.eventually(
              'TeardownCompletes',
              prop<_TeardownState>((s) => s.allReleased, label: 'AllReleased'),
            ),
          ]
        : const [],
    witnesses: witnesses,
  );
}

TemporalModel<_TeardownState> _teardownDiamond() => _buildTeardownModel(
  name: 'TeardownDiamond',
  graph: _TeardownGraph.diamond,
  fault: _TeardownFault.none,
);

TemporalModel<_TeardownState> _teardownCycle() => _buildTeardownModel(
  name: 'TeardownCycle',
  graph: _TeardownGraph.cycle,
  fault: _TeardownFault.none,
  checkCycleSchedule: true,
);

TemporalModel<_TeardownState> _teardownLowReadsHigh() => _buildTeardownModel(
  name: 'TeardownLowReadsHigh',
  graph: _TeardownGraph.lowReadsHigh,
  fault: _TeardownFault.none,
);

TemporalModel<_TeardownState> _teardownProgressDiamond() => _buildTeardownModel(
  name: 'TeardownProgressDiamond',
  graph: _TeardownGraph.diamond,
  fault: _TeardownFault.none,
  withLiveness: true,
  invariantsBuilder: (_) => const [],
);

TemporalModel<_TeardownState> _teardownProgressCycle() => _buildTeardownModel(
  name: 'TeardownProgressCycle',
  graph: _TeardownGraph.cycle,
  fault: _TeardownFault.none,
  withLiveness: true,
  invariantsBuilder: (_) => const [],
);

TemporalModel<_TeardownState> _teardownWitnessOverlap() => _buildTeardownModel(
  name: 'TeardownWitnessOverlap',
  graph: _TeardownGraph.diamond,
  fault: _TeardownFault.none,
  invariantsBuilder: (_) => const [],
  witnesses: [
    ModelWitness<_TeardownState>(
      name: 'Overlap',
      predicate: (s) => s.releasingCount > 1,
    ),
  ],
);

TemporalModel<_TeardownState> _teardownWitnessCycleDisposeFailures() =>
    _buildTeardownModel(
      name: 'TeardownWitnessCycleDisposeFailures',
      graph: _TeardownGraph.cycle,
      fault: _TeardownFault.none,
      invariantsBuilder: (_) => const [],
      witnesses: [
        ModelWitness<_TeardownState>(
          name: 'CycleDisposeFailurePair',
          predicate: (s) {
            if (!s.allReleased) return false;
            final fSet = s.failed.toSet();
            return fSet.length == 2 && fSet.containsAll(const [1, 4]);
          },
        ),
      ],
    );

TemporalModel<_TeardownState> _teardownNegNoWait() => _buildTeardownModel(
  name: 'TeardownNegNoWait',
  graph: _TeardownGraph.diamond,
  fault: _TeardownFault.noWait,
);

TemporalModel<_TeardownState> _teardownNegAnyFallback() => _buildTeardownModel(
  name: 'TeardownNegAnyFallback',
  graph: _TeardownGraph.cycle,
  fault: _TeardownFault.anyFallback,
);

TemporalModel<_TeardownState> _teardownNegParallelSteps() =>
    _buildTeardownModel(
      name: 'TeardownNegParallelSteps',
      graph: _TeardownGraph.diamond,
      fault: _TeardownFault.parallelSteps,
    );

TemporalModel<_TeardownState> _teardownNegCompletionOrder() =>
    _buildTeardownModel(
      name: 'TeardownNegCompletionOrder',
      graph: _TeardownGraph.diamond,
      fault: _TeardownFault.completionOrder,
    );

TemporalModel<_TeardownState> _teardownNegNoFallback() => _buildTeardownModel(
  name: 'TeardownNegNoFallback',
  graph: _TeardownGraph.cycle,
  fault: _TeardownFault.noFallback,
  withLiveness: true,
  invariantsBuilder: (_) => const [],
);

// ===========================================================================
// Pilot C: fp_di Algebraic Laws (temporal_prop/gen + forAllParallel)
// ===========================================================================

typedef _Atom = (int kind, int idx);

final _keys = [
  for (var i = 0; i < 6; i++) TypedIdentityKey<int>.named('p_k$i'),
];
final _sets = [for (var i = 0; i < 2; i++) DiSetKey<int>(name: 'p_s$i')];

Gen<List<_Atom>> _atomListGen() => Gen.list(
  Gen.combine2(Gen.integer(min: 0, max: 4), Gen.integer(min: 0, max: 5)),
  minLength: 0,
  maxLength: 8,
);

Dependency<int> _buildDep(List<_Atom> atoms) {
  var d = Dependency<int>(create: () => 0);
  for (final (kind, i) in atoms) {
    d = switch (kind) {
      0 => (
        d,
        Dependency.require<int>(key: _keys[i]),
      ).zip.map<int>((r) => r.$1 + r.$2),
      1 => (
        d,
        Dependency.maybe<int>(key: _keys[i]),
      ).zip.map<int>((r) => r.$1 + (r.$2 ?? 0)),
      2 => (
        d,
        Dependency.requireSet<int>(key: _sets[i % 2]),
      ).zip.map<int>((r) => r.$1 + r.$2.length),
      3 => (
        d,
        Dependency.maybeSet<int>(key: _sets[i % 2]),
      ).zip.map<int>((r) => r.$1 + r.$2.length),
      _ => d.map<int>((x) => x + 1),
    };
  }
  return d;
}

List<String> _sortedNames(Iterable<IdentityKey> keys) =>
    (<String>{for (final k in keys) '$k'}.toList()..sort());

void _assertStringListEq(List<String> actual, List<String> expected) {
  if (actual.length != expected.length) {
    throw StateError('Expected $expected, got $actual');
  }
  for (var i = 0; i < actual.length; i++) {
    if (actual[i] != expected[i]) {
      throw StateError('Expected $expected, got $actual');
    }
  }
}

void _checkShapeOracle(List<_Atom> atoms) {
  final d = _buildDep(atoms);
  final expectedReq = _sortedNames([
    for (final (k, i) in atoms)
      if (k == 0) _keys[i],
  ]);
  final expectedOpt = _sortedNames([
    for (final (k, i) in atoms)
      if (k == 1) _keys[i],
  ]);
  final expectedSet = _sortedNames([
    for (final (k, i) in atoms)
      if (k == 2) _sets[i % 2],
  ]);
  final expectedOptSet = _sortedNames([
    for (final (k, i) in atoms)
      if (k == 3) _sets[i % 2],
  ]);

  _assertStringListEq(_sortedNames(d.requires), expectedReq);
  _assertStringListEq(_sortedNames(d.optional), expectedOpt);
  _assertStringListEq(_sortedNames(d.collectionKeys), expectedSet);
  _assertStringListEq(_sortedNames(d.optionalCollectionKeys), expectedOptSet);
}

// ===========================================================================
// Pilot D: Live fp_di Scope + DisposeHold Stateful Temporal PBT
// ===========================================================================

enum _ScopePhase {
  created,
  initializing,
  active,
  heldDisposing,
  releasingAfterHold,
  disposed,
}

final class _LiveScopeVM
    with TemporalHostMixin<_ScopePhase, String, String, void, void> {
  final TypedIdentityKey<int> _baseKey = TypedIdentityKey<int>.named(
    'live_base',
  );
  final TypedIdentityKey<int> _depKey = TypedIdentityKey<int>.named('live_dep');
  Scope? _scope;
  DisposeHold? _hold;
  final List<String> releaseOrder = [];
  bool _busy = false;
  bool _disposeRequested = false;
  int? lastBaseValue;

  _LiveScopeVM() {
    initTemporalMonitor(initialState: _ScopePhase.created);
  }

  bool get isDisposed => _scope?.isDisposed ?? true;
  bool get hasHold => _hold != null;
  bool get isActive => _scope != null && !_scope!.isDisposed && !_busy;

  @override
  TemporalSpec<_ScopePhase, String, String, void, void> get temporalSpec =>
      TemporalSpec.all([
        TemporalSpec.invariant(
          'noDisposeWhileHoldOpen',
          holds: (s) => !hasHold || s.state != _ScopePhase.disposed,
        ),
        TemporalSpec.invariant(
          'dependentsReleasedFirst',
          holds: (s) => s.notification != 'violation:order',
        ),
        TemporalSpec.leadsTo(
          'disposeFinishesWhenReleased',
          trigger: (s) => s.state == _ScopePhase.releasingAfterHold,
          target: (s) => s.state == _ScopePhase.disposed,
        ),
      ]);

  Future<void> initWithBase(int baseVal) async {
    if (_scope != null || _busy) return;
    _busy = true;
    lastBaseValue = baseVal;
    recordTemporal(
      (m) => m.onStateChange(_ScopePhase.initializing, label: 'init'),
    );
    final baseDep = Dependency<int>(
      create: () => baseVal,
      dispose: (_) {
        if (!releaseOrder.contains('dep')) {
          recordTemporal((m) => m.onNotification('violation:order'));
        }
        releaseOrder.add('base');
      },
    );
    final depDep = Dependency.require<int>(
      key: _baseKey,
    ).map<int>((b) => b * 2);
    final scope = Scope(
      module: Module(
        components: [
          Component<int>(dependency: baseDep, key: _baseKey),
          Component<int>(
            dependency: (
              Dependency<int>(
                create: () async => 0,
                dispose: (_) => releaseOrder.add('dep'),
              ),
              depDep,
            ).zip.map<int>((r) => r.$2),
            key: _depKey,
          ),
        ],
      ),
    );
    _scope = scope;
    await scope.initialize();
    _busy = false;
    recordTemporal((m) => m.onStateChange(_ScopePhase.active, label: 'active'));
  }

  void openHold() {
    if (_scope == null || _scope!.isDisposed || _hold != null) return;
    _hold = _scope!.disposeHold(debugLabel: 'pilot_hold');
  }

  Future<void> requestDispose() async {
    final s = _scope;
    if (s == null || _disposeRequested) return;
    _disposeRequested = true;
    if (_hold != null) {
      recordTemporal(
        (m) => m.onStateChange(_ScopePhase.heldDisposing, label: 'heldDispose'),
      );
      unawaited(
        s.dispose().then((_) {
          recordTemporal(
            (m) => m.onStateChange(_ScopePhase.disposed, label: 'disposed'),
          );
        }),
      );
      return;
    }
    await s.dispose();
    recordTemporal(
      (m) => m.onStateChange(_ScopePhase.disposed, label: 'disposed'),
    );
  }

  Future<void> closeHold() async {
    final h = _hold;
    if (h == null) return;
    _hold = null;
    if (_disposeRequested) {
      recordTemporal(
        (m) => m.onStateChange(
          _ScopePhase.releasingAfterHold,
          label: 'releasingAfterHold',
        ),
      );
    }
    h.close();
    await AsyncFuzzController.flushMicrotasks();
  }

  Future<void> disposeHost() async {
    final h = _hold;
    _hold = null;
    if (h != null) {
      h.close();
    }
    final s = _scope;
    if (s != null && !s.isDisposed) {
      await s.dispose(ignoreHolds: true);
    }
    disposeTemporalMonitor();
  }
}

void main() {
  group('fp_di x temporal_prop Real-World Pilot', () {
    test(
      'Pilot A: Reentrancy.tla (5/5 scenarios via verifySuiteParallel)',
      () async {
        final scenarios = <ModelScenario<_ReentrancyState>>[
          ModelScenario.pass(
            name: 'ReentrancyConforming',
            buildModel: _reentrancyConforming,
          ),
          ModelScenario.witness(
            name: 'ReentrancyWitnessDuring',
            buildModel: _reentrancyWitnessDuring,
            witnessName: 'WitnessDuring',
          ),
          ModelScenario.negative(
            name: 'ReentrancyNegRuntimeIdentity',
            buildModel: _reentrancyNegRuntimeIdentity,
            expectation: ModelExpectation.violatesInvariant(
              'FinishedMayMutate',
            ),
          ),
          ModelScenario.negative(
            name: 'ReentrancyNegNoCheck',
            buildModel: _reentrancyNegNoCheck,
            expectation: ModelExpectation.violatesInvariant('NoSelfWait'),
          ),
          ModelScenario.negative(
            name: 'ReentrancyNegRunNow',
            buildModel: _reentrancyNegRunNow,
            expectation: ModelExpectation.violatesInvariant('OneRunning'),
          ),
        ];

        final sw = Stopwatch()..start();
        const checker = ModelChecker(maxStates: 50000, maxDepth: 40);
        final report = await checker.verifySuiteParallel(
          'fp_di_Reentrancy',
          scenarios,
          workers: 4,
        );
        sw.stop();

        report.assertAllMatched();
        print(
          '[Pilot A Reentrancy] 5/5 scenarios matched in '
          '${sw.elapsedMilliseconds}ms (states=${report.totalStatesExplored}, '
          'transitions=${report.totalTransitionsExplored})',
        );
      },
    );

    test(
      'Pilot B: Teardown.tla (12/12 scenarios via verifySuiteParallel)',
      () async {
        final scenarios = <ModelScenario<_TeardownState>>[
          ModelScenario.pass(
            name: 'TeardownDiamond',
            buildModel: _teardownDiamond,
          ),
          ModelScenario.pass(name: 'TeardownCycle', buildModel: _teardownCycle),
          ModelScenario.pass(
            name: 'TeardownLowReadsHigh',
            buildModel: _teardownLowReadsHigh,
          ),
          ModelScenario.pass(
            name: 'TeardownProgressDiamond',
            buildModel: _teardownProgressDiamond,
          ),
          ModelScenario.pass(
            name: 'TeardownProgressCycle',
            buildModel: _teardownProgressCycle,
          ),
          ModelScenario.witness(
            name: 'TeardownWitnessOverlap',
            buildModel: _teardownWitnessOverlap,
            witnessName: 'Overlap',
          ),
          ModelScenario.witness(
            name: 'TeardownWitnessCycleDisposeFailures',
            buildModel: _teardownWitnessCycleDisposeFailures,
            witnessName: 'CycleDisposeFailurePair',
          ),
          ModelScenario.negative(
            name: 'TeardownNegNoWait',
            buildModel: _teardownNegNoWait,
            expectation: ModelExpectation.violatesInvariant('DependentsFirst'),
          ),
          ModelScenario.negative(
            name: 'TeardownNegAnyFallback',
            buildModel: _teardownNegAnyFallback,
            expectation: ModelExpectation.violatesInvariant('DependentsFirst'),
          ),
          ModelScenario.negative(
            name: 'TeardownNegParallelSteps',
            buildModel: _teardownNegParallelSteps,
            expectation: ModelExpectation.violatesInvariant('OneStepPerNode'),
          ),
          ModelScenario.negative(
            name: 'TeardownNegCompletionOrder',
            buildModel: _teardownNegCompletionOrder,
            expectation: ModelExpectation.violatesInvariant('ReportOrder'),
          ),
          ModelScenario.negative(
            name: 'TeardownNegNoFallback',
            buildModel: _teardownNegNoFallback,
            expectation: ModelExpectation.violatesLiveness('TeardownCompletes'),
          ),
        ];

        final sw = Stopwatch()..start();
        const checker = ModelChecker(maxStates: 300000, maxDepth: 80);
        final report = await checker.verifySuiteParallel(
          'fp_di_Teardown',
          scenarios,
          workers: 4,
        );
        sw.stop();

        print(report.formatSummary());
        report.assertAllMatched();
        print(
          '[Pilot B Teardown] 12/12 scenarios matched in '
          '${sw.elapsedMilliseconds}ms (states=${report.totalStatesExplored}, '
          'transitions=${report.totalTransitionsExplored})',
        );
      },
    );

    test(
      'Pilot C: fp_di Dependency shape, functor value, and rollback laws',
      () async {
        // 1. Parallel shape oracle across workers.
        final shapeReport = await forAllParallel<List<_Atom>>(
          buildGen: _atomListGen,
          property: _checkShapeOracle,
          runs: 200,
          seed: 2026,
          workers: 2,
        );
        expect(shapeReport.runsCompleted, 200);

        // 2. Async functor value law inside live fp_di Scope.
        await forAllAsync<(List<_Atom>, int)>(
          Gen.combine2(
            Gen.list(
              Gen.combine2(
                Gen.integer(min: 0, max: 1),
                Gen.integer(min: 0, max: 5),
              ),
              minLength: 1,
              maxLength: 5,
            ),
            Gen.integer(min: -50, max: 50),
          ),
          (sample) async {
            final (atoms, seedVal) = sample;
            final d = _buildDep(atoms);
            final kOut1 = TypedIdentityKey<int>.named('out1');
            final kOut2 = TypedIdentityKey<int>.named('out2');
            final scope = Scope(
              module: Module(
                components: [
                  for (var i = 0; i < 6; i++)
                    Component<int>.value(value: seedVal + i, key: _keys[i]),
                  Component<int>(dependency: d, key: kOut1),
                  Component<int>(dependency: d.map((x) => x), key: kOut2),
                ],
              ),
            );
            try {
              await scope.initialize();
              expect(scope.get<int>(key: kOut2), scope.get<int>(key: kOut1));
            } finally {
              await scope.dispose();
            }
          },
          runs: 60,
          seed: 77,
        );

        // 3. Reverse-order rollback law inside real fp_di Scope.
        await forAllAsync<(int, int)>(
          Gen.integer(min: 2, max: 6).flatMap(
            (len) => Gen.integer(
              min: 0,
              max: len - 1,
            ).map((failAt) => (len, failAt)),
          ),
          (pair) async {
            final (len, failAt) = pair;
            final released = <int>[];
            var d = Dependency<int>(
              create: () {
                if (failAt == 0) throw StateError('fail at 0');
                return 1;
              },
              dispose: (_) => released.add(0),
            );
            for (var i = 1; i < len; i++) {
              final idx = i;
              d = d.map((v) {
                if (failAt == idx) throw StateError('fail at $idx');
                return v + 1;
              });
              d = (
                d,
                Dependency<int>(
                  create: () => idx,
                  dispose: (_) => released.add(idx),
                ),
              ).zip.map<int>((r) => r.$1 + r.$2);
            }
            final scope = Scope(
              module: Module(
                components: [Component<int>.effect(dependency: d)],
              ),
            );
            try {
              await expectLater(
                scope.initialize(),
                throwsA(isA<ActivationException>()),
              );
              final expected = [for (var k = failAt - 1; k >= 0; k--) k];
              expect(released, expected);
            } finally {
              if (!scope.isDisposed) await scope.dispose();
            }
          },
          runs: 40,
          seed: 99,
        );
      },
    );

    test(
      'Pilot D: Live fp_di Scope + DisposeHold stateful temporal PBT',
      () async {
        final cleanGen = TemporalGenerator<_LiveScopeVM>(
          name: 'live_fp_di_scope',
          create: (_, _) => _LiveScopeVM(),
          actions: [
            PbtAction.withInput<_LiveScopeVM, int>(
              name: 'initWithBase',
              input: Gen.integer(min: 1, max: 100),
              guard: (vm) => vm._scope == null && !vm._busy,
              run: (vm, val, ctx) async {
                ctx.classify('initialized');
                await vm.initWithBase(val);
              },
            ),
            PbtAction<_LiveScopeVM>.guided(
              name: 'openHold',
              guard: (vm) => vm.isActive && !vm.hasHold,
              run: (vm, ctx) {
                ctx.classify('holdOpened');
                vm.openHold();
              },
            ),
            PbtAction<_LiveScopeVM>.guided(
              name: 'requestDispose',
              guard: (vm) => vm._scope != null && !vm.isDisposed,
              run: (vm, ctx) async {
                ctx.classify('disposeRequested');
                await vm.requestDispose();
              },
            ),
            PbtAction<_LiveScopeVM>.guided(
              name: 'closeHold',
              guard: (vm) => vm.hasHold,
              run: (vm, ctx) async {
                ctx.classify('holdClosed');
                await vm.closeHold();
              },
            ),
          ],
          dispose: (vm) => vm.disposeHost(),
          defaultRuns: 35,
          defaultMaxSteps: 10,
          requireTriggered: const ['disposeFinishesWhenReleased'],
        );

        final res = await runTemporalGenerator(cleanGen, seed: 2026);
        expect(
          res.passed,
          isTrue,
          reason: res.failure?.toString() ?? res.vacuityFailure?.toString(),
        );
        expect(res.report!.classifications['holdClosed'], greaterThan(0));
      },
    );
  });
}
