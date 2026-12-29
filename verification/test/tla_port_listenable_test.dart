// Port of Listenable.tla (12/12 scenarios) from verification/tla/listenable/
// into pure-Dart temporal_prop ModelScenario suite with verifySuiteParallel.
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// Node indices 0..4: S1=0, S2=1 (sources); L=2, R=3, Z=4 (derived 0..2).
const int _nS1 = 0;
const int _nS2 = 1;
const int _nL = 2;
const int _nR = 3;

// Derived indices 0..2: L=0, R=1, Z=2.
const int _dL = 0;
const int _dR = 1;
const int _dZ = 2;

enum _LFlushPhase { idle, phase1, phase2 }

final class _ListenableState {
  final List<int> srcVal; // len 2
  final List<int> stagedVal; // len 2
  final int hasStaged; // 2-bit mask
  final List<int> srcVer; // len 2
  final int disposed; // 2-bit mask
  final int extListeners; // 3-bit mask (L, R, Z)
  final List<int> parentSubs; // len 3, 5-bit node masks
  final int hasValue; // 3-bit mask
  final List<int> cachedVal; // len 3
  final List<int> derVer; // len 3
  final List<int> lastParentVer; // len 15 (d * 5 + nodeIdx)
  final int pendingNotify; // 3-bit mask
  final int batchDepth;
  final _LFlushPhase flushPhase;
  final int pendingSources; // 2-bit mask
  final int phase1ToNotify; // 2-bit mask
  final int nextWaveSources; // 2-bit mask
  final int dirtyDerived; // 3-bit mask
  final List<int> evalCountInWave; // len 3
  final List<int> notifyCountInWave; // len 3
  final int writes;
  final bool glitched;
  final bool readStale;
  final bool aborted;
  final bool sawMidFlushPull;
  final bool sawNextWave;
  final bool sawDetachedMultiHop;
  final bool sawNestedFlushBatch;
  final bool pulledDuringNestedBatch;
  final int _k0;
  final int _k1;
  final int _k2;

  _ListenableState({
    required this.srcVal,
    required this.stagedVal,
    required this.hasStaged,
    required this.srcVer,
    required this.disposed,
    required this.extListeners,
    required this.parentSubs,
    required this.hasValue,
    required this.cachedVal,
    required this.derVer,
    required this.lastParentVer,
    required this.pendingNotify,
    required this.batchDepth,
    required this.flushPhase,
    required this.pendingSources,
    required this.phase1ToNotify,
    required this.nextWaveSources,
    required this.dirtyDerived,
    required this.evalCountInWave,
    required this.notifyCountInWave,
    required this.writes,
    required this.glitched,
    required this.readStale,
    required this.aborted,
    required this.sawMidFlushPull,
    required this.sawNextWave,
    required this.sawDetachedMultiHop,
    this.sawNestedFlushBatch = false,
    this.pulledDuringNestedBatch = false,
  }) : _k0 =
           srcVal[0] |
           (srcVal[1] << 2) |
           (stagedVal[0] << 4) |
           (stagedVal[1] << 6) |
           (hasStaged << 8) |
           (srcVer[0] << 10) |
           (srcVer[1] << 13) |
           (disposed << 16) |
           (extListeners << 18) |
           (parentSubs[0] << 21) |
           (parentSubs[1] << 26) |
           (parentSubs[2] << 31) |
           (hasValue << 36) |
           ((cachedVal[0] + 1) << 39) |
           ((cachedVal[1] + 1) << 44) |
           ((cachedVal[2] + 1) << 49),
       _k1 =
           derVer[0] |
           (derVer[1] << 5) |
           (derVer[2] << 10) |
           ((lastParentVer[0] + 1) << 15) |
           ((lastParentVer[5] + 1) << 20) |
           ((lastParentVer[6] + 1) << 25) |
           ((lastParentVer[12] + 1) << 30) |
           ((lastParentVer[13] + 1) << 35) |
           (pendingNotify << 40) |
           (batchDepth << 43) |
           (flushPhase.index << 45) |
           (pendingSources << 47) |
           (phase1ToNotify << 49),
       _k2 =
           nextWaveSources |
           (dirtyDerived << 2) |
           (evalCountInWave[0] << 5) |
           (evalCountInWave[1] << 9) |
           (evalCountInWave[2] << 13) |
           (notifyCountInWave[0] << 17) |
           (notifyCountInWave[1] << 21) |
           (notifyCountInWave[2] << 25) |
           (writes << 29) |
           ((glitched ? 1 : 0) << 32) |
           ((readStale ? 1 : 0) << 33) |
           ((aborted ? 1 : 0) << 34) |
           ((sawMidFlushPull ? 1 : 0) << 35) |
           ((sawNextWave ? 1 : 0) << 36) |
           ((sawDetachedMultiHop ? 1 : 0) << 37) |
           ((sawNestedFlushBatch ? 1 : 0) << 38) |
           ((pulledDuringNestedBatch ? 1 : 0) << 39);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ListenableState &&
          _k0 == other._k0 &&
          _k1 == other._k1 &&
          _k2 == other._k2;

  @override
  int get hashCode => Object.hash(_k0, _k1, _k2);

  @override
  String toString() =>
      'Listenable(src=$srcVal, staged=$stagedVal, phase=${flushPhase.name}, '
      'writes=$writes)';
}

int _lRankDerived(int d) => d == _dZ ? 2 : 1;

int _lParentsMask(int d) => switch (d) {
  _dL => 1 << _nS1,
  _dR => (1 << _nS1) | (1 << _nS2),
  _ => (1 << _nL) | (1 << _nR),
};

int _lChildrenDerivedFromSource(int s) =>
    s == _nS1 ? ((1 << _dL) | (1 << _dR)) : (1 << _dR);

int _lChildrenDerivedFromDerived(int d) => d == _dZ ? 0 : (1 << _dZ);

int _lClosureMask(int d) =>
    d == _dZ ? ((1 << _dL) | (1 << _dR) | (1 << _dZ)) : (1 << d);

bool _lAttachedWith(int d, int extMask) {
  if (d == _dZ) return (extMask & (1 << _dZ)) != 0;
  return ((extMask & (1 << d)) != 0) || ((extMask & (1 << _dZ)) != 0);
}

int _lRefValDerived(int d, int s1, int s2) => switch (d) {
  _dL => s1 + 1,
  _dR => s1 + s2,
  _ => (s1 + 1) + (s1 + s2),
};

int _lNodeVer(int nodeIdx, List<int> srcVer, List<int> derVer) =>
    nodeIdx < 2 ? srcVer[nodeIdx] : derVer[nodeIdx - 2];

({int hv, List<int> cv, List<int> dv, List<int> lpv, List<int> ec}) _evalNodes({
  required int targetMask,
  required bool stampVersions,
  required int curS1,
  required int curS2,
  required List<int> srcVer,
  required int hvInit,
  required List<int> cvInit,
  required List<int> dvInit,
  required List<int> lpvInit,
  required List<int> ecInit,
}) {
  var hv = hvInit;
  final cv = List<int>.of(cvInit);
  final dv = List<int>.of(dvInit);
  final lpv = List<int>.of(lpvInit);
  final ec = List<int>.of(ecInit);

  for (var d = 0; d < 3; d++) {
    if ((targetMask & (1 << d)) == 0) continue;
    final pMask = _lParentsMask(d);
    var need = (hv & (1 << d)) == 0;
    if (!need) {
      for (var p = 0; p < 5; p++) {
        if ((pMask & (1 << p)) != 0) {
          if (lpv[d * 5 + p] != _lNodeVer(p, srcVer, dv)) {
            need = true;
            break;
          }
        }
      }
    }
    if (!need) continue;

    final int val;
    if (d == _dL) {
      val = curS1 + 1;
    } else if (d == _dR) {
      val = curS1 + curS2;
    } else {
      final lVal = (hv & (1 << _dL)) != 0 ? cv[_dL] : (curS1 + 1);
      final rVal = (hv & (1 << _dR)) != 0 ? cv[_dR] : (curS1 + curS2);
      val = lVal + rVal;
    }
    final changed = (hv & (1 << d)) == 0 || val != cv[d];
    hv |= 1 << d;
    if (changed) {
      cv[d] = val;
      dv[d] = dv[d] + 1;
    }
    final base = d * 5;
    for (var p = 0; p < 5; p++) {
      lpv[base + p] = (stampVersions && (pMask & (1 << p)) != 0)
          ? _lNodeVer(p, srcVer, dv)
          : -1;
    }
    ec[d] = ec[d] + 1;
  }

  return (hv: hv, cv: cv, dv: dv, lpv: lpv, ec: ec);
}

List<T> _repAt<T>(List<T> list, int idx, T val) =>
    List<T>.of(list)..[idx] = val;

TemporalModel<_ListenableState> _buildListenable({
  required String name,
  required int maxVal,
  required int maxWrites,
  required int maxBatchDepth,
  required bool allowAbort,
  required String fault,
  bool allowNestedFlushBatch = false,
  bool fair = false,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
  List<ModelWitness<_ListenableState>> witnesses = const [],
}) {
  final maxDerivedVal = 4 * maxVal + 1;

  bool attached(_ListenableState s, int d) => _lAttachedWith(d, s.extListeners);

  final allInvariants = <AlwaysProperty<_ListenableState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_ListenableState>((s) {
        if (s.batchDepth < 0 || s.batchDepth > maxBatchDepth) return false;
        if (s.writes < 0 || s.writes > maxWrites) return false;
        for (var i = 0; i < 2; i++) {
          if (s.srcVal[i] < 0 || s.srcVal[i] > maxVal) return false;
          if (s.stagedVal[i] < 0 || s.stagedVal[i] > maxVal) return false;
          if (s.srcVer[i] < 0 || s.srcVer[i] > maxWrites) return false;
        }
        for (var d = 0; d < 3; d++) {
          if (s.cachedVal[d] < -1 || s.cachedVal[d] > maxDerivedVal) {
            return false;
          }
          if (s.derVer[d] < 0 || s.derVer[d] > maxWrites * 4) return false;
          if (s.evalCountInWave[d] < 0 ||
              s.evalCountInWave[d] > maxWrites * 2) {
            return false;
          }
          if (s.notifyCountInWave[d] < 0 ||
              s.notifyCountInWave[d] > maxWrites * 2) {
            return false;
          }
        }
        return true;
      }, label: 'TypeOK'),
    ),
    TemporalProperty.always(
      'NoGlitch',
      prop<_ListenableState>((s) => !s.glitched, label: '~glitched'),
    ),
    TemporalProperty.always(
      'AtMostOncePerWave',
      prop<_ListenableState>((s) {
        for (var d = 0; d < 3; d++) {
          if (s.evalCountInWave[d] > 1 || s.notifyCountInWave[d] > 1) {
            return false;
          }
        }
        return true;
      }, label: 'evalCount <= 1 /\\ notifyCount <= 1'),
    ),
    TemporalProperty.always(
      'NoDetachedSubscriptions',
      prop<_ListenableState>((s) {
        for (var d = 0; d < 3; d++) {
          if (!attached(s, d) && s.parentSubs[d] != 0) return false;
        }
        return true;
      }, label: '~Attached(d) => parentSubs[d] = {}'),
    ),
    TemporalProperty.always(
      'AttachedExactSubscriptions',
      prop<_ListenableState>((s) {
        for (var d = 0; d < 3; d++) {
          if (attached(s, d) && s.parentSubs[d] != _lParentsMask(d)) {
            return false;
          }
        }
        return true;
      }, label: 'Attached(d) => parentSubs[d] = Parents(d)'),
    ),
    TemporalProperty.always(
      'AttachedConsistentAtQuiescence',
      prop<_ListenableState>((s) {
        if (s.flushPhase != _LFlushPhase.idle ||
            s.batchDepth != 0 ||
            s.aborted) {
          return true;
        }
        for (var d = 0; d < 3; d++) {
          if (attached(s, d)) {
            if ((s.hasValue & (1 << d)) == 0) return false;
            if (s.cachedVal[d] !=
                _lRefValDerived(d, s.srcVal[0], s.srcVal[1])) {
              return false;
            }
          }
        }
        return true;
      }, label: 'AttachedConsistentAtQuiescence'),
    ),
    TemporalProperty.always(
      'DetachedReadFresh',
      prop<_ListenableState>((s) => !s.readStale, label: '~readStale'),
    ),
    TemporalProperty.always(
      'SchedulerCleanWhenIdle',
      prop<_ListenableState>((s) {
        if (s.flushPhase != _LFlushPhase.idle || s.batchDepth != 0) return true;
        return s.pendingSources == 0 &&
            s.phase1ToNotify == 0 &&
            s.nextWaveSources == 0 &&
            s.dirtyDerived == 0 &&
            s.pendingNotify == 0;
      }, label: 'SchedulerCleanWhenIdle'),
    ),
    if (allowNestedFlushBatch)
      TemporalProperty.always(
        'NoMidFlushPullInNestedBatch',
        prop<_ListenableState>(
          (s) => !s.pulledDuringNestedBatch,
          label: '~pulledDuringNestedBatch',
        ),
      ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_ListenableState>(
    name: name,
    initialStates: [
      _ListenableState(
        srcVal: const [0, 0],
        stagedVal: const [0, 0],
        hasStaged: 0,
        srcVer: const [0, 0],
        disposed: 0,
        extListeners: 0,
        parentSubs: const [0, 0, 0],
        hasValue: 0,
        cachedVal: const [-1, -1, -1],
        derVer: const [0, 0, 0],
        lastParentVer: List<int>.filled(15, -1),
        pendingNotify: 0,
        batchDepth: 0,
        flushPhase: _LFlushPhase.idle,
        pendingSources: 0,
        phase1ToNotify: 0,
        nextWaveSources: 0,
        dirtyDerived: 0,
        evalCountInWave: const [0, 0, 0],
        notifyCountInWave: const [0, 0, 0],
        writes: 0,
        glitched: false,
        readStale: false,
        aborted: false,
        sawMidFlushPull: false,
        sawNextWave: false,
        sawDetachedMultiHop: false,
      ),
    ],
    actions: [
      ModelAction<_ListenableState>.deterministic(
        name: 'EnterBatch',
        guard: (s) =>
            (allowNestedFlushBatch
                ? (s.flushPhase == _LFlushPhase.idle ||
                      (!s.sawNestedFlushBatch &&
                          ((s.flushPhase == _LFlushPhase.phase1 &&
                                  s.pendingSources == 0) ||
                              s.flushPhase == _LFlushPhase.phase2)))
                : s.flushPhase == _LFlushPhase.idle) &&
            s.batchDepth < maxBatchDepth,
        step: (s) => _ListenableState(
          srcVal: s.srcVal,
          stagedVal: s.stagedVal,
          hasStaged: s.hasStaged,
          srcVer: s.srcVer,
          disposed: s.disposed,
          extListeners: s.extListeners,
          parentSubs: s.parentSubs,
          hasValue: s.hasValue,
          cachedVal: s.cachedVal,
          derVer: s.derVer,
          lastParentVer: s.lastParentVer,
          pendingNotify: s.pendingNotify,
          batchDepth: s.batchDepth + 1,
          flushPhase: s.flushPhase,
          pendingSources: s.pendingSources,
          phase1ToNotify: s.phase1ToNotify,
          nextWaveSources: s.nextWaveSources,
          dirtyDerived: s.dirtyDerived,
          evalCountInWave: s.evalCountInWave,
          notifyCountInWave: s.notifyCountInWave,
          writes: s.writes,
          glitched: s.glitched,
          readStale: s.readStale,
          aborted: s.aborted,
          sawMidFlushPull: s.sawMidFlushPull,
          sawNextWave: s.sawNextWave,
          sawDetachedMultiHop: s.sawDetachedMultiHop,
          sawNestedFlushBatch:
              s.sawNestedFlushBatch || s.flushPhase != _LFlushPhase.idle,
          pulledDuringNestedBatch: s.pulledDuringNestedBatch,
        ),
      ),
      ModelAction<_ListenableState>.deterministic(
        name: 'ExitBatch',
        guard: (s) =>
            (allowNestedFlushBatch || s.flushPhase == _LFlushPhase.idle) &&
            s.batchDepth > 0,
        step: (s) {
          final nextDepth = s.batchDepth - 1;
          var nextPhase = s.flushPhase;
          if (nextDepth == 0 && s.flushPhase == _LFlushPhase.idle) {
            if (s.pendingSources != 0) {
              nextPhase = _LFlushPhase.phase1;
            } else if (s.dirtyDerived != 0) {
              nextPhase = _LFlushPhase.phase2;
            }
          }
          return _ListenableState(
            srcVal: s.srcVal,
            stagedVal: s.stagedVal,
            hasStaged: s.hasStaged,
            srcVer: s.srcVer,
            disposed: s.disposed,
            extListeners: s.extListeners,
            parentSubs: s.parentSubs,
            hasValue: s.hasValue,
            cachedVal: s.cachedVal,
            derVer: s.derVer,
            lastParentVer: s.lastParentVer,
            pendingNotify: s.pendingNotify,
            batchDepth: nextDepth,
            flushPhase: nextPhase,
            pendingSources: s.pendingSources,
            phase1ToNotify: s.phase1ToNotify,
            nextWaveSources: s.nextWaveSources,
            dirtyDerived: s.dirtyDerived,
            evalCountInWave: s.evalCountInWave,
            notifyCountInWave: s.notifyCountInWave,
            writes: s.writes,
            glitched: s.glitched,
            readStale: s.readStale,
            aborted: s.aborted,
            sawMidFlushPull: s.sawMidFlushPull,
            sawNextWave: s.sawNextWave,
            sawDetachedMultiHop: s.sawDetachedMultiHop,
            sawNestedFlushBatch: s.sawNestedFlushBatch,
            pulledDuringNestedBatch: s.pulledDuringNestedBatch,
          );
        },
      ),
      for (var src = 0; src < 2; src++)
        ModelAction.nondet<_ListenableState, int>(
          name: 'WriteSource:${src + 1}',
          guard: (s) => s.writes < maxWrites && (s.disposed & (1 << src)) == 0,
          choices: (_) => [for (var v = 0; v <= maxVal; v++) v],
          step: (s, v) {
            final sBit = 1 << src;
            final nextStagedVal = _repAt(s.stagedVal, src, v);
            final nextHasStaged = s.hasStaged | sBit;
            var nextPending = s.pendingSources;
            var nextPhase = s.flushPhase;
            var nextWave = s.nextWaveSources;
            if (s.flushPhase == _LFlushPhase.idle) {
              nextPending |= sBit;
              nextPhase = s.batchDepth == 0
                  ? _LFlushPhase.phase1
                  : _LFlushPhase.idle;
            } else if (fault == 'FlushInPlace') {
              nextPending |= sBit;
              nextPhase = _LFlushPhase.phase1;
            } else {
              nextWave |= sBit;
            }
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: nextStagedVal,
              hasStaged: nextHasStaged,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: s.extListeners,
              parentSubs: s.parentSubs,
              hasValue: s.hasValue,
              cachedVal: s.cachedVal,
              derVer: s.derVer,
              lastParentVer: s.lastParentVer,
              pendingNotify: s.pendingNotify,
              batchDepth: s.batchDepth,
              flushPhase: nextPhase,
              pendingSources: nextPending,
              phase1ToNotify: s.phase1ToNotify,
              nextWaveSources: nextWave,
              dirtyDerived: s.dirtyDerived,
              evalCountInWave: s.evalCountInWave,
              notifyCountInWave: s.notifyCountInWave,
              writes: s.writes + 1,
              glitched: s.glitched,
              readStale: s.readStale,
              aborted: s.aborted,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
            );
          },
        ),
      for (var src = 0; src < 2; src++)
        ModelAction<_ListenableState>.deterministic(
          name: 'DisposeSource:${src + 1}',
          guard: (s) => (s.disposed & (1 << src)) == 0,
          step: (s) => _ListenableState(
            srcVal: s.srcVal,
            stagedVal: s.stagedVal,
            hasStaged: s.hasStaged & ~(1 << src),
            srcVer: s.srcVer,
            disposed: s.disposed | (1 << src),
            extListeners: s.extListeners,
            parentSubs: s.parentSubs,
            hasValue: s.hasValue,
            cachedVal: s.cachedVal,
            derVer: s.derVer,
            lastParentVer: s.lastParentVer,
            pendingNotify: s.pendingNotify,
            batchDepth: s.batchDepth,
            flushPhase: s.flushPhase,
            pendingSources: s.pendingSources,
            phase1ToNotify: s.phase1ToNotify,
            nextWaveSources: s.nextWaveSources,
            dirtyDerived: s.dirtyDerived,
            evalCountInWave: s.evalCountInWave,
            notifyCountInWave: s.notifyCountInWave,
            writes: s.writes,
            glitched: s.glitched,
            readStale: s.readStale,
            aborted: s.aborted,
            sawMidFlushPull: s.sawMidFlushPull,
            sawNextWave: s.sawNextWave,
            sawDetachedMultiHop: s.sawDetachedMultiHop,
          ),
        ),
      for (var src = 0; src < 2; src++)
        ModelAction<_ListenableState>.deterministic(
          name: 'Phase1Commit:${src + 1}',
          guard: (s) =>
              s.flushPhase == _LFlushPhase.phase1 &&
              (s.pendingSources & (1 << src)) != 0,
          step: (s) {
            final sBit = 1 << src;
            final nextPending = s.pendingSources & ~sBit;
            final nextHasStaged = s.hasStaged & ~sBit;
            var nextSrcVal = s.srcVal;
            var nextSrcVer = s.srcVer;
            var nextP1Notify = s.phase1ToNotify;
            if ((s.disposed & sBit) == 0 && (s.hasStaged & sBit) != 0) {
              final next = s.stagedVal[src];
              if (next != s.srcVal[src]) {
                nextSrcVal = _repAt(s.srcVal, src, next);
                nextSrcVer = _repAt(s.srcVer, src, s.srcVer[src] + 1);
                nextP1Notify |= sBit;
              }
            }
            return _ListenableState(
              srcVal: nextSrcVal,
              stagedVal: s.stagedVal,
              hasStaged: nextHasStaged,
              srcVer: nextSrcVer,
              disposed: s.disposed,
              extListeners: s.extListeners,
              parentSubs: s.parentSubs,
              hasValue: s.hasValue,
              cachedVal: s.cachedVal,
              derVer: s.derVer,
              lastParentVer: s.lastParentVer,
              pendingNotify: s.pendingNotify,
              batchDepth: s.batchDepth,
              flushPhase: s.flushPhase,
              pendingSources: nextPending,
              phase1ToNotify: nextP1Notify,
              nextWaveSources: s.nextWaveSources,
              dirtyDerived: s.dirtyDerived,
              evalCountInWave: s.evalCountInWave,
              notifyCountInWave: s.notifyCountInWave,
              writes: s.writes,
              glitched: s.glitched,
              readStale: s.readStale,
              aborted: s.aborted,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
            );
          },
        ),
      for (var src = 0; src < 2; src++)
        ModelAction<_ListenableState>.deterministic(
          name: 'Phase1Notify:${src + 1}',
          guard: (s) =>
              s.flushPhase == _LFlushPhase.phase1 &&
              s.pendingSources == 0 &&
              (s.phase1ToNotify & (1 << src)) != 0,
          step: (s) {
            final sBit = 1 << src;
            var addDirty = 0;
            final ch = _lChildrenDerivedFromSource(src);
            for (var d = 0; d < 3; d++) {
              if ((ch & (1 << d)) != 0 && (s.parentSubs[d] & sBit) != 0) {
                addDirty |= 1 << d;
              }
            }
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: s.stagedVal,
              hasStaged: s.hasStaged,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: s.extListeners,
              parentSubs: s.parentSubs,
              hasValue: s.hasValue,
              cachedVal: s.cachedVal,
              derVer: s.derVer,
              lastParentVer: s.lastParentVer,
              pendingNotify: s.pendingNotify,
              batchDepth: s.batchDepth,
              flushPhase: s.flushPhase,
              pendingSources: s.pendingSources,
              phase1ToNotify: s.phase1ToNotify & ~sBit,
              nextWaveSources: s.nextWaveSources,
              dirtyDerived: s.dirtyDerived | addDirty,
              evalCountInWave: s.evalCountInWave,
              notifyCountInWave: s.notifyCountInWave,
              writes: s.writes,
              glitched: s.glitched,
              readStale: s.readStale,
              aborted: s.aborted,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
            );
          },
        ),
      ModelAction<_ListenableState>.deterministic(
        name: 'StartPhase2',
        guard: (s) =>
            (!allowNestedFlushBatch || s.batchDepth == 0) &&
            s.flushPhase == _LFlushPhase.phase1 &&
            s.pendingSources == 0 &&
            s.phase1ToNotify == 0,
        step: (s) => _ListenableState(
          srcVal: s.srcVal,
          stagedVal: s.stagedVal,
          hasStaged: s.hasStaged,
          srcVer: s.srcVer,
          disposed: s.disposed,
          extListeners: s.extListeners,
          parentSubs: s.parentSubs,
          hasValue: s.hasValue,
          cachedVal: s.cachedVal,
          derVer: s.derVer,
          lastParentVer: s.lastParentVer,
          pendingNotify: s.pendingNotify,
          batchDepth: s.batchDepth,
          flushPhase: _LFlushPhase.phase2,
          pendingSources: s.pendingSources,
          phase1ToNotify: s.phase1ToNotify,
          nextWaveSources: s.nextWaveSources,
          dirtyDerived: s.dirtyDerived,
          evalCountInWave: s.evalCountInWave,
          notifyCountInWave: s.notifyCountInWave,
          writes: s.writes,
          glitched: s.glitched,
          readStale: s.readStale,
          aborted: s.aborted,
          sawMidFlushPull: s.sawMidFlushPull,
          sawNextWave: s.sawNextWave,
          sawDetachedMultiHop: s.sawDetachedMultiHop,
        ),
      ),
      for (var d = 0; d < 3; d++)
        ModelAction<_ListenableState>.deterministic(
          name: 'MidFlushPullRead:$d',
          guard: (s) {
            if (s.batchDepth != 0 && fault != 'PullDuringNestedBatch') {
              return false;
            }
            if (!((s.flushPhase == _LFlushPhase.phase1 &&
                        s.pendingSources == 0) ||
                    s.flushPhase == _LFlushPhase.phase2) ||
                !attached(s, d)) {
              return false;
            }
            var target = 0;
            final clos = _lClosureMask(d);
            for (var x = 0; x < 3; x++) {
              if ((clos & (1 << x)) != 0 && attached(s, x)) target |= 1 << x;
            }
            final res = _evalNodes(
              targetMask: target,
              stampVersions: true,
              curS1: s.srcVal[0],
              curS2: s.srcVal[1],
              srcVer: s.srcVer,
              hvInit: s.hasValue,
              cvInit: s.cachedVal,
              dvInit: s.derVer,
              lpvInit: s.lastParentVer,
              ecInit: s.evalCountInWave,
            );
            for (var x = 0; x < 3; x++) {
              if (res.ec[x] != s.evalCountInWave[x]) return true;
            }
            return false;
          },
          step: (s) {
            var target = 0;
            final clos = _lClosureMask(d);
            for (var x = 0; x < 3; x++) {
              if ((clos & (1 << x)) != 0 && attached(s, x)) target |= 1 << x;
            }
            final res = _evalNodes(
              targetMask: target,
              stampVersions: true,
              curS1: s.srcVal[0],
              curS2: s.srcVal[1],
              srcVer: s.srcVer,
              hvInit: s.hasValue,
              cvInit: s.cachedVal,
              dvInit: s.derVer,
              lpvInit: s.lastParentVer,
              ecInit: s.evalCountInWave,
            );
            var changedSet = 0;
            for (var x = 0; x < 3; x++) {
              if ((target & (1 << x)) != 0 && res.dv[x] != s.derVer[x]) {
                changedSet |= 1 << x;
              }
            }
            final newGlitch =
                s.glitched ||
                ((changedSet & (1 << _dZ)) != 0 &&
                    res.cv[_dZ] !=
                        _lRefValDerived(_dZ, s.srcVal[0], s.srcVal[1]));
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: s.stagedVal,
              hasStaged: s.hasStaged,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: s.extListeners,
              parentSubs: s.parentSubs,
              hasValue: res.hv,
              cachedVal: res.cv,
              derVer: res.dv,
              lastParentVer: res.lpv,
              pendingNotify: s.pendingNotify | changedSet,
              batchDepth: s.batchDepth,
              flushPhase: s.flushPhase,
              pendingSources: s.pendingSources,
              phase1ToNotify: s.phase1ToNotify,
              nextWaveSources: s.nextWaveSources,
              dirtyDerived: s.dirtyDerived | changedSet,
              evalCountInWave: res.ec,
              notifyCountInWave: s.notifyCountInWave,
              writes: s.writes,
              glitched: newGlitch,
              readStale: s.readStale,
              aborted: s.aborted,
              sawMidFlushPull: true,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
              sawNestedFlushBatch: s.sawNestedFlushBatch,
              pulledDuringNestedBatch:
                  s.pulledDuringNestedBatch ||
                  (s.batchDepth > 0 && fault == 'PullDuringNestedBatch'),
            );
          },
        ),
      for (var d = 0; d < 3; d++)
        ModelAction<_ListenableState>.deterministic(
          name: 'Phase2Eval:$d',
          guard: (s) {
            if ((allowNestedFlushBatch && s.batchDepth != 0) ||
                s.flushPhase != _LFlushPhase.phase2 ||
                (s.dirtyDerived & (1 << d)) == 0) {
              return false;
            }
            if (fault == 'NoRankOrder') return true;
            final r = _lRankDerived(d);
            for (var other = 0; other < 3; other++) {
              if ((s.dirtyDerived & (1 << other)) != 0 &&
                  r > _lRankDerived(other)) {
                return false;
              }
            }
            return true;
          },
          step: (s) {
            final rest = s.dirtyDerived & ~(1 << d);
            if (!attached(s, d)) {
              return _ListenableState(
                srcVal: s.srcVal,
                stagedVal: s.stagedVal,
                hasStaged: s.hasStaged,
                srcVer: s.srcVer,
                disposed: s.disposed,
                extListeners: s.extListeners,
                parentSubs: s.parentSubs,
                hasValue: s.hasValue,
                cachedVal: s.cachedVal,
                derVer: s.derVer,
                lastParentVer: s.lastParentVer,
                pendingNotify: s.pendingNotify & ~(1 << d),
                batchDepth: s.batchDepth,
                flushPhase: s.flushPhase,
                pendingSources: s.pendingSources,
                phase1ToNotify: s.phase1ToNotify,
                nextWaveSources: s.nextWaveSources,
                dirtyDerived: rest,
                evalCountInWave: s.evalCountInWave,
                notifyCountInWave: s.notifyCountInWave,
                writes: s.writes,
                glitched: s.glitched,
                readStale: s.readStale,
                aborted: s.aborted,
                sawMidFlushPull: s.sawMidFlushPull,
                sawNextWave: s.sawNextWave,
                sawDetachedMultiHop: s.sawDetachedMultiHop,
              );
            }
            var target = 0;
            if (fault == 'NoRankOrder') {
              target = 1 << d;
            } else {
              final clos = _lClosureMask(d);
              for (var x = 0; x < 3; x++) {
                if ((clos & (1 << x)) != 0 && attached(s, x)) target |= 1 << x;
              }
            }
            final res = _evalNodes(
              targetMask: target,
              stampVersions: true,
              curS1: s.srcVal[0],
              curS2: s.srcVal[1],
              srcVer: s.srcVer,
              hvInit: s.hasValue,
              cvInit: s.cachedVal,
              dvInit: s.derVer,
              lpvInit: s.lastParentVer,
              ecInit: s.evalCountInWave,
            );
            final didEval = res.ec[d] > s.evalCountInWave[d];
            final didChange =
                ((s.pendingNotify & (1 << d)) != 0) ||
                (res.dv[d] != s.derVer[d]);
            var nextNc = s.notifyCountInWave;
            var nextDirty = rest;
            if (didChange) {
              nextNc = _repAt(
                s.notifyCountInWave,
                d,
                s.notifyCountInWave[d] + 1,
              );
              final ch = _lChildrenDerivedFromDerived(d);
              final dNodeBit = 1 << (d + 2);
              for (var c = 0; c < 3; c++) {
                if ((ch & (1 << c)) != 0 && (s.parentSubs[c] & dNodeBit) != 0) {
                  nextDirty |= 1 << c;
                }
              }
            }
            final newGlitch =
                s.glitched ||
                (d == _dZ &&
                    (didEval || didChange) &&
                    res.cv[_dZ] !=
                        _lRefValDerived(_dZ, s.srcVal[0], s.srcVal[1]));
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: s.stagedVal,
              hasStaged: s.hasStaged,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: s.extListeners,
              parentSubs: s.parentSubs,
              hasValue: res.hv,
              cachedVal: res.cv,
              derVer: res.dv,
              lastParentVer: res.lpv,
              pendingNotify: s.pendingNotify & ~(1 << d),
              batchDepth: s.batchDepth,
              flushPhase: s.flushPhase,
              pendingSources: s.pendingSources,
              phase1ToNotify: s.phase1ToNotify,
              nextWaveSources: s.nextWaveSources,
              dirtyDerived: nextDirty,
              evalCountInWave: res.ec,
              notifyCountInWave: nextNc,
              writes: s.writes,
              glitched: newGlitch,
              readStale: s.readStale,
              aborted: s.aborted,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
            );
          },
        ),
      ModelAction<_ListenableState>.deterministic(
        name: 'FinishWave',
        guard: (s) =>
            (!allowNestedFlushBatch || s.batchDepth == 0) &&
            s.flushPhase == _LFlushPhase.phase2 &&
            s.dirtyDerived == 0,
        step: (s) {
          final promote =
              s.nextWaveSources != 0 && fault != 'NoPromoteNextWave';
          return _ListenableState(
            srcVal: s.srcVal,
            stagedVal: s.stagedVal,
            hasStaged: s.hasStaged,
            srcVer: s.srcVer,
            disposed: s.disposed,
            extListeners: s.extListeners,
            parentSubs: s.parentSubs,
            hasValue: s.hasValue,
            cachedVal: s.cachedVal,
            derVer: s.derVer,
            lastParentVer: s.lastParentVer,
            pendingNotify: s.pendingNotify,
            batchDepth: s.batchDepth,
            flushPhase: promote ? _LFlushPhase.phase1 : _LFlushPhase.idle,
            pendingSources: promote ? s.nextWaveSources : 0,
            phase1ToNotify: s.phase1ToNotify,
            nextWaveSources: promote ? 0 : s.nextWaveSources,
            dirtyDerived: s.dirtyDerived,
            evalCountInWave: const [0, 0, 0],
            notifyCountInWave: const [0, 0, 0],
            writes: s.writes,
            glitched: s.glitched,
            readStale: s.readStale,
            aborted: s.aborted,
            sawMidFlushPull: s.sawMidFlushPull,
            sawNextWave: promote ? true : s.sawNextWave,
            sawDetachedMultiHop: s.sawDetachedMultiHop,
          );
        },
      ),
      if (allowAbort)
        ModelAction<_ListenableState>.deterministic(
          name: 'FlushAbortException',
          guard: (s) =>
              s.flushPhase == _LFlushPhase.phase1 ||
              s.flushPhase == _LFlushPhase.phase2,
          step: (s) {
            final dirtyAbort = fault == 'DirtyQueueOnAbort';
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: s.stagedVal,
              hasStaged: dirtyAbort ? s.hasStaged : 0,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: s.extListeners,
              parentSubs: s.parentSubs,
              hasValue: s.hasValue,
              cachedVal: s.cachedVal,
              derVer: s.derVer,
              lastParentVer: s.lastParentVer,
              pendingNotify: dirtyAbort ? s.pendingNotify : 0,
              batchDepth: s.batchDepth,
              flushPhase: _LFlushPhase.idle,
              pendingSources: dirtyAbort ? s.pendingSources : 0,
              phase1ToNotify: dirtyAbort ? s.phase1ToNotify : 0,
              nextWaveSources: dirtyAbort ? s.nextWaveSources : 0,
              dirtyDerived: dirtyAbort ? s.dirtyDerived : 0,
              evalCountInWave: const [0, 0, 0],
              notifyCountInWave: const [0, 0, 0],
              writes: s.writes,
              glitched: s.glitched,
              readStale: s.readStale,
              aborted: true,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
            );
          },
        ),
      for (var d = 0; d < 3; d++)
        ModelAction<_ListenableState>.deterministic(
          name: 'AddExtListener:$d',
          guard: (s) =>
              s.flushPhase == _LFlushPhase.idle &&
              (s.extListeners & (1 << d)) == 0,
          step: (s) {
            final ext2 = s.extListeners | (1 << d);
            final anyStaged = s.hasStaged != 0;
            var newlyAttached = 0;
            final clos = _lClosureMask(d);
            for (var x = 0; x < 3; x++) {
              if ((clos & (1 << x)) != 0 &&
                  !_lAttachedWith(x, s.extListeners) &&
                  _lAttachedWith(x, ext2)) {
                newlyAttached |= 1 << x;
              }
            }
            final visS1 = (s.hasStaged & 1) != 0 ? s.stagedVal[0] : s.srcVal[0];
            final visS2 = (s.hasStaged & 2) != 0 ? s.stagedVal[1] : s.srcVal[1];
            final res = _evalNodes(
              targetMask: newlyAttached,
              stampVersions: !anyStaged,
              curS1: visS1,
              curS2: visS2,
              srcVer: s.srcVer,
              hvInit: s.hasValue,
              cvInit: s.cachedVal,
              dvInit: s.derVer,
              lpvInit: s.lastParentVer,
              ecInit: s.evalCountInWave,
            );
            final nextSubs = [
              for (var x = 0; x < 3; x++)
                (newlyAttached & (1 << x)) != 0
                    ? _lParentsMask(x)
                    : s.parentSubs[x],
            ];
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: s.stagedVal,
              hasStaged: s.hasStaged,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: ext2,
              parentSubs: nextSubs,
              hasValue: res.hv,
              cachedVal: res.cv,
              derVer: res.dv,
              lastParentVer: res.lpv,
              pendingNotify: s.pendingNotify,
              batchDepth: s.batchDepth,
              flushPhase: s.flushPhase,
              pendingSources: s.pendingSources,
              phase1ToNotify: s.phase1ToNotify,
              nextWaveSources: s.nextWaveSources,
              dirtyDerived: anyStaged
                  ? (s.dirtyDerived | newlyAttached)
                  : s.dirtyDerived,
              evalCountInWave: s.evalCountInWave,
              notifyCountInWave: s.notifyCountInWave,
              writes: s.writes,
              glitched: s.glitched,
              readStale: s.readStale,
              aborted: s.aborted,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
            );
          },
        ),
      for (var d = 0; d < 3; d++)
        ModelAction<_ListenableState>.deterministic(
          name: 'RemoveExtListener:$d',
          guard: (s) => (s.extListeners & (1 << d)) != 0,
          step: (s) {
            final ext2 = s.extListeners & ~(1 << d);
            var detachedNow = 0;
            for (var x = 0; x < 3; x++) {
              if (_lAttachedWith(x, s.extListeners) &&
                  !_lAttachedWith(x, ext2)) {
                detachedNow |= 1 << x;
              }
            }
            final noDetach = fault == 'NoDetach';
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: s.stagedVal,
              hasStaged: s.hasStaged,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: ext2,
              parentSubs: noDetach
                  ? s.parentSubs
                  : [
                      for (var x = 0; x < 3; x++)
                        (detachedNow & (1 << x)) != 0 ? 0 : s.parentSubs[x],
                    ],
              hasValue: s.hasValue,
              cachedVal: s.cachedVal,
              derVer: s.derVer,
              lastParentVer: s.lastParentVer,
              pendingNotify: noDetach
                  ? s.pendingNotify
                  : (s.pendingNotify & ~detachedNow),
              batchDepth: s.batchDepth,
              flushPhase: s.flushPhase,
              pendingSources: s.pendingSources,
              phase1ToNotify: s.phase1ToNotify,
              nextWaveSources: s.nextWaveSources,
              dirtyDerived: s.dirtyDerived,
              evalCountInWave: s.evalCountInWave,
              notifyCountInWave: s.notifyCountInWave,
              writes: s.writes,
              glitched: s.glitched,
              readStale: s.readStale,
              aborted: s.aborted,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop,
            );
          },
        ),
      for (var d = 0; d < 3; d++)
        ModelAction<_ListenableState>.deterministic(
          name: 'DetachedRead:$d',
          guard: (s) =>
              s.flushPhase == _LFlushPhase.idle &&
              s.batchDepth == 0 &&
              !attached(s, d),
          step: (s) {
            final target = fault == 'DirectParentOnly'
                ? (1 << d)
                : _lClosureMask(d);
            final visS1 = (s.hasStaged & 1) != 0 ? s.stagedVal[0] : s.srcVal[0];
            final visS2 = (s.hasStaged & 2) != 0 ? s.stagedVal[1] : s.srcVal[1];
            final res = _evalNodes(
              targetMask: target,
              stampVersions: true,
              curS1: visS1,
              curS2: visS2,
              srcVer: s.srcVer,
              hvInit: s.hasValue,
              cvInit: s.cachedVal,
              dvInit: s.derVer,
              lpvInit: s.lastParentVer,
              ecInit: s.evalCountInWave,
            );
            final staleNow = res.cv[d] != _lRefValDerived(d, visS1, visS2);
            final sawMulti =
                d == _dZ &&
                (s.hasValue & (1 << _dZ)) != 0 &&
                res.cv[_dZ] != s.cachedVal[_dZ];
            return _ListenableState(
              srcVal: s.srcVal,
              stagedVal: s.stagedVal,
              hasStaged: s.hasStaged,
              srcVer: s.srcVer,
              disposed: s.disposed,
              extListeners: s.extListeners,
              parentSubs: s.parentSubs,
              hasValue: res.hv,
              cachedVal: res.cv,
              derVer: res.dv,
              lastParentVer: res.lpv,
              pendingNotify: s.pendingNotify,
              batchDepth: s.batchDepth,
              flushPhase: s.flushPhase,
              pendingSources: s.pendingSources,
              phase1ToNotify: s.phase1ToNotify,
              nextWaveSources: s.nextWaveSources,
              dirtyDerived: s.dirtyDerived,
              evalCountInWave: s.evalCountInWave,
              notifyCountInWave: s.notifyCountInWave,
              writes: s.writes,
              glitched: s.glitched,
              readStale: s.readStale || (!s.aborted && staleNow),
              aborted: s.aborted,
              sawMidFlushPull: s.sawMidFlushPull,
              sawNextWave: s.sawNextWave,
              sawDetachedMultiHop: s.sawDetachedMultiHop || sawMulti,
            );
          },
        ),
    ],
    fairness: fair
        ? [
            FairnessConstraint.weakFair('ExitBatch'),
            FairnessConstraint.weakFair('StartPhase2'),
            FairnessConstraint.weakFair('FinishWave'),
            FairnessConstraint.weakFair('Phase1Commit:1'),
            FairnessConstraint.weakFair('Phase1Commit:2'),
            FairnessConstraint.weakFair('Phase1Notify:1'),
            FairnessConstraint.weakFair('Phase1Notify:2'),
            FairnessConstraint.weakFair('Phase2Eval:0'),
            FairnessConstraint.weakFair('Phase2Eval:1'),
            FairnessConstraint.weakFair('Phase2Eval:2'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            // Under fairness, any active flush/nextWave drains to full idle.
            TemporalProperty.leadsTo(
              'FlushCompletes',
              prop<_ListenableState>(
                (s) =>
                    s.flushPhase != _LFlushPhase.idle || s.nextWaveSources != 0,
                label: 'flush_or_nextWave',
              ),
              prop<_ListenableState>(
                (s) =>
                    s.flushPhase == _LFlushPhase.idle &&
                    s.batchDepth == 0 &&
                    s.pendingSources == 0 &&
                    s.phase1ToNotify == 0 &&
                    s.nextWaveSources == 0 &&
                    s.dirtyDerived == 0,
                label: 'idle_and_clean',
              ),
            ),
          ]
        : const [],
    witnesses: witnesses,
    checkDeadlock: false,
  );
}

TemporalModel<_ListenableState> _listConforming() => _buildListenable(
  name: 'ListenableConforming',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'none',
);

TemporalModel<_ListenableState> _listAbortConforming() => _buildListenable(
  name: 'ListenableAbortConforming',
  maxVal: 1,
  maxWrites: 1,
  maxBatchDepth: 1,
  allowAbort: true,
  fault: 'none',
);

TemporalModel<_ListenableState> _listProgress() => _buildListenable(
  name: 'ListenableProgress',
  maxVal: 1,
  maxWrites: 1,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_ListenableState> _listWitnessMidFlushPull() => _buildListenable(
  name: 'ListenableWitnessMidFlushPull',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'none',
  onlyInvariants: const {'TypeOK'},
  witnesses: [
    ModelWitness<_ListenableState>(
      name: 'WitnessMidFlushPull',
      predicate: (s) => s.sawMidFlushPull,
    ),
  ],
);

TemporalModel<_ListenableState> _listWitnessNextWave() => _buildListenable(
  name: 'ListenableWitnessNextWave',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'none',
  onlyInvariants: const {'TypeOK'},
  witnesses: [
    ModelWitness<_ListenableState>(
      name: 'WitnessNextWave',
      predicate: (s) => s.sawNextWave,
    ),
  ],
);

TemporalModel<_ListenableState> _listWitnessDetachedMultiHop() =>
    _buildListenable(
      name: 'ListenableWitnessDetachedMultiHop',
      maxVal: 1,
      maxWrites: 2,
      maxBatchDepth: 1,
      allowAbort: false,
      fault: 'none',
      onlyInvariants: const {'TypeOK'},
      witnesses: [
        ModelWitness<_ListenableState>(
          name: 'WitnessDetachedMultiHop',
          predicate: (s) => s.sawDetachedMultiHop,
        ),
      ],
    );

TemporalModel<_ListenableState> _listNegNoRankOrder() => _buildListenable(
  name: 'ListenableNegNoRankOrder',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'NoRankOrder',
  onlyInvariants: const {'TypeOK', 'NoGlitch'},
);

TemporalModel<_ListenableState> _listNegNoDetach() => _buildListenable(
  name: 'ListenableNegNoDetach',
  maxVal: 1,
  maxWrites: 1,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'NoDetach',
  onlyInvariants: const {'TypeOK', 'NoDetachedSubscriptions'},
);

TemporalModel<_ListenableState> _listNegDirectParentOnly() => _buildListenable(
  name: 'ListenableNegDirectParentOnly',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'DirectParentOnly',
  onlyInvariants: const {'TypeOK', 'DetachedReadFresh'},
);

TemporalModel<_ListenableState> _listNegFlushInPlace() => _buildListenable(
  name: 'ListenableNegFlushInPlace',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'FlushInPlace',
  onlyInvariants: const {'TypeOK', 'AtMostOncePerWave'},
);

TemporalModel<_ListenableState> _listNegDirtyQueueOnAbort() => _buildListenable(
  name: 'ListenableNegDirtyQueueOnAbort',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: true,
  fault: 'DirtyQueueOnAbort',
  onlyInvariants: const {'TypeOK', 'SchedulerCleanWhenIdle'},
);

TemporalModel<_ListenableState> _listNegNoPromoteNextWave() => _buildListenable(
  name: 'ListenableNegNoPromoteNextWave',
  maxVal: 1,
  maxWrites: 2,
  maxBatchDepth: 1,
  allowAbort: false,
  fault: 'NoPromoteNextWave',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

void main() {
  test('Listenable.tla — 12/12 scenarios via verifySuiteParallel', () async {
    final scenarios = <ModelScenario<_ListenableState>>[
      ModelScenario.pass(
        name: 'ListenableConforming',
        buildModel: _listConforming,
      ),
      ModelScenario.pass(
        name: 'ListenableAbortConforming',
        buildModel: _listAbortConforming,
      ),
      ModelScenario.pass(name: 'ListenableProgress', buildModel: _listProgress),
      ModelScenario.witness(
        name: 'ListenableWitnessMidFlushPull',
        buildModel: _listWitnessMidFlushPull,
        witnessName: 'WitnessMidFlushPull',
      ),
      ModelScenario.witness(
        name: 'ListenableWitnessNextWave',
        buildModel: _listWitnessNextWave,
        witnessName: 'WitnessNextWave',
      ),
      ModelScenario.witness(
        name: 'ListenableWitnessDetachedMultiHop',
        buildModel: _listWitnessDetachedMultiHop,
        witnessName: 'WitnessDetachedMultiHop',
      ),
      ModelScenario.negative(
        name: 'ListenableNegNoRankOrder',
        buildModel: _listNegNoRankOrder,
        expectation: ModelExpectation.violatesInvariant('NoGlitch'),
      ),
      ModelScenario.negative(
        name: 'ListenableNegNoDetach',
        buildModel: _listNegNoDetach,
        expectation: ModelExpectation.violatesInvariant(
          'NoDetachedSubscriptions',
        ),
      ),
      ModelScenario.negative(
        name: 'ListenableNegDirectParentOnly',
        buildModel: _listNegDirectParentOnly,
        expectation: ModelExpectation.violatesInvariant('DetachedReadFresh'),
      ),
      ModelScenario.negative(
        name: 'ListenableNegFlushInPlace',
        buildModel: _listNegFlushInPlace,
        expectation: ModelExpectation.violatesInvariant('AtMostOncePerWave'),
      ),
      ModelScenario.negative(
        name: 'ListenableNegDirtyQueueOnAbort',
        buildModel: _listNegDirtyQueueOnAbort,
        expectation: ModelExpectation.violatesInvariant(
          'SchedulerCleanWhenIdle',
        ),
      ),
      ModelScenario.negative(
        name: 'ListenableNegNoPromoteNextWave',
        buildModel: _listNegNoPromoteNextWave,
        expectation: ModelExpectation.violatesLiveness('FlushCompletes'),
      ),
    ];

    final sw = Stopwatch()..start();
    const checker = ModelChecker(maxStates: 2000000, maxDepth: 100);
    final report = await checker.verifySuiteParallel(
      'Listenable',
      scenarios,
      workers: 4,
    );
    sw.stop();

    print(report.formatSummary());
    report.assertAllMatched();
    print(
      '[Listenable.tla] 12/12 matched in ${sw.elapsedMilliseconds}ms '
      '(states=${report.totalStatesExplored}, '
      'transitions=${report.totalTransitionsExplored})',
    );
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('ListenableNestedFlushBatch — flush-nested batch safety (C1)', () async {
    final scenarios = <ModelScenario<_ListenableState>>[
      ModelScenario.pass(
        name: 'ListenableNestedBatchConforming',
        buildModel: () => _buildListenable(
          name: 'ListenableNestedBatchConforming',
          maxVal: 1,
          maxWrites: 1,
          maxBatchDepth: 1,
          allowAbort: false,
          allowNestedFlushBatch: true,
          fault: 'none',
        ),
      ),
      ModelScenario.witness(
        name: 'ListenableNestedBatchWitness',
        buildModel: () => _buildListenable(
          name: 'ListenableNestedBatchWitness',
          maxVal: 1,
          maxWrites: 1,
          maxBatchDepth: 1,
          allowAbort: false,
          allowNestedFlushBatch: true,
          fault: 'none',
          witnesses: [
            ModelWitness<_ListenableState>(
              name: 'WitnessNestedFlushBatch',
              predicate: (s) => s.sawNestedFlushBatch,
            ),
          ],
        ),
        witnessName: 'WitnessNestedFlushBatch',
      ),
      ModelScenario.negative(
        name: 'ListenableNestedBatchNegPull',
        buildModel: () => _buildListenable(
          name: 'ListenableNestedBatchNegPull',
          maxVal: 1,
          maxWrites: 1,
          maxBatchDepth: 1,
          allowAbort: false,
          allowNestedFlushBatch: true,
          fault: 'PullDuringNestedBatch',
          onlyInvariants: const {'NoMidFlushPullInNestedBatch'},
        ),
        expectation: ModelExpectation.violatesInvariant(
          'NoMidFlushPullInNestedBatch',
        ),
      ),
    ];

    const checker = ModelChecker(maxStates: 200000, maxDepth: 25);
    final report = await checker.verifySuiteParallel(
      'ListenableNestedFlushBatch',
      scenarios,
      workers: 2,
    );
    report.assertAllMatched();
  });

  test('ListenableSelective — active-branch & glitch-free switch', () async {
    final scenarios = <ModelScenario<_SelState>>[
      ModelScenario.pass(
        name: 'ListenableSelectiveConforming',
        buildModel: () => _buildSelectiveModel(name: 'SelectiveConforming'),
      ),
      ModelScenario.witness(
        name: 'ListenableSelectiveWitnessSwitch',
        buildModel: () => _buildSelectiveModel(
          name: 'SelectiveWitnessSwitch',
          witnesses: [
            ModelWitness<_SelState>(
              name: 'WitnessAttachedSwitch',
              predicate: (s) => s.sawSwitchPreservingShared,
            ),
          ],
        ),
        witnessName: 'WitnessAttachedSwitch',
      ),
      ModelScenario.witness(
        name: 'ListenableSelectiveWitnessSharedSwitchDefer',
        buildModel: () => _buildSelectiveModel(
          name: 'SelectiveWitnessSharedSwitchDefer',
          witnesses: [
            ModelWitness<_SelState>(
              name: 'WitnessSharedSwitchZeroOldBranchEval',
              predicate: (s) => s.sawSharedSwitchZeroOldBranchEval,
            ),
          ],
        ),
        witnessName: 'WitnessSharedSwitchZeroOldBranchEval',
      ),
      ModelScenario.negative(
        name: 'ListenableSelectiveNegSubscribeBoth',
        buildModel: () => _buildSelectiveModel(
          name: 'SelectiveNegSubscribeBoth',
          fault: 'SubscribeBothBranches',
          onlyInvariants: const {'NoInactiveBranchSubscription'},
        ),
        expectation: ModelExpectation.violatesInvariant(
          'NoInactiveBranchSubscription',
        ),
      ),
      ModelScenario.negative(
        name: 'ListenableSelectiveNegDetachBeforeAttach',
        buildModel: () => _buildSelectiveModel(
          name: 'SelectiveNegDetachBeforeAttach',
          fault: 'DetachBeforeAttach',
          onlyInvariants: const {'SharedAncestorContinuity'},
        ),
        expectation: ModelExpectation.violatesInvariant(
          'SharedAncestorContinuity',
        ),
      ),
      ModelScenario.negative(
        name: 'ListenableSelectiveNegEvalSwitchingOffBranch',
        buildModel: () => _buildSelectiveModel(
          name: 'SelectiveNegEvalSwitchingOffBranch',
          fault: 'EvalSwitchingOffBranch',
          onlyInvariants: const {'NoEvalOfSwitchingOffBranch'},
        ),
        expectation: ModelExpectation.violatesInvariant(
          'NoEvalOfSwitchingOffBranch',
        ),
      ),
    ];

    const checker = ModelChecker(maxStates: 200000, maxDepth: 40);
    final report = await checker.verifySuiteParallel(
      'ListenableSelective',
      scenarios,
      workers: 2,
    );
    report.assertAllMatched();
  });
}

final class _SelState {
  const _SelState({
    required this.cond,
    required this.sharedVal,
    required this.trueVal,
    required this.falseVal,
    required this.attached,
    required this.condSub,
    required this.trueSub,
    required this.falseSub,
    required this.sharedSubs,
    required this.cached,
    required this.batching,
    required this.stagedCond,
    required this.stagedShared,
    required this.stagedTrue,
    required this.stagedFalse,
    required this.notifyCount,
    required this.glitch,
    required this.transientSharedZero,
    required this.sawSwitchPreservingShared,
    this.evaluatedSwitchingOffBranch = false,
    this.sawSharedSwitchZeroOldBranchEval = false,
  });

  final bool cond;
  final int sharedVal;
  final int trueVal;
  final int falseVal;
  final bool attached;
  final bool condSub;
  final bool trueSub;
  final bool falseSub;
  final int sharedSubs;
  final int cached;
  final bool batching;
  final bool? stagedCond;
  final int? stagedShared;
  final int? stagedTrue;
  final int? stagedFalse;
  final int notifyCount;
  final bool glitch;
  final bool transientSharedZero;
  final bool sawSwitchPreservingShared;
  final bool evaluatedSwitchingOffBranch;
  final bool sawSharedSwitchZeroOldBranchEval;

  int expectedValue(bool c, int s, int t, int f) =>
      c ? (s * 10 + t) : (s * 100 + f);

  _SelState copyWith({
    bool? cond,
    int? sharedVal,
    int? trueVal,
    int? falseVal,
    bool? attached,
    bool? condSub,
    bool? trueSub,
    bool? falseSub,
    int? sharedSubs,
    int? cached,
    bool? batching,
    bool? stagedCond,
    int? stagedShared,
    int? stagedTrue,
    int? stagedFalse,
    bool clearStaged = false,
    int? notifyCount,
    bool? glitch,
    bool? transientSharedZero,
    bool? sawSwitchPreservingShared,
    bool? evaluatedSwitchingOffBranch,
    bool? sawSharedSwitchZeroOldBranchEval,
  }) => _SelState(
    cond: cond ?? this.cond,
    sharedVal: sharedVal ?? this.sharedVal,
    trueVal: trueVal ?? this.trueVal,
    falseVal: falseVal ?? this.falseVal,
    attached: attached ?? this.attached,
    condSub: condSub ?? this.condSub,
    trueSub: trueSub ?? this.trueSub,
    falseSub: falseSub ?? this.falseSub,
    sharedSubs: sharedSubs ?? this.sharedSubs,
    cached: cached ?? this.cached,
    batching: batching ?? this.batching,
    stagedCond: clearStaged ? null : (stagedCond ?? this.stagedCond),
    stagedShared: clearStaged ? null : (stagedShared ?? this.stagedShared),
    stagedTrue: clearStaged ? null : (stagedTrue ?? this.stagedTrue),
    stagedFalse: clearStaged ? null : (stagedFalse ?? this.stagedFalse),
    notifyCount: notifyCount ?? this.notifyCount,
    glitch: glitch ?? this.glitch,
    transientSharedZero: transientSharedZero ?? this.transientSharedZero,
    sawSwitchPreservingShared:
        sawSwitchPreservingShared ?? this.sawSwitchPreservingShared,
    evaluatedSwitchingOffBranch:
        evaluatedSwitchingOffBranch ?? this.evaluatedSwitchingOffBranch,
    sawSharedSwitchZeroOldBranchEval:
        sawSharedSwitchZeroOldBranchEval ??
        this.sawSharedSwitchZeroOldBranchEval,
  );

  @override
  bool operator ==(Object other) =>
      other is _SelState &&
      cond == other.cond &&
      sharedVal == other.sharedVal &&
      trueVal == other.trueVal &&
      falseVal == other.falseVal &&
      attached == other.attached &&
      condSub == other.condSub &&
      trueSub == other.trueSub &&
      falseSub == other.falseSub &&
      sharedSubs == other.sharedSubs &&
      cached == other.cached &&
      batching == other.batching &&
      stagedCond == other.stagedCond &&
      stagedShared == other.stagedShared &&
      stagedTrue == other.stagedTrue &&
      stagedFalse == other.stagedFalse &&
      notifyCount == other.notifyCount &&
      glitch == other.glitch &&
      transientSharedZero == other.transientSharedZero &&
      sawSwitchPreservingShared == other.sawSwitchPreservingShared &&
      evaluatedSwitchingOffBranch == other.evaluatedSwitchingOffBranch &&
      sawSharedSwitchZeroOldBranchEval ==
          other.sawSharedSwitchZeroOldBranchEval;

  @override
  int get hashCode => Object.hash(
    Object.hash(
      cond,
      sharedVal,
      trueVal,
      falseVal,
      attached,
      condSub,
      trueSub,
      falseSub,
      sharedSubs,
      cached,
      batching,
      stagedCond,
      stagedShared,
      stagedTrue,
      stagedFalse,
      notifyCount,
    ),
    glitch,
    transientSharedZero,
    sawSwitchPreservingShared,
    evaluatedSwitchingOffBranch,
    sawSharedSwitchZeroOldBranchEval,
  );
}

TemporalModel<_SelState> _buildSelectiveModel({
  required String name,
  String fault = 'none',
  Set<String>? onlyInvariants,
  List<ModelWitness<_SelState>> witnesses = const [],
}) {
  final allInvariants = <AlwaysProperty<_SelState>>[
    TemporalProperty.always(
      'NoInactiveBranchSubscription',
      prop<_SelState>(
        (s) =>
            (!s.attached && !s.condSub && !s.trueSub && !s.falseSub) ||
            (s.attached &&
                s.condSub &&
                s.trueSub == s.cond &&
                s.falseSub == !s.cond),
        label: 'NoInactiveBranchSubscription',
      ),
    ),
    TemporalProperty.always(
      'SharedAncestorContinuity',
      prop<_SelState>(
        (s) => !s.transientSharedZero && (!s.attached || s.sharedSubs == 1),
        label: 'SharedAncestorContinuity',
      ),
    ),
    TemporalProperty.always(
      'NoGlitchBatchedSwitch',
      prop<_SelState>(
        (s) => !s.glitch && s.notifyCount <= 1,
        label: 'NoGlitchBatchedSwitch',
      ),
    ),
    TemporalProperty.always(
      'NoEvalOfSwitchingOffBranch',
      prop<_SelState>(
        (s) => !s.evaluatedSwitchingOffBranch,
        label: '~evaluatedSwitchingOffBranch',
      ),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  _SelState commitTransition(
    _SelState s, {
    required bool nextCond,
    required int nextShared,
    required int nextTrue,
    required int nextFalse,
  }) {
    if (!s.attached) {
      return s.copyWith(
        cond: nextCond,
        sharedVal: nextShared,
        trueVal: nextTrue,
        falseVal: nextFalse,
        batching: false,
        clearStaged: true,
        notifyCount: 0,
      );
    }
    final nextExpected = s.expectedValue(
      nextCond,
      nextShared,
      nextTrue,
      nextFalse,
    );
    final condChanged = nextCond != s.cond;
    final sharedChanged = nextShared != s.sharedVal;
    final droppedToZero = condChanged && fault == 'DetachBeforeAttach';
    final subBoth = fault == 'SubscribeBothBranches';
    final evalOldBranch =
        condChanged && sharedChanged && fault == 'EvalSwitchingOffBranch';
    // Normal attach-new-before-detach-old keeps sharedSubs == 1 (1 -> 2 -> 1).
    return s.copyWith(
      cond: nextCond,
      sharedVal: nextShared,
      trueVal: nextTrue,
      falseVal: nextFalse,
      trueSub: subBoth ? true : nextCond,
      falseSub: subBoth ? true : !nextCond,
      sharedSubs: subBoth ? 2 : 1,
      cached: nextExpected,
      batching: false,
      clearStaged: true,
      notifyCount: nextExpected != s.cached ? 1 : 0,
      transientSharedZero: s.transientSharedZero || droppedToZero,
      sawSwitchPreservingShared:
          s.sawSwitchPreservingShared || (condChanged && !droppedToZero),
      evaluatedSwitchingOffBranch:
          s.evaluatedSwitchingOffBranch || evalOldBranch,
      sawSharedSwitchZeroOldBranchEval:
          s.sawSharedSwitchZeroOldBranchEval ||
          (condChanged && sharedChanged && fault != 'EvalSwitchingOffBranch'),
    );
  }

  return TemporalModel<_SelState>(
    name: name,
    initialStates: const [
      _SelState(
        cond: true,
        sharedVal: 0,
        trueVal: 0,
        falseVal: 0,
        attached: false,
        condSub: false,
        trueSub: false,
        falseSub: false,
        sharedSubs: 0,
        cached: 0,
        batching: false,
        stagedCond: null,
        stagedShared: null,
        stagedTrue: null,
        stagedFalse: null,
        notifyCount: 0,
        glitch: false,
        transientSharedZero: false,
        sawSwitchPreservingShared: false,
      ),
    ],
    actions: [
      ModelAction<_SelState>.deterministic(
        name: 'Attach',
        guard: (s) => !s.attached && !s.batching,
        step: (s) {
          final subBoth = fault == 'SubscribeBothBranches';
          final val = s.expectedValue(
            s.cond,
            s.sharedVal,
            s.trueVal,
            s.falseVal,
          );
          return s.copyWith(
            attached: true,
            condSub: true,
            trueSub: subBoth ? true : s.cond,
            falseSub: subBoth ? true : !s.cond,
            sharedSubs: subBoth ? 2 : 1,
            cached: val,
            notifyCount: 0,
          );
        },
      ),
      ModelAction<_SelState>.deterministic(
        name: 'Detach',
        guard: (s) => s.attached && !s.batching,
        step: (s) => s.copyWith(
          attached: false,
          condSub: false,
          trueSub: false,
          falseSub: false,
          sharedSubs: 0,
          notifyCount: 0,
        ),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'FlipCond',
        guard: (s) => !s.batching,
        step: (s) => commitTransition(
          s,
          nextCond: !s.cond,
          nextShared: s.sharedVal,
          nextTrue: s.trueVal,
          nextFalse: s.falseVal,
        ),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'ToggleShared',
        guard: (s) => !s.batching,
        step: (s) => commitTransition(
          s,
          nextCond: s.cond,
          nextShared: 1 - s.sharedVal,
          nextTrue: s.trueVal,
          nextFalse: s.falseVal,
        ),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'ToggleTrue',
        guard: (s) => !s.batching,
        step: (s) => commitTransition(
          s,
          nextCond: s.cond,
          nextShared: s.sharedVal,
          nextTrue: 1 - s.trueVal,
          nextFalse: s.falseVal,
        ),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'ToggleFalse',
        guard: (s) => !s.batching,
        step: (s) => commitTransition(
          s,
          nextCond: s.cond,
          nextShared: s.sharedVal,
          nextTrue: s.trueVal,
          nextFalse: 1 - s.falseVal,
        ),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'EnterBatch',
        guard: (s) => !s.batching,
        step: (s) => s.copyWith(batching: true, notifyCount: 0),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'StageFlipCond',
        guard: (s) => s.batching && s.stagedCond == null,
        step: (s) => s.copyWith(stagedCond: !s.cond),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'StageToggleShared',
        guard: (s) => s.batching && s.stagedShared == null,
        step: (s) => s.copyWith(stagedShared: 1 - s.sharedVal),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'StageToggleInactiveBranch',
        guard: (s) =>
            s.batching &&
            (s.cond ? s.stagedFalse == null : s.stagedTrue == null),
        step: (s) => s.cond
            ? s.copyWith(stagedFalse: 1 - s.falseVal)
            : s.copyWith(stagedTrue: 1 - s.trueVal),
      ),
      ModelAction<_SelState>.deterministic(
        name: 'ExitBatchFlush',
        guard: (s) => s.batching,
        step: (s) => commitTransition(
          s,
          nextCond: s.stagedCond ?? s.cond,
          nextShared: s.stagedShared ?? s.sharedVal,
          nextTrue: s.stagedTrue ?? s.trueVal,
          nextFalse: s.stagedFalse ?? s.falseVal,
        ),
      ),
    ],
    invariants: selectedInvariants,
    witnesses: witnesses,
    checkDeadlock: false,
  );
}
