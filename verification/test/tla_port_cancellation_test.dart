// Port of Cancellation.tla (35/35 scenarios) from verification/tla/cancellation/
// into pure-Dart temporal_prop ModelScenario suite with verifySuiteParallel.
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

enum _CanPh { unreg, dormant, setup, rollback, active, deact, awaitW, removed }

enum _CanLs { none, flight, held, released, voided }

enum _CanLk { coop, uncoop }

enum _CanReg { none, open, ok, failing, caught, failed }

enum _CanCause { none, dispose, withdraw, fail }

enum _TxKind { none, init, dispose }

enum _TxStat { none, queued, running, done }

int _popcount(int mask) {
  var m = mask;
  var c = 0;
  while (m != 0) {
    c += m & 1;
    m >>= 1;
  }
  return c;
}

List<T> _repAt<T>(List<T> list, int idx, T val) =>
    List<T>.of(list)..[idx] = val;

final class _CancelState {
  final List<_CanPh> ph; // len numNodes
  final List<int> ep; // len numNodes (0..maxEp)
  final int rsig; // node bitmask
  final int csig; // node bitmask
  final List<_CanReg> cst; // len numNodes
  final List<_CanCause> rcause; // len numNodes
  final int supp; // node bitmask
  final List<int> awaitTx; // len numNodes (0..maxTx)
  final List<int> wcnt; // len numNodes * maxTx
  final List<int> epTx; // len numNodes (0..maxTx)
  final int rfail; // node bitmask
  final List<_CanLs> ls; // len leaseCount
  final List<_CanLk> lk; // len leaseCount
  final List<int> rel; // len leaseCount
  final List<_TxKind> tkind; // len maxTx
  final List<int> ttgt; // len maxTx (node bitmasks)
  final List<_TxStat> tstat; // len maxTx
  final int runningMask; // tx bitmask
  final int nextTx; // 1..maxTx+1
  final int initReqMask; // node bitmask
  final int reqdMask; // node bitmask
  final int heldMask; // bit (nodeMask - 1) for nodeMask in 1..7
  final int waitingMask; // bit (nodeMask - 1) for nodeMask in 1..7
  final bool commitAfterCancel;
  final bool setupAfterCancel;
  final bool stepAfterCancel;
  final bool inverseBeforeSignal;
  final int landedLateMask; // bit lIdx
  final int _k0;
  final int _k1;
  final int _k2;
  final int _k3;
  final int _k4;

  _CancelState({
    required this.ph,
    required this.ep,
    required this.rsig,
    required this.csig,
    required this.cst,
    required this.rcause,
    required this.supp,
    required this.awaitTx,
    required this.wcnt,
    required this.epTx,
    required this.rfail,
    required this.ls,
    required this.lk,
    required this.rel,
    required this.tkind,
    required this.ttgt,
    required this.tstat,
    required this.runningMask,
    required this.nextTx,
    required this.initReqMask,
    required this.reqdMask,
    required this.heldMask,
    required this.waitingMask,
    required this.commitAfterCancel,
    required this.setupAfterCancel,
    required this.stepAfterCancel,
    required this.inverseBeforeSignal,
    required this.landedLateMask,
  }) : _k0 = _packK0(
         ph,
         ep,
         rsig,
         csig,
         supp,
         rfail,
         cst,
         rcause,
         awaitTx,
         epTx,
       ),
       _k1 = _packK1(wcnt, tkind, ttgt, tstat, runningMask, nextTx),
       _k2 =
           initReqMask |
           (reqdMask << 3) |
           (heldMask << 6) |
           (waitingMask << 13) |
           ((commitAfterCancel ? 1 : 0) << 20) |
           ((setupAfterCancel ? 1 : 0) << 21) |
           ((stepAfterCancel ? 1 : 0) << 22) |
           ((inverseBeforeSignal ? 1 : 0) << 23) |
           (landedLateMask << 24),
       _k3 = _packK3(ls),
       _k4 = _packK4(lk, rel);

  static int _packK0(
    List<_CanPh> ph,
    List<int> ep,
    int rsig,
    int csig,
    int supp,
    int rfail,
    List<_CanReg> cst,
    List<_CanCause> rcause,
    List<int> awaitTx,
    List<int> epTx,
  ) {
    var v = rsig | (csig << 3) | (supp << 6) | (rfail << 9);
    var shift = 12;
    for (var n = 0; n < ph.length; n++) {
      v |= ph[n].index << shift;
      shift += 3;
      v |= ep[n] << shift;
      shift += 2;
      v |= cst[n].index << shift;
      shift += 3;
      v |= rcause[n].index << shift;
      shift += 2;
      v |= awaitTx[n] << shift;
      shift += 3;
      v |= epTx[n] << shift;
      shift += 3;
    }
    return v;
  }

  static int _packK1(
    List<int> wcnt,
    List<_TxKind> tkind,
    List<int> ttgt,
    List<_TxStat> tstat,
    int runningMask,
    int nextTx,
  ) {
    var v = runningMask | (nextTx << 4);
    var shift = 7;
    for (var i = 0; i < wcnt.length; i++) {
      v |= wcnt[i] << shift;
      shift += 2;
    }
    for (var d = 0; d < tkind.length; d++) {
      v |= tkind[d].index << shift;
      shift += 2;
      v |= ttgt[d] << shift;
      shift += 3;
      v |= tstat[d].index << shift;
      shift += 2;
    }
    return v;
  }

  static int _packK3(List<_CanLs> ls) {
    var v = 0;
    var shift = 0;
    for (var i = 0; i < ls.length; i++) {
      v |= ls[i].index << shift;
      shift += 3;
    }
    return v;
  }

  static int _packK4(List<_CanLk> lk, List<int> rel) {
    var v = 0;
    var shift = 0;
    for (var i = 0; i < lk.length; i++) {
      v |= lk[i].index << shift;
      shift += 1;
      v |= rel[i] << shift;
      shift += 2;
    }
    return v;
  }

  bool get quiescent {
    if (waitingMask != 0) return false;
    for (final s in tstat) {
      if (s == _TxStat.queued || s == _TxStat.running) return false;
    }
    for (final p in ph) {
      if (p == _CanPh.setup || p == _CanPh.rollback || p == _CanPh.deact) {
        return false;
      }
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CancelState &&
          _k0 == other._k0 &&
          _k1 == other._k1 &&
          _k2 == other._k2 &&
          _k3 == other._k3 &&
          _k4 == other._k4;

  @override
  int get hashCode => Object.hash(_k0, _k1, _k2, _k3, _k4);

  @override
  String toString() =>
      'Cancel(ph=${ph.map((e) => e.name).toList()}, nextTx=$nextTx, '
      'running=$runningMask, waiting=$waitingMask)';
}

TemporalModel<_CancelState> _buildCancellation({
  required String name,
  required int numNodes,
  required List<int> childScopeMasks1Based,
  required List<List<int>> readPairs1Based,
  required int maxEp,
  required int maxLeases,
  required int maxTx,
  required List<int> heldTargetMasks1Based,
  required bool canFail,
  required bool composite,
  required bool catchFailure,
  required String fault,
  bool fairSpec = false,
  bool heldFairSpec = false,
  Set<String>? onlyInvariants,
  String? livenessName,
  List<ModelWitness<_CancelState>> witnesses = const [],
}) {
  final nodesMask = (1 << numNodes) - 1;
  final epStride = maxEp + 1;
  final leaseCount = numNodes * epStride * maxLeases;

  int to0BasedMask(int mask1Based) => mask1Based >> 1;

  // Static Reads: larger node reads smaller node.
  final readsEdges = <({int m, int p})>[];
  for (final pair in readPairs1Based) {
    final a = pair[0] - 1;
    final b = pair[1] - 1;
    readsEdges.add(a >= b ? (m: a, p: b) : (m: b, p: a));
  }

  int directMask(int sMask) {
    var res = 0;
    for (final e in readsEdges) {
      if ((sMask & (1 << e.p)) != 0) res |= 1 << e.m;
    }
    return res;
  }

  int upMask(int sMask) {
    var cur = sMask;
    for (var i = 0; i < numNodes; i++) {
      cur |= directMask(cur);
    }
    return cur;
  }

  final upTable = [for (var m = 0; m < 8; m++) upMask(m)];

  final targets = <int>{
    for (var n = 0; n < numNodes; n++) 1 << n,
    for (final cm in childScopeMasks1Based) to0BasedMask(cm),
    nodesMask,
  }.where((m) => m != 0).toList()..sort();

  var heldInitMask = 0;
  final heldTargets0Based = <int>[];
  for (final hm in heldTargetMasks1Based) {
    final m = to0BasedMask(hm);
    heldInitMask |= 1 << (m - 1);
    heldTargets0Based.add(m);
  }

  int leaseIdx(int n, int e, int k) => (n * epStride + e) * maxLeases + k;

  int curLeaseIdx(_CancelState s, int n, int k) => leaseIdx(n, s.ep[n], k);

  bool regionIsChild(int k) => composite && k == 0;

  bool sigDone(_CancelState s, int n, bool childRegion) => childRegion
      ? (((s.rsig | s.csig) & (1 << n)) != 0)
      : ((s.rsig & (1 << n)) != 0);

  bool inFlight(_CancelState s, int n) {
    for (var k = 0; k < maxLeases; k++) {
      if (s.ls[curLeaseIdx(s, n, k)] == _CanLs.flight) return true;
    }
    return false;
  }

  bool heldAny(_CancelState s, int n) {
    for (var k = 0; k < maxLeases; k++) {
      if (s.ls[curLeaseIdx(s, n, k)] == _CanLs.held) return true;
    }
    return false;
  }

  bool settled(_CancelState s, int n) => !inFlight(s, n);

  bool blocked(_CancelState s, int tNodeMask) {
    for (var hNodeMask = 1; hNodeMask <= nodesMask; hNodeMask++) {
      if ((s.heldMask & (1 << (hNodeMask - 1))) != 0 &&
          (hNodeMask & ~tNodeMask) == 0) {
        return true;
      }
    }
    return false;
  }

  int waitCover(_CancelState s) {
    var cov = 0;
    for (var tNodeMask = 1; tNodeMask <= nodesMask; tNodeMask++) {
      if ((s.waitingMask & (1 << (tNodeMask - 1))) != 0) cov |= tNodeMask;
    }
    return cov;
  }

  int initNode(_CancelState s, int txIdx) {
    final tgt = s.ttgt[txIdx];
    for (var n = 0; n < numNodes; n++) {
      if ((tgt & (1 << n)) != 0) return n;
    }
    return 0;
  }

  bool eligible(_CancelState s, int n) {
    if (s.ph[n] != _CanPh.dormant ||
        (s.supp & (1 << n)) != 0 ||
        s.ep[n] >= maxEp) {
      return false;
    }
    final okReqd =
        (s.reqdMask & (1 << n)) == 0 ||
        fault == 'SetupAfterCancel' ||
        (fault == 'SetupWhileHeld' && (waitCover(s) & (1 << n)) != 0);
    if (!okReqd) return false;
    for (final e in readsEdges) {
      if (e.m == n && s.ph[e.p] != _CanPh.active) return false;
    }
    return true;
  }

  bool prevDone(_CancelState s, int n, int k) {
    for (var j = 0; j < k; j++) {
      final isHeld = s.ls[curLeaseIdx(s, n, j)] == _CanLs.held;
      final isCaughtChild = composite && j == 0 && s.cst[n] == _CanReg.caught;
      if (!isHeld && !isCaughtChild) return false;
    }
    return true;
  }

  bool stepReady(_CancelState s, int n, int k) {
    if (!composite) return true;
    if (k == 0) return s.cst[n] == _CanReg.open;
    return s.cst[n] == _CanReg.ok || s.cst[n] == _CanReg.caught;
  }

  bool allStepsDone(_CancelState s, int n) =>
      s.ls[curLeaseIdx(s, n, maxLeases - 1)] == _CanLs.held &&
      prevDone(s, n, maxLeases - 1) &&
      (s.cst[n] == _CanReg.none ||
          s.cst[n] == _CanReg.ok ||
          s.cst[n] == _CanReg.caught);

  bool canInverse(_CancelState s, int n, bool childRegion) =>
      sigDone(s, n, childRegion) ||
      (fault == 'RootRollbackFirst' && (s.rfail & (1 << n)) != 0) ||
      (fault == 'ChildRollbackFirst' &&
          childRegion &&
          s.cst[n] == _CanReg.failing);

  bool canStart(_CancelState s, int txIdx) {
    if (s.tstat[txIdx] != _TxStat.queued) return false;
    if (s.runningMask == 0) {
      for (var j = 0; j < txIdx; j++) {
        if (s.tstat[j] == _TxStat.queued) return false;
      }
      return true;
    }
    return fault == 'OverlapSetup' && s.tkind[txIdx] == _TxKind.init;
  }

  bool liveOwner(_CancelState s, int n, int e) =>
      e == s.ep[n] &&
      (s.ph[n] == _CanPh.setup ||
          s.ph[n] == _CanPh.rollback ||
          s.ph[n] == _CanPh.active ||
          s.ph[n] == _CanPh.deact);

  final allInvariants = <AlwaysProperty<_CancelState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_CancelState>((s) {
        if (s.nextTx < 1 || s.nextTx > maxTx + 1) return false;
        for (final r in s.rel) {
          if (r < 0 || r > 2) return false;
        }
        return true;
      }, label: 'TypeOK'),
    ),
    TemporalProperty.always(
      'CancelPrompt',
      prop<_CancelState>((s) {
        for (var n = 0; n < numNodes; n++) {
          if ((s.reqdMask & (1 << n)) != 0 &&
              s.ph[n] == _CanPh.setup &&
              (s.rsig & (1 << n)) == 0) {
            return false;
          }
        }
        return true;
      }, label: 'CancelPrompt'),
    ),
    TemporalProperty.always(
      'NoCommitAfterCancel',
      prop<_CancelState>(
        (s) => !s.commitAfterCancel,
        label: '~commitAfterCancel',
      ),
    ),
    TemporalProperty.always(
      'NoSetupAfterCancel',
      prop<_CancelState>(
        (s) => !s.setupAfterCancel,
        label: '~setupAfterCancel',
      ),
    ),
    TemporalProperty.always(
      'CancelPropagatesToDependents',
      prop<_CancelState>((s) {
        for (var d = 0; d < maxTx; d++) {
          if (s.tkind[d] == _TxKind.dispose && s.tstat[d] == _TxStat.queued) {
            final up = upTable[s.ttgt[d]];
            for (var n = 0; n < numNodes; n++) {
              if ((up & (1 << n)) != 0 &&
                  s.ph[n] == _CanPh.setup &&
                  (s.rsig & (1 << n)) == 0) {
                return false;
              }
            }
          }
        }
        return true;
      }, label: 'CancelPropagatesToDependents'),
    ),
    TemporalProperty.always(
      'SignalBeforeInverse',
      prop<_CancelState>(
        (s) => !s.inverseBeforeSignal,
        label: '~inverseBeforeSignal',
      ),
    ),
    TemporalProperty.always(
      'NoStepAfterCancel',
      prop<_CancelState>((s) => !s.stepAfterCancel, label: '~stepAfterCancel'),
    ),
    TemporalProperty.always(
      'NoCancelLivelock',
      prop<_CancelState>((s) {
        for (final c in s.wcnt) {
          if (c > 1) return false;
        }
        return true;
      }, label: 'wcnt[n][d] <= 1'),
    ),
    TemporalProperty.always(
      'CaughtFailureIsolated',
      prop<_CancelState>((s) {
        for (var n = 0; n < numNodes; n++) {
          if (s.cst[n] == _CanReg.caught && (s.rsig & (1 << n)) != 0) {
            final okCause =
                s.rcause[n] == _CanCause.dispose ||
                s.rcause[n] == _CanCause.withdraw ||
                s.ls[curLeaseIdx(s, n, maxLeases - 1)] == _CanLs.voided;
            if (!okCause) return false;
          }
        }
        return true;
      }, label: 'CaughtFailureIsolated'),
    ),
    TemporalProperty.always(
      'CleanupBeforeNextSetup',
      prop<_CancelState>((s) {
        for (var n = 0; n < numNodes; n++) {
          if (s.ph[n] == _CanPh.setup || s.ph[n] == _CanPh.rollback) {
            final eTx = s.epTx[n]; // 1-based tx id
            for (var d = 0; d < maxTx; d++) {
              if (s.tkind[d] == _TxKind.dispose &&
                  (d + 1) < eTx &&
                  s.tstat[d] != _TxStat.done) {
                return false;
              }
            }
          }
        }
        return true;
      }, label: 'CleanupBeforeNextSetup'),
    ),
    TemporalProperty.always(
      'LeaseAccounted',
      prop<_CancelState>((s) {
        for (var n = 0; n < numNodes; n++) {
          for (var e = 0; e <= maxEp; e++) {
            for (var k = 0; k < maxLeases; k++) {
              final idx = leaseIdx(n, e, k);
              final st = s.ls[idx];
              if ((st == _CanLs.held || st == _CanLs.flight) &&
                  !liveOwner(s, n, e)) {
                return false;
              }
              if (st == _CanLs.released && s.rel[idx] != 1) return false;
            }
          }
        }
        return true;
      }, label: 'LeaseAccounted'),
    ),
    TemporalProperty.always(
      'ReleaseAtMostOnce',
      prop<_CancelState>(
        (s) => s.rel.every((r) => r <= 1),
        label: 'rel[l] <= 1',
      ),
    ),
    TemporalProperty.always(
      'SingleTransaction',
      prop<_CancelState>(
        (s) => _popcount(s.runningMask) <= 1,
        label: 'Cardinality(running) <= 1',
      ),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_CancelState>(
    name: name,
    initialStates: [
      _CancelState(
        ph: List<_CanPh>.filled(numNodes, _CanPh.unreg),
        ep: List<int>.filled(numNodes, 0),
        rsig: 0,
        csig: 0,
        cst: List<_CanReg>.filled(numNodes, _CanReg.none),
        rcause: List<_CanCause>.filled(numNodes, _CanCause.none),
        supp: 0,
        awaitTx: List<int>.filled(numNodes, 0),
        wcnt: List<int>.filled(numNodes * maxTx, 0),
        epTx: List<int>.filled(numNodes, 0),
        rfail: 0,
        ls: List<_CanLs>.filled(leaseCount, _CanLs.none),
        lk: List<_CanLk>.filled(leaseCount, _CanLk.coop),
        rel: List<int>.filled(leaseCount, 0),
        tkind: List<_TxKind>.filled(maxTx, _TxKind.none),
        ttgt: List<int>.filled(maxTx, 0),
        tstat: List<_TxStat>.filled(maxTx, _TxStat.none),
        runningMask: 0,
        nextTx: 1,
        initReqMask: 0,
        reqdMask: 0,
        heldMask: heldInitMask,
        waitingMask: 0,
        commitAfterCancel: false,
        setupAfterCancel: false,
        stepAfterCancel: false,
        inverseBeforeSignal: false,
        landedLateMask: 0,
      ),
    ],
    actions: [
      // Host actions (prefixed with 'Host:')
      for (var n = 0; n < numNodes; n++)
        ModelAction<_CancelState>.deterministic(
          name: 'Host:Initialize:${n + 1}',
          guard: (s) =>
              s.nextTx + _popcount(s.waitingMask) <= maxTx &&
              s.ph[n] == _CanPh.unreg &&
              (s.initReqMask & (1 << n)) == 0 &&
              (s.reqdMask & (1 << n)) == 0,
          step: (s) {
            final txIdx = s.nextTx - 1;
            return _CancelState(
              ph: s.ph,
              ep: s.ep,
              rsig: s.rsig,
              csig: s.csig,
              cst: s.cst,
              rcause: s.rcause,
              supp: s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: _repAt(s.tkind, txIdx, _TxKind.init),
              ttgt: _repAt(s.ttgt, txIdx, 1 << n),
              tstat: _repAt(s.tstat, txIdx, _TxStat.queued),
              runningMask: s.runningMask,
              nextTx: s.nextTx + 1,
              initReqMask: s.initReqMask | (1 << n),
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
      for (final tMask in targets)
        ModelAction<_CancelState>.deterministic(
          name: 'Host:RequestDispose:$tMask',
          guard: (s) =>
              (tMask & ~s.reqdMask) != 0 &&
              s.nextTx + _popcount(s.waitingMask) <= maxTx,
          step: (s) {
            final d = s.nextTx;
            final isBlk = blocked(s, tMask);
            final wMask = (fault == 'OnlyOwnEpisode' || isBlk)
                ? tMask
                : upTable[tMask];
            var nextRsig = s.rsig;
            var nextRcause = s.rcause;
            var nextAwaitTx = s.awaitTx;
            var nextWcnt = s.wcnt;
            var changedArr = false;
            for (var n = 0; n < numNodes; n++) {
              final nBit = 1 << n;
              final hit =
                  fault != 'NoSignal' &&
                  (wMask & nBit) != 0 &&
                  s.ph[n] == _CanPh.setup &&
                  (s.rsig & nBit) == 0;
              if (hit) {
                nextRsig |= nBit;
                if (!changedArr) {
                  nextRcause = List<_CanCause>.of(s.rcause);
                  changedArr = true;
                }
                final isOwner = (tMask & nBit) != 0;
                nextRcause[n] = isOwner
                    ? _CanCause.dispose
                    : _CanCause.withdraw;
                if (!isOwner) {
                  if (identical(nextAwaitTx, s.awaitTx)) {
                    nextAwaitTx = List<int>.of(s.awaitTx);
                    nextWcnt = List<int>.of(s.wcnt);
                  }
                  nextAwaitTx[n] = d;
                  final wi = n * maxTx + (d - 1);
                  nextWcnt[wi] = nextWcnt[wi] + 1;
                }
              }
            }
            if (isBlk) {
              return _CancelState(
                ph: s.ph,
                ep: s.ep,
                rsig: nextRsig,
                csig: s.csig,
                cst: s.cst,
                rcause: nextRcause,
                supp: s.supp,
                awaitTx: nextAwaitTx,
                wcnt: nextWcnt,
                epTx: s.epTx,
                rfail: s.rfail,
                ls: s.ls,
                lk: s.lk,
                rel: s.rel,
                tkind: s.tkind,
                ttgt: s.ttgt,
                tstat: s.tstat,
                runningMask: s.runningMask,
                nextTx: s.nextTx,
                initReqMask: s.initReqMask,
                reqdMask: s.reqdMask | tMask,
                heldMask: s.heldMask,
                waitingMask: s.waitingMask | (1 << (tMask - 1)),
                commitAfterCancel: s.commitAfterCancel,
                setupAfterCancel: s.setupAfterCancel,
                stepAfterCancel: s.stepAfterCancel,
                inverseBeforeSignal: s.inverseBeforeSignal,
                landedLateMask: s.landedLateMask,
              );
            }
            final txIdx = d - 1;
            return _CancelState(
              ph: s.ph,
              ep: s.ep,
              rsig: nextRsig,
              csig: s.csig,
              cst: s.cst,
              rcause: nextRcause,
              supp: s.supp,
              awaitTx: nextAwaitTx,
              wcnt: nextWcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: _repAt(s.tkind, txIdx, _TxKind.dispose),
              ttgt: _repAt(s.ttgt, txIdx, tMask),
              tstat: _repAt(s.tstat, txIdx, _TxStat.queued),
              runningMask: s.runningMask,
              nextTx: d + 1,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask | tMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
      for (final hMask in heldTargets0Based)
        ModelAction<_CancelState>.deterministic(
          name: 'Host:CloseHold:$hMask',
          guard: (s) => (s.heldMask & (1 << (hMask - 1))) != 0,
          step: (s) => _CancelState(
            ph: s.ph,
            ep: s.ep,
            rsig: s.rsig,
            csig: s.csig,
            cst: s.cst,
            rcause: s.rcause,
            supp: s.supp,
            awaitTx: s.awaitTx,
            wcnt: s.wcnt,
            epTx: s.epTx,
            rfail: s.rfail,
            ls: s.ls,
            lk: s.lk,
            rel: s.rel,
            tkind: s.tkind,
            ttgt: s.ttgt,
            tstat: s.tstat,
            runningMask: s.runningMask,
            nextTx: s.nextTx,
            initReqMask: s.initReqMask,
            reqdMask: s.reqdMask,
            heldMask: s.heldMask & ~(1 << (hMask - 1)),
            waitingMask: s.waitingMask,
            commitAfterCancel: s.commitAfterCancel,
            setupAfterCancel: s.setupAfterCancel,
            stepAfterCancel: s.stepAfterCancel,
            inverseBeforeSignal: s.inverseBeforeSignal,
            landedLateMask: s.landedLateMask,
          ),
        ),
      // Runtime actions (no 'Host:' prefix)
      for (final tMask in targets)
        ModelAction<_CancelState>.deterministic(
          name: 'ReleaseHolds:$tMask',
          guard: (s) =>
              (s.waitingMask & (1 << (tMask - 1))) != 0 && !blocked(s, tMask),
          step: (s) {
            final d = s.nextTx;
            final wMask = fault == 'OnlyOwnEpisode'
                ? 0
                : (upTable[tMask] & ~tMask);
            var nextRsig = s.rsig;
            var nextRcause = s.rcause;
            var nextAwaitTx = s.awaitTx;
            var nextWcnt = s.wcnt;
            for (var n = 0; n < numNodes; n++) {
              final nBit = 1 << n;
              if (fault != 'NoSignal' &&
                  (wMask & nBit) != 0 &&
                  s.ph[n] == _CanPh.setup &&
                  (s.rsig & nBit) == 0) {
                nextRsig |= nBit;
                if (identical(nextRcause, s.rcause)) {
                  nextRcause = List<_CanCause>.of(s.rcause);
                  nextAwaitTx = List<int>.of(s.awaitTx);
                  nextWcnt = List<int>.of(s.wcnt);
                }
                nextRcause[n] = _CanCause.withdraw;
                nextAwaitTx[n] = d;
                final wi = n * maxTx + (d - 1);
                nextWcnt[wi] = nextWcnt[wi] + 1;
              }
            }
            final txIdx = d - 1;
            return _CancelState(
              ph: s.ph,
              ep: s.ep,
              rsig: nextRsig,
              csig: s.csig,
              cst: s.cst,
              rcause: nextRcause,
              supp: s.supp,
              awaitTx: nextAwaitTx,
              wcnt: nextWcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: _repAt(s.tkind, txIdx, _TxKind.dispose),
              ttgt: _repAt(s.ttgt, txIdx, tMask),
              tstat: _repAt(s.tstat, txIdx, _TxStat.queued),
              runningMask: s.runningMask,
              nextTx: d + 1,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask & ~(1 << (tMask - 1)),
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
      for (var txIdx = 0; txIdx < maxTx; txIdx++) ...[
        ModelAction<_CancelState>.deterministic(
          name: 'StartInit:${txIdx + 1}',
          guard: (s) => canStart(s, txIdx) && s.tkind[txIdx] == _TxKind.init,
          step: (s) {
            final n = initNode(s, txIdx);
            final skip =
                (s.reqdMask & (1 << n)) != 0 &&
                fault != 'SetupAfterCancel' &&
                !(fault == 'SetupWhileHeld' && (waitCover(s) & (1 << n)) != 0);
            return _CancelState(
              ph: skip ? s.ph : _repAt(s.ph, n, _CanPh.dormant),
              ep: s.ep,
              rsig: s.rsig,
              csig: s.csig,
              cst: s.cst,
              rcause: s.rcause,
              supp: s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: s.tkind,
              ttgt: s.ttgt,
              tstat: _repAt(
                s.tstat,
                txIdx,
                skip ? _TxStat.done : _TxStat.running,
              ),
              runningMask: skip
                  ? s.runningMask
                  : (s.runningMask | (1 << txIdx)),
              nextTx: s.nextTx,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
        ModelAction<_CancelState>.deterministic(
          name: 'StartDispose:${txIdx + 1}',
          guard: (s) => canStart(s, txIdx) && s.tkind[txIdx] == _TxKind.dispose,
          step: (s) {
            final tMask = s.ttgt[txIdx];
            final wMask = upTable[tMask];
            final nextPh = List<_CanPh>.of(s.ph);
            var nextRsig = s.rsig;
            final nextRcause = List<_CanCause>.of(s.rcause);
            for (var n = 0; n < numNodes; n++) {
              final nBit = 1 << n;
              if ((wMask & nBit) != 0 && s.ph[n] == _CanPh.active) {
                nextPh[n] = _CanPh.deact;
                nextRsig |= nBit;
                nextRcause[n] = _CanCause.dispose;
              } else if ((tMask & nBit) != 0 &&
                  (s.ph[n] == _CanPh.unreg ||
                      s.ph[n] == _CanPh.dormant ||
                      s.ph[n] == _CanPh.awaitW)) {
                nextPh[n] = _CanPh.removed;
              }
            }
            return _CancelState(
              ph: nextPh,
              ep: s.ep,
              rsig: nextRsig,
              csig: s.csig,
              cst: s.cst,
              rcause: nextRcause,
              supp: s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: s.tkind,
              ttgt: s.ttgt,
              tstat: _repAt(s.tstat, txIdx, _TxStat.running),
              runningMask: s.runningMask | (1 << txIdx),
              nextTx: s.nextTx,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
        ModelAction<_CancelState>.deterministic(
          name: 'FinishInit:${txIdx + 1}',
          guard: (s) {
            if (s.tstat[txIdx] != _TxStat.running ||
                s.tkind[txIdx] != _TxKind.init) {
              return false;
            }
            final id = txIdx + 1;
            for (var n = 0; n < numNodes; n++) {
              if ((s.ph[n] == _CanPh.setup || s.ph[n] == _CanPh.rollback) &&
                  s.epTx[n] == id) {
                return false;
              }
              if (eligible(s, n)) return false;
            }
            return true;
          },
          step: (s) => _CancelState(
            ph: s.ph,
            ep: s.ep,
            rsig: s.rsig,
            csig: s.csig,
            cst: s.cst,
            rcause: s.rcause,
            supp: s.supp,
            awaitTx: s.awaitTx,
            wcnt: s.wcnt,
            epTx: s.epTx,
            rfail: s.rfail,
            ls: s.ls,
            lk: s.lk,
            rel: s.rel,
            tkind: s.tkind,
            ttgt: s.ttgt,
            tstat: _repAt(s.tstat, txIdx, _TxStat.done),
            runningMask: s.runningMask & ~(1 << txIdx),
            nextTx: s.nextTx,
            initReqMask: s.initReqMask,
            reqdMask: s.reqdMask,
            heldMask: s.heldMask,
            waitingMask: s.waitingMask,
            commitAfterCancel: s.commitAfterCancel,
            setupAfterCancel: s.setupAfterCancel,
            stepAfterCancel: s.stepAfterCancel,
            inverseBeforeSignal: s.inverseBeforeSignal,
            landedLateMask: s.landedLateMask,
          ),
        ),
        ModelAction<_CancelState>.deterministic(
          name: 'FinishDispose:${txIdx + 1}',
          guard: (s) =>
              s.tstat[txIdx] == _TxStat.running &&
              s.tkind[txIdx] == _TxKind.dispose &&
              s.ph.every((p) => p != _CanPh.deact),
          step: (s) {
            final id = txIdx + 1;
            return _CancelState(
              ph: [
                for (var n = 0; n < numNodes; n++)
                  (s.ph[n] == _CanPh.awaitW && s.awaitTx[n] == id)
                      ? _CanPh.dormant
                      : s.ph[n],
              ],
              ep: s.ep,
              rsig: s.rsig,
              csig: s.csig,
              cst: s.cst,
              rcause: s.rcause,
              supp: s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: s.tkind,
              ttgt: s.ttgt,
              tstat: _repAt(s.tstat, txIdx, _TxStat.done),
              runningMask: s.runningMask & ~(1 << txIdx),
              nextTx: s.nextTx,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
        for (var n = 0; n < numNodes; n++)
          ModelAction<_CancelState>.deterministic(
            name: 'StartEpisode:${n + 1}:${txIdx + 1}',
            guard: (s) =>
                s.tstat[txIdx] == _TxStat.running &&
                s.tkind[txIdx] == _TxKind.init &&
                eligible(s, n),
            step: (s) {
              var d0 = 0;
              for (var d = 0; d < maxTx; d++) {
                if (s.tkind[d] == _TxKind.dispose &&
                    s.tstat[d] == _TxStat.queued &&
                    ((upTable[s.ttgt[d]] & ~s.ttgt[d]) & (1 << n)) != 0) {
                  d0 = d + 1;
                  break;
                }
              }
              final cancelNow = d0 != 0;
              var nextWcnt = s.wcnt;
              if (cancelNow) {
                nextWcnt = List<int>.of(s.wcnt);
                final wi = n * maxTx + (d0 - 1);
                nextWcnt[wi] = nextWcnt[wi] + 1;
              }
              return _CancelState(
                ph: _repAt(s.ph, n, _CanPh.setup),
                ep: _repAt(s.ep, n, s.ep[n] + 1),
                rsig: cancelNow ? (s.rsig | (1 << n)) : (s.rsig & ~(1 << n)),
                csig: s.csig & ~(1 << n),
                cst: _repAt(s.cst, n, composite ? _CanReg.open : _CanReg.none),
                rcause: _repAt(
                  s.rcause,
                  n,
                  cancelNow ? _CanCause.withdraw : _CanCause.none,
                ),
                supp: s.supp,
                awaitTx: _repAt(s.awaitTx, n, cancelNow ? d0 : 0),
                wcnt: nextWcnt,
                epTx: _repAt(s.epTx, n, txIdx + 1),
                rfail: s.rfail & ~(1 << n),
                ls: s.ls,
                lk: s.lk,
                rel: s.rel,
                tkind: s.tkind,
                ttgt: s.ttgt,
                tstat: s.tstat,
                runningMask: s.runningMask,
                nextTx: s.nextTx,
                initReqMask: s.initReqMask,
                reqdMask: s.reqdMask,
                heldMask: s.heldMask,
                waitingMask: s.waitingMask,
                commitAfterCancel: s.commitAfterCancel,
                setupAfterCancel:
                    s.setupAfterCancel || (s.reqdMask & (1 << n)) != 0,
                stepAfterCancel: s.stepAfterCancel,
                inverseBeforeSignal: s.inverseBeforeSignal,
                landedLateMask: s.landedLateMask,
              );
            },
          ),
      ],
      for (var n = 0; n < numNodes; n++) ...[
        ModelAction<_CancelState>(
          name: 'StartStep:${n + 1}',
          guard: (s) {
            if (s.ph[n] != _CanPh.setup) return false;
            for (var k = 0; k < maxLeases; k++) {
              final idx = curLeaseIdx(s, n, k);
              final sigOk =
                  !sigDone(s, n, regionIsChild(k)) ||
                  (fault == 'SkipCheckpoint' && k > 0);
              if (s.ls[idx] == _CanLs.none &&
                  prevDone(s, n, k) &&
                  stepReady(s, n, k) &&
                  sigOk) {
                return true;
              }
            }
            return false;
          },
          step: (s) {
            final out = <_CancelState>[];
            for (var k = 0; k < maxLeases; k++) {
              final idx = curLeaseIdx(s, n, k);
              final isSig = sigDone(s, n, regionIsChild(k));
              final sigOk = !isSig || (fault == 'SkipCheckpoint' && k > 0);
              if (s.ls[idx] == _CanLs.none &&
                  prevDone(s, n, k) &&
                  stepReady(s, n, k) &&
                  sigOk) {
                for (final kind in const [_CanLk.coop, _CanLk.uncoop]) {
                  out.add(
                    _CancelState(
                      ph: s.ph,
                      ep: s.ep,
                      rsig: s.rsig,
                      csig: s.csig,
                      cst: s.cst,
                      rcause: s.rcause,
                      supp: s.supp,
                      awaitTx: s.awaitTx,
                      wcnt: s.wcnt,
                      epTx: s.epTx,
                      rfail: s.rfail,
                      ls: _repAt(s.ls, idx, _CanLs.flight),
                      lk: _repAt(s.lk, idx, kind),
                      rel: s.rel,
                      tkind: s.tkind,
                      ttgt: s.ttgt,
                      tstat: s.tstat,
                      runningMask: s.runningMask,
                      nextTx: s.nextTx,
                      initReqMask: s.initReqMask,
                      reqdMask: s.reqdMask,
                      heldMask: s.heldMask,
                      waitingMask: s.waitingMask,
                      commitAfterCancel: s.commitAfterCancel,
                      setupAfterCancel: s.setupAfterCancel,
                      stepAfterCancel: s.stepAfterCancel || isSig,
                      inverseBeforeSignal: s.inverseBeforeSignal,
                      landedLateMask: s.landedLateMask,
                    ),
                  );
                }
              }
            }
            return out;
          },
        ),
        if (composite)
          ModelAction<_CancelState>(
            name: 'ChildEnd:${n + 1}',
            guard: (s) =>
                s.ph[n] == _CanPh.setup &&
                s.cst[n] == _CanReg.open &&
                s.ls[curLeaseIdx(s, n, 0)] == _CanLs.held &&
                !sigDone(s, n, true),
            step: (s) => [
              _CancelState(
                ph: s.ph,
                ep: s.ep,
                rsig: s.rsig,
                csig: s.csig,
                cst: _repAt(s.cst, n, _CanReg.ok),
                rcause: s.rcause,
                supp: s.supp,
                awaitTx: s.awaitTx,
                wcnt: s.wcnt,
                epTx: s.epTx,
                rfail: s.rfail,
                ls: s.ls,
                lk: s.lk,
                rel: s.rel,
                tkind: s.tkind,
                ttgt: s.ttgt,
                tstat: s.tstat,
                runningMask: s.runningMask,
                nextTx: s.nextTx,
                initReqMask: s.initReqMask,
                reqdMask: s.reqdMask,
                heldMask: s.heldMask,
                waitingMask: s.waitingMask,
                commitAfterCancel: s.commitAfterCancel,
                setupAfterCancel: s.setupAfterCancel,
                stepAfterCancel: s.stepAfterCancel,
                inverseBeforeSignal: s.inverseBeforeSignal,
                landedLateMask: s.landedLateMask,
              ),
              if (canFail)
                _CancelState(
                  ph: s.ph,
                  ep: s.ep,
                  rsig: s.rsig,
                  csig: fault == 'ChildRollbackFirst'
                      ? s.csig
                      : (s.csig | (1 << n)),
                  cst: _repAt(s.cst, n, _CanReg.failing),
                  rcause: s.rcause,
                  supp: s.supp,
                  awaitTx: s.awaitTx,
                  wcnt: s.wcnt,
                  epTx: s.epTx,
                  rfail: s.rfail,
                  ls: s.ls,
                  lk: s.lk,
                  rel: s.rel,
                  tkind: s.tkind,
                  ttgt: s.ttgt,
                  tstat: s.tstat,
                  runningMask: s.runningMask,
                  nextTx: s.nextTx,
                  initReqMask: s.initReqMask,
                  reqdMask: s.reqdMask,
                  heldMask: s.heldMask,
                  waitingMask: s.waitingMask,
                  commitAfterCancel: s.commitAfterCancel,
                  setupAfterCancel: s.setupAfterCancel,
                  stepAfterCancel: s.stepAfterCancel,
                  inverseBeforeSignal: s.inverseBeforeSignal,
                  landedLateMask: s.landedLateMask,
                ),
            ],
          ),
        if (fault == 'ChildRollbackFirst')
          ModelAction<_CancelState>.deterministic(
            name: 'LateChildSignal:${n + 1}',
            guard: (s) =>
                s.cst[n] == _CanReg.failing && (s.csig & (1 << n)) == 0,
            step: (s) => _CancelState(
              ph: s.ph,
              ep: s.ep,
              rsig: s.rsig,
              csig: s.csig | (1 << n),
              cst: s.cst,
              rcause: s.rcause,
              supp: s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: s.tkind,
              ttgt: s.ttgt,
              tstat: s.tstat,
              runningMask: s.runningMask,
              nextTx: s.nextTx,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            ),
          ),
        if (fault == 'RootRollbackFirst')
          ModelAction<_CancelState>.deterministic(
            name: 'LateRootSignal:${n + 1}',
            guard: (s) => (s.rfail & (1 << n)) != 0 && (s.rsig & (1 << n)) == 0,
            step: (s) => _CancelState(
              ph: s.ph,
              ep: s.ep,
              rsig: s.rsig | (1 << n),
              csig: s.csig,
              cst: s.cst,
              rcause: _repAt(s.rcause, n, _CanCause.fail),
              supp: s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: s.tkind,
              ttgt: s.ttgt,
              tstat: s.tstat,
              runningMask: s.runningMask,
              nextTx: s.nextTx,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            ),
          ),
        ModelAction<_CancelState>.deterministic(
          name: 'Resolve:${n + 1}',
          guard: (s) {
            if (s.ph[n] != _CanPh.setup ||
                s.cst[n] != _CanReg.failing ||
                (s.rsig & (1 << n)) != 0 ||
                (s.csig & (1 << n)) == 0) {
              return false;
            }
            final s1 = s.ls[curLeaseIdx(s, n, 0)];
            return s1 == _CanLs.voided || s1 == _CanLs.released;
          },
          step: (s) {
            final propRoot = !catchFailure || fault == 'CaughtLeaksParent';
            return _CancelState(
              ph: s.ph,
              ep: s.ep,
              rsig: propRoot ? (s.rsig | (1 << n)) : s.rsig,
              csig: s.csig,
              cst: _repAt(
                s.cst,
                n,
                catchFailure ? _CanReg.caught : _CanReg.failed,
              ),
              rcause: propRoot ? _repAt(s.rcause, n, _CanCause.fail) : s.rcause,
              supp: s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: s.tkind,
              ttgt: s.ttgt,
              tstat: s.tstat,
              runningMask: s.runningMask,
              nextTx: s.nextTx,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
        ModelAction<_CancelState>.deterministic(
          name: 'Commit:${n + 1}',
          guard: (s) =>
              s.ph[n] == _CanPh.setup &&
              allStepsDone(s, n) &&
              ((s.rsig & (1 << n)) == 0 || fault == 'CommitAfterCancel'),
          step: (s) => _CancelState(
            ph: _repAt(s.ph, n, _CanPh.active),
            ep: s.ep,
            rsig: s.rsig,
            csig: s.csig,
            cst: s.cst,
            rcause: s.rcause,
            supp: s.supp,
            awaitTx: s.awaitTx,
            wcnt: s.wcnt,
            epTx: s.epTx,
            rfail: s.rfail,
            ls: s.ls,
            lk: s.lk,
            rel: s.rel,
            tkind: s.tkind,
            ttgt: s.ttgt,
            tstat: s.tstat,
            runningMask: s.runningMask,
            nextTx: s.nextTx,
            initReqMask: s.initReqMask,
            reqdMask: s.reqdMask,
            heldMask: s.heldMask,
            waitingMask: s.waitingMask,
            commitAfterCancel:
                s.commitAfterCancel ||
                (s.rsig & (1 << n)) != 0 ||
                (s.reqdMask & (1 << n)) != 0,
            setupAfterCancel: s.setupAfterCancel,
            stepAfterCancel: s.stepAfterCancel,
            inverseBeforeSignal: s.inverseBeforeSignal,
            landedLateMask: s.landedLateMask,
          ),
        ),
        ModelAction<_CancelState>.deterministic(
          name: 'ToRollback:${n + 1}',
          guard: (s) {
            if (s.ph[n] != _CanPh.setup) return false;
            final sig =
                (s.rsig & (1 << n)) != 0 ||
                (fault == 'RootRollbackFirst' && (s.rfail & (1 << n)) != 0);
            if (!sig) return false;
            if (settled(s, n)) return true;
            if (fault == 'AbandonUncoop') {
              for (var k = 0; k < maxLeases; k++) {
                final idx = curLeaseIdx(s, n, k);
                if (s.ls[idx] == _CanLs.flight && s.lk[idx] == _CanLk.uncoop) {
                  return true;
                }
              }
            }
            return false;
          },
          step: (s) => _CancelState(
            ph: _repAt(s.ph, n, _CanPh.rollback),
            ep: s.ep,
            rsig: s.rsig,
            csig: s.csig,
            cst: s.cst,
            rcause: s.rcause,
            supp: s.supp,
            awaitTx: s.awaitTx,
            wcnt: s.wcnt,
            epTx: s.epTx,
            rfail: s.rfail,
            ls: s.ls,
            lk: s.lk,
            rel: s.rel,
            tkind: s.tkind,
            ttgt: s.ttgt,
            tstat: s.tstat,
            runningMask: s.runningMask,
            nextTx: s.nextTx,
            initReqMask: s.initReqMask,
            reqdMask: s.reqdMask,
            heldMask: s.heldMask,
            waitingMask: s.waitingMask,
            commitAfterCancel: s.commitAfterCancel,
            setupAfterCancel: s.setupAfterCancel,
            stepAfterCancel: s.stepAfterCancel,
            inverseBeforeSignal: s.inverseBeforeSignal,
            landedLateMask: s.landedLateMask,
          ),
        ),
        ModelAction<_CancelState>.deterministic(
          name: 'Close:${n + 1}',
          guard: (s) =>
              s.ph[n] == _CanPh.rollback &&
              !heldAny(s, n) &&
              (settled(s, n) || fault == 'AbandonUncoop') &&
              !((s.rfail & (1 << n)) != 0 && (s.rsig & (1 << n)) == 0),
          step: (s) {
            final toAwait =
                s.rcause[n] == _CanCause.withdraw &&
                (s.reqdMask & (1 << n)) == 0 &&
                fault != 'KeepEligible';
            return _CancelState(
              ph: _repAt(s.ph, n, toAwait ? _CanPh.awaitW : _CanPh.dormant),
              ep: s.ep,
              rsig: s.rsig,
              csig: s.csig,
              cst: s.cst,
              rcause: s.rcause,
              supp: s.rcause[n] == _CanCause.fail
                  ? (s.supp | (1 << n))
                  : s.supp,
              awaitTx: s.awaitTx,
              wcnt: s.wcnt,
              epTx: s.epTx,
              rfail: s.rfail,
              ls: s.ls,
              lk: s.lk,
              rel: s.rel,
              tkind: s.tkind,
              ttgt: s.ttgt,
              tstat: s.tstat,
              runningMask: s.runningMask,
              nextTx: s.nextTx,
              initReqMask: s.initReqMask,
              reqdMask: s.reqdMask,
              heldMask: s.heldMask,
              waitingMask: s.waitingMask,
              commitAfterCancel: s.commitAfterCancel,
              setupAfterCancel: s.setupAfterCancel,
              stepAfterCancel: s.stepAfterCancel,
              inverseBeforeSignal: s.inverseBeforeSignal,
              landedLateMask: s.landedLateMask,
            );
          },
        ),
        ModelAction<_CancelState>.deterministic(
          name: 'DeactDone:${n + 1}',
          guard: (s) =>
              s.ph[n] == _CanPh.deact && !heldAny(s, n) && settled(s, n),
          step: (s) => _CancelState(
            ph: _repAt(
              s.ph,
              n,
              (s.reqdMask & (1 << n)) != 0 ? _CanPh.removed : _CanPh.dormant,
            ),
            ep: s.ep,
            rsig: s.rsig,
            csig: s.csig,
            cst: s.cst,
            rcause: s.rcause,
            supp: s.supp,
            awaitTx: s.awaitTx,
            wcnt: s.wcnt,
            epTx: s.epTx,
            rfail: s.rfail,
            ls: s.ls,
            lk: s.lk,
            rel: s.rel,
            tkind: s.tkind,
            ttgt: s.ttgt,
            tstat: s.tstat,
            runningMask: s.runningMask,
            nextTx: s.nextTx,
            initReqMask: s.initReqMask,
            reqdMask: s.reqdMask,
            heldMask: s.heldMask,
            waitingMask: s.waitingMask,
            commitAfterCancel: s.commitAfterCancel,
            setupAfterCancel: s.setupAfterCancel,
            stepAfterCancel: s.stepAfterCancel,
            inverseBeforeSignal: s.inverseBeforeSignal,
            landedLateMask: s.landedLateMask,
          ),
        ),
      ],
      // Per-lease Settle (Land, Abort, Fail) and Release
      for (var n = 0; n < numNodes; n++)
        for (var e = 1; e <= maxEp; e++)
          for (var k = 0; k < maxLeases; k++) ...[
            ModelAction<_CancelState>(
              name: 'Settle:${n + 1}:$e:${k + 1}',
              guard: (s) => s.ls[leaseIdx(n, e, k)] == _CanLs.flight,
              step: (s) {
                final lIdx = leaseIdx(n, e, k);
                final childReg = regionIsChild(k);
                final out = <_CancelState>[];
                // Land
                final lateLand = e != s.ep[n] || sigDone(s, n, childReg);
                out.add(
                  _CancelState(
                    ph: s.ph,
                    ep: s.ep,
                    rsig: s.rsig,
                    csig: s.csig,
                    cst: s.cst,
                    rcause: s.rcause,
                    supp: s.supp,
                    awaitTx: s.awaitTx,
                    wcnt: s.wcnt,
                    epTx: s.epTx,
                    rfail: s.rfail,
                    ls: _repAt(s.ls, lIdx, _CanLs.held),
                    lk: s.lk,
                    rel: s.rel,
                    tkind: s.tkind,
                    ttgt: s.ttgt,
                    tstat: s.tstat,
                    runningMask: s.runningMask,
                    nextTx: s.nextTx,
                    initReqMask: s.initReqMask,
                    reqdMask: s.reqdMask,
                    heldMask: s.heldMask,
                    waitingMask: s.waitingMask,
                    commitAfterCancel: s.commitAfterCancel,
                    setupAfterCancel: s.setupAfterCancel,
                    stepAfterCancel: s.stepAfterCancel,
                    inverseBeforeSignal: s.inverseBeforeSignal,
                    landedLateMask: lateLand
                        ? (s.landedLateMask | (1 << lIdx))
                        : s.landedLateMask,
                  ),
                );
                // Abort
                if (s.lk[lIdx] == _CanLk.coop &&
                    (e != s.ep[n] || sigDone(s, n, childReg))) {
                  out.add(
                    _CancelState(
                      ph: s.ph,
                      ep: s.ep,
                      rsig: s.rsig,
                      csig: s.csig,
                      cst: s.cst,
                      rcause: s.rcause,
                      supp: s.supp,
                      awaitTx: s.awaitTx,
                      wcnt: s.wcnt,
                      epTx: s.epTx,
                      rfail: s.rfail,
                      ls: _repAt(s.ls, lIdx, _CanLs.voided),
                      lk: s.lk,
                      rel: s.rel,
                      tkind: s.tkind,
                      ttgt: s.ttgt,
                      tstat: s.tstat,
                      runningMask: s.runningMask,
                      nextTx: s.nextTx,
                      initReqMask: s.initReqMask,
                      reqdMask: s.reqdMask,
                      heldMask: s.heldMask,
                      waitingMask: s.waitingMask,
                      commitAfterCancel: s.commitAfterCancel,
                      setupAfterCancel: s.setupAfterCancel,
                      stepAfterCancel: s.stepAfterCancel,
                      inverseBeforeSignal: s.inverseBeforeSignal,
                      landedLateMask: s.landedLateMask,
                    ),
                  );
                }
                // Fail
                if (canFail) {
                  var nextRsig = s.rsig;
                  var nextCsig = s.csig;
                  var nextCst = s.cst;
                  var nextRcause = s.rcause;
                  var nextRfail = s.rfail;
                  if (e == s.ep[n] && s.ph[n] == _CanPh.setup) {
                    if (!childReg) {
                      if (fault == 'RootRollbackFirst') {
                        nextRfail |= 1 << n;
                      } else {
                        if ((s.rsig & (1 << n)) == 0) {
                          nextRcause = _repAt(s.rcause, n, _CanCause.fail);
                        }
                        nextRsig |= 1 << n;
                      }
                    } else if (s.cst[n] == _CanReg.open) {
                      nextCst = _repAt(s.cst, n, _CanReg.failing);
                      if (fault != 'ChildRollbackFirst') {
                        nextCsig |= 1 << n;
                      }
                    }
                  }
                  out.add(
                    _CancelState(
                      ph: s.ph,
                      ep: s.ep,
                      rsig: nextRsig,
                      csig: nextCsig,
                      cst: nextCst,
                      rcause: nextRcause,
                      supp: s.supp,
                      awaitTx: s.awaitTx,
                      wcnt: s.wcnt,
                      epTx: s.epTx,
                      rfail: nextRfail,
                      ls: _repAt(s.ls, lIdx, _CanLs.voided),
                      lk: s.lk,
                      rel: s.rel,
                      tkind: s.tkind,
                      ttgt: s.ttgt,
                      tstat: s.tstat,
                      runningMask: s.runningMask,
                      nextTx: s.nextTx,
                      initReqMask: s.initReqMask,
                      reqdMask: s.reqdMask,
                      heldMask: s.heldMask,
                      waitingMask: s.waitingMask,
                      commitAfterCancel: s.commitAfterCancel,
                      setupAfterCancel: s.setupAfterCancel,
                      stepAfterCancel: s.stepAfterCancel,
                      inverseBeforeSignal: s.inverseBeforeSignal,
                      landedLateMask: s.landedLateMask,
                    ),
                  );
                }
                return out;
              },
            ),
            ModelAction<_CancelState>.deterministic(
              name: 'Release:${n + 1}:$e:${k + 1}',
              guard: (s) {
                final lIdx = leaseIdx(n, e, k);
                if (s.ls[lIdx] != _CanLs.held || e != s.ep[n]) return false;
                for (var j = k + 1; j < maxLeases; j++) {
                  final sj = s.ls[leaseIdx(n, e, j)];
                  if (sj == _CanLs.held || sj == _CanLs.flight) return false;
                }
                final childReg = regionIsChild(k);
                var phaseOk = s.ph[n] == _CanPh.rollback;
                if (!phaseOk &&
                    s.ph[n] == _CanPh.setup &&
                    childReg &&
                    s.cst[n] == _CanReg.failing) {
                  phaseOk = true;
                }
                if (!phaseOk && s.ph[n] == _CanPh.deact) {
                  phaseOk = true;
                  for (final ed in readsEdges) {
                    if (ed.p == n && s.ph[ed.m] == _CanPh.deact) {
                      phaseOk = false;
                      break;
                    }
                  }
                }
                return phaseOk && canInverse(s, n, childReg);
              },
              step: (s) {
                final lIdx = leaseIdx(n, e, k);
                final childReg = regionIsChild(k);
                return _CancelState(
                  ph: s.ph,
                  ep: s.ep,
                  rsig: s.rsig,
                  csig: s.csig,
                  cst: s.cst,
                  rcause: s.rcause,
                  supp: s.supp,
                  awaitTx: s.awaitTx,
                  wcnt: s.wcnt,
                  epTx: s.epTx,
                  rfail: s.rfail,
                  ls: _repAt(s.ls, lIdx, _CanLs.released),
                  lk: s.lk,
                  rel: _repAt(s.rel, lIdx, s.rel[lIdx] + 1),
                  tkind: s.tkind,
                  ttgt: s.ttgt,
                  tstat: s.tstat,
                  runningMask: s.runningMask,
                  nextTx: s.nextTx,
                  initReqMask: s.initReqMask,
                  reqdMask: s.reqdMask,
                  heldMask: s.heldMask,
                  waitingMask: s.waitingMask,
                  commitAfterCancel: s.commitAfterCancel,
                  setupAfterCancel: s.setupAfterCancel,
                  stepAfterCancel: s.stepAfterCancel,
                  inverseBeforeSignal:
                      s.inverseBeforeSignal || !sigDone(s, n, childReg),
                  landedLateMask: s.landedLateMask,
                );
              },
            ),
          ],
    ],
    fairness: (fairSpec || heldFairSpec)
        ? [
            FairnessConstraint.weakFairMatching(
              'Runtime',
              (a) => !a.startsWith('Host:'),
            ),
            if (heldFairSpec)
              for (final hMask in heldTargets0Based)
                FairnessConstraint.weakFair('Host:CloseHold:$hMask'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: livenessName == 'DisposalCompletes'
        ? [
            for (var d = 0; d < maxTx; d++)
              TemporalProperty.leadsTo(
                'DisposalCompletes',
                prop<_CancelState>(
                  (s) =>
                      s.tkind[d] == _TxKind.dispose &&
                      s.tstat[d] == _TxStat.queued,
                  label: 'dispose_${d + 1}_queued',
                ),
                prop<_CancelState>(
                  (s) => s.tstat[d] == _TxStat.done,
                  label: 'dispose_${d + 1}_done',
                ),
              ),
          ]
        : (livenessName == 'HeldDisposalCompletes'
              ? [
                  TemporalProperty.leadsTo(
                    'HeldDisposalCompletes',
                    prop<_CancelState>(
                      (s) => s.waitingMask != 0,
                      label: 'waiting_nonempty',
                    ),
                    prop<_CancelState>(
                      (s) => s.waitingMask == 0,
                      label: 'waiting_empty',
                    ),
                  ),
                  for (var d = 0; d < maxTx; d++)
                    TemporalProperty.leadsTo(
                      'HeldDisposalCompletes',
                      prop<_CancelState>(
                        (s) =>
                            s.tkind[d] == _TxKind.dispose &&
                            s.tstat[d] == _TxStat.queued,
                        label: 'dispose_${d + 1}_queued',
                      ),
                      prop<_CancelState>(
                        (s) => s.tstat[d] == _TxStat.done,
                        label: 'dispose_${d + 1}_done',
                      ),
                    ),
                ]
              : const []),
    witnesses: witnesses,
    isTerminalState: (s) => s.quiescent,
    checkDeadlock: true,
  );
}

// ---------------------------------------------------------------------------
// Scenario builders (35 scenarios)
// ---------------------------------------------------------------------------

TemporalModel<_CancelState> _canConformingSingle() => _buildCancellation(
  name: 'CancelConformingSingle',
  numNodes: 1,
  childScopeMasks1Based: const [],
  readPairs1Based: const [],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 2,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'none',
);

TemporalModel<_CancelState> _canConformingSingleComposite() =>
    _buildCancellation(
      name: 'CancelConformingSingleComposite',
      numNodes: 1,
      childScopeMasks1Based: const [],
      readPairs1Based: const [],
      maxEp: 2,
      maxLeases: 2,
      maxTx: 2,
      heldTargetMasks1Based: const [],
      canFail: true,
      composite: true,
      catchFailure: true,
      fault: 'none',
    );

TemporalModel<_CancelState> _canConformingSinglePropagate() =>
    _buildCancellation(
      name: 'CancelConformingSinglePropagate',
      numNodes: 1,
      childScopeMasks1Based: const [],
      readPairs1Based: const [],
      maxEp: 2,
      maxLeases: 2,
      maxTx: 2,
      heldTargetMasks1Based: const [],
      canFail: true,
      composite: true,
      catchFailure: false,
      fault: 'none',
    );

TemporalModel<_CancelState> _canConformingIndependent() => _buildCancellation(
  name: 'CancelConformingIndependent',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'none',
);

TemporalModel<_CancelState> _canConformingChain() => _buildCancellation(
  name: 'CancelConformingChain',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [
    [2, 1],
  ],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'none',
);

TemporalModel<_CancelState> _canConformingChainComposite() =>
    _buildCancellation(
      name: 'CancelConformingChainComposite',
      numNodes: 2,
      childScopeMasks1Based: const [1 << 2],
      readPairs1Based: const [
        [2, 1],
      ],
      maxEp: 2,
      maxLeases: 2,
      maxTx: 3,
      heldTargetMasks1Based: const [],
      canFail: true,
      composite: true,
      catchFailure: true,
      fault: 'none',
    );

TemporalModel<_CancelState> _canConformingChainPropagate() =>
    _buildCancellation(
      name: 'CancelConformingChainPropagate',
      numNodes: 2,
      childScopeMasks1Based: const [1 << 2],
      readPairs1Based: const [
        [2, 1],
      ],
      maxEp: 2,
      maxLeases: 2,
      maxTx: 3,
      heldTargetMasks1Based: const [],
      canFail: true,
      composite: true,
      catchFailure: false,
      fault: 'none',
    );

TemporalModel<_CancelState> _canConformingChain3() => _buildCancellation(
  name: 'CancelConformingChain3',
  numNodes: 3,
  childScopeMasks1Based: const [(1 << 2) | (1 << 3)],
  readPairs1Based: const [
    [2, 1],
    [3, 2],
  ],
  maxEp: 2,
  maxLeases: 1,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: false,
  composite: false,
  catchFailure: false,
  fault: 'none',
);

TemporalModel<_CancelState> _canConformingWide() => _buildCancellation(
  name: 'CancelConformingWide',
  numNodes: 3,
  childScopeMasks1Based: const [(1 << 2) | (1 << 3)],
  readPairs1Based: const [
    [2, 1],
    [3, 2],
  ],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'none',
);

TemporalModel<_CancelState> _canConformingWideComposite() => _buildCancellation(
  name: 'CancelConformingWideComposite',
  numNodes: 3,
  childScopeMasks1Based: const [(1 << 2) | (1 << 3)],
  readPairs1Based: const [
    [2, 1],
    [3, 2],
  ],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: false,
  composite: true,
  catchFailure: true,
  fault: 'none',
);

TemporalModel<_CancelState> _canHeldConforming() => _buildCancellation(
  name: 'CancelHeldConforming',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [
    [2, 1],
  ],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [1 << 1],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'none',
);

TemporalModel<_CancelState> _canProgress() => _buildCancellation(
  name: 'CancelProgress',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [
    [2, 1],
  ],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 3,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: true,
  catchFailure: true,
  fault: 'none',
  fairSpec: true,
  onlyInvariants: const {'TypeOK'},
  livenessName: 'DisposalCompletes',
);

TemporalModel<_CancelState> _canProgressChain3() => _buildCancellation(
  name: 'CancelProgressChain3',
  numNodes: 3,
  childScopeMasks1Based: const [(1 << 2) | (1 << 3)],
  readPairs1Based: const [
    [2, 1],
    [3, 2],
  ],
  maxEp: 2,
  maxLeases: 1,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: false,
  composite: false,
  catchFailure: false,
  fault: 'none',
  fairSpec: true,
  onlyInvariants: const {'TypeOK'},
  livenessName: 'DisposalCompletes',
);

TemporalModel<_CancelState> _canHeldProgress() => _buildCancellation(
  name: 'CancelHeldProgress',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [
    [2, 1],
  ],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [1 << 1],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'none',
  heldFairSpec: true,
  onlyInvariants: const {'TypeOK'},
  livenessName: 'HeldDisposalCompletes',
);

TemporalModel<_CancelState> _canChainCompositeWitness(
  String name,
  ModelWitness<_CancelState> w,
) => _buildCancellation(
  name: name,
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [
    [2, 1],
  ],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 3,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: true,
  catchFailure: true,
  fault: 'none',
  onlyInvariants: const {'TypeOK'},
  witnesses: [w],
);

TemporalModel<_CancelState> _canWitnessCommit() => _canChainCompositeWitness(
  'CancelWitnessCommit',
  ModelWitness<_CancelState>(
    name: 'WitnessCommit',
    predicate: (s) => s.ph.any((p) => p == _CanPh.active),
  ),
);

TemporalModel<_CancelState> _canWitnessCancelledRollback() =>
    _canChainCompositeWitness(
      'CancelWitnessCancelledRollback',
      ModelWitness<_CancelState>(
        name: 'WitnessCancelledRollback',
        predicate: (s) {
          for (var n = 0; n < 2; n++) {
            if (s.rcause[n] == _CanCause.dispose && s.ph[n] == _CanPh.dormant) {
              for (var k = 0; k < 2; k++) {
                final lIdx = (n * 3 + s.ep[n]) * 2 + k;
                if (s.ls[lIdx] == _CanLs.released) return true;
              }
            }
          }
          return false;
        },
      ),
    );

TemporalModel<_CancelState> _canWitnessLateLease() => _canChainCompositeWitness(
  'CancelWitnessLateLease',
  ModelWitness<_CancelState>(
    name: 'WitnessLateLeaseReleased',
    predicate: (s) {
      for (var lIdx = 0; lIdx < s.rel.length; lIdx++) {
        if ((s.landedLateMask & (1 << lIdx)) != 0 && s.rel[lIdx] != 0) {
          return true;
        }
      }
      return false;
    },
  ),
);

TemporalModel<_CancelState> _canWitnessAwaitingWithdrawal() =>
    _canChainCompositeWitness(
      'CancelWitnessAwaitingWithdrawal',
      ModelWitness<_CancelState>(
        name: 'WitnessAwaitingWithdrawal',
        predicate: (s) => s.ph.any((p) => p == _CanPh.awaitW),
      ),
    );

TemporalModel<_CancelState> _canWitnessWithdrawalDormant() =>
    _canChainCompositeWitness(
      'CancelWitnessWithdrawalDormant',
      ModelWitness<_CancelState>(
        name: 'WitnessWithdrawalThenDormant',
        predicate: (s) {
          for (var n = 0; n < 2; n++) {
            if (s.ph[n] == _CanPh.dormant &&
                s.rcause[n] == _CanCause.withdraw &&
                s.ep[n] > 0 &&
                s.awaitTx[n] > 0 &&
                s.tstat[s.awaitTx[n] - 1] == _TxStat.done) {
              return true;
            }
          }
          return false;
        },
      ),
    );

TemporalModel<_CancelState> _canWitnessCaughtCommit() =>
    _canChainCompositeWitness(
      'CancelWitnessCaughtCommit',
      ModelWitness<_CancelState>(
        name: 'WitnessCaughtCommit',
        predicate: (s) {
          for (var n = 0; n < 2; n++) {
            if (s.ph[n] == _CanPh.active && s.cst[n] == _CanReg.caught) {
              return true;
            }
          }
          return false;
        },
      ),
    );

TemporalModel<_CancelState> _canWitnessSkippedSetup() => _buildCancellation(
  name: 'CancelWitnessSkippedSetup',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'none',
  onlyInvariants: const {'TypeOK'},
  witnesses: [
    ModelWitness<_CancelState>(
      name: 'WitnessSkippedSetup',
      predicate: (s) {
        for (var id = 0; id < 4; id++) {
          if (s.tkind[id] == _TxKind.init && s.tstat[id] == _TxStat.done) {
            final tgt = s.ttgt[id];
            for (var n = 0; n < 2; n++) {
              if ((tgt & (1 << n)) != 0 && s.ph[n] == _CanPh.unreg) {
                return true;
              }
            }
          }
        }
        return false;
      },
    ),
  ],
);

TemporalModel<_CancelState> _canWitnessSetupAfterDisposal() =>
    _buildCancellation(
      name: 'CancelWitnessSetupAfterDisposal',
      numNodes: 2,
      childScopeMasks1Based: const [1 << 2],
      readPairs1Based: const [],
      maxEp: 2,
      maxLeases: 2,
      maxTx: 4,
      heldTargetMasks1Based: const [],
      canFail: true,
      composite: false,
      catchFailure: false,
      fault: 'none',
      onlyInvariants: const {'TypeOK'},
      witnesses: [
        ModelWitness<_CancelState>(
          name: 'WitnessSetupAfterDisposal',
          predicate: (s) {
            for (var n = 0; n < 2; n++) {
              if (s.ph[n] == _CanPh.setup) {
                for (var d = 0; d < 4; d++) {
                  if (s.tkind[d] == _TxKind.dispose && (d + 1) < s.epTx[n]) {
                    return true;
                  }
                }
              }
            }
            return false;
          },
        ),
      ],
    );

TemporalModel<_CancelState> _canWitnessTransitiveCancel() => _buildCancellation(
  name: 'CancelWitnessTransitiveCancel',
  numNodes: 3,
  childScopeMasks1Based: const [(1 << 2) | (1 << 3)],
  readPairs1Based: const [
    [2, 1],
    [3, 2],
  ],
  maxEp: 2,
  maxLeases: 1,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: false,
  composite: false,
  catchFailure: false,
  fault: 'none',
  onlyInvariants: const {'TypeOK'},
  witnesses: [
    ModelWitness<_CancelState>(
      name: 'WitnessTransitiveCancel',
      predicate: (s) {
        // Chain 3->2->1: direct and up from target mask
        int directOf(int mask) {
          var r = 0;
          if ((mask & 1) != 0) r |= 2;
          if ((mask & 2) != 0) r |= 4;
          return r;
        }

        int upOf(int mask) {
          var r = mask;
          r |= directOf(r);
          r |= directOf(r);
          return r;
        }

        for (var n = 0; n < 3; n++) {
          final lIdx = (n * 3 + s.ep[n]) * 1 + 0;
          if (s.rcause[n] == _CanCause.withdraw &&
              s.ep[n] > 0 &&
              s.ls[lIdx] != _CanLs.none) {
            for (var d = 0; d < 4; d++) {
              if (s.wcnt[n * 4 + d] > 0) {
                final t = s.ttgt[d];
                final trans = upOf(t) & ~(t | directOf(t));
                if ((trans & (1 << n)) != 0) return true;
              }
            }
          }
        }
        return false;
      },
    ),
  ],
);

TemporalModel<_CancelState> _canNegSingle(
  String name,
  String fault,
  String inv, {
  bool composite = false,
  bool catchFailure = false,
}) => _buildCancellation(
  name: name,
  numNodes: 1,
  childScopeMasks1Based: const [],
  readPairs1Based: const [],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 2,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: composite,
  catchFailure: catchFailure,
  fault: fault,
  onlyInvariants: {'TypeOK', inv},
);

TemporalModel<_CancelState> _canNegNoSignal() =>
    _canNegSingle('CancelNegNoSignal', 'NoSignal', 'CancelPrompt');

TemporalModel<_CancelState> _canNegCommitAfterCancel() => _canNegSingle(
  'CancelNegCommitAfterCancel',
  'CommitAfterCancel',
  'NoCommitAfterCancel',
);

TemporalModel<_CancelState> _canNegSkipCheckpoint() => _canNegSingle(
  'CancelNegSkipCheckpoint',
  'SkipCheckpoint',
  'NoStepAfterCancel',
);

TemporalModel<_CancelState> _canNegRootRollbackFirst() => _canNegSingle(
  'CancelNegRootRollbackFirst',
  'RootRollbackFirst',
  'SignalBeforeInverse',
);

TemporalModel<_CancelState> _canNegAbandonUncoop() =>
    _canNegSingle('CancelNegAbandonUncoop', 'AbandonUncoop', 'LeaseAccounted');

TemporalModel<_CancelState> _canNegChildRollbackFirst() => _canNegSingle(
  'CancelNegChildRollbackFirst',
  'ChildRollbackFirst',
  'SignalBeforeInverse',
  composite: true,
  catchFailure: true,
);

TemporalModel<_CancelState> _canNegCaughtLeaksParent() => _canNegSingle(
  'CancelNegCaughtLeaksParent',
  'CaughtLeaksParent',
  'CaughtFailureIsolated',
  composite: true,
  catchFailure: true,
);

TemporalModel<_CancelState> _canNegSetupAfterCancel() => _buildCancellation(
  name: 'CancelNegSetupAfterCancel',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'SetupAfterCancel',
  onlyInvariants: const {'TypeOK', 'NoSetupAfterCancel'},
);

TemporalModel<_CancelState> _canNegOverlapSetup() => _buildCancellation(
  name: 'CancelNegOverlapSetup',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'OverlapSetup',
  onlyInvariants: const {'TypeOK', 'CleanupBeforeNextSetup'},
);

TemporalModel<_CancelState> _canNegOnlyOwnEpisode() => _buildCancellation(
  name: 'CancelNegOnlyOwnEpisode',
  numNodes: 3,
  childScopeMasks1Based: const [(1 << 2) | (1 << 3)],
  readPairs1Based: const [
    [2, 1],
    [3, 2],
  ],
  maxEp: 2,
  maxLeases: 1,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: false,
  composite: false,
  catchFailure: false,
  fault: 'OnlyOwnEpisode',
  onlyInvariants: const {'TypeOK', 'CancelPropagatesToDependents'},
);

TemporalModel<_CancelState> _canNegKeepEligible() => _buildCancellation(
  name: 'CancelNegKeepEligible',
  numNodes: 3,
  childScopeMasks1Based: const [(1 << 2) | (1 << 3)],
  readPairs1Based: const [
    [2, 1],
    [3, 2],
  ],
  maxEp: 2,
  maxLeases: 1,
  maxTx: 4,
  heldTargetMasks1Based: const [],
  canFail: false,
  composite: false,
  catchFailure: false,
  fault: 'KeepEligible',
  onlyInvariants: const {'TypeOK', 'NoCancelLivelock'},
);

TemporalModel<_CancelState> _canNegSetupWhileHeld() => _buildCancellation(
  name: 'CancelNegSetupWhileHeld',
  numNodes: 2,
  childScopeMasks1Based: const [1 << 2],
  readPairs1Based: const [],
  maxEp: 2,
  maxLeases: 2,
  maxTx: 3,
  heldTargetMasks1Based: const [1 << 2],
  canFail: true,
  composite: false,
  catchFailure: false,
  fault: 'SetupWhileHeld',
  onlyInvariants: const {'TypeOK', 'NoSetupAfterCancel'},
);

void main() {
  test('Cancellation.tla — 35/35 scenarios via verifySuiteParallel', () async {
    final scenarios = <ModelScenario<_CancelState>>[
      ModelScenario.pass(
        name: 'CancelConformingSingle',
        buildModel: _canConformingSingle,
      ),
      ModelScenario.pass(
        name: 'CancelConformingSingleComposite',
        buildModel: _canConformingSingleComposite,
      ),
      ModelScenario.pass(
        name: 'CancelConformingSinglePropagate',
        buildModel: _canConformingSinglePropagate,
      ),
      ModelScenario.pass(
        name: 'CancelConformingIndependent',
        buildModel: _canConformingIndependent,
      ),
      ModelScenario.pass(
        name: 'CancelConformingChain',
        buildModel: _canConformingChain,
      ),
      ModelScenario.pass(
        name: 'CancelConformingChainComposite',
        buildModel: _canConformingChainComposite,
      ),
      ModelScenario.pass(
        name: 'CancelConformingChainPropagate',
        buildModel: _canConformingChainPropagate,
      ),
      ModelScenario.pass(
        name: 'CancelConformingChain3',
        buildModel: _canConformingChain3,
      ),
      ModelScenario.pass(
        name: 'CancelConformingWide',
        buildModel: _canConformingWide,
      ),
      ModelScenario.pass(
        name: 'CancelConformingWideComposite',
        buildModel: _canConformingWideComposite,
      ),
      ModelScenario.pass(
        name: 'CancelHeldConforming',
        buildModel: _canHeldConforming,
      ),
      ModelScenario.pass(name: 'CancelProgress', buildModel: _canProgress),
      ModelScenario.pass(
        name: 'CancelProgressChain3',
        buildModel: _canProgressChain3,
      ),
      ModelScenario.pass(
        name: 'CancelHeldProgress',
        buildModel: _canHeldProgress,
      ),
      ModelScenario.witness(
        name: 'CancelWitnessCommit',
        buildModel: _canWitnessCommit,
        witnessName: 'WitnessCommit',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessCancelledRollback',
        buildModel: _canWitnessCancelledRollback,
        witnessName: 'WitnessCancelledRollback',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessLateLease',
        buildModel: _canWitnessLateLease,
        witnessName: 'WitnessLateLeaseReleased',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessAwaitingWithdrawal',
        buildModel: _canWitnessAwaitingWithdrawal,
        witnessName: 'WitnessAwaitingWithdrawal',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessWithdrawalDormant',
        buildModel: _canWitnessWithdrawalDormant,
        witnessName: 'WitnessWithdrawalThenDormant',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessCaughtCommit',
        buildModel: _canWitnessCaughtCommit,
        witnessName: 'WitnessCaughtCommit',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessSkippedSetup',
        buildModel: _canWitnessSkippedSetup,
        witnessName: 'WitnessSkippedSetup',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessSetupAfterDisposal',
        buildModel: _canWitnessSetupAfterDisposal,
        witnessName: 'WitnessSetupAfterDisposal',
      ),
      ModelScenario.witness(
        name: 'CancelWitnessTransitiveCancel',
        buildModel: _canWitnessTransitiveCancel,
        witnessName: 'WitnessTransitiveCancel',
      ),
      ModelScenario.negative(
        name: 'CancelNegNoSignal',
        buildModel: _canNegNoSignal,
        expectation: ModelExpectation.violatesInvariant('CancelPrompt'),
      ),
      ModelScenario.negative(
        name: 'CancelNegCommitAfterCancel',
        buildModel: _canNegCommitAfterCancel,
        expectation: ModelExpectation.violatesInvariant('NoCommitAfterCancel'),
      ),
      ModelScenario.negative(
        name: 'CancelNegSkipCheckpoint',
        buildModel: _canNegSkipCheckpoint,
        expectation: ModelExpectation.violatesInvariant('NoStepAfterCancel'),
      ),
      ModelScenario.negative(
        name: 'CancelNegRootRollbackFirst',
        buildModel: _canNegRootRollbackFirst,
        expectation: ModelExpectation.violatesInvariant('SignalBeforeInverse'),
      ),
      ModelScenario.negative(
        name: 'CancelNegAbandonUncoop',
        buildModel: _canNegAbandonUncoop,
        expectation: ModelExpectation.violatesInvariant('LeaseAccounted'),
      ),
      ModelScenario.negative(
        name: 'CancelNegChildRollbackFirst',
        buildModel: _canNegChildRollbackFirst,
        expectation: ModelExpectation.violatesInvariant('SignalBeforeInverse'),
      ),
      ModelScenario.negative(
        name: 'CancelNegCaughtLeaksParent',
        buildModel: _canNegCaughtLeaksParent,
        expectation: ModelExpectation.violatesInvariant(
          'CaughtFailureIsolated',
        ),
      ),
      ModelScenario.negative(
        name: 'CancelNegSetupAfterCancel',
        buildModel: _canNegSetupAfterCancel,
        expectation: ModelExpectation.violatesInvariant('NoSetupAfterCancel'),
      ),
      ModelScenario.negative(
        name: 'CancelNegOverlapSetup',
        buildModel: _canNegOverlapSetup,
        expectation: ModelExpectation.violatesInvariant(
          'CleanupBeforeNextSetup',
        ),
      ),
      ModelScenario.negative(
        name: 'CancelNegOnlyOwnEpisode',
        buildModel: _canNegOnlyOwnEpisode,
        expectation: ModelExpectation.violatesInvariant(
          'CancelPropagatesToDependents',
        ),
      ),
      ModelScenario.negative(
        name: 'CancelNegKeepEligible',
        buildModel: _canNegKeepEligible,
        expectation: ModelExpectation.violatesInvariant('NoCancelLivelock'),
      ),
      ModelScenario.negative(
        name: 'CancelNegSetupWhileHeld',
        buildModel: _canNegSetupWhileHeld,
        expectation: ModelExpectation.violatesInvariant('NoSetupAfterCancel'),
      ),
    ];

    final sw = Stopwatch()..start();
    const checker = ModelChecker(maxStates: 1000000, maxDepth: 200);
    final report = await checker.verifySuiteParallel(
      'Cancellation',
      scenarios,
      workers: 4,
    );
    sw.stop();

    print(report.formatSummary());
    report.assertAllMatched();
    print(
      '[Cancellation.tla] 35/35 matched in ${sw.elapsedMilliseconds}ms '
      '(states=${report.totalStatesExplored}, '
      'transitions=${report.totalTransitionsExplored})',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
