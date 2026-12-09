// Port of 3 medium fp_di TLA+ models (34 scenarios) from verification/tla/ into
// pure-Dart temporal_prop ModelScenario suites:
// - Lazy.tla      (14/14, verification/tla/lifecycle/)
// - Disposal.tla  (10/10, verification/tla/disposal/)
// - Reporting.tla (10/10, verification/tla/reporting/)
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

int _popcount(int mask) {
  var m = mask;
  var c = 0;
  while (m != 0) {
    c += m & 1;
    m >>= 1;
  }
  return c;
}

List<T> _replaceAt<T>(List<T> list, int idx, T value) {
  final copy = List<T>.of(list);
  copy[idx] = value;
  return copy;
}

// ===========================================================================
// Suite 1: Lazy.tla (14/14 scenarios)
// ===========================================================================

enum _LazyOwner { active, releasing, holderDone, released }

enum _LazyCaller { idle, waiting, got, rejected, failed }

final class _LazyState {
  final _LazyOwner owner;
  final bool released;
  final int attempts;
  final int inflightMask; // bits 0..maxAttempts-1 for attempt 1..maxAttempts
  final int succeededMask;
  final int liveMask;
  final List<int> releases;
  final List<_LazyCaller> callers;
  final bool depReleased;
  final bool requested;
  final bool forceCalled;
  final bool lateStart;
  final bool lateCreate;
  final String _key;

  _LazyState({
    required this.owner,
    required this.released,
    required this.attempts,
    required this.inflightMask,
    required this.succeededMask,
    required this.liveMask,
    required this.releases,
    required this.callers,
    required this.depReleased,
    required this.requested,
    required this.forceCalled,
    required this.lateStart,
    required this.lateCreate,
  }) : _key =
           '${owner.index}:${released ? 1 : 0}:$attempts:$inflightMask:'
           '$succeededMask:$liveMask:${releases.join(",")}:'
           '${callers.map((c) => c.index).join(",")}:'
           '${depReleased ? 1 : 0}:${requested ? 1 : 0}:'
           '${forceCalled ? 1 : 0}:${lateStart ? 1 : 0}:'
           '${lateCreate ? 1 : 0}';

  bool get pending => inflightMask != 0;
  bool get acquired => liveMask != 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _LazyState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Lazy($_key)';
}

TemporalModel<_LazyState> _buildLazy({
  required String name,
  required int numCallers,
  required int maxAttempts,
  required bool request,
  required String fault,
  bool fairSpec = false,
  bool fairRequestSpec = false,
  Set<String>? onlyInvariants,
  String? livenessName,
}) {
  final allInvariants = <AlwaysProperty<_LazyState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_LazyState>(
        (s) =>
            s.attempts >= 0 &&
            s.attempts <= maxAttempts &&
            (s.liveMask & ~s.succeededMask) == 0 &&
            s.releases.every((r) => r >= 0 && r <= 2),
        label: 'TypeOK',
      ),
    ),
    TemporalProperty.always(
      'AcquireOnlyOnUse',
      prop<_LazyState>(
        (s) => s.attempts == 0 || s.forceCalled,
        label: 'attempts > 0 => forceCalled',
      ),
    ),
    TemporalProperty.always(
      'SingleFlight',
      prop<_LazyState>(
        (s) => _popcount(s.inflightMask) <= 1,
        label: 'Cardinality(inflight) <= 1',
      ),
    ),
    TemporalProperty.always(
      'AtMostOneSuccess',
      prop<_LazyState>(
        (s) => _popcount(s.succeededMask) <= 1,
        label: 'Cardinality(succeeded) <= 1',
      ),
    ),
    TemporalProperty.always(
      'NoAcquireAfterRelease',
      prop<_LazyState>((s) => !s.lateStart, label: '~lateStart'),
    ),
    if (request)
      TemporalProperty.always(
        'NoCreationAfterRequest',
        prop<_LazyState>((s) => !s.lateCreate, label: '~lateCreate'),
      ),
    TemporalProperty.always(
      'ReleaseAtMostOnce',
      prop<_LazyState>(
        (s) => s.releases.every((r) => r <= 1),
        label: 'releases[i] <= 1',
      ),
    ),
    TemporalProperty.always(
      'DependentFirst',
      prop<_LazyState>(
        (s) => !s.depReleased || (s.liveMask == 0 && s.inflightMask == 0),
        label: 'dep = released => live = {} /\\ inflight = {}',
      ),
    ),
    TemporalProperty.always(
      'LeaseAccounted',
      prop<_LazyState>((s) {
        if (s.owner != _LazyOwner.released) return true;
        if (s.liveMask != 0) return false;
        for (var i = 0; i < maxAttempts; i++) {
          if ((s.succeededMask & (1 << i)) != 0 && s.releases[i] != 1) {
            return false;
          }
        }
        return true;
      }, label: 'owner = released => all succeeded released == 1'),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  List<_LazyCaller> settleWaiting(List<_LazyCaller> callers, _LazyCaller out) =>
      [for (final c in callers) c == _LazyCaller.waiting ? out : c];

  _LazyState startAcq(_LazyState s, int callerIdx) {
    final bit = 1 << s.attempts; // attempt index is (attempts + 1) - 1
    return _LazyState(
      owner: s.owner,
      released: s.released,
      attempts: s.attempts + 1,
      inflightMask: s.inflightMask | bit,
      succeededMask: s.succeededMask,
      liveMask: s.liveMask,
      releases: s.releases,
      callers: _replaceAt(s.callers, callerIdx, _LazyCaller.waiting),
      depReleased: s.depReleased,
      requested: s.requested,
      forceCalled: true,
      lateStart: s.lateStart || s.released,
      lateCreate: s.lateCreate || s.requested,
    );
  }

  return TemporalModel<_LazyState>(
    name: name,
    initialStates: [
      _LazyState(
        owner: _LazyOwner.active,
        released: false,
        attempts: 0,
        inflightMask: 0,
        succeededMask: 0,
        liveMask: 0,
        releases: List<int>.filled(maxAttempts, 0),
        callers: List<_LazyCaller>.filled(numCallers, _LazyCaller.idle),
        depReleased: false,
        requested: false,
        forceCalled: false,
        lateStart: false,
        lateCreate: false,
      ),
    ],
    actions: [
      for (var c = 0; c < numCallers; c++)
        ModelAction<_LazyState>(
          name: 'Force:${c + 1}',
          guard: (s) {
            if (s.callers[c] != _LazyCaller.idle) return false;
            final closedByReq = s.requested && fault != 'ForceAfterRequest';
            final closed =
                (s.released && fault != 'AcquireAfterRelease') || closedByReq;
            if (closed) return true;
            if (!s.released && !closedByReq && s.acquired) {
              if (fault != 'NoMemo') return true;
              return !s.pending && s.attempts < maxAttempts;
            }
            if (!s.acquired) {
              if (s.pending && fault != 'NoSingleFlight') return true;
              return s.attempts < maxAttempts;
            }
            return false;
          },
          step: (s) {
            final closedByReq = s.requested && fault != 'ForceAfterRequest';
            final closed =
                (s.released && fault != 'AcquireAfterRelease') || closedByReq;
            final results = <_LazyState>[];
            if (closed) {
              results.add(
                _LazyState(
                  owner: s.owner,
                  released: s.released,
                  attempts: s.attempts,
                  inflightMask: s.inflightMask,
                  succeededMask: s.succeededMask,
                  liveMask: s.liveMask,
                  releases: s.releases,
                  callers: _replaceAt(s.callers, c, _LazyCaller.rejected),
                  depReleased: s.depReleased,
                  requested: s.requested,
                  forceCalled: true,
                  lateStart: s.lateStart,
                  lateCreate: s.lateCreate,
                ),
              );
            }
            if (!s.released &&
                !closedByReq &&
                s.acquired &&
                fault != 'NoMemo') {
              results.add(
                _LazyState(
                  owner: s.owner,
                  released: s.released,
                  attempts: s.attempts,
                  inflightMask: s.inflightMask,
                  succeededMask: s.succeededMask,
                  liveMask: s.liveMask,
                  releases: s.releases,
                  callers: _replaceAt(s.callers, c, _LazyCaller.got),
                  depReleased: s.depReleased,
                  requested: s.requested,
                  forceCalled: true,
                  lateStart: s.lateStart,
                  lateCreate: s.lateCreate,
                ),
              );
            }
            if (!s.released &&
                !closedByReq &&
                s.acquired &&
                fault == 'NoMemo' &&
                !s.pending &&
                s.attempts < maxAttempts) {
              results.add(startAcq(s, c));
            }
            if (!closed &&
                !s.acquired &&
                s.pending &&
                fault != 'NoSingleFlight') {
              results.add(
                _LazyState(
                  owner: s.owner,
                  released: s.released,
                  attempts: s.attempts,
                  inflightMask: s.inflightMask,
                  succeededMask: s.succeededMask,
                  liveMask: s.liveMask,
                  releases: s.releases,
                  callers: _replaceAt(s.callers, c, _LazyCaller.waiting),
                  depReleased: s.depReleased,
                  requested: s.requested,
                  forceCalled: true,
                  lateStart: s.lateStart,
                  lateCreate: s.lateCreate,
                ),
              );
            }
            if (!closed &&
                !s.acquired &&
                (!s.pending || fault == 'NoSingleFlight') &&
                s.attempts < maxAttempts) {
              results.add(startAcq(s, c));
            }
            return results;
          },
        ),
      for (var c = 0; c < numCallers; c++)
        ModelAction<_LazyState>.deterministic(
          name: 'Reset:${c + 1}',
          guard: (s) =>
              s.callers[c] == _LazyCaller.got ||
              s.callers[c] == _LazyCaller.rejected ||
              s.callers[c] == _LazyCaller.failed,
          step: (s) => _LazyState(
            owner: s.owner,
            released: s.released,
            attempts: s.attempts,
            inflightMask: s.inflightMask,
            succeededMask: s.succeededMask,
            liveMask: s.liveMask,
            releases: s.releases,
            callers: _replaceAt(s.callers, c, _LazyCaller.idle),
            depReleased: s.depReleased,
            requested: s.requested,
            forceCalled: s.forceCalled,
            lateStart: s.lateStart,
            lateCreate: s.lateCreate,
          ),
        ),
      for (var i = 0; i < maxAttempts; i++)
        ModelAction<_LazyState>.deterministic(
          name: 'AcquireSucceed:${i + 1}',
          guard: (s) => (s.inflightMask & (1 << i)) != 0,
          step: (s) {
            final bit = 1 << i;
            final nextRel = (fault == 'SelfRelease' && s.released)
                ? _replaceAt(s.releases, i, s.releases[i] + 1)
                : s.releases;
            return _LazyState(
              owner: s.owner,
              released: s.released,
              attempts: s.attempts,
              inflightMask: s.inflightMask & ~bit,
              succeededMask: s.succeededMask | bit,
              liveMask: s.liveMask | bit,
              releases: nextRel,
              callers: settleWaiting(
                s.callers,
                s.released ? _LazyCaller.rejected : _LazyCaller.got,
              ),
              depReleased: s.depReleased,
              requested: s.requested,
              forceCalled: s.forceCalled,
              lateStart: s.lateStart,
              lateCreate: s.lateCreate,
            );
          },
        ),
      for (var i = 0; i < maxAttempts; i++)
        ModelAction<_LazyState>.deterministic(
          name: 'AcquireFail:${i + 1}',
          guard: (s) => (s.inflightMask & (1 << i)) != 0,
          step: (s) => _LazyState(
            owner: s.owner,
            released: s.released,
            attempts: s.attempts,
            inflightMask: s.inflightMask & ~(1 << i),
            succeededMask: s.succeededMask,
            liveMask: s.liveMask,
            releases: s.releases,
            callers: settleWaiting(s.callers, _LazyCaller.failed),
            depReleased: s.depReleased,
            requested: s.requested,
            forceCalled: s.forceCalled,
            lateStart: s.lateStart,
            lateCreate: s.lateCreate,
          ),
        ),
      if (fault == 'EagerAcquire')
        ModelAction<_LazyState>.deterministic(
          name: 'EagerStart',
          guard: (s) => s.owner == _LazyOwner.active && s.attempts == 0,
          step: (s) => _LazyState(
            owner: s.owner,
            released: s.released,
            attempts: 1,
            inflightMask: 1,
            succeededMask: s.succeededMask,
            liveMask: s.liveMask,
            releases: s.releases,
            callers: s.callers,
            depReleased: s.depReleased,
            requested: s.requested,
            forceCalled: s.forceCalled,
            lateStart: s.lateStart,
            lateCreate: s.lateCreate,
          ),
        ),
      if (request)
        ModelAction<_LazyState>.deterministic(
          name: 'RequestOwner',
          guard: (s) => s.owner == _LazyOwner.active && !s.requested,
          step: (s) => _LazyState(
            owner: s.owner,
            released: s.released,
            attempts: s.attempts,
            inflightMask: s.inflightMask,
            succeededMask: s.succeededMask,
            liveMask: s.liveMask,
            releases: s.releases,
            callers: s.callers,
            depReleased: s.depReleased,
            requested: true,
            forceCalled: s.forceCalled,
            lateStart: s.lateStart,
            lateCreate: s.lateCreate,
          ),
        ),
      ModelAction<_LazyState>.deterministic(
        name: 'BeginRelease',
        guard: (s) => s.owner == _LazyOwner.active && (!request || s.requested),
        step: (s) => _LazyState(
          owner: _LazyOwner.releasing,
          released: true,
          attempts: s.attempts,
          inflightMask: s.inflightMask,
          succeededMask: s.succeededMask,
          liveMask: s.liveMask,
          releases: s.releases,
          callers: s.callers,
          depReleased: s.depReleased,
          requested: s.requested,
          forceCalled: s.forceCalled,
          lateStart: s.lateStart,
          lateCreate: s.lateCreate,
        ),
      ),
      ModelAction<_LazyState>.deterministic(
        name: 'FinishHolderRelease',
        guard: (s) =>
            s.owner == _LazyOwner.releasing &&
            (!s.pending || fault == 'NoSettleWait') &&
            (fault != 'WaitForCallers' ||
                s.callers.every((c) => c == _LazyCaller.idle)),
        step: (s) {
          final nextRel = fault == 'DropLease'
              ? s.releases
              : [
                  for (var i = 0; i < maxAttempts; i++)
                    (s.liveMask & (1 << i)) != 0
                        ? s.releases[i] + 1
                        : s.releases[i],
                ];
          return _LazyState(
            owner: _LazyOwner.holderDone,
            released: s.released,
            attempts: s.attempts,
            inflightMask: s.inflightMask,
            succeededMask: s.succeededMask,
            liveMask: 0,
            releases: nextRel,
            callers: s.callers,
            depReleased: s.depReleased,
            requested: s.requested,
            forceCalled: s.forceCalled,
            lateStart: s.lateStart,
            lateCreate: s.lateCreate,
          );
        },
      ),
      ModelAction<_LazyState>.deterministic(
        name: 'ReleaseDep',
        guard: (s) => s.owner == _LazyOwner.holderDone,
        step: (s) => _LazyState(
          owner: _LazyOwner.released,
          released: s.released,
          attempts: s.attempts,
          inflightMask: s.inflightMask,
          succeededMask: s.succeededMask,
          liveMask: s.liveMask,
          releases: s.releases,
          callers: s.callers,
          depReleased: true,
          requested: s.requested,
          forceCalled: s.forceCalled,
          lateStart: s.lateStart,
          lateCreate: s.lateCreate,
        ),
      ),
    ],
    fairness: (fairSpec || fairRequestSpec)
        ? [
            FairnessConstraint.weakFairMatching(
              'AcquireSettle',
              (a) =>
                  a.startsWith('AcquireSucceed:') ||
                  a.startsWith('AcquireFail:'),
            ),
            FairnessConstraint.weakFair('FinishHolderRelease'),
            FairnessConstraint.weakFair('ReleaseDep'),
            if (fairRequestSpec) ...[
              FairnessConstraint.weakFair('RequestOwner'),
              FairnessConstraint.weakFair('BeginRelease'),
            ],
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: livenessName == 'ReleaseCompletes'
        ? [
            TemporalProperty.leadsTo(
              'ReleaseCompletes',
              prop<_LazyState>(
                (s) => s.owner == _LazyOwner.releasing,
                label: 'releasing',
              ),
              prop<_LazyState>(
                (s) => s.owner == _LazyOwner.released,
                label: 'released',
              ),
            ),
          ]
        : (livenessName == 'ReleaseAfterRequest'
              ? [
                  TemporalProperty.leadsTo(
                    'ReleaseAfterRequest',
                    prop<_LazyState>((s) => s.requested, label: 'requested'),
                    prop<_LazyState>(
                      (s) => s.owner == _LazyOwner.released,
                      label: 'released',
                    ),
                  ),
                ]
              : const []),
    checkDeadlock: true,
  );
}

TemporalModel<_LazyState> _lazyConforming() => _buildLazy(
  name: 'LazyConforming',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'none',
);

TemporalModel<_LazyState> _lazyConformingWide() => _buildLazy(
  name: 'LazyConformingWide',
  numCallers: 3,
  maxAttempts: 4,
  request: false,
  fault: 'none',
);

TemporalModel<_LazyState> _lazyRequestConforming() => _buildLazy(
  name: 'LazyRequestConforming',
  numCallers: 2,
  maxAttempts: 3,
  request: true,
  fault: 'none',
);

TemporalModel<_LazyState> _lazyProgress() => _buildLazy(
  name: 'LazyProgress',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'none',
  fairSpec: true,
  onlyInvariants: const {'TypeOK'},
  livenessName: 'ReleaseCompletes',
);

TemporalModel<_LazyState> _lazyRequestProgress() => _buildLazy(
  name: 'LazyRequestProgress',
  numCallers: 2,
  maxAttempts: 3,
  request: true,
  fault: 'none',
  fairRequestSpec: true,
  onlyInvariants: const {'TypeOK'},
  livenessName: 'ReleaseAfterRequest',
);

TemporalModel<_LazyState> _lazyNegEagerAcquire() => _buildLazy(
  name: 'LazyNegEagerAcquire',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'EagerAcquire',
  onlyInvariants: const {'AcquireOnlyOnUse'},
);

TemporalModel<_LazyState> _lazyNegNoMemo() => _buildLazy(
  name: 'LazyNegNoMemo',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'NoMemo',
  onlyInvariants: const {'AtMostOneSuccess'},
);

TemporalModel<_LazyState> _lazyNegNoSingleFlight() => _buildLazy(
  name: 'LazyNegNoSingleFlight',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'NoSingleFlight',
  onlyInvariants: const {'SingleFlight'},
);

TemporalModel<_LazyState> _lazyNegAcquireAfterRelease() => _buildLazy(
  name: 'LazyNegAcquireAfterRelease',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'AcquireAfterRelease',
  onlyInvariants: const {'NoAcquireAfterRelease'},
);

TemporalModel<_LazyState> _lazyNegSelfRelease() => _buildLazy(
  name: 'LazyNegSelfRelease',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'SelfRelease',
  onlyInvariants: const {'ReleaseAtMostOnce'},
);

TemporalModel<_LazyState> _lazyNegDropLease() => _buildLazy(
  name: 'LazyNegDropLease',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'DropLease',
  onlyInvariants: const {'LeaseAccounted'},
);

TemporalModel<_LazyState> _lazyNegNoSettleWait() => _buildLazy(
  name: 'LazyNegNoSettleWait',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'NoSettleWait',
  onlyInvariants: const {'DependentFirst'},
);

TemporalModel<_LazyState> _lazyNegWaitForCallers() => _buildLazy(
  name: 'LazyNegWaitForCallers',
  numCallers: 2,
  maxAttempts: 3,
  request: false,
  fault: 'WaitForCallers',
  fairSpec: true,
  onlyInvariants: const {'TypeOK'},
  livenessName: 'ReleaseCompletes',
);

TemporalModel<_LazyState> _lazyNegForceAfterRequest() => _buildLazy(
  name: 'LazyNegForceAfterRequest',
  numCallers: 2,
  maxAttempts: 3,
  request: true,
  fault: 'ForceAfterRequest',
  onlyInvariants: const {'NoCreationAfterRequest'},
);

// ===========================================================================
// Suite 2: Disposal.tla (10/10 scenarios)
// ===========================================================================

enum _DispT { none, waiting, queued, running, marked, done }

enum _DispRel { idle, running, finished }

enum _DispCaller { idle, waiting, ok, failed, noop }

enum _DispInnerT { none, waiting, rejected }

enum _DispChild { none, waiting, queued, done }

final class _DisposalState {
  static const int _numHolders = 2;
  static const int _numCallers = 2;

  final bool fails;
  final _DispT disposalT;
  final _DispRel release;
  final List<_DispCaller> callers;
  final _DispInnerT innerT;
  final bool innerURejected;
  final bool markedU;
  final bool disposalUQueued;
  final int holdTMask; // bits 0.._numHolders-1
  final bool holdD;
  final bool ignored;
  final bool ignorerCalled;
  final _DispChild disposalD;
  final _DispCaller callerD;
  final bool releasedByT;
  final String _key;

  _DisposalState({
    required this.fails,
    required this.disposalT,
    required this.release,
    required this.callers,
    required this.innerT,
    required this.innerURejected,
    required this.markedU,
    required this.disposalUQueued,
    required this.holdTMask,
    required this.holdD,
    required this.ignored,
    required this.ignorerCalled,
    required this.disposalD,
    required this.callerD,
    required this.releasedByT,
  }) : _key =
           '${fails ? 1 : 0}:${disposalT.index}:${release.index}:'
           '${callers.map((c) => c.index).join(",")}:${innerT.index}:'
           '${innerURejected ? 1 : 0}:${markedU ? 1 : 0}:'
           '${disposalUQueued ? 1 : 0}:$holdTMask:${holdD ? 1 : 0}:'
           '${ignored ? 1 : 0}:${ignorerCalled ? 1 : 0}:'
           '${disposalD.index}:${callerD.index}:${releasedByT ? 1 : 0}';

  bool get noHold => holdTMask == 0 && !holdD;
  _DispCaller get outcome => fails ? _DispCaller.failed : _DispCaller.ok;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _DisposalState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Disposal($_key)';
}

TemporalModel<_DisposalState> _buildDisposal({
  required String name,
  required String fault,
  bool fairSpec = false,
  bool fairIgnoreSpec = false,
  Set<String>? onlyInvariants,
  bool checkDisposalCompletes = false,
  bool checkHeldDisposalProgress = false,
}) {
  const numHolders = _DisposalState._numHolders;
  const numCallers = _DisposalState._numCallers;
  final allHoldersMask = (1 << numHolders) - 1;

  final allInvariants = <AlwaysProperty<_DisposalState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_DisposalState>(
        (s) => (s.holdTMask & ~allHoldersMask) == 0,
        label: 'TypeOK',
      ),
    ),
    TemporalProperty.always(
      'CompleteAfterCleanup',
      prop<_DisposalState>(
        (s) => s.callers.every(
          (c) =>
              (c != _DispCaller.ok && c != _DispCaller.failed) ||
              s.disposalT == _DispT.done,
        ),
        label: 'caller ok/failed => disposalT = done',
      ),
    ),
    TemporalProperty.always(
      'SharedResult',
      prop<_DisposalState>(
        (s) => s.callers.every(
          (c) =>
              (c != _DispCaller.ok && c != _DispCaller.failed) ||
              c == s.outcome,
        ),
        label: 'caller ok/failed => caller = Outcome',
      ),
    ),
    TemporalProperty.always(
      'NoopAfterEnd',
      prop<_DisposalState>(
        (s) => s.callers.every(
          (c) => c != _DispCaller.noop || s.disposalT == _DispT.done,
        ),
        label: 'caller = noop => disposalT = done',
      ),
    ),
    TemporalProperty.always(
      'NoSelfWait',
      prop<_DisposalState>(
        (s) => s.innerT != _DispInnerT.waiting,
        label: 'innerT # waiting',
      ),
    ),
    TemporalProperty.always(
      'NoMarkWithoutDisposal',
      prop<_DisposalState>(
        (s) => !s.markedU || s.disposalUQueued,
        label: 'markedU => disposalU # none',
      ),
    ),
    TemporalProperty.always(
      'NoDisposalWhileHeld',
      prop<_DisposalState>(
        (s) =>
            (s.release == _DispRel.idle || s.noHold || s.ignored) &&
            (!(s.disposalD == _DispChild.done && !s.releasedByT) || !s.holdD),
        label: 'NoDisposalWhileHeld',
      ),
    ),
    TemporalProperty.always(
      'CallersAgreeD',
      prop<_DisposalState>(
        (s) =>
            (s.callerD != _DispCaller.ok && s.callerD != _DispCaller.failed) ||
            s.callerD == (s.releasedByT ? s.outcome : _DispCaller.ok),
        label: 'CallersAgreeD',
      ),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_DisposalState>(
    name: name,
    initialStates: [
      for (final fails in const [true, false])
        _DisposalState(
          fails: fails,
          disposalT: _DispT.none,
          release: _DispRel.idle,
          callers: List<_DispCaller>.filled(numCallers, _DispCaller.idle),
          innerT: _DispInnerT.none,
          innerURejected: false,
          markedU: false,
          disposalUQueued: false,
          holdTMask: allHoldersMask,
          holdD: true,
          ignored: false,
          ignorerCalled: false,
          disposalD: _DispChild.none,
          callerD: _DispCaller.idle,
          releasedByT: false,
        ),
    ],
    actions: [
      for (var c = 0; c < numCallers; c++)
        ModelAction<_DisposalState>.deterministic(
          name: 'HostDispose:${c + 1}',
          guard: (s) => s.callers[c] == _DispCaller.idle,
          step: (s) {
            final _DispCaller nextC;
            if (s.disposalT == _DispT.done) {
              nextC = _DispCaller.noop;
            } else if (s.disposalT == _DispT.marked) {
              nextC = fault == 'DisposedShortcut'
                  ? _DispCaller.noop
                  : _DispCaller.waiting;
            } else if (s.disposalT == _DispT.queued ||
                s.disposalT == _DispT.running) {
              nextC = fault == 'CompleteEarly'
                  ? _DispCaller.ok
                  : _DispCaller.waiting;
            } else {
              nextC = _DispCaller.waiting;
            }
            final nextDT = s.disposalT == _DispT.none
                ? ((s.noHold || fault == 'NoWait')
                      ? _DispT.queued
                      : _DispT.waiting)
                : s.disposalT;
            return _DisposalState(
              fails: s.fails,
              disposalT: nextDT,
              release: s.release,
              callers: _replaceAt(s.callers, c, nextC),
              innerT: s.innerT,
              innerURejected: s.innerURejected,
              markedU: s.markedU,
              disposalUQueued: s.disposalUQueued,
              holdTMask: s.holdTMask,
              holdD: s.holdD,
              ignored: s.ignored,
              ignorerCalled: s.ignorerCalled,
              disposalD: s.disposalD,
              callerD: s.callerD,
              releasedByT: s.releasedByT,
            );
          },
        ),
      ModelAction<_DisposalState>.deterministic(
        name: 'HostIgnore',
        guard: (s) =>
            !s.ignorerCalled &&
            (s.disposalT == _DispT.none || s.disposalT == _DispT.waiting),
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: _DispT.queued,
          release: s.release,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: true,
          ignorerCalled: true,
          disposalD: s.disposalD,
          callerD: s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      for (var h = 0; h < numHolders; h++)
        ModelAction<_DisposalState>.deterministic(
          name: 'CloseHoldT:$h',
          guard: (s) => (s.holdTMask & (1 << h)) != 0,
          step: (s) {
            final nextHoldT = s.holdTMask & ~(1 << h);
            final nextDT =
                (s.disposalT == _DispT.waiting && nextHoldT == 0 && !s.holdD)
                ? _DispT.queued
                : s.disposalT;
            return _DisposalState(
              fails: s.fails,
              disposalT: nextDT,
              release: s.release,
              callers: s.callers,
              innerT: s.innerT,
              innerURejected: s.innerURejected,
              markedU: s.markedU,
              disposalUQueued: s.disposalUQueued,
              holdTMask: nextHoldT,
              holdD: s.holdD,
              ignored: s.ignored,
              ignorerCalled: s.ignorerCalled,
              disposalD: s.disposalD,
              callerD: s.callerD,
              releasedByT: s.releasedByT,
            );
          },
        ),
      ModelAction<_DisposalState>.deterministic(
        name: 'CloseHoldD',
        guard: (s) => s.holdD,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: (s.disposalT == _DispT.waiting && s.holdTMask == 0)
              ? _DispT.queued
              : s.disposalT,
          release: s.release,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: false,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD: s.disposalD == _DispChild.waiting
              ? _DispChild.queued
              : s.disposalD,
          callerD: s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'HostDisposeD',
        guard: (s) => s.callerD == _DispCaller.idle,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: s.disposalT,
          release: s.release,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD:
              (s.disposalT == _DispT.none && s.disposalD == _DispChild.none)
              ? (s.holdD ? _DispChild.waiting : _DispChild.queued)
              : s.disposalD,
          callerD: s.disposalD == _DispChild.done
              ? _DispCaller.noop
              : _DispCaller.waiting,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'StartTxD',
        guard: (s) =>
            s.disposalD == _DispChild.queued &&
            s.disposalT != _DispT.running &&
            s.disposalT != _DispT.marked,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: s.disposalT,
          release: s.release,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD: _DispChild.done,
          callerD: s.callerD == _DispCaller.waiting
              ? _DispCaller.ok
              : s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'StartTx',
        guard: (s) => s.disposalT == _DispT.queued,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: _DispT.running,
          release: _DispRel.running,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD: s.disposalD,
          callerD: s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'InnerDisposeT',
        guard: (s) =>
            s.release == _DispRel.running && s.innerT == _DispInnerT.none,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: s.disposalT,
          release: s.release,
          callers: s.callers,
          innerT: fault == 'ShareFirst'
              ? _DispInnerT.waiting
              : _DispInnerT.rejected,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD: s.disposalD,
          callerD: s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'InnerDisposeU',
        guard: (s) => s.release == _DispRel.running && !s.innerURejected,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: s.disposalT,
          release: s.release,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: true,
          markedU: fault == 'MarkFirst',
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD: s.disposalD,
          callerD: s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'FinishRelease',
        guard: (s) =>
            s.release == _DispRel.running && s.innerT != _DispInnerT.waiting,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: s.disposalT,
          release: _DispRel.finished,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD: s.disposalD,
          callerD: s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'MarkDisposed',
        guard: (s) =>
            s.disposalT == _DispT.running && s.release == _DispRel.finished,
        step: (s) => _DisposalState(
          fails: s.fails,
          disposalT: _DispT.marked,
          release: s.release,
          callers: s.callers,
          innerT: s.innerT,
          innerURejected: s.innerURejected,
          markedU: s.markedU,
          disposalUQueued: s.disposalUQueued,
          holdTMask: s.holdTMask,
          holdD: s.holdD,
          ignored: s.ignored,
          ignorerCalled: s.ignorerCalled,
          disposalD: s.disposalD,
          callerD: s.callerD,
          releasedByT: s.releasedByT,
        ),
      ),
      ModelAction<_DisposalState>.deterministic(
        name: 'FinishTx',
        guard: (s) => s.disposalT == _DispT.marked,
        step: (s) {
          final loseD =
              s.disposalD == _DispChild.done ||
              (fault == 'LoseDescendant' && s.disposalD == _DispChild.waiting);
          return _DisposalState(
            fails: s.fails,
            disposalT: _DispT.done,
            release: s.release,
            callers: [
              for (final c in s.callers)
                c == _DispCaller.waiting ? s.outcome : c,
            ],
            innerT: s.innerT == _DispInnerT.waiting
                ? _DispInnerT.rejected
                : s.innerT,
            innerURejected: s.innerURejected,
            markedU: s.markedU,
            disposalUQueued: s.disposalUQueued,
            holdTMask: s.holdTMask,
            holdD: s.holdD,
            ignored: s.ignored,
            ignorerCalled: s.ignorerCalled,
            disposalD: loseD ? s.disposalD : _DispChild.done,
            callerD: loseD
                ? s.callerD
                : (s.callerD == _DispCaller.waiting ? s.outcome : s.callerD),
            releasedByT: loseD ? s.releasedByT : true,
          );
        },
      ),
    ],
    fairness: (fairSpec || fairIgnoreSpec)
        ? [
            FairnessConstraint.weakFair('StartTx'),
            FairnessConstraint.weakFair('FinishRelease'),
            FairnessConstraint.weakFair('MarkDisposed'),
            FairnessConstraint.weakFair('FinishTx'),
            FairnessConstraint.weakFair('StartTxD'),
            if (fairSpec) ...[
              for (var h = 0; h < numHolders; h++)
                FairnessConstraint.weakFair('CloseHoldT:$h'),
              FairnessConstraint.weakFair('CloseHoldD'),
            ],
            if (fairIgnoreSpec) FairnessConstraint.weakFair('HostIgnore'),
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: [
      if (checkDisposalCompletes) ...[
        TemporalProperty.leadsTo(
          'DisposalCompletes',
          prop<_DisposalState>(
            (s) =>
                s.disposalT == _DispT.queued || s.disposalT == _DispT.running,
            label: 'queued_or_running',
          ),
          prop<_DisposalState>(
            (s) => s.disposalT == _DispT.done,
            label: 'disposalT = done',
          ),
        ),
        for (var c = 0; c < numCallers; c++)
          TemporalProperty.leadsTo(
            'DisposalCompletes',
            prop<_DisposalState>(
              (s) => s.callers[c] == _DispCaller.waiting,
              label: 'caller_${c + 1}_waiting',
            ),
            prop<_DisposalState>(
              (s) =>
                  s.callers[c] == _DispCaller.ok ||
                  s.callers[c] == _DispCaller.failed,
              label: 'caller_${c + 1}_settled',
            ),
          ),
      ],
      if (checkHeldDisposalProgress) ...[
        TemporalProperty.leadsTo(
          'HeldDisposalProgress',
          prop<_DisposalState>(
            (s) =>
                s.disposalT == _DispT.waiting ||
                s.disposalT == _DispT.queued ||
                s.disposalT == _DispT.running,
            label: 'waiting_queued_or_running',
          ),
          prop<_DisposalState>(
            (s) => s.disposalT == _DispT.done,
            label: 'disposalT = done',
          ),
        ),
        for (var c = 0; c < numCallers; c++)
          TemporalProperty.leadsTo(
            'HeldDisposalProgress',
            prop<_DisposalState>(
              (s) => s.callers[c] == _DispCaller.waiting,
              label: 'caller_${c + 1}_waiting',
            ),
            prop<_DisposalState>(
              (s) =>
                  s.callers[c] == _DispCaller.ok ||
                  s.callers[c] == _DispCaller.failed,
              label: 'caller_${c + 1}_settled',
            ),
          ),
        TemporalProperty.leadsTo(
          'HeldDisposalProgress',
          prop<_DisposalState>(
            (s) => s.callerD == _DispCaller.waiting,
            label: 'callerD_waiting',
          ),
          prop<_DisposalState>(
            (s) =>
                s.callerD == _DispCaller.ok || s.callerD == _DispCaller.failed,
            label: 'callerD_settled',
          ),
        ),
      ],
    ],
    checkDeadlock: false,
  );
}

TemporalModel<_DisposalState> _dispConforming() =>
    _buildDisposal(name: 'DisposalConforming', fault: 'none');

TemporalModel<_DisposalState> _dispProgress() => _buildDisposal(
  name: 'DisposalProgress',
  fault: 'none',
  fairSpec: true,
  onlyInvariants: const {'TypeOK'},
  checkDisposalCompletes: true,
  checkHeldDisposalProgress: true,
);

TemporalModel<_DisposalState> _dispHeldIgnoreProgress() => _buildDisposal(
  name: 'DisposalHeldIgnoreProgress',
  fault: 'none',
  fairIgnoreSpec: true,
  onlyInvariants: const {'TypeOK', 'NoDisposalWhileHeld', 'CallersAgreeD'},
  checkHeldDisposalProgress: true,
);

TemporalModel<_DisposalState> _dispNegCompleteEarly() => _buildDisposal(
  name: 'DisposalNegCompleteEarly',
  fault: 'CompleteEarly',
  onlyInvariants: const {'TypeOK', 'CompleteAfterCleanup'},
);

TemporalModel<_DisposalState> _dispNegDisposedShortcut() => _buildDisposal(
  name: 'DisposalNegDisposedShortcut',
  fault: 'DisposedShortcut',
  onlyInvariants: const {'TypeOK', 'NoopAfterEnd'},
);

TemporalModel<_DisposalState> _dispNegShareFirst() => _buildDisposal(
  name: 'DisposalNegShareFirst',
  fault: 'ShareFirst',
  onlyInvariants: const {'TypeOK', 'NoSelfWait'},
);

TemporalModel<_DisposalState> _dispNegMarkFirst() => _buildDisposal(
  name: 'DisposalNegMarkFirst',
  fault: 'MarkFirst',
  onlyInvariants: const {'TypeOK', 'NoMarkWithoutDisposal'},
);

TemporalModel<_DisposalState> _dispNegShareFirstProgress() => _buildDisposal(
  name: 'DisposalNegShareFirstProgress',
  fault: 'ShareFirst',
  fairSpec: true,
  onlyInvariants: const {'TypeOK'},
  checkDisposalCompletes: true,
);

TemporalModel<_DisposalState> _dispNegNoWait() => _buildDisposal(
  name: 'DisposalNegNoWait',
  fault: 'NoWait',
  onlyInvariants: const {'TypeOK', 'NoDisposalWhileHeld'},
);

TemporalModel<_DisposalState> _dispNegLoseDescendant() => _buildDisposal(
  name: 'DisposalNegLoseDescendant',
  fault: 'LoseDescendant',
  fairIgnoreSpec: true,
  onlyInvariants: const {'TypeOK'},
  checkHeldDisposalProgress: true,
);

// ===========================================================================
// Suite 3: Reporting.tla (10/10 scenarios)
// ===========================================================================

enum _RepPath { members, lazy }

enum _RepMem { run, ok, failed }

enum _RepLazy { idle, acquired, created, failed }

enum _RepShut { none, begun, done }

enum _RepTo { initialize, force, dispose }

enum _RepCause { none, m1, m2, m3, secondStep, disposedLazy }

final class _RepRecord {
  final _RepTo to;
  final _RepCause cause;
  final int dfMask; // bits 0..2 for member/lazy id 1..3

  const _RepRecord({
    required this.to,
    required this.cause,
    required this.dfMask,
  });

  String get tag => '${to.index}:${cause.index}:$dfMask';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _RepRecord && tag == other.tag;

  @override
  int get hashCode => tag.hashCode;

  @override
  String toString() => 'RepRec(${to.name}, ${cause.name}, $dfMask)';
}

final class _ReportingState {
  final _RepPath path;
  final int releaseFailsMask; // bit (id - 1) for id in Ids
  final List<_RepMem> st; // length 3 for members, 0 for lazy
  final _RepLazy lz;
  final _RepShut shutdown;
  final int pendingMask; // bits for pending dispose failures in lazy path
  final bool settledLate;
  final List<_RepRecord> delivered;
  final String _key;

  _ReportingState({
    required this.path,
    required this.releaseFailsMask,
    required this.st,
    required this.lz,
    required this.shutdown,
    required this.pendingMask,
    required this.settledLate,
    required List<_RepRecord> delivered,
  }) : delivered = _canon(delivered),
       _key = _buildKey(
         path,
         releaseFailsMask,
         st,
         lz,
         shutdown,
         pendingMask,
         settledLate,
         _canon(delivered),
       );

  static List<_RepRecord> _canon(List<_RepRecord> raw) {
    if (raw.isEmpty) return const [];
    final map = <String, _RepRecord>{for (final r in raw) r.tag: r};
    final keys = map.keys.toList()..sort();
    return List<_RepRecord>.unmodifiable([for (final k in keys) map[k]!]);
  }

  static String _buildKey(
    _RepPath path,
    int rfMask,
    List<_RepMem> st,
    _RepLazy lz,
    _RepShut shutdown,
    int pendingMask,
    bool settledLate,
    List<_RepRecord> recs,
  ) =>
      '${path.index}:$rfMask:${st.map((e) => e.index).join(",")}:'
      '${lz.index}:${shutdown.index}:$pendingMask:${settledLate ? 1 : 0}:'
      '${recs.map((r) => r.tag).join("|")}';

  bool get anyMemberFailed => st.any((e) => e == _RepMem.failed);

  int get firstFailedMember {
    for (var i = 0; i < st.length; i++) {
      if (st[i] == _RepMem.failed) return i + 1;
    }
    return 0;
  }

  bool get settled {
    if (path == _RepPath.members) {
      return st.every((e) => e != _RepMem.run);
    }
    return (lz == _RepLazy.idle ||
            lz == _RepLazy.created ||
            lz == _RepLazy.failed) &&
        (shutdown == _RepShut.none || shutdown == _RepShut.done);
  }

  bool get isDelivered {
    if (path == _RepPath.members && anyMemberFailed) {
      if (!delivered.any((d) => d.to == _RepTo.initialize)) return false;
    }
    if (path == _RepPath.lazy &&
        (lz == _RepLazy.created || lz == _RepLazy.failed)) {
      if (!delivered.any((d) => d.to == _RepTo.force)) return false;
    }
    if (path == _RepPath.lazy && shutdown == _RepShut.done) {
      if (!delivered.any((d) => d.to == _RepTo.dispose)) return false;
    }
    return true;
  }

  int get reportedDisposeFailures {
    var mask = 0;
    for (final d in delivered) {
      mask |= d.dfMask;
    }
    return mask;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _ReportingState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'Rep($_key)';
}

_RepCause _memberCause(int m) => switch (m) {
  1 => _RepCause.m1,
  2 => _RepCause.m2,
  _ => _RepCause.m3,
};

TemporalModel<_ReportingState> _buildReporting({
  required String name,
  required _RepPath path,
  required String fault,
  bool fair = false,
  Set<String>? onlyInvariants,
  bool includeProgress = false,
}) {
  final numMembers = path == _RepPath.members ? 3 : 0;
  final numIds = path == _RepPath.members ? 3 : 1;

  int disposeFailureOf(int rfMask, int id) =>
      (rfMask & (1 << (id - 1))) != 0 ? (1 << (id - 1)) : 0;

  _RepRecord expectedInitialize(_ReportingState s) {
    var dfMask = 0;
    for (var m = 1; m <= numMembers; m++) {
      dfMask |= disposeFailureOf(s.releaseFailsMask, m);
    }
    return _RepRecord(
      to: _RepTo.initialize,
      cause: _memberCause(s.firstFailedMember),
      dfMask: dfMask,
    );
  }

  _RepRecord expectedForce(_ReportingState s) {
    if (s.lz == _RepLazy.created && !s.settledLate) {
      return const _RepRecord(
        to: _RepTo.force,
        cause: _RepCause.none,
        dfMask: 0,
      );
    }
    if (s.lz == _RepLazy.failed && !s.settledLate) {
      return _RepRecord(
        to: _RepTo.force,
        cause: _RepCause.secondStep,
        dfMask: disposeFailureOf(s.releaseFailsMask, 1),
      );
    }
    return const _RepRecord(
      to: _RepTo.force,
      cause: _RepCause.disposedLazy,
      dfMask: 0,
    );
  }

  _RepRecord expectedDispose(_ReportingState s) => _RepRecord(
    to: _RepTo.dispose,
    cause: _RepCause.none,
    dfMask:
        (s.lz == _RepLazy.created || (s.lz == _RepLazy.failed && s.settledLate))
        ? disposeFailureOf(s.releaseFailsMask, 1)
        : 0,
  );

  final allInvariants = <AlwaysProperty<_ReportingState>>[
    TemporalProperty.always(
      'TypeOK',
      prop<_ReportingState>((_) => true, label: 'TypeOK'),
    ),
    TemporalProperty.always(
      'RecipientsExact',
      prop<_ReportingState>((s) {
        for (final d in s.delivered) {
          switch (d.to) {
            case _RepTo.initialize:
              if (d != expectedInitialize(s)) return false;
            case _RepTo.force:
              if (d != expectedForce(s)) return false;
            case _RepTo.dispose:
              if (d != expectedDispose(s)) return false;
          }
        }
        for (var i = 0; i < s.delivered.length; i++) {
          for (var j = i + 1; j < s.delivered.length; j++) {
            if (s.delivered[i].to == s.delivered[j].to &&
                s.delivered[i] != s.delivered[j]) {
              return false;
            }
          }
        }
        return true;
      }, label: 'RecipientsExact'),
    ),
    TemporalProperty.always(
      'NoLostDisposeFailure',
      prop<_ReportingState>((s) {
        if (!s.settled || !s.isDelivered) return true;
        final reported = s.reportedDisposeFailures;
        for (var id = 1; id <= numIds; id++) {
          final bit = 1 << (id - 1);
          final rf = (s.releaseFailsMask & bit) != 0;
          final ran =
              (s.path == _RepPath.members && s.anyMemberFailed) ||
              (s.path == _RepPath.lazy && s.lz == _RepLazy.failed) ||
              (s.path == _RepPath.lazy &&
                  s.lz == _RepLazy.created &&
                  s.shutdown == _RepShut.done);
          if (rf && ran && (reported & bit) == 0) return false;
        }
        return true;
      }, label: 'NoLostDisposeFailure'),
    ),
    TemporalProperty.always(
      'CausePreserved',
      prop<_ReportingState>((s) {
        for (final d in s.delivered) {
          if (d.to == _RepTo.initialize &&
              d.cause != _memberCause(s.firstFailedMember)) {
            return false;
          }
          if (d.to == _RepTo.force && s.lz == _RepLazy.failed) {
            final expected = s.settledLate
                ? _RepCause.disposedLazy
                : _RepCause.secondStep;
            if (d.cause != expected) return false;
          }
        }
        return true;
      }, label: 'CausePreserved'),
    ),
  ];

  final selectedInvariants = onlyInvariants == null
      ? allInvariants
      : allInvariants.where((p) => onlyInvariants.contains(p.name)).toList();

  return TemporalModel<_ReportingState>(
    name: name,
    initialStates: [
      for (var rfMask = 0; rfMask < (1 << numIds); rfMask++)
        _ReportingState(
          path: path,
          releaseFailsMask: rfMask,
          st: List<_RepMem>.filled(numMembers, _RepMem.run),
          lz: _RepLazy.idle,
          shutdown: _RepShut.none,
          pendingMask: 0,
          settledLate: false,
          delivered: const [],
        ),
    ],
    actions: [
      if (path == _RepPath.members) ...[
        for (var m = 0; m < numMembers; m++)
          ModelAction<_ReportingState>(
            name: 'FinishMember:${m + 1}',
            guard: (s) => s.st[m] == _RepMem.run,
            step: (s) => [
              for (final res in const [_RepMem.ok, _RepMem.failed])
                _ReportingState(
                  path: s.path,
                  releaseFailsMask: s.releaseFailsMask,
                  st: _replaceAt(s.st, m, res),
                  lz: s.lz,
                  shutdown: s.shutdown,
                  pendingMask: s.pendingMask,
                  settledLate: s.settledLate,
                  delivered: s.delivered,
                ),
            ],
          ),
        ModelAction<_ReportingState>.deterministic(
          name: 'Deliver',
          guard: (s) =>
              s.st.every((e) => e != _RepMem.run) &&
              s.anyMemberFailed &&
              s.delivered.isEmpty &&
              fault != 'NoDeliver',
          step: (s) {
            final first = s.firstFailedMember;
            var ownMask = 0;
            if (fault == 'DropLater') {
              ownMask = disposeFailureOf(s.releaseFailsMask, first);
            } else {
              for (var m = 1; m <= numMembers; m++) {
                if (s.st[m - 1] == _RepMem.failed) {
                  ownMask |= disposeFailureOf(s.releaseFailsMask, m);
                }
              }
            }
            var deactMask = 0;
            for (var m = 1; m <= numMembers; m++) {
              if (s.st[m - 1] != _RepMem.failed) {
                deactMask |= disposeFailureOf(s.releaseFailsMask, m);
              }
            }
            return _ReportingState(
              path: s.path,
              releaseFailsMask: s.releaseFailsMask,
              st: s.st,
              lz: s.lz,
              shutdown: s.shutdown,
              pendingMask: s.pendingMask,
              settledLate: s.settledLate,
              delivered: [
                _RepRecord(
                  to: _RepTo.initialize,
                  cause: _memberCause(first),
                  dfMask: ownMask | deactMask,
                ),
              ],
            );
          },
        ),
      ],
      if (path == _RepPath.lazy) ...[
        ModelAction<_ReportingState>.deterministic(
          name: 'Acquire',
          guard: (s) => s.lz == _RepLazy.idle && s.shutdown == _RepShut.none,
          step: (s) => _ReportingState(
            path: s.path,
            releaseFailsMask: s.releaseFailsMask,
            st: s.st,
            lz: _RepLazy.acquired,
            shutdown: s.shutdown,
            pendingMask: s.pendingMask,
            settledLate: s.settledLate,
            delivered: s.delivered,
          ),
        ),
        ModelAction<_ReportingState>.deterministic(
          name: 'Succeed',
          guard: (s) => s.lz == _RepLazy.acquired,
          step: (s) => _ReportingState(
            path: s.path,
            releaseFailsMask: s.releaseFailsMask,
            st: s.st,
            lz: _RepLazy.created,
            shutdown: s.shutdown,
            pendingMask: s.pendingMask,
            settledLate: s.shutdown != _RepShut.none,
            delivered: [
              ...s.delivered,
              _RepRecord(
                to: _RepTo.force,
                cause: s.shutdown == _RepShut.none
                    ? _RepCause.none
                    : _RepCause.disposedLazy,
                dfMask: 0,
              ),
            ],
          ),
        ),
        ModelAction<_ReportingState>.deterministic(
          name: 'Fail',
          guard: (s) => s.lz == _RepLazy.acquired,
          step: (s) {
            final df = disposeFailureOf(s.releaseFailsMask, 1);
            if (s.shutdown == _RepShut.none) {
              final _RepCause cause;
              if (fault == 'DisposeFailureReplacesCause' && df != 0) {
                cause = _RepCause.none;
              } else if (fault == 'DisposedEarly') {
                cause = _RepCause.disposedLazy;
              } else {
                cause = _RepCause.secondStep;
              }
              return _ReportingState(
                path: s.path,
                releaseFailsMask: s.releaseFailsMask,
                st: s.st,
                lz: _RepLazy.failed,
                shutdown: s.shutdown,
                pendingMask: s.pendingMask,
                settledLate: false,
                delivered: [
                  ...s.delivered,
                  _RepRecord(
                    to: _RepTo.force,
                    cause: cause,
                    dfMask: fault == 'DisposedEarly' ? 0 : df,
                  ),
                ],
              );
            }
            return _ReportingState(
              path: s.path,
              releaseFailsMask: s.releaseFailsMask,
              st: s.st,
              lz: _RepLazy.failed,
              shutdown: s.shutdown,
              pendingMask:
                  (fault == 'SwallowShutdown' || fault == 'MisrouteShutdown')
                  ? s.pendingMask
                  : (s.pendingMask | df),
              settledLate: true,
              delivered: [
                ...s.delivered,
                _RepRecord(
                  to: _RepTo.force,
                  cause: _RepCause.disposedLazy,
                  dfMask: fault == 'MisrouteShutdown' ? df : 0,
                ),
              ],
            );
          },
        ),
        ModelAction<_ReportingState>.deterministic(
          name: 'BeginShutdown',
          guard: (s) => s.shutdown == _RepShut.none,
          step: (s) => _ReportingState(
            path: s.path,
            releaseFailsMask: s.releaseFailsMask,
            st: s.st,
            lz: s.lz,
            shutdown: _RepShut.begun,
            pendingMask: s.pendingMask,
            settledLate: s.settledLate,
            delivered: s.delivered,
          ),
        ),
        ModelAction<_ReportingState>.deterministic(
          name: 'FinishShutdown',
          guard: (s) =>
              s.shutdown == _RepShut.begun &&
              (s.lz == _RepLazy.idle ||
                  s.lz == _RepLazy.created ||
                  s.lz == _RepLazy.failed),
          step: (s) {
            final own = s.lz == _RepLazy.created
                ? disposeFailureOf(s.releaseFailsMask, 1)
                : 0;
            return _ReportingState(
              path: s.path,
              releaseFailsMask: s.releaseFailsMask,
              st: s.st,
              lz: s.lz,
              shutdown: _RepShut.done,
              pendingMask: s.pendingMask,
              settledLate: s.settledLate,
              delivered: [
                ...s.delivered,
                _RepRecord(
                  to: _RepTo.dispose,
                  cause: _RepCause.none,
                  dfMask: s.pendingMask | own,
                ),
              ],
            );
          },
        ),
      ],
    ],
    fairness: fair
        ? [
            if (path == _RepPath.members) ...[
              FairnessConstraint.weakFair('Deliver'),
              for (var m = 1; m <= numMembers; m++)
                FairnessConstraint.weakFair('FinishMember:$m'),
            ],
            if (path == _RepPath.lazy) ...[
              FairnessConstraint.weakFairMatching(
                'SucceedOrFail',
                (a) => a == 'Succeed' || a == 'Fail',
              ),
              FairnessConstraint.weakFair('FinishShutdown'),
            ],
          ]
        : const [],
    invariants: selectedInvariants,
    liveness: includeProgress
        ? [
            // Since Settled and Delivered are monotone once entered,
            // <>[](Settled => Delivered) is equivalent to Settled ~> Delivered.
            TemporalProperty.leadsTo(
              'ReportingCompletes',
              prop<_ReportingState>((s) => s.settled, label: 'Settled'),
              prop<_ReportingState>((s) => s.isDelivered, label: 'Delivered'),
            ),
          ]
        : const [],
    checkDeadlock: false,
  );
}

TemporalModel<_ReportingState> _repMembers() => _buildReporting(
  name: 'ReportingMembers',
  path: _RepPath.members,
  fault: 'none',
);

TemporalModel<_ReportingState> _repMembersProgress() => _buildReporting(
  name: 'ReportingMembersProgress',
  path: _RepPath.members,
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_ReportingState> _repLazy() =>
    _buildReporting(name: 'ReportingLazy', path: _RepPath.lazy, fault: 'none');

TemporalModel<_ReportingState> _repLazyProgress() => _buildReporting(
  name: 'ReportingLazyProgress',
  path: _RepPath.lazy,
  fault: 'none',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

TemporalModel<_ReportingState> _repNegDropLater() => _buildReporting(
  name: 'ReportingNegDropLater',
  path: _RepPath.members,
  fault: 'DropLater',
  onlyInvariants: const {'TypeOK', 'NoLostDisposeFailure'},
);

TemporalModel<_ReportingState> _repNegDisposeFailureReplacesCause() =>
    _buildReporting(
      name: 'ReportingNegDisposeFailureReplacesCause',
      path: _RepPath.lazy,
      fault: 'DisposeFailureReplacesCause',
      onlyInvariants: const {'TypeOK', 'CausePreserved'},
    );

TemporalModel<_ReportingState> _repNegSwallowShutdown() => _buildReporting(
  name: 'ReportingNegSwallowShutdown',
  path: _RepPath.lazy,
  fault: 'SwallowShutdown',
  onlyInvariants: const {'TypeOK', 'NoLostDisposeFailure'},
);

TemporalModel<_ReportingState> _repNegMisrouteShutdown() => _buildReporting(
  name: 'ReportingNegMisrouteShutdown',
  path: _RepPath.lazy,
  fault: 'MisrouteShutdown',
  onlyInvariants: const {'TypeOK', 'RecipientsExact'},
);

TemporalModel<_ReportingState> _repNegDisposedEarly() => _buildReporting(
  name: 'ReportingNegDisposedEarly',
  path: _RepPath.lazy,
  fault: 'DisposedEarly',
  onlyInvariants: const {'TypeOK', 'CausePreserved'},
);

TemporalModel<_ReportingState> _repNegNoDeliver() => _buildReporting(
  name: 'ReportingNegNoDeliver',
  path: _RepPath.members,
  fault: 'NoDeliver',
  fair: true,
  onlyInvariants: const {'TypeOK'},
  includeProgress: true,
);

// ===========================================================================
// Test entry points
// ===========================================================================

void main() {
  group('TLA+ Port — Medium DI Core Models (34 scenarios)', () {
    test('Lazy.tla (lifecycle/) — 14/14 scenarios', () async {
      final scenarios = <ModelScenario<_LazyState>>[
        ModelScenario.pass(name: 'LazyConforming', buildModel: _lazyConforming),
        ModelScenario.pass(
          name: 'LazyConformingWide',
          buildModel: _lazyConformingWide,
        ),
        ModelScenario.pass(
          name: 'LazyRequestConforming',
          buildModel: _lazyRequestConforming,
        ),
        ModelScenario.pass(name: 'LazyProgress', buildModel: _lazyProgress),
        ModelScenario.pass(
          name: 'LazyRequestProgress',
          buildModel: _lazyRequestProgress,
        ),
        ModelScenario.negative(
          name: 'LazyNegEagerAcquire',
          buildModel: _lazyNegEagerAcquire,
          expectation: ModelExpectation.violatesInvariant('AcquireOnlyOnUse'),
        ),
        ModelScenario.negative(
          name: 'LazyNegNoMemo',
          buildModel: _lazyNegNoMemo,
          expectation: ModelExpectation.violatesInvariant('AtMostOneSuccess'),
        ),
        ModelScenario.negative(
          name: 'LazyNegNoSingleFlight',
          buildModel: _lazyNegNoSingleFlight,
          expectation: ModelExpectation.violatesInvariant('SingleFlight'),
        ),
        ModelScenario.negative(
          name: 'LazyNegAcquireAfterRelease',
          buildModel: _lazyNegAcquireAfterRelease,
          expectation: ModelExpectation.violatesInvariant(
            'NoAcquireAfterRelease',
          ),
        ),
        ModelScenario.negative(
          name: 'LazyNegSelfRelease',
          buildModel: _lazyNegSelfRelease,
          expectation: ModelExpectation.violatesInvariant('ReleaseAtMostOnce'),
        ),
        ModelScenario.negative(
          name: 'LazyNegDropLease',
          buildModel: _lazyNegDropLease,
          expectation: ModelExpectation.violatesInvariant('LeaseAccounted'),
        ),
        ModelScenario.negative(
          name: 'LazyNegNoSettleWait',
          buildModel: _lazyNegNoSettleWait,
          expectation: ModelExpectation.violatesInvariant('DependentFirst'),
        ),
        ModelScenario.negative(
          name: 'LazyNegWaitForCallers',
          buildModel: _lazyNegWaitForCallers,
          expectation: ModelExpectation.violatesLiveness('ReleaseCompletes'),
        ),
        ModelScenario.negative(
          name: 'LazyNegForceAfterRequest',
          buildModel: _lazyNegForceAfterRequest,
          expectation: ModelExpectation.violatesInvariant(
            'NoCreationAfterRequest',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 300000, maxDepth: 100);
      final report = await checker.verifySuiteParallel(
        'Lazy',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[Lazy.tla] 14/14 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });

    test('Disposal.tla — 10/10 scenarios', () async {
      final scenarios = <ModelScenario<_DisposalState>>[
        ModelScenario.pass(
          name: 'DisposalConforming',
          buildModel: _dispConforming,
        ),
        ModelScenario.pass(name: 'DisposalProgress', buildModel: _dispProgress),
        ModelScenario.pass(
          name: 'DisposalHeldIgnoreProgress',
          buildModel: _dispHeldIgnoreProgress,
        ),
        ModelScenario.negative(
          name: 'DisposalNegCompleteEarly',
          buildModel: _dispNegCompleteEarly,
          expectation: ModelExpectation.violatesInvariant(
            'CompleteAfterCleanup',
          ),
        ),
        ModelScenario.negative(
          name: 'DisposalNegDisposedShortcut',
          buildModel: _dispNegDisposedShortcut,
          expectation: ModelExpectation.violatesInvariant('NoopAfterEnd'),
        ),
        ModelScenario.negative(
          name: 'DisposalNegShareFirst',
          buildModel: _dispNegShareFirst,
          expectation: ModelExpectation.violatesInvariant('NoSelfWait'),
        ),
        ModelScenario.negative(
          name: 'DisposalNegMarkFirst',
          buildModel: _dispNegMarkFirst,
          expectation: ModelExpectation.violatesInvariant(
            'NoMarkWithoutDisposal',
          ),
        ),
        ModelScenario.negative(
          name: 'DisposalNegShareFirstProgress',
          buildModel: _dispNegShareFirstProgress,
          expectation: ModelExpectation.violatesLiveness('DisposalCompletes'),
        ),
        ModelScenario.negative(
          name: 'DisposalNegNoWait',
          buildModel: _dispNegNoWait,
          expectation: ModelExpectation.violatesInvariant(
            'NoDisposalWhileHeld',
          ),
        ),
        ModelScenario.negative(
          name: 'DisposalNegLoseDescendant',
          buildModel: _dispNegLoseDescendant,
          expectation: ModelExpectation.violatesLiveness(
            'HeldDisposalProgress',
          ),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 200000, maxDepth: 80);
      final report = await checker.verifySuiteParallel(
        'Disposal',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[Disposal.tla] 10/10 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });

    test('Reporting.tla — 10/10 scenarios', () async {
      final scenarios = <ModelScenario<_ReportingState>>[
        ModelScenario.pass(name: 'ReportingMembers', buildModel: _repMembers),
        ModelScenario.pass(
          name: 'ReportingMembersProgress',
          buildModel: _repMembersProgress,
        ),
        ModelScenario.pass(name: 'ReportingLazy', buildModel: _repLazy),
        ModelScenario.pass(
          name: 'ReportingLazyProgress',
          buildModel: _repLazyProgress,
        ),
        ModelScenario.negative(
          name: 'ReportingNegDropLater',
          buildModel: _repNegDropLater,
          expectation: ModelExpectation.violatesInvariant(
            'NoLostDisposeFailure',
          ),
        ),
        ModelScenario.negative(
          name: 'ReportingNegDisposeFailureReplacesCause',
          buildModel: _repNegDisposeFailureReplacesCause,
          expectation: ModelExpectation.violatesInvariant('CausePreserved'),
        ),
        ModelScenario.negative(
          name: 'ReportingNegSwallowShutdown',
          buildModel: _repNegSwallowShutdown,
          expectation: ModelExpectation.violatesInvariant(
            'NoLostDisposeFailure',
          ),
        ),
        ModelScenario.negative(
          name: 'ReportingNegMisrouteShutdown',
          buildModel: _repNegMisrouteShutdown,
          expectation: ModelExpectation.violatesInvariant('RecipientsExact'),
        ),
        ModelScenario.negative(
          name: 'ReportingNegDisposedEarly',
          buildModel: _repNegDisposedEarly,
          expectation: ModelExpectation.violatesInvariant('CausePreserved'),
        ),
        ModelScenario.negative(
          name: 'ReportingNegNoDeliver',
          buildModel: _repNegNoDeliver,
          expectation: ModelExpectation.violatesLiveness('ReportingCompletes'),
        ),
      ];
      final sw = Stopwatch()..start();
      const checker = ModelChecker(maxStates: 100000, maxDepth: 50);
      final report = await checker.verifySuiteParallel(
        'Reporting',
        scenarios,
        workers: 4,
      );
      sw.stop();
      print(report.formatSummary());
      report.assertAllMatched();
      print(
        '[Reporting.tla] 10/10 matched in ${sw.elapsedMilliseconds}ms '
        '(states=${report.totalStatesExplored}, '
        'transitions=${report.totalTransitionsExplored})',
      );
    });
  });
}
