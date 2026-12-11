// Port of Initialize.tla (32/32 scenarios) from verification/tla/initialize/
// into pure-Dart temporal_prop ModelScenario suite with verifySuiteParallel.
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

enum _InitPhase {
  declared,
  sched,
  recon,
  rollback,
  rbRecon,
  ok,
  failed;

  bool get isRunning =>
      this == sched || this == recon || this == rollback || this == rbRecon;
}

enum _Nst { none, idle, run, act }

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

List<int> _sortedUnique(Iterable<int> items) {
  final set = <int>{...items};
  final list = set.toList()..sort();
  return List<int>.unmodifiable(list);
}

int _packToken(int call, int node, int ep, int id) =>
    (((call * 4 + node) * 5 + ep) * 4) + id;

int _relCount(List<int> rel, int token) {
  final shiftTok = token << 4;
  for (final entry in rel) {
    if ((entry & ~0xF) == shiftTok) return entry & 0xF;
  }
  return 0;
}

List<int> _relIncrementAll(List<int> rel, Iterable<int> tokens) {
  final map = <int, int>{};
  for (final entry in rel) {
    map[entry >> 4] = entry & 0xF;
  }
  for (final t in tokens) {
    map[t] = (map[t] ?? 0) + 1;
  }
  final keys = map.keys.toList()..sort();
  return List<int>.unmodifiable([for (final k in keys) (k << 4) | map[k]!]);
}

final class _InitState {
  final _InitPhase phase;
  final int calls;
  final List<_Nst> nst;
  final List<int> held; // bitmask of lease ids (1..LateId)
  final List<bool> ownNode; // false = act, true = node
  final List<int> acq; // bitmask of lease ids (1..MaxSteps)
  final List<int> rel; // sparse sorted (token << 4) | count
  final List<List<int>> relSeq;
  final int startedMask; // member indices 0..nm-1
  final int viaCycleMask; // member indices 0..nm-1
  final int failedMask; // member indices 0..nm-1
  final List<int> failSeq;
  final int rfailMask; // node indices 0..total-1
  final List<int> pubs; // sorted unique (call * 8 + nodeIdx)
  final List<int> deps; // per-node member bitmasks
  final int thrown; // -1 = none, 0..nm-1
  final List<int> rbLog;
  final int lateStartMask; // member indices
  final List<int> ep; // per-node episode 0..4
  final int rebuiltMask; // node indices
  final int stgMask; // bit (node * 4 + (ep - 1))
  final List<int> pend; // per-node 0..4
  final int lacqMask; // bit (node * 4 + (ep - 1))
  final int reqs;
  final String _key;

  _InitState({
    required this.phase,
    required this.calls,
    required this.nst,
    required this.held,
    required this.ownNode,
    required this.acq,
    required this.rel,
    required this.relSeq,
    required this.startedMask,
    required this.viaCycleMask,
    required this.failedMask,
    required this.failSeq,
    required this.rfailMask,
    required List<int> pubs,
    required this.deps,
    required this.thrown,
    required this.rbLog,
    required this.lateStartMask,
    required this.ep,
    required this.rebuiltMask,
    required this.stgMask,
    required this.pend,
    required this.lacqMask,
    required this.reqs,
  }) : pubs = _sortedUnique(pubs),
       _key = _buildKey(
         phase,
         calls,
         nst,
         held,
         ownNode,
         acq,
         rel,
         relSeq,
         startedMask,
         viaCycleMask,
         failedMask,
         failSeq,
         rfailMask,
         _sortedUnique(pubs),
         deps,
         thrown,
         rbLog,
         lateStartMask,
         ep,
         rebuiltMask,
         stgMask,
         pend,
         lacqMask,
         reqs,
       );

  static String _buildKey(
    _InitPhase phase,
    int calls,
    List<_Nst> nst,
    List<int> held,
    List<bool> ownNode,
    List<int> acq,
    List<int> rel,
    List<List<int>> relSeq,
    int startedMask,
    int viaCycleMask,
    int failedMask,
    List<int> failSeq,
    int rfailMask,
    List<int> pubs,
    List<int> deps,
    int thrown,
    List<int> rbLog,
    int lateStartMask,
    List<int> ep,
    int rebuiltMask,
    int stgMask,
    List<int> pend,
    int lacqMask,
    int reqs,
  ) =>
      '${phase.index}:$calls:${nst.map((e) => e.index).join(",")}:'
      '${held.join(",")}:${ownNode.map((b) => b ? 1 : 0).join(",")}:'
      '${acq.join(",")}:${rel.join(",")}:'
      '${relSeq.map((l) => l.join(".")).join(";")}:'
      '$startedMask:$viaCycleMask:$failedMask:${failSeq.join(",")}:$rfailMask:'
      '${pubs.join(",")}:${deps.join(",")}:$thrown:${rbLog.join(",")}:'
      '$lateStartMask:${ep.join(",")}:$rebuiltMask:$stgMask:${pend.join(",")}:'
      '$lacqMask:$reqs';

  bool get allLanded => pend.every((p) => p == 0);

  bool hasPub(int call, int node) => pubs.contains(call * 8 + node);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _InitState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Init($_key)';
}

final class _InitShape {
  final int nm;
  final int nd;
  final List<int> steps;
  final List<int> key;
  final List<int> readsMask; // bits 1..3
  final List<int> reqMask; // bits 1..3
  final int ancMask; // bits 1..3
  final int preMask; // node index bits 0..total-1

  const _InitShape({
    required this.nm,
    required this.nd,
    required this.steps,
    required this.key,
    required this.readsMask,
    required this.reqMask,
    this.ancMask = 0,
    this.preMask = 0,
  });
}

const _shapeParallel = _InitShape(
  nm: 3,
  nd: 0,
  steps: [2, 2, 1],
  key: [1, 2, 0],
  readsMask: [1 << 2, 0, 0],
  reqMask: [1 << 2, 0, 0],
);

const _shapeParallelWide = _InitShape(
  nm: 3,
  nd: 0,
  steps: [2, 2, 2],
  key: [1, 2, 0],
  readsMask: [1 << 2, 0, 0],
  reqMask: [1 << 2, 0, 0],
);

const _shapeWake = _InitShape(
  nm: 2,
  nd: 1,
  steps: [1, 1, 1],
  key: [1, 2, 0],
  readsMask: [1 << 2, 1 << 1, 1 << 2],
  reqMask: [1 << 2, 0, 1 << 2],
);

const _shapeWakeWide = _InitShape(
  nm: 2,
  nd: 1,
  steps: [2, 2, 2],
  key: [1, 2, 0],
  readsMask: [1 << 2, 1 << 1, 1 << 2],
  reqMask: [1 << 2, 0, 1 << 2],
);

const _shapeRebuild = _InitShape(
  nm: 3,
  nd: 1,
  steps: [1, 1, 1, 1],
  key: [1, 2, 3, 0],
  readsMask: [1 << 3, 0, 1 << 1, 1 << 2],
  reqMask: [1 << 3, 0, 0, 1 << 2],
  ancMask: 1 << 2,
  preMask: 1 << 3, // node 4 (0-based 3)
);

const _shapeRebuildWide = _InitShape(
  nm: 3,
  nd: 1,
  steps: [1, 2, 1, 2],
  key: [1, 2, 3, 0],
  readsMask: [1 << 3, 0, 1 << 1, 1 << 2],
  reqMask: [1 << 3, 0, 0, 1 << 2],
  ancMask: 1 << 2,
  preMask: 1 << 3, // node 4 (0-based 3)
);

TemporalModel<_InitState> _buildInitialize({
  required String name,
  required _InitShape shape,
  required int maxCalls,
  required int late,
  required String fault,
  bool fair = false,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  const maxSteps = 2;
  const lateId = maxSteps + 1;
  final nm = shape.nm;
  final nd = shape.nd;
  final totalNodes = nm + nd;
  final allMembersMask = (1 << nm) - 1;

  int prereqMask(int m) {
    var mask = 0;
    for (var p = 0; p < nm; p++) {
      if (p != m &&
          shape.key[p] != 0 &&
          (shape.readsMask[m] & (1 << shape.key[p])) != 0) {
        mask |= 1 << p;
      }
    }
    return mask;
  }

  final prereqs = [for (var m = 0; m < nm; m++) prereqMask(m)];

  int settledMask(_InitState s) {
    var mask = s.startedMask;
    for (var m = 0; m < nm; m++) {
      if (s.nst[m] == _Nst.run) mask &= ~(1 << m);
    }
    return mask;
  }

  int flightMask(_InitState s) {
    var mask = 0;
    for (var m = 0; m < nm; m++) {
      if (s.nst[m] == _Nst.run) mask |= 1 << m;
    }
    return mask;
  }

  bool anyRun(_InitState s) => s.nst.any((n) => n == _Nst.run);

  bool sat(_InitState s, int n) {
    final req = shape.reqMask[n];
    for (var k = 1; k <= 3; k++) {
      if ((req & (1 << k)) == 0) continue;
      if ((shape.ancMask & (1 << k)) != 0) continue;
      var found = false;
      for (var p = 0; p < nm; p++) {
        if (p != n && shape.key[p] == k && s.hasPub(s.calls, p)) {
          found = true;
          break;
        }
      }
      if (!found) return false;
    }
    return true;
  }

  int seenMask(_InitState s, int n) {
    var mask = 0;
    for (var p = 0; p < nm; p++) {
      if (p != n &&
          shape.key[p] != 0 &&
          (shape.readsMask[n] & (1 << shape.key[p])) != 0 &&
          s.hasPub(s.calls, p)) {
        mask |= 1 << p;
      }
    }
    return mask;
  }

  bool ready(_InitState s, int m) =>
      (s.startedMask & (1 << m)) == 0 && (prereqs[m] & ~settledMask(s)) == 0;

  bool cycleStart(_InitState s) {
    if (flightMask(s) != 0 || s.startedMask == allMembersMask) return false;
    for (var m = 0; m < nm; m++) {
      if (ready(s, m)) return false;
    }
    return true;
  }

  int cycleMin(_InitState s) {
    for (var m = 0; m < nm; m++) {
      if ((s.startedMask & (1 << m)) == 0) return m;
    }
    return -1;
  }

  bool pumpPending(_InitState s) {
    if (s.phase != _InitPhase.sched ||
        s.failedMask != 0 ||
        s.startedMask == allMembersMask) {
      return false;
    }
    for (var m = 0; m < nm; m++) {
      if (ready(s, m)) return true;
    }
    return cycleStart(s);
  }

  bool eligible(_InitState s, int n) =>
      s.nst[n] == _Nst.idle && (s.rfailMask & (1 << n)) == 0 && sat(s, n);

  bool stale(_InitState s, int d) =>
      d >= nm && s.nst[d] == _Nst.act && seenMask(s, d) != s.deps[d];

  int actDepsMask(_InitState s, int n) {
    var mask = 0;
    for (var d = 0; d < totalNodes; d++) {
      if (s.nst[d] == _Nst.act &&
          (s.deps[d] & (1 << n)) != 0 &&
          !(fault == 'RebuildLosesEdge' && (s.rebuiltMask & (1 << d)) != 0)) {
        mask |= 1 << d;
      }
    }
    return mask;
  }

  int leaf(_InitState s, int n) {
    var cur = n;
    var visited = 1 << n;
    while (true) {
      final ad = actDepsMask(s, cur);
      if (ad == 0) return cur;
      var mx = -1;
      for (var d = totalNodes - 1; d >= 0; d--) {
        if ((ad & (1 << d)) != 0) {
          mx = d;
          break;
        }
      }
      if (mx == -1 || (visited & (1 << mx)) != 0) return cur;
      visited |= 1 << mx;
      cur = mx;
    }
  }

  int reach(_InitState s, int a) {
    int c1(int mMask) {
      var res = mMask;
      for (var x = 0; x < totalNodes; x++) {
        if ((mMask & (1 << x)) != 0) res |= s.deps[x];
      }
      return res;
    }

    return c1(c1(c1(s.deps[a])));
  }

  List<int> relOrder(int k) => fault == 'AcqOrder'
      ? [for (var i = 1; i <= k; i++) i]
      : [for (var i = k; i >= 1; i--) i];

  int pairBit(int n, int ep) => 1 << (n * 4 + (ep - 1));

  ({List<int> held, List<int> rel, List<List<int>> relSeq}) releaseWith(
    _InitState s,
    int n,
    Iterable<int> toks,
  ) => (
    held: _repAt(s.held, n, 0),
    rel: _relIncrementAll(s.rel, toks),
    relSeq: _repAt(s.relSeq, n, relOrder(_popcount(s.held[n]))),
  );

  ({List<int> held, List<int> rel, List<List<int>> relSeq}) releaseUpd(
    _InitState s,
    int n,
  ) {
    final toks = <int>[];
    for (var i = 1; i <= lateId; i++) {
      if ((s.held[n] & (1 << i)) != 0) {
        toks.add(_packToken(s.calls, n, s.ep[n], i));
      }
    }
    return releaseWith(s, n, toks);
  }

  int minMemberInMask(int mask) {
    for (var m = 0; m < nm; m++) {
      if ((mask & (1 << m)) != 0) return m;
    }
    return -1;
  }

  int regMask(_InitState s) {
    var mask = 0;
    for (var m = 0; m < nm; m++) {
      if (s.nst[m] != _Nst.none) mask |= 1 << m;
    }
    return mask;
  }

  final allInvariants = <AlwaysProperty<_InitState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_InitState>((s) {
        if (s.calls < 0 || s.calls > maxCalls) return false;
        for (final entry in s.rel) {
          if ((entry & 0xF) > 2) return false;
        }
        return true;
      }, label: 'TypeOK'),
    ),
    TemporalProperty.always(
      'AtomicPublication',
      prop<_InitState>((s) {
        for (final packed in s.pubs) {
          final c = packed ~/ 8;
          final n = packed % 8;
          if (c != s.calls || s.nst[n] != _Nst.act) return false;
        }
        if (s.phase == _InitPhase.failed && s.pubs.isNotEmpty) return false;
        return true;
      }, label: 'AtomicPublication'),
    ),
    TemporalProperty.always(
      'SettleBeforeRollback',
      prop<_InitState>((s) {
        if (s.phase == _InitPhase.rollback ||
            s.phase == _InitPhase.rbRecon ||
            s.phase == _InitPhase.failed) {
          return flightMask(s) == 0;
        }
        return true;
      }, label: 'SettleBeforeRollback'),
    ),
    TemporalProperty.always(
      'UniqueBinding',
      prop<_InitState>((s) {
        for (var i = 0; i < s.pubs.length; i++) {
          for (var j = i + 1; j < s.pubs.length; j++) {
            final ni = s.pubs[i] % 8;
            final nj = s.pubs[j] % 8;
            if (shape.key[ni] == shape.key[nj]) return false;
          }
        }
        return true;
      }, label: 'UniqueBinding'),
    ),
    TemporalProperty.always(
      'LeaseAccounted',
      prop<_InitState>((s) {
        for (var n = 0; n < totalNodes; n++) {
          if (s.held[n] != 0) {
            final okOwn =
                (!s.ownNode[n] && s.nst[n] == _Nst.run) ||
                (s.ownNode[n] && s.nst[n] == _Nst.act);
            if (!okOwn) return false;
          }
          for (var stepId = 1; stepId <= maxSteps; stepId++) {
            if ((s.acq[n] & (1 << stepId)) != 0) {
              final h = (s.held[n] & (1 << stepId)) != 0 ? 1 : 0;
              final r = _relCount(
                s.rel,
                _packToken(s.calls, n, s.ep[n], stepId),
              );
              if (h + r != 1) return false;
            }
          }
        }
        for (var n = 0; n < totalNodes; n++) {
          for (var e = 1; e <= 4; e++) {
            if ((s.lacqMask & pairBit(n, e)) != 0) {
              final p = s.pend[n] == e ? 1 : 0;
              final r = _relCount(s.rel, _packToken(s.calls, n, e, lateId));
              if (p + r != 1) return false;
            }
          }
        }
        if (s.phase == _InitPhase.failed) {
          for (var n = 0; n < totalNodes; n++) {
            if (s.held[n] != 0 && (n < nm || s.nst[n] != _Nst.act)) {
              return false;
            }
          }
        }
        return true;
      }, label: 'LeaseAccounted'),
    ),
    TemporalProperty.always(
      'ReleaseAtMostOnce',
      prop<_InitState>((s) {
        for (final entry in s.rel) {
          if ((entry & 0xF) > 1) return false;
        }
        return true;
      }, label: 'rel[t] <= 1'),
    ),
    TemporalProperty.always(
      'ReverseAcquisition',
      prop<_InitState>((s) {
        for (var n = 0; n < totalNodes; n++) {
          final seq = s.relSeq[n];
          for (var i = 0; i + 1 < seq.length; i++) {
            if (seq[i] <= seq[i + 1]) return false;
          }
        }
        return true;
      }, label: 'ReverseAcquisition'),
    ),
    TemporalProperty.always(
      'DependentFirst',
      prop<_InitState>((s) {
        var activeMask = 0;
        for (var n = 0; n < totalNodes; n++) {
          if (s.nst[n] == _Nst.act) activeMask |= 1 << n;
        }
        for (var n = 0; n < totalNodes; n++) {
          if (s.nst[n] == _Nst.act && (s.deps[n] & ~activeMask) != 0) {
            return false;
          }
        }
        return true;
      }, label: 'DependentFirst'),
    ),
    TemporalProperty.always(
      'ReverseDeclaration',
      prop<_InitState>((s) {
        for (var i = 0; i < s.rbLog.length; i++) {
          for (var j = i + 1; j < s.rbLog.length; j++) {
            final ri = s.rbLog[i];
            final rj = s.rbLog[j];
            if (ri < rj && rj < nm) {
              if ((reach(s, ri) & (1 << rj)) == 0) return false;
            }
          }
        }
        return true;
      }, label: 'ReverseDeclaration'),
    ),
    TemporalProperty.always(
      'PublishersFirst',
      prop<_InitState>((s) {
        if (s.phase != _InitPhase.sched) return true;
        final nonCycle = s.startedMask & ~s.viaCycleMask;
        final fl = flightMask(s);
        for (var m = 0; m < nm; m++) {
          if ((nonCycle & (1 << m)) == 0) continue;
          final pr = prereqs[m];
          if ((pr & ~s.startedMask) != 0) return false;
          if ((pr & fl) != 0) return false;
        }
        return true;
      }, label: 'PublishersFirst'),
    ),
    TemporalProperty.always(
      'NoStartAfterFailure',
      prop<_InitState>((s) => s.lateStartMask == 0, label: 'lateStart = {}'),
    ),
    TemporalProperty.always(
      'WokenDormantAfterRollback',
      prop<_InitState>((s) {
        if (s.phase != _InitPhase.rbRecon && s.phase != _InitPhase.failed) {
          return true;
        }
        for (var d = nm; d < totalNodes; d++) {
          if ((s.nst[d] == _Nst.act || s.nst[d] == _Nst.run) &&
              s.deps[d] != 0) {
            return false;
          }
          if (s.nst[d] == _Nst.idle && s.held[d] != 0) return false;
        }
        return true;
      }, label: 'WokenDormantAfterRollback'),
    ),
    TemporalProperty.always(
      'RethrowFirstDeclared',
      prop<_InitState>((s) {
        if (s.phase == _InitPhase.rollback ||
            s.phase == _InitPhase.rbRecon ||
            s.phase == _InitPhase.failed) {
          return s.thrown == minMemberInMask(s.failedMask);
        }
        return true;
      }, label: 'thrown = Min(failed)'),
    ),
    TemporalProperty.always(
      'ScopeOutcome',
      prop<_InitState>((s) {
        if (s.phase == _InitPhase.failed) {
          if (s.failedMask == 0) return false;
          for (var m = 0; m < nm; m++) {
            if (s.nst[m] != _Nst.none) return false;
          }
        }
        if (s.phase == _InitPhase.ok) {
          if (s.failedMask != 0) return false;
          for (var m = 0; m < nm; m++) {
            if (s.nst[m] != _Nst.idle && s.nst[m] != _Nst.act) return false;
          }
        }
        if (s.phase == _InitPhase.ok || s.phase == _InitPhase.failed) {
          if (anyRun(s)) return false;
          for (var n = 0; n < totalNodes; n++) {
            if (eligible(s, n)) return false;
          }
          for (var d = nm; d < totalNodes; d++) {
            if (stale(s, d)) return false;
          }
        }
        return true;
      }, label: 'ScopeOutcome'),
    ),
    TemporalProperty.always(
      'ClosedActivation',
      prop<_InitState>((s) {
        for (var n = 0; n < totalNodes; n++) {
          for (var e = 1; e <= 4; e++) {
            if ((s.stgMask & pairBit(n, e)) != 0) {
              if (s.nst[n] != _Nst.run || e != s.ep[n]) return false;
            }
          }
          if ((s.held[n] & ~s.acq[n]) != 0) return false;
        }
        return true;
      }, label: 'ClosedActivation'),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_InitState>(
    name: name,
    initialStates: [
      _InitState(
        phase: _InitPhase.declared,
        calls: 0,
        nst: [
          for (var n = 0; n < totalNodes; n++)
            if ((shape.preMask & (1 << n)) != 0)
              _Nst.act
            else if (n >= nm)
              _Nst.idle
            else
              _Nst.none,
        ],
        held: [
          for (var n = 0; n < totalNodes; n++)
            (shape.preMask & (1 << n)) != 0
                ? (((1 << shape.steps[n]) - 1) << 1)
                : 0,
        ],
        ownNode: [
          for (var n = 0; n < totalNodes; n++) (shape.preMask & (1 << n)) != 0,
        ],
        acq: [
          for (var n = 0; n < totalNodes; n++)
            (shape.preMask & (1 << n)) != 0
                ? (((1 << shape.steps[n]) - 1) << 1)
                : 0,
        ],
        rel: const [],
        relSeq: List<List<int>>.filled(totalNodes, const []),
        startedMask: 0,
        viaCycleMask: 0,
        failedMask: 0,
        failSeq: const [],
        rfailMask: 0,
        pubs: const [],
        deps: List<int>.filled(totalNodes, 0),
        thrown: -1,
        rbLog: const [],
        lateStartMask: 0,
        ep: [
          for (var n = 0; n < totalNodes; n++)
            (shape.preMask & (1 << n)) != 0 ? 1 : 0,
        ],
        rebuiltMask: 0,
        stgMask: 0,
        pend: List<int>.filled(totalNodes, 0),
        lacqMask: 0,
        reqs: 0,
      ),
    ],
    actions: [
      ModelAction<_InitState>.deterministic(
        name: 'Create',
        guard: (s) =>
            (s.phase == _InitPhase.declared || s.phase == _InitPhase.failed) &&
            s.calls < maxCalls &&
            s.allLanded,
        step: (s) {
          bool fresh(int n) => n < nm || s.nst[n] != _Nst.act;
          return _InitState(
            phase: _InitPhase.sched,
            calls: s.calls + 1,
            nst: [
              for (var n = 0; n < totalNodes; n++)
                n < nm ? _Nst.idle : s.nst[n],
            ],
            held: [
              for (var n = 0; n < totalNodes; n++) fresh(n) ? 0 : s.held[n],
            ],
            ownNode: [
              for (var n = 0; n < totalNodes; n++)
                fresh(n) ? false : s.ownNode[n],
            ],
            acq: [for (var n = 0; n < totalNodes; n++) fresh(n) ? 0 : s.acq[n]],
            rel: s.rel,
            relSeq: [
              for (var n = 0; n < totalNodes; n++)
                fresh(n) ? const [] : s.relSeq[n],
            ],
            startedMask: 0,
            viaCycleMask: 0,
            failedMask: 0,
            failSeq: const [],
            rfailMask: 0,
            pubs: s.pubs,
            deps: [
              for (var n = 0; n < totalNodes; n++) fresh(n) ? 0 : s.deps[n],
            ],
            thrown: -1,
            rbLog: const [],
            lateStartMask: 0,
            ep: [for (var n = 0; n < totalNodes; n++) fresh(n) ? 0 : 1],
            rebuiltMask: 0,
            stgMask: 0,
            pend: s.pend,
            lacqMask: 0,
            reqs: 0,
          );
        },
      ),
      for (var m = 0; m < nm; m++)
        ModelAction<_InitState>(
          name: 'Start:${m + 1}',
          guard: (s) {
            if (s.phase != _InitPhase.sched ||
                (s.startedMask & (1 << m)) != 0) {
              return false;
            }
            if (s.failedMask == 0) {
              if (ready(s, m)) return true;
              if (cycleStart(s) && m == cycleMin(s)) return true;
              return fault == 'EarlyStart';
            }
            return fault == 'StartAfterFailure' && ready(s, m);
          },
          step: (s) {
            final isCycle =
                s.failedMask == 0 && !ready(s, m) && fault != 'EarlyStart';
            final doRun = sat(s, m);
            return [
              _InitState(
                phase: s.phase,
                calls: s.calls,
                nst: doRun ? _repAt(s.nst, m, _Nst.run) : s.nst,
                held: doRun ? _repAt(s.held, m, 0) : s.held,
                ownNode: doRun ? _repAt(s.ownNode, m, false) : s.ownNode,
                acq: doRun ? _repAt(s.acq, m, 0) : s.acq,
                rel: s.rel,
                relSeq: doRun ? _repAt(s.relSeq, m, const []) : s.relSeq,
                startedMask: s.startedMask | (1 << m),
                viaCycleMask: isCycle
                    ? (s.viaCycleMask | (1 << m))
                    : s.viaCycleMask,
                failedMask: s.failedMask,
                failSeq: s.failSeq,
                rfailMask: s.rfailMask,
                pubs: s.pubs,
                deps: doRun ? _repAt(s.deps, m, seenMask(s, m)) : s.deps,
                thrown: s.thrown,
                rbLog: s.rbLog,
                lateStartMask: s.failedMask != 0
                    ? (s.lateStartMask | (1 << m))
                    : s.lateStartMask,
                ep: doRun ? _repAt(s.ep, m, s.ep[m] + 1) : s.ep,
                rebuiltMask: s.rebuiltMask,
                stgMask: s.stgMask,
                pend: s.pend,
                lacqMask: s.lacqMask,
                reqs: s.reqs,
              ),
            ];
          },
        ),
      for (var n = 0; n < totalNodes; n++)
        ModelAction<_InitState>.deterministic(
          name: 'Acquire:${n + 1}',
          guard: (s) =>
              s.nst[n] == _Nst.run &&
              !pumpPending(s) &&
              _popcount(s.acq[n]) < shape.steps[n],
          step: (s) {
            final stepId = _popcount(s.acq[n]) + 1;
            final bit = 1 << stepId;
            final pubEarly =
                fault == 'PublishEarly' && stepId == 1 && shape.key[n] != 0;
            return _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: s.nst,
              held: _repAt(s.held, n, s.held[n] | bit),
              ownNode: s.ownNode,
              acq: _repAt(s.acq, n, s.acq[n] | bit),
              rel: s.rel,
              relSeq: s.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: s.failedMask,
              failSeq: s.failSeq,
              rfailMask: s.rfailMask,
              pubs: pubEarly ? [...s.pubs, s.calls * 8 + n] : s.pubs,
              deps: s.deps,
              thrown: s.thrown,
              rbLog: s.rbLog,
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask,
              stgMask: s.stgMask,
              pend: s.pend,
              lacqMask: s.lacqMask,
              reqs: s.reqs,
            );
          },
        ),
      for (var n = 0; n < totalNodes; n++)
        ModelAction<_InitState>.deterministic(
          name: 'Commit:${n + 1}',
          guard: (s) =>
              s.nst[n] == _Nst.run &&
              !pumpPending(s) &&
              _popcount(s.acq[n]) == shape.steps[n],
          step: (s) {
            var nextStg = s.stgMask;
            for (var e = 1; e <= 4; e++) {
              nextStg &= ~pairBit(n, e);
            }
            return _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: _repAt(s.nst, n, _Nst.act),
              held: s.held,
              ownNode: _repAt(s.ownNode, n, true),
              acq: s.acq,
              rel: s.rel,
              relSeq: s.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: s.failedMask,
              failSeq: s.failSeq,
              rfailMask: s.rfailMask,
              pubs: shape.key[n] != 0 ? [...s.pubs, s.calls * 8 + n] : s.pubs,
              deps: s.deps,
              thrown: s.thrown,
              rbLog: s.rbLog,
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask,
              stgMask: nextStg,
              pend: s.pend,
              lacqMask: s.lacqMask,
              reqs: s.reqs,
            );
          },
        ),
      for (var n = 0; n < totalNodes; n++)
        ModelAction<_InitState>.deterministic(
          name: 'Fail:${n + 1}',
          guard: (s) => s.nst[n] == _Nst.run && !pumpPending(s),
          step: (s) {
            var nextStg = s.stgMask;
            for (var e = 1; e <= 4; e++) {
              nextStg &= ~pairBit(n, e);
            }
            final drop = fault == 'DropLease';
            final r = drop ? null : releaseUpd(s, n);
            final inRecon =
                s.phase == _InitPhase.recon || s.phase == _InitPhase.rbRecon;
            return _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: _repAt(s.nst, n, _Nst.idle),
              held: drop ? _repAt(s.held, n, 0) : r!.held,
              ownNode: s.ownNode,
              acq: s.acq,
              rel: drop ? s.rel : r!.rel,
              relSeq: drop ? s.relSeq : r!.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: n < nm ? (s.failedMask | (1 << n)) : s.failedMask,
              failSeq: n < nm ? [...s.failSeq, n] : s.failSeq,
              rfailMask: inRecon ? (s.rfailMask | (1 << n)) : s.rfailMask,
              pubs: s.pubs,
              deps: s.deps,
              thrown: s.thrown,
              rbLog: s.rbLog,
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask,
              stgMask: nextStg,
              pend: s.pend,
              lacqMask: s.lacqMask,
              reqs: s.reqs,
            );
          },
        ),
      ModelAction<_InitState>.deterministic(
        name: 'EndSched',
        guard: (s) =>
            s.phase == _InitPhase.sched &&
            s.failedMask == 0 &&
            s.startedMask == allMembersMask &&
            flightMask(s) == 0,
        step: (s) => _InitState(
          phase: _InitPhase.recon,
          calls: s.calls,
          nst: s.nst,
          held: s.held,
          ownNode: s.ownNode,
          acq: s.acq,
          rel: s.rel,
          relSeq: s.relSeq,
          startedMask: s.startedMask,
          viaCycleMask: s.viaCycleMask,
          failedMask: s.failedMask,
          failSeq: s.failSeq,
          rfailMask: 0,
          pubs: s.pubs,
          deps: s.deps,
          thrown: s.thrown,
          rbLog: s.rbLog,
          lateStartMask: s.lateStartMask,
          ep: s.ep,
          rebuiltMask: s.rebuiltMask,
          stgMask: s.stgMask,
          pend: s.pend,
          lacqMask: s.lacqMask,
          reqs: s.reqs,
        ),
      ),
      ModelAction<_InitState>.deterministic(
        name: 'BeginRollback',
        guard: (s) =>
            s.phase == _InitPhase.sched &&
            s.failedMask != 0 &&
            (flightMask(s) == 0 || fault == 'EarlyRollback'),
        step: (s) => _InitState(
          phase: _InitPhase.rollback,
          calls: s.calls,
          nst: s.nst,
          held: s.held,
          ownNode: s.ownNode,
          acq: s.acq,
          rel: s.rel,
          relSeq: s.relSeq,
          startedMask: s.startedMask,
          viaCycleMask: s.viaCycleMask,
          failedMask: s.failedMask,
          failSeq: s.failSeq,
          rfailMask: s.rfailMask,
          pubs: s.pubs,
          deps: s.deps,
          thrown: fault == 'RethrowEarliest'
              ? s.failSeq.first
              : minMemberInMask(s.failedMask),
          rbLog: s.rbLog,
          lateStartMask: s.lateStartMask,
          ep: s.ep,
          rebuiltMask: s.rebuiltMask,
          stgMask: s.stgMask,
          pend: s.pend,
          lacqMask: s.lacqMask,
          reqs: s.reqs,
        ),
      ),
      for (var n = 0; n < totalNodes; n++)
        ModelAction<_InitState>.deterministic(
          name: 'ReconBegin:${n + 1}',
          guard: (s) =>
              (s.phase == _InitPhase.recon || s.phase == _InitPhase.rbRecon) &&
              !anyRun(s) &&
              eligible(s, n),
          step: (s) => _InitState(
            phase: s.phase,
            calls: s.calls,
            nst: _repAt(s.nst, n, _Nst.run),
            held: _repAt(s.held, n, 0),
            ownNode: _repAt(s.ownNode, n, false),
            acq: _repAt(s.acq, n, 0),
            rel: s.rel,
            relSeq: _repAt(s.relSeq, n, const []),
            startedMask: s.startedMask,
            viaCycleMask: s.viaCycleMask,
            failedMask: s.failedMask,
            failSeq: s.failSeq,
            rfailMask: s.rfailMask,
            pubs: s.pubs,
            deps: _repAt(s.deps, n, seenMask(s, n)),
            thrown: s.thrown,
            rbLog: s.rbLog,
            lateStartMask: s.lateStartMask,
            ep: _repAt(s.ep, n, s.ep[n] + 1),
            rebuiltMask: s.rebuiltMask,
            stgMask: s.stgMask,
            pend: s.pend,
            lacqMask: s.lacqMask,
            reqs: s.reqs,
          ),
        ),
      for (var d = nm; d < totalNodes; d++)
        ModelAction<_InitState>.deterministic(
          name: 'Rebuild:${d + 1}',
          guard: (s) =>
              (s.phase == _InitPhase.recon || s.phase == _InitPhase.rbRecon) &&
              !anyRun(s) &&
              fault != 'SkipRebuild' &&
              stale(s, d),
          step: (s) {
            final r = releaseUpd(s, d);
            return _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: _repAt(s.nst, d, _Nst.idle),
              held: r.held,
              ownNode: s.ownNode,
              acq: s.acq,
              rel: r.rel,
              relSeq: r.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: s.failedMask,
              failSeq: s.failSeq,
              rfailMask: s.rfailMask,
              pubs: s.pubs,
              deps: _repAt(s.deps, d, 0),
              thrown: s.thrown,
              rbLog: s.rbLog,
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask | (1 << d),
              stgMask: s.stgMask,
              pend: s.pend,
              lacqMask: s.lacqMask,
              reqs: s.reqs,
            );
          },
        ),
      ModelAction<_InitState>.deterministic(
        name: 'ReconDone',
        guard: (s) {
          if ((s.phase != _InitPhase.recon && s.phase != _InitPhase.rbRecon) ||
              anyRun(s)) {
            return false;
          }
          for (var n = 0; n < totalNodes; n++) {
            if (eligible(s, n)) return false;
          }
          if (fault != 'SkipRebuild') {
            for (var d = nm; d < totalNodes; d++) {
              if (stale(s, d)) return false;
            }
          }
          return true;
        },
        step: (s) {
          final _InitPhase nextPhase;
          var nextThrown = s.thrown;
          if (s.phase == _InitPhase.recon) {
            if (s.failedMask == 0) {
              nextPhase = _InitPhase.ok;
            } else {
              nextPhase = _InitPhase.rollback;
              nextThrown = fault == 'RethrowEarliest'
                  ? s.failSeq.first
                  : minMemberInMask(s.failedMask);
            }
          } else {
            nextPhase = _InitPhase.failed;
          }
          return _InitState(
            phase: nextPhase,
            calls: s.calls,
            nst: s.nst,
            held: s.held,
            ownNode: s.ownNode,
            acq: s.acq,
            rel: s.rel,
            relSeq: s.relSeq,
            startedMask: s.startedMask,
            viaCycleMask: s.viaCycleMask,
            failedMask: s.failedMask,
            failSeq: s.failSeq,
            rfailMask: s.rfailMask,
            pubs: s.pubs,
            deps: s.deps,
            thrown: nextThrown,
            rbLog: s.rbLog,
            lateStartMask: s.lateStartMask,
            ep: s.ep,
            rebuiltMask: s.rebuiltMask,
            stgMask: s.stgMask,
            pend: s.pend,
            lacqMask: s.lacqMask,
            reqs: s.reqs,
          );
        },
      ),
      ModelAction<_InitState>.deterministic(
        name: 'RbStep',
        guard: (s) => s.phase == _InitPhase.rollback && regMask(s) != 0,
        step: (s) {
          final reg = regMask(s);
          var t = -1;
          if (fault == 'DeclOrder') {
            t = minMemberInMask(reg);
          } else {
            for (var m = nm - 1; m >= 0; m--) {
              if ((reg & (1 << m)) != 0) {
                t = m;
                break;
              }
            }
          }
          final r = fault == 'SkipDependents' ? t : leaf(s, t);
          if (s.nst[t] == _Nst.act) {
            final toks = <int>[];
            for (var i = 1; i <= lateId; i++) {
              if ((s.held[r] & (1 << i)) != 0) {
                toks.add(_packToken(s.calls, r, s.ep[r], i));
              }
            }
            if (fault == 'ReleaseRebuilt' && (s.rebuiltMask & (1 << r)) != 0) {
              for (var i = 1; i <= shape.steps[r]; i++) {
                toks.add(_packToken(s.calls, r, s.ep[r] - 1, i));
              }
            }
            final relRes = releaseWith(s, r, toks);
            final rmPub = s.calls * 8 + r;
            return _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: _repAt(s.nst, r, r == t ? _Nst.none : _Nst.idle),
              held: relRes.held,
              ownNode: s.ownNode,
              acq: s.acq,
              rel: relRes.rel,
              relSeq: relRes.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: s.failedMask,
              failSeq: s.failSeq,
              rfailMask: s.rfailMask,
              pubs: [
                for (final p in s.pubs)
                  if (p != rmPub) p,
              ],
              deps: s.deps,
              thrown: s.thrown,
              rbLog: [...s.rbLog, r],
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask,
              stgMask: s.stgMask,
              pend: s.pend,
              lacqMask: s.lacqMask,
              reqs: s.reqs,
            );
          }
          var nextRel = s.rel;
          if (fault == 'DoubleRelease' && (s.failedMask & (1 << t)) != 0) {
            final toks = <int>[];
            for (var stepId = 1; stepId <= maxSteps; stepId++) {
              if ((s.acq[t] & (1 << stepId)) != 0) {
                toks.add(_packToken(s.calls, t, s.ep[t], stepId));
              }
            }
            nextRel = _relIncrementAll(s.rel, toks);
          }
          return _InitState(
            phase: s.phase,
            calls: s.calls,
            nst: _repAt(s.nst, t, _Nst.none),
            held: s.held,
            ownNode: s.ownNode,
            acq: s.acq,
            rel: nextRel,
            relSeq: s.relSeq,
            startedMask: s.startedMask,
            viaCycleMask: s.viaCycleMask,
            failedMask: s.failedMask,
            failSeq: s.failSeq,
            rfailMask: s.rfailMask,
            pubs: s.pubs,
            deps: s.deps,
            thrown: s.thrown,
            rbLog: s.rbLog,
            lateStartMask: s.lateStartMask,
            ep: s.ep,
            rebuiltMask: s.rebuiltMask,
            stgMask: s.stgMask,
            pend: s.pend,
            lacqMask: s.lacqMask,
            reqs: s.reqs,
          );
        },
      ),
      ModelAction<_InitState>.deterministic(
        name: 'RbDone',
        guard: (s) => s.phase == _InitPhase.rollback && regMask(s) == 0,
        step: (s) => _InitState(
          phase: _InitPhase.rbRecon,
          calls: s.calls,
          nst: s.nst,
          held: s.held,
          ownNode: s.ownNode,
          acq: s.acq,
          rel: s.rel,
          relSeq: s.relSeq,
          startedMask: s.startedMask,
          viaCycleMask: s.viaCycleMask,
          failedMask: s.failedMask,
          failSeq: s.failSeq,
          rfailMask: 0,
          pubs: s.pubs,
          deps: s.deps,
          thrown: s.thrown,
          rbLog: s.rbLog,
          lateStartMask: s.lateStartMask,
          ep: s.ep,
          rebuiltMask: s.rebuiltMask,
          stgMask: s.stgMask,
          pend: s.pend,
          lacqMask: s.lacqMask,
          reqs: s.reqs,
        ),
      ),
      if (late > 0) ...[
        for (var n = 0; n < totalNodes; n++)
          ModelAction<_InitState>.deterministic(
            name: 'StartLate:${n + 1}',
            guard: (s) =>
                s.reqs < late &&
                s.nst[n] == _Nst.run &&
                !pumpPending(s) &&
                s.pend[n] == 0 &&
                (s.lacqMask & pairBit(n, s.ep[n])) == 0,
            step: (s) => _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: s.nst,
              held: s.held,
              ownNode: s.ownNode,
              acq: s.acq,
              rel: s.rel,
              relSeq: s.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: s.failedMask,
              failSeq: s.failSeq,
              rfailMask: s.rfailMask,
              pubs: s.pubs,
              deps: s.deps,
              thrown: s.thrown,
              rbLog: s.rbLog,
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask,
              stgMask: s.stgMask,
              pend: _repAt(s.pend, n, s.ep[n]),
              lacqMask: s.lacqMask | pairBit(n, s.ep[n]),
              reqs: s.reqs + 1,
            ),
          ),
        for (var n = 0; n < totalNodes; n++)
          ModelAction<_InitState>.deterministic(
            name: 'LandLease:${n + 1}',
            guard: (s) =>
                s.pend[n] != 0 && (s.nst[n] != _Nst.run || s.pend[n] < s.ep[n]),
            step: (s) {
              var nextHeld = s.held;
              var nextRel = s.rel;
              if (fault == 'MutateAfterClose') {
                nextHeld = _repAt(s.held, n, s.held[n] | (1 << lateId));
              } else if (fault != 'LateLeak') {
                nextRel = _relIncrementAll(s.rel, [
                  _packToken(s.calls, n, s.pend[n], lateId),
                ]);
              }
              return _InitState(
                phase: s.phase,
                calls: s.calls,
                nst: s.nst,
                held: nextHeld,
                ownNode: s.ownNode,
                acq: s.acq,
                rel: nextRel,
                relSeq: s.relSeq,
                startedMask: s.startedMask,
                viaCycleMask: s.viaCycleMask,
                failedMask: s.failedMask,
                failSeq: s.failSeq,
                rfailMask: s.rfailMask,
                pubs: s.pubs,
                deps: s.deps,
                thrown: s.thrown,
                rbLog: s.rbLog,
                lateStartMask: s.lateStartMask,
                ep: s.ep,
                rebuiltMask: s.rebuiltMask,
                stgMask: s.stgMask,
                pend: _repAt(s.pend, n, 0),
                lacqMask: s.lacqMask,
                reqs: s.reqs,
              );
            },
          ),
        for (var n = 0; n < totalNodes; n++)
          ModelAction<_InitState>.deterministic(
            name: 'Stage:${n + 1}',
            guard: (s) =>
                s.nst[n] == _Nst.run &&
                !pumpPending(s) &&
                shape.key[n] != 0 &&
                (s.stgMask & pairBit(n, s.ep[n])) == 0,
            step: (s) => _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: s.nst,
              held: s.held,
              ownNode: s.ownNode,
              acq: s.acq,
              rel: s.rel,
              relSeq: s.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: s.failedMask,
              failSeq: s.failSeq,
              rfailMask: s.rfailMask,
              pubs: s.pubs,
              deps: s.deps,
              thrown: s.thrown,
              rbLog: s.rbLog,
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask,
              stgMask: s.stgMask | pairBit(n, s.ep[n]),
              pend: s.pend,
              lacqMask: s.lacqMask,
              reqs: s.reqs,
            ),
          ),
        for (var n = 0; n < totalNodes; n++)
          ModelAction.nondet<_InitState, int>(
            name: 'LateStage:${n + 1}',
            guard: (s) => s.reqs < late,
            choices: (s) => [
              for (var e = 1; e <= s.ep[n]; e++)
                if (s.nst[n] != _Nst.run || e < s.ep[n]) e,
            ],
            step: (s, e) => _InitState(
              phase: s.phase,
              calls: s.calls,
              nst: s.nst,
              held: s.held,
              ownNode: s.ownNode,
              acq: s.acq,
              rel: s.rel,
              relSeq: s.relSeq,
              startedMask: s.startedMask,
              viaCycleMask: s.viaCycleMask,
              failedMask: s.failedMask,
              failSeq: s.failSeq,
              rfailMask: s.rfailMask,
              pubs: s.pubs,
              deps: s.deps,
              thrown: s.thrown,
              rbLog: s.rbLog,
              lateStartMask: s.lateStartMask,
              ep: s.ep,
              rebuiltMask: s.rebuiltMask,
              stgMask: fault == 'StageAfterClose'
                  ? (s.stgMask | pairBit(n, e))
                  : s.stgMask,
              pend: s.pend,
              lacqMask: s.lacqMask,
              reqs: s.reqs + 1,
            ),
          ),
      ],
    ],
    fairness: fair
        ? [FairnessConstraint.weakFairMatching('Next', (_) => true)]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            TemporalProperty.leadsTo(
              'InitializeCompletes',
              prop<_InitState>((s) => s.phase.isRunning, label: 'Running'),
              prop<_InitState>(
                (s) => s.phase == _InitPhase.ok || s.phase == _InitPhase.failed,
                label: 'ok_or_failed',
              ),
            ),
          ]
        : const [],
    isTerminalState: (s) =>
        (s.phase == _InitPhase.ok ||
            (s.phase == _InitPhase.failed && s.calls == maxCalls)) &&
        s.allLanded,
    checkDeadlock: true,
  );
}

// Top-level scenario builders (32 scenarios)
TemporalModel<_InitState> _initConforming() => _buildInitialize(
  name: 'InitConforming',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingWake() => _buildInitialize(
  name: 'InitConformingWake',
  shape: _shapeWake,
  maxCalls: 1,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingRetry() => _buildInitialize(
  name: 'InitConformingRetry',
  shape: _shapeParallel,
  maxCalls: 2,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingWakeRetry() => _buildInitialize(
  name: 'InitConformingWakeRetry',
  shape: _shapeWake,
  maxCalls: 2,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingWide() => _buildInitialize(
  name: 'InitConformingWide',
  shape: _shapeParallelWide,
  maxCalls: 1,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingWakeWide() => _buildInitialize(
  name: 'InitConformingWakeWide',
  shape: _shapeWakeWide,
  maxCalls: 2,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initProgress() => _buildInitialize(
  name: 'InitProgress',
  shape: _shapeWake,
  maxCalls: 1,
  late: 0,
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_InitState> _initProgressModules() => _buildInitialize(
  name: 'InitProgressModules',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_InitState> _initConformingRebuild() => _buildInitialize(
  name: 'InitConformingRebuild',
  shape: _shapeRebuild,
  maxCalls: 1,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingRebuildRetry() => _buildInitialize(
  name: 'InitConformingRebuildRetry',
  shape: _shapeRebuild,
  maxCalls: 2,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingRebuildWide() => _buildInitialize(
  name: 'InitConformingRebuildWide',
  shape: _shapeRebuildWide,
  maxCalls: 1,
  late: 0,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingRebuildLate() => _buildInitialize(
  name: 'InitConformingRebuildLate',
  shape: _shapeRebuild,
  maxCalls: 1,
  late: 2,
  fault: 'none',
);

TemporalModel<_InitState> _initConformingClosed() => _buildInitialize(
  name: 'InitConformingClosed',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 2,
  fault: 'none',
);

TemporalModel<_InitState> _initProgressRebuild() => _buildInitialize(
  name: 'InitProgressRebuild',
  shape: _shapeRebuild,
  maxCalls: 1,
  late: 0,
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_InitState> _initProgressClosed() => _buildInitialize(
  name: 'InitProgressClosed',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 2,
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_InitState> _initNegEarlyRollback() => _buildInitialize(
  name: 'InitNegEarlyRollback',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'EarlyRollback',
  onlyInvariants: const {'SettleBeforeRollback'},
);

TemporalModel<_InitState> _initNegPublishEarly() => _buildInitialize(
  name: 'InitNegPublishEarly',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'PublishEarly',
  onlyInvariants: const {'AtomicPublication'},
);

TemporalModel<_InitState> _initNegAcqOrder() => _buildInitialize(
  name: 'InitNegAcqOrder',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'AcqOrder',
  onlyInvariants: const {'ReverseAcquisition'},
);

TemporalModel<_InitState> _initNegEarlyStart() => _buildInitialize(
  name: 'InitNegEarlyStart',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'EarlyStart',
  onlyInvariants: const {'PublishersFirst'},
);

TemporalModel<_InitState> _initNegStartAfterFailure() => _buildInitialize(
  name: 'InitNegStartAfterFailure',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'StartAfterFailure',
  onlyInvariants: const {'NoStartAfterFailure'},
);

TemporalModel<_InitState> _initNegSkipDependents() => _buildInitialize(
  name: 'InitNegSkipDependents',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'SkipDependents',
  onlyInvariants: const {'DependentFirst'},
);

TemporalModel<_InitState> _initNegSkipDependentsWake() => _buildInitialize(
  name: 'InitNegSkipDependentsWake',
  shape: _shapeWake,
  maxCalls: 1,
  late: 0,
  fault: 'SkipDependents',
  onlyInvariants: const {'WokenDormantAfterRollback'},
);

TemporalModel<_InitState> _initNegDoubleRelease() => _buildInitialize(
  name: 'InitNegDoubleRelease',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'DoubleRelease',
  onlyInvariants: const {'ReleaseAtMostOnce'},
);

TemporalModel<_InitState> _initNegDropLease() => _buildInitialize(
  name: 'InitNegDropLease',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'DropLease',
  onlyInvariants: const {'LeaseAccounted'},
);

TemporalModel<_InitState> _initNegDeclOrder() => _buildInitialize(
  name: 'InitNegDeclOrder',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'DeclOrder',
  onlyInvariants: const {'ReverseDeclaration'},
);

TemporalModel<_InitState> _initNegRethrowEarliest() => _buildInitialize(
  name: 'InitNegRethrowEarliest',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 0,
  fault: 'RethrowEarliest',
  onlyInvariants: const {'RethrowFirstDeclared'},
);

TemporalModel<_InitState> _initNegSkipRebuild() => _buildInitialize(
  name: 'InitNegSkipRebuild',
  shape: _shapeRebuild,
  maxCalls: 1,
  late: 0,
  fault: 'SkipRebuild',
  onlyInvariants: const {'ScopeOutcome'},
);

TemporalModel<_InitState> _initNegReleaseRebuilt() => _buildInitialize(
  name: 'InitNegReleaseRebuilt',
  shape: _shapeRebuild,
  maxCalls: 1,
  late: 0,
  fault: 'ReleaseRebuilt',
  onlyInvariants: const {'ReleaseAtMostOnce'},
);

TemporalModel<_InitState> _initNegRebuildLosesEdge() => _buildInitialize(
  name: 'InitNegRebuildLosesEdge',
  shape: _shapeRebuild,
  maxCalls: 1,
  late: 0,
  fault: 'RebuildLosesEdge',
  onlyInvariants: const {'DependentFirst'},
);

TemporalModel<_InitState> _initNegMutateAfterClose() => _buildInitialize(
  name: 'InitNegMutateAfterClose',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 2,
  fault: 'MutateAfterClose',
  onlyInvariants: const {'ClosedActivation'},
);

TemporalModel<_InitState> _initNegStageAfterClose() => _buildInitialize(
  name: 'InitNegStageAfterClose',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 2,
  fault: 'StageAfterClose',
  onlyInvariants: const {'ClosedActivation'},
);

TemporalModel<_InitState> _initNegLateLeak() => _buildInitialize(
  name: 'InitNegLateLeak',
  shape: _shapeParallel,
  maxCalls: 1,
  late: 2,
  fault: 'LateLeak',
  onlyInvariants: const {'LeaseAccounted'},
);

void main() {
  test('Initialize.tla — 32/32 scenarios via verifySuiteParallel', () async {
    final scenarios = <ModelScenario<_InitState>>[
      ModelScenario.pass(name: 'InitConforming', buildModel: _initConforming),
      ModelScenario.pass(
        name: 'InitConformingWake',
        buildModel: _initConformingWake,
      ),
      ModelScenario.pass(
        name: 'InitConformingRetry',
        buildModel: _initConformingRetry,
      ),
      ModelScenario.pass(
        name: 'InitConformingWakeRetry',
        buildModel: _initConformingWakeRetry,
      ),
      ModelScenario.pass(
        name: 'InitConformingWide',
        buildModel: _initConformingWide,
      ),
      ModelScenario.pass(
        name: 'InitConformingWakeWide',
        buildModel: _initConformingWakeWide,
      ),
      ModelScenario.pass(name: 'InitProgress', buildModel: _initProgress),
      ModelScenario.pass(
        name: 'InitProgressModules',
        buildModel: _initProgressModules,
      ),
      ModelScenario.pass(
        name: 'InitConformingRebuild',
        buildModel: _initConformingRebuild,
      ),
      ModelScenario.pass(
        name: 'InitConformingRebuildRetry',
        buildModel: _initConformingRebuildRetry,
      ),
      ModelScenario.pass(
        name: 'InitConformingRebuildWide',
        buildModel: _initConformingRebuildWide,
      ),
      ModelScenario.pass(
        name: 'InitConformingRebuildLate',
        buildModel: _initConformingRebuildLate,
      ),
      ModelScenario.pass(
        name: 'InitConformingClosed',
        buildModel: _initConformingClosed,
      ),
      ModelScenario.pass(
        name: 'InitProgressRebuild',
        buildModel: _initProgressRebuild,
      ),
      ModelScenario.pass(
        name: 'InitProgressClosed',
        buildModel: _initProgressClosed,
      ),
      ModelScenario.negative(
        name: 'InitNegEarlyRollback',
        buildModel: _initNegEarlyRollback,
        expectation: ModelExpectation.violatesInvariant('SettleBeforeRollback'),
      ),
      ModelScenario.negative(
        name: 'InitNegPublishEarly',
        buildModel: _initNegPublishEarly,
        expectation: ModelExpectation.violatesInvariant('AtomicPublication'),
      ),
      ModelScenario.negative(
        name: 'InitNegAcqOrder',
        buildModel: _initNegAcqOrder,
        expectation: ModelExpectation.violatesInvariant('ReverseAcquisition'),
      ),
      ModelScenario.negative(
        name: 'InitNegEarlyStart',
        buildModel: _initNegEarlyStart,
        expectation: ModelExpectation.violatesInvariant('PublishersFirst'),
      ),
      ModelScenario.negative(
        name: 'InitNegStartAfterFailure',
        buildModel: _initNegStartAfterFailure,
        expectation: ModelExpectation.violatesInvariant('NoStartAfterFailure'),
      ),
      ModelScenario.negative(
        name: 'InitNegSkipDependents',
        buildModel: _initNegSkipDependents,
        expectation: ModelExpectation.violatesInvariant('DependentFirst'),
      ),
      ModelScenario.negative(
        name: 'InitNegSkipDependentsWake',
        buildModel: _initNegSkipDependentsWake,
        expectation: ModelExpectation.violatesInvariant(
          'WokenDormantAfterRollback',
        ),
      ),
      ModelScenario.negative(
        name: 'InitNegDoubleRelease',
        buildModel: _initNegDoubleRelease,
        expectation: ModelExpectation.violatesInvariant('ReleaseAtMostOnce'),
      ),
      ModelScenario.negative(
        name: 'InitNegDropLease',
        buildModel: _initNegDropLease,
        expectation: ModelExpectation.violatesInvariant('LeaseAccounted'),
      ),
      ModelScenario.negative(
        name: 'InitNegDeclOrder',
        buildModel: _initNegDeclOrder,
        expectation: ModelExpectation.violatesInvariant('ReverseDeclaration'),
      ),
      ModelScenario.negative(
        name: 'InitNegRethrowEarliest',
        buildModel: _initNegRethrowEarliest,
        expectation: ModelExpectation.violatesInvariant('RethrowFirstDeclared'),
      ),
      ModelScenario.negative(
        name: 'InitNegSkipRebuild',
        buildModel: _initNegSkipRebuild,
        expectation: ModelExpectation.violatesInvariant('ScopeOutcome'),
      ),
      ModelScenario.negative(
        name: 'InitNegReleaseRebuilt',
        buildModel: _initNegReleaseRebuilt,
        expectation: ModelExpectation.violatesInvariant('ReleaseAtMostOnce'),
      ),
      ModelScenario.negative(
        name: 'InitNegRebuildLosesEdge',
        buildModel: _initNegRebuildLosesEdge,
        expectation: ModelExpectation.violatesInvariant('DependentFirst'),
      ),
      ModelScenario.negative(
        name: 'InitNegMutateAfterClose',
        buildModel: _initNegMutateAfterClose,
        expectation: ModelExpectation.violatesInvariant('ClosedActivation'),
      ),
      ModelScenario.negative(
        name: 'InitNegStageAfterClose',
        buildModel: _initNegStageAfterClose,
        expectation: ModelExpectation.violatesInvariant('ClosedActivation'),
      ),
      ModelScenario.negative(
        name: 'InitNegLateLeak',
        buildModel: _initNegLateLeak,
        expectation: ModelExpectation.violatesInvariant('LeaseAccounted'),
      ),
    ];

    final sw = Stopwatch()..start();
    const checker = ModelChecker(maxStates: 1000000, maxDepth: 150);
    final report = await checker.verifySuiteParallel(
      'Initialize',
      scenarios,
      workers: 4,
    );
    sw.stop();

    print(report.formatSummary());
    report.assertAllMatched();
    print(
      '[Initialize.tla] 32/32 matched in ${sw.elapsedMilliseconds}ms '
      '(states=${report.totalStatesExplored}, '
      'transitions=${report.totalTransitionsExplored})',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
