// Large-model pilot porting ALL 37 scenarios from fp_di's largest TLA+ specs:
// - Integration.tla (16/16 scenarios via verifySuiteParallel)
// - Reconcile.tla   (21/21 scenarios via verifySuiteParallel)
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ===========================================================================
// Suite 1: Integration.tla (all 16 scenarios)
// ===========================================================================

enum _Cause { owner, withdrawal }

enum _Via { initialize, reconcile }

enum _IntFault {
  none,
  misrouteLate,
  dropLate,
  secondCallerOk,
  overlapDispose,
  rollbackAtSignal,
  reactivateEarly,
  rollbackAwaitsDispose,
}

enum _ActPhase { flight, landed, rolledBack, done }

enum _SigKind { none, owner, withdrawal }

enum _RPhase { setup, active, dormant, removed, reactivated }

enum _DispPhase { none, queued, running, marked, done }

enum _PubRel { na, idle, finished }

enum _CallerPhase { idle, waiting, got, noop }

enum _RecTarget { initialize, errors, dispose }

enum _RecKind { canceled, ok, dispose, failed }

final class _DeliveryRec {
  final _RecTarget to;
  final int who; // 0 for initialize/errors, 1 or 2 for dispose callers
  final _RecKind kind;
  final bool hasLate;
  final bool hasPub;

  const _DeliveryRec({
    required this.to,
    required this.who,
    required this.kind,
    required this.hasLate,
    required this.hasPub,
  });

  String get tag =>
      '${to.index}:$who:${kind.index}:${hasLate ? 1 : 0}:${hasPub ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _DeliveryRec && tag == other.tag;

  @override
  int get hashCode => tag.hashCode;

  @override
  String toString() =>
      'Rec(to=${to.name}, who=$who, kind=${kind.name}, '
      'late=$hasLate, pub=$hasPub)';
}

final class _IntegrationState {
  final bool lateFails;
  final bool pubFails;
  final bool fallback;
  final _ActPhase act;
  final bool landed;
  final int relLate;
  final _SigKind sig;
  final bool awaiting;
  final _RPhase rph;
  final _DispPhase disp;
  final _PubRel pubRel;
  final bool recon;
  final List<_CallerPhase> callers; // indices 0..callerCount-1
  final int firstC; // 0 or 1..callerCount
  final List<_DeliveryRec> delivered; // sorted unique by tag
  final String _key;

  _IntegrationState({
    required this.lateFails,
    required this.pubFails,
    required this.fallback,
    required this.act,
    required this.landed,
    required this.relLate,
    required this.sig,
    required this.awaiting,
    required this.rph,
    required this.disp,
    required this.pubRel,
    required this.recon,
    required List<_CallerPhase> callers,
    required this.firstC,
    required List<_DeliveryRec> delivered,
  }) : callers = List<_CallerPhase>.unmodifiable(callers),
       delivered = _canonicalRecs(delivered),
       _key = _buildKey(
         lateFails,
         pubFails,
         fallback,
         act,
         landed,
         relLate,
         sig,
         awaiting,
         rph,
         disp,
         pubRel,
         recon,
         callers,
         firstC,
         _canonicalRecs(delivered),
       );

  static List<_DeliveryRec> _canonicalRecs(List<_DeliveryRec> raw) {
    if (raw.isEmpty) return const [];
    final map = <String, _DeliveryRec>{for (final r in raw) r.tag: r};
    final keys = map.keys.toList()..sort();
    return List<_DeliveryRec>.unmodifiable([for (final k in keys) map[k]!]);
  }

  static String _buildKey(
    bool lateFails,
    bool pubFails,
    bool fallback,
    _ActPhase act,
    bool landed,
    int relLate,
    _SigKind sig,
    bool awaiting,
    _RPhase rph,
    _DispPhase disp,
    _PubRel pubRel,
    bool recon,
    List<_CallerPhase> callers,
    int firstC,
    List<_DeliveryRec> recs,
  ) =>
      '${lateFails ? 1 : 0}${pubFails ? 1 : 0}${fallback ? 1 : 0}'
      '${act.index}${landed ? 1 : 0}$relLate${sig.index}${awaiting ? 1 : 0}'
      '${rph.index}${disp.index}${pubRel.index}${recon ? 1 : 0}'
      '${callers.map((c) => c.index).join()}|$firstC|'
      '${recs.map((r) => r.tag).join(',')}';

  _IntegrationState copyWith({
    _ActPhase? act,
    bool? landed,
    int? relLate,
    _SigKind? sig,
    bool? awaiting,
    _RPhase? rph,
    _DispPhase? disp,
    _PubRel? pubRel,
    bool? recon,
    List<_CallerPhase>? callers,
    int? firstC,
    List<_DeliveryRec>? delivered,
  }) => _IntegrationState(
    lateFails: lateFails,
    pubFails: pubFails,
    fallback: fallback,
    act: act ?? this.act,
    landed: landed ?? this.landed,
    relLate: relLate ?? this.relLate,
    sig: sig ?? this.sig,
    awaiting: awaiting ?? this.awaiting,
    rph: rph ?? this.rph,
    disp: disp ?? this.disp,
    pubRel: pubRel ?? this.pubRel,
    recon: recon ?? this.recon,
    callers: callers ?? this.callers,
    firstC: firstC ?? this.firstC,
    delivered: delivered ?? this.delivered,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _IntegrationState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => _key;
}

TemporalModel<_IntegrationState> _buildIntegrationModel({
  required String name,
  required _Cause cause,
  required _Via via,
  required List<bool> lateFailsSet,
  required List<bool> pubFailsSet,
  required List<bool> fallbackSet,
  required _IntFault fault,
  bool withLiveness = false,
  Set<String>? onlyInvariants,
  List<ModelWitness<_IntegrationState>> witnesses = const [],
}) {
  const callerCount = 2;

  List<_DeliveryRec> activationRecords({required bool hasLate}) {
    final toInitLate = cause == _Cause.owner && hasLate;
    final toErrLate =
        !(cause == _Cause.owner && via == _Via.initialize) && hasLate;
    return [
      if (via == _Via.initialize)
        _DeliveryRec(
          to: _RecTarget.initialize,
          who: 0,
          kind: cause == _Cause.owner ? _RecKind.canceled : _RecKind.ok,
          hasLate: toInitLate,
          hasPub: false,
        ),
      if (toErrLate)
        _DeliveryRec(
          to: _RecTarget.errors,
          who: 0,
          kind: _RecKind.dispose,
          hasLate: toErrLate,
          hasPub: false,
        ),
    ];
  }

  bool lateAttempted(_IntegrationState s) => s.lateFails && s.relLate >= 1;
  bool pubAttempted(_IntegrationState s) =>
      s.pubFails && s.pubRel == _PubRel.finished;

  bool reportedLate(_IntegrationState s) =>
      lateAttempted(s) &&
      fault != _IntFault.dropLate &&
      fault != _IntFault.misrouteLate;

  ({bool hasLate, bool hasPub}) disposalFailures(_IntegrationState s) => (
    hasLate: fault == _IntFault.misrouteLate && lateAttempted(s),
    hasPub: pubAttempted(s),
  );

  _DeliveryRec callerRec(_IntegrationState s, int c) {
    final df = (fault == _IntFault.secondCallerOk && c != s.firstC)
        ? (hasLate: false, hasPub: false)
        : disposalFailures(s);
    final ok = !df.hasLate && !df.hasPub;
    return _DeliveryRec(
      to: _RecTarget.dispose,
      who: c,
      kind: ok ? _RecKind.ok : _RecKind.failed,
      hasLate: df.hasLate,
      hasPub: df.hasPub,
    );
  }

  _DeliveryRec expectedCaller(_IntegrationState s, int c) {
    final expPub = cause == _Cause.withdrawal && s.pubFails;
    return _DeliveryRec(
      to: _RecTarget.dispose,
      who: c,
      kind: expPub ? _RecKind.failed : _RecKind.ok,
      hasLate: false,
      hasPub: expPub,
    );
  }

  final initialStates = <_IntegrationState>[
    for (final lf in lateFailsSet)
      for (final pf in pubFailsSet)
        for (final fb in fallbackSet)
          _IntegrationState(
            lateFails: lf,
            pubFails: pf,
            fallback: fb,
            act: _ActPhase.flight,
            landed: false,
            relLate: 0,
            sig: _SigKind.none,
            awaiting: false,
            rph: _RPhase.setup,
            disp: _DispPhase.none,
            pubRel: cause == _Cause.withdrawal ? _PubRel.idle : _PubRel.na,
            recon: false,
            callers: const [_CallerPhase.idle, _CallerPhase.idle],
            firstC: 0,
            delivered: const [],
          ),
  ];

  final allInvariants = <AlwaysProperty<_IntegrationState>>[
    TemporalProperty.invariant('RecipientsExact', (s) {
      final expAct = activationRecords(hasLate: s.lateFails);
      for (final d in s.delivered) {
        if (d.to == _RecTarget.initialize || d.to == _RecTarget.errors) {
          if (!expAct.contains(d)) return false;
        } else {
          if (d != expectedCaller(s, d.who)) return false;
        }
      }
      for (var i = 0; i < s.delivered.length; i++) {
        for (var j = i + 1; j < s.delivered.length; j++) {
          final d1 = s.delivered[i];
          final d2 = s.delivered[j];
          if (d1.to == d2.to && d1.who == d2.who && d1 != d2) return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant('ActivationDelivered', (s) {
      if (!(s.act == _ActPhase.done && s.rph != _RPhase.active)) return true;
      final expAct = activationRecords(hasLate: s.lateFails);
      return expAct.every(s.delivered.contains);
    }),
    TemporalProperty.invariant('CallersAgree', (s) {
      final dispRecs = [
        for (final d in s.delivered)
          if (d.to == _RecTarget.dispose) d,
      ];
      for (var i = 0; i < dispRecs.length; i++) {
        for (var j = i + 1; j < dispRecs.length; j++) {
          if (dispRecs[i].kind != dispRecs[j].kind ||
              dispRecs[i].hasLate != dispRecs[j].hasLate ||
              dispRecs[i].hasPub != dispRecs[j].hasPub) {
            return false;
          }
        }
      }
      return true;
    }),
    TemporalProperty.invariant('NoLostDisposeFailure', (s) {
      if (!(s.act == _ActPhase.done &&
          (s.disp == _DispPhase.none || s.disp == _DispPhase.done))) {
        return true;
      }
      if (lateAttempted(s) && !s.delivered.any((d) => d.hasLate)) {
        return false;
      }
      if (pubAttempted(s) && !s.delivered.any((d) => d.hasPub)) {
        return false;
      }
      return true;
    }),
    TemporalProperty.invariant('ReleaseAtMostOnce', (s) => s.relLate <= 1),
    TemporalProperty.invariant('LeaseAccounted', (s) {
      if (s.act == _ActPhase.done && s.rph != _RPhase.active && s.landed) {
        return s.relLate == 1;
      }
      return true;
    }),
    TemporalProperty.invariant('SettleBeforeRollback', (s) {
      if (s.act == _ActPhase.rolledBack || s.act == _ActPhase.done) {
        return s.landed;
      }
      return true;
    }),
    TemporalProperty.invariant('NoCommitAfterCancel', (s) {
      if (s.rph == _RPhase.active) return s.sig == _SigKind.none;
      return true;
    }),
    TemporalProperty.invariant('DisposalAfterRollback', (s) {
      if (s.disp == _DispPhase.running ||
          s.disp == _DispPhase.marked ||
          s.disp == _DispPhase.done) {
        return s.act == _ActPhase.done;
      }
      return true;
    }),
    TemporalProperty.invariant('NoReactivateBeforeWithdrawal', (s) {
      if (s.rph != _RPhase.reactivated) return true;
      return cause == _Cause.withdrawal &&
          !s.awaiting &&
          s.pubRel == _PubRel.finished;
    }),
  ];

  return TemporalModel<_IntegrationState>(
    name: name,
    initialStates: initialStates,
    actions: [
      ModelAction.deterministic(
        name: 'Land',
        guard: (s) => !s.landed,
        step: (s) => s.copyWith(
          landed: true,
          act: s.act == _ActPhase.flight ? _ActPhase.landed : s.act,
        ),
      ),
      ModelAction.deterministic(
        name: 'Commit',
        guard: (s) => s.act == _ActPhase.landed && s.sig == _SigKind.none,
        step: (s) => s.copyWith(act: _ActPhase.done, rph: _RPhase.active),
      ),
      ModelAction.deterministic(
        name: 'Rollback',
        guard: (s) =>
            s.sig != _SigKind.none &&
            (s.act == _ActPhase.landed ||
                (fault == _IntFault.rollbackAtSignal &&
                    s.act == _ActPhase.flight)),
        step: (s) => s.copyWith(
          act: _ActPhase.rolledBack,
          relLate: s.landed ? s.relLate + 1 : s.relLate,
        ),
      ),
      ModelAction.deterministic(
        name: 'Deliver',
        guard: (s) =>
            s.act == _ActPhase.rolledBack &&
            (fault != _IntFault.rollbackAwaitsDispose ||
                s.disp == _DispPhase.done),
        step: (s) => s.copyWith(
          act: _ActPhase.done,
          rph:
              (s.rph == _RPhase.removed ||
                  (cause == _Cause.owner && via == _Via.initialize))
              ? _RPhase.removed
              : _RPhase.dormant,
          delivered: [
            ...s.delivered,
            ...activationRecords(hasLate: reportedLate(s)),
          ],
        ),
      ),
      for (var c = 1; c <= callerCount; c++)
        ModelAction.deterministic(
          name: 'HostDispose_$c',
          guard: (s) =>
              s.callers[c - 1] == _CallerPhase.idle &&
              (s.disp != _DispPhase.none ||
                  s.act == _ActPhase.flight ||
                  s.act == _ActPhase.landed),
          step: (s) {
            final nextCallers = List<_CallerPhase>.of(s.callers)
              ..[c - 1] = s.disp == _DispPhase.done
                  ? _CallerPhase.noop
                  : _CallerPhase.waiting;
            return s.copyWith(
              callers: nextCallers,
              firstC: s.disp == _DispPhase.none ? c : s.firstC,
              disp: s.disp == _DispPhase.none ? _DispPhase.queued : s.disp,
              sig: s.disp == _DispPhase.none
                  ? (cause == _Cause.owner
                        ? _SigKind.owner
                        : _SigKind.withdrawal)
                  : s.sig,
              awaiting:
                  (s.disp == _DispPhase.none && cause == _Cause.withdrawal)
                  ? true
                  : s.awaiting,
            );
          },
        ),
      ModelAction.deterministic(
        name: 'StartTx',
        guard: (s) =>
            s.disp == _DispPhase.queued &&
            (s.act == _ActPhase.done || fault == _IntFault.overlapDispose),
        step: (s) => s.copyWith(disp: _DispPhase.running),
      ),
      ModelAction.deterministic(
        name: 'ReleasePub',
        guard: (s) => s.disp == _DispPhase.running && s.pubRel == _PubRel.idle,
        step: (s) => s.copyWith(pubRel: _PubRel.finished),
      ),
      ModelAction.deterministic(
        name: 'MarkDisposed',
        guard: (s) => s.disp == _DispPhase.running && s.pubRel != _PubRel.idle,
        step: (s) => s.copyWith(
          disp: _DispPhase.marked,
          rph: cause == _Cause.owner ? _RPhase.removed : s.rph,
        ),
      ),
      ModelAction.deterministic(
        name: 'FinishWithdrawal',
        guard: (s) => s.disp == _DispPhase.marked && s.awaiting,
        step: (s) => s.copyWith(awaiting: false),
      ),
      ModelAction.deterministic(
        name: 'Reconcile',
        guard: (s) => s.disp == _DispPhase.marked && !s.awaiting && !s.recon,
        step: (s) => s.copyWith(
          recon: true,
          rph:
              (cause == _Cause.withdrawal &&
                  s.fallback &&
                  s.rph == _RPhase.dormant)
              ? _RPhase.reactivated
              : s.rph,
        ),
      ),
      ModelAction.deterministic(
        name: 'FinishTx',
        guard: (s) => s.disp == _DispPhase.marked && !s.awaiting && s.recon,
        step: (s) {
          final nextCallers = List<_CallerPhase>.of(s.callers);
          final recs = List<_DeliveryRec>.of(s.delivered);
          for (var c = 1; c <= callerCount; c++) {
            if (s.callers[c - 1] == _CallerPhase.waiting) {
              nextCallers[c - 1] = _CallerPhase.got;
              recs.add(callerRec(s, c));
            }
          }
          return s.copyWith(
            disp: _DispPhase.done,
            callers: nextCallers,
            delivered: recs,
          );
        },
      ),
      if (fault == _IntFault.reactivateEarly)
        ModelAction.deterministic(
          name: 'ReactivateEarly',
          guard: (s) =>
              cause == _Cause.withdrawal &&
              s.fallback &&
              s.rph == _RPhase.dormant &&
              s.awaiting,
          step: (s) => s.copyWith(rph: _RPhase.reactivated),
        ),
    ],
    fairness: withLiveness
        ? [
            FairnessConstraint.weakFair('Land'),
            FairnessConstraint.weakFair('Commit'),
            FairnessConstraint.weakFair('Rollback'),
            FairnessConstraint.weakFair('Deliver'),
            FairnessConstraint.weakFair('StartTx'),
            FairnessConstraint.weakFair('ReleasePub'),
            FairnessConstraint.weakFair('MarkDisposed'),
            FairnessConstraint.weakFair('FinishWithdrawal'),
            FairnessConstraint.weakFair('Reconcile'),
            FairnessConstraint.weakFair('FinishTx'),
          ]
        : const [],
    invariants: [
      for (final inv in allInvariants)
        if (onlyInvariants == null || onlyInvariants.contains(inv.name)) inv,
    ],
    liveness: withLiveness
        ? [
            TemporalProperty.leadsTo(
              'IntegrationCompletes',
              prop<_IntegrationState>(
                (s) => s.act != _ActPhase.done,
                label: 'actActive',
              ),
              prop<_IntegrationState>(
                (s) => s.act == _ActPhase.done,
                label: 'actDone',
              ),
            ),
            TemporalProperty.leadsTo(
              'IntegrationCompletes_disp',
              prop<_IntegrationState>(
                (s) =>
                    s.disp == _DispPhase.queued ||
                    s.disp == _DispPhase.running ||
                    s.disp == _DispPhase.marked,
                label: 'dispActive',
              ),
              prop<_IntegrationState>(
                (s) => s.disp == _DispPhase.done,
                label: 'dispDone',
              ),
            ),
            TemporalProperty.leadsTo(
              'IntegrationCompletes_c1',
              prop<_IntegrationState>(
                (s) => s.callers[0] == _CallerPhase.waiting,
                label: 'c1Waiting',
              ),
              prop<_IntegrationState>(
                (s) => s.callers[0] == _CallerPhase.got,
                label: 'c1Got',
              ),
            ),
            TemporalProperty.leadsTo(
              'IntegrationCompletes_c2',
              prop<_IntegrationState>(
                (s) => s.callers[1] == _CallerPhase.waiting,
                label: 'c2Waiting',
              ),
              prop<_IntegrationState>(
                (s) => s.callers[1] == _CallerPhase.got,
                label: 'c2Got',
              ),
            ),
          ]
        : const [],
    witnesses: witnesses,
  );
}

// Top-level Integration builders (16 scenarios)
TemporalModel<_IntegrationState> _intOwnInitialize() => _buildIntegrationModel(
  name: 'IntegrationOwnInitialize',
  cause: _Cause.owner,
  via: _Via.initialize,
  lateFailsSet: const [true, false],
  pubFailsSet: const [false],
  fallbackSet: const [false],
  fault: _IntFault.none,
);

TemporalModel<_IntegrationState> _intOwnReconcile() => _buildIntegrationModel(
  name: 'IntegrationOwnReconcile',
  cause: _Cause.owner,
  via: _Via.reconcile,
  lateFailsSet: const [true, false],
  pubFailsSet: const [false],
  fallbackSet: const [false],
  fault: _IntFault.none,
);

TemporalModel<_IntegrationState> _intWithdrawInitialize() =>
    _buildIntegrationModel(
      name: 'IntegrationWithdrawInitialize',
      cause: _Cause.withdrawal,
      via: _Via.initialize,
      lateFailsSet: const [true, false],
      pubFailsSet: const [true, false],
      fallbackSet: const [true, false],
      fault: _IntFault.none,
    );

TemporalModel<_IntegrationState> _intWithdrawReconcile() =>
    _buildIntegrationModel(
      name: 'IntegrationWithdrawReconcile',
      cause: _Cause.withdrawal,
      via: _Via.reconcile,
      lateFailsSet: const [true, false],
      pubFailsSet: const [true, false],
      fallbackSet: const [true, false],
      fault: _IntFault.none,
    );

TemporalModel<_IntegrationState> _intOwnProgress() => _buildIntegrationModel(
  name: 'IntegrationOwnProgress',
  cause: _Cause.owner,
  via: _Via.initialize,
  lateFailsSet: const [true, false],
  pubFailsSet: const [false],
  fallbackSet: const [false],
  fault: _IntFault.none,
  withLiveness: true,
  onlyInvariants: const {},
);

TemporalModel<_IntegrationState> _intWithdrawProgress() =>
    _buildIntegrationModel(
      name: 'IntegrationWithdrawProgress',
      cause: _Cause.withdrawal,
      via: _Via.initialize,
      lateFailsSet: const [true, false],
      pubFailsSet: const [true, false],
      fallbackSet: const [true, false],
      fault: _IntFault.none,
      withLiveness: true,
      onlyInvariants: const {},
    );

TemporalModel<_IntegrationState> _intWitnessLateToInitialize() =>
    _buildIntegrationModel(
      name: 'IntegrationWitnessLateToInitialize',
      cause: _Cause.owner,
      via: _Via.initialize,
      lateFailsSet: const [true],
      pubFailsSet: const [false],
      fallbackSet: const [false],
      fault: _IntFault.none,
      onlyInvariants: const {},
      witnesses: [
        ModelWitness<_IntegrationState>(
          name: 'WitnessLateToInitialize',
          predicate: (s) => s.delivered.any(
            (d) => d.to == _RecTarget.initialize && d.hasLate,
          ),
        ),
      ],
    );

TemporalModel<_IntegrationState> _intWitnessSplitRouting() =>
    _buildIntegrationModel(
      name: 'IntegrationWitnessSplitRouting',
      cause: _Cause.withdrawal,
      via: _Via.reconcile,
      lateFailsSet: const [true],
      pubFailsSet: const [true],
      fallbackSet: const [false],
      fault: _IntFault.none,
      onlyInvariants: const {},
      witnesses: [
        ModelWitness<_IntegrationState>(
          name: 'WitnessSplitRouting',
          predicate: (s) {
            final hasErrLate = s.delivered.any(
              (d) => d.to == _RecTarget.errors && d.hasLate,
            );
            final hasC1 = s.delivered.any(
              (d) =>
                  d.to == _RecTarget.dispose &&
                  d.who == 1 &&
                  d.hasPub &&
                  !d.hasLate,
            );
            final hasC2 = s.delivered.any(
              (d) =>
                  d.to == _RecTarget.dispose &&
                  d.who == 2 &&
                  d.hasPub &&
                  !d.hasLate,
            );
            return hasErrLate && hasC1 && hasC2;
          },
        ),
      ],
    );

TemporalModel<_IntegrationState> _intWitnessReactivatedAfterFailure() =>
    _buildIntegrationModel(
      name: 'IntegrationWitnessReactivatedAfterFailure',
      cause: _Cause.withdrawal,
      via: _Via.initialize,
      lateFailsSet: const [false],
      pubFailsSet: const [true],
      fallbackSet: const [true],
      fault: _IntFault.none,
      onlyInvariants: const {},
      witnesses: [
        ModelWitness<_IntegrationState>(
          name: 'WitnessReactivatedAfterFailure',
          predicate: (s) => s.rph == _RPhase.reactivated && s.pubFails,
        ),
      ],
    );

TemporalModel<_IntegrationState> _intNegMisrouteLate() =>
    _buildIntegrationModel(
      name: 'IntegrationNegMisrouteLate',
      cause: _Cause.owner,
      via: _Via.initialize,
      lateFailsSet: const [true],
      pubFailsSet: const [false],
      fallbackSet: const [false],
      fault: _IntFault.misrouteLate,
      onlyInvariants: const {'RecipientsExact'},
    );

TemporalModel<_IntegrationState> _intNegDropLate() => _buildIntegrationModel(
  name: 'IntegrationNegDropLate',
  cause: _Cause.withdrawal,
  via: _Via.initialize,
  lateFailsSet: const [true],
  pubFailsSet: const [false],
  fallbackSet: const [false],
  fault: _IntFault.dropLate,
  onlyInvariants: const {'NoLostDisposeFailure'},
);

TemporalModel<_IntegrationState> _intNegSecondCallerOk() =>
    _buildIntegrationModel(
      name: 'IntegrationNegSecondCallerOk',
      cause: _Cause.withdrawal,
      via: _Via.initialize,
      lateFailsSet: const [false],
      pubFailsSet: const [true],
      fallbackSet: const [false],
      fault: _IntFault.secondCallerOk,
      onlyInvariants: const {'CallersAgree'},
    );

TemporalModel<_IntegrationState> _intNegOverlapDispose() =>
    _buildIntegrationModel(
      name: 'IntegrationNegOverlapDispose',
      cause: _Cause.withdrawal,
      via: _Via.initialize,
      lateFailsSet: const [true, false],
      pubFailsSet: const [true, false],
      fallbackSet: const [true, false],
      fault: _IntFault.overlapDispose,
      onlyInvariants: const {'DisposalAfterRollback'},
    );

TemporalModel<_IntegrationState> _intNegRollbackAtSignal() =>
    _buildIntegrationModel(
      name: 'IntegrationNegRollbackAtSignal',
      cause: _Cause.owner,
      via: _Via.initialize,
      lateFailsSet: const [true, false],
      pubFailsSet: const [false],
      fallbackSet: const [false],
      fault: _IntFault.rollbackAtSignal,
      onlyInvariants: const {'SettleBeforeRollback'},
    );

TemporalModel<_IntegrationState> _intNegReactivateEarly() =>
    _buildIntegrationModel(
      name: 'IntegrationNegReactivateEarly',
      cause: _Cause.withdrawal,
      via: _Via.initialize,
      lateFailsSet: const [false],
      pubFailsSet: const [true, false],
      fallbackSet: const [true],
      fault: _IntFault.reactivateEarly,
      onlyInvariants: const {'NoReactivateBeforeWithdrawal'},
    );

TemporalModel<_IntegrationState> _intNegRollbackAwaitsDispose() =>
    _buildIntegrationModel(
      name: 'IntegrationNegRollbackAwaitsDispose',
      cause: _Cause.owner,
      via: _Via.initialize,
      lateFailsSet: const [true],
      pubFailsSet: const [false],
      fallbackSet: const [false],
      fault: _IntFault.rollbackAwaitsDispose,
      withLiveness: true,
      onlyInvariants: const {},
    );

// ===========================================================================
// Suite 2: Reconcile.tla (all 21 scenarios)
// ===========================================================================

enum _RecTopology { g002, shadow, chain, feedback, collection, held }

enum _RecFault {
  none,
  unsettledSucceeds,
  skipRecheck,
  optionalRequired,
  publisherFirst,
  rebuildUnchanged,
  resurrectRemoved,
  activateWhileHeld,
  omitOptional,
  captureMembership,
  ownMember,
  childVisible,
}

enum _ScopeStatus { declared, initialized, requested, disposed }

enum _RecPc { idle, withdraw, check, dormant }

const int _scopeRoot = 0;
const int _scopeChild = 1;

final class _TopologyDef {
  final int nodeCount;
  final int keyCount;
  final List<int> scopeOf; // 0=root, 1=child
  final List<int> pubKey; // -1=none, else 0..keyCount-1
  final List<int> reqMask; // bitmask of keys
  final List<int> optMask; // bitmask of keys
  final List<bool> contributesC;
  final List<bool> colReqC;
  final List<bool> colOptC;
  final bool hasFeedback;

  const _TopologyDef({
    required this.nodeCount,
    required this.keyCount,
    required this.scopeOf,
    required this.pubKey,
    required this.reqMask,
    required this.optMask,
    required this.contributesC,
    required this.colReqC,
    required this.colOptC,
    required this.hasFeedback,
  });

  factory _TopologyDef.forKind(_RecTopology kind) {
    switch (kind) {
      case _RecTopology.g002:
        // int(root, pub kInt=0), watcher(child, opt kStr=1),
        // producer(child, req kInt=0, pub kStr=1)
        return const _TopologyDef(
          nodeCount: 3,
          keyCount: 2,
          scopeOf: [_scopeRoot, _scopeChild, _scopeChild],
          pubKey: [0, -1, 1],
          reqMask: [0, 0, 1],
          optMask: [0, 2, 0],
          contributesC: [false, false, false],
          colReqC: [false, false, false],
          colOptC: [false, false, false],
          hasFeedback: false,
        );
      case _RecTopology.shadow:
        // far(root, pub k=0), near(child, pub k=0), reader(child, req k=0)
        return const _TopologyDef(
          nodeCount: 3,
          keyCount: 1,
          scopeOf: [_scopeRoot, _scopeChild, _scopeChild],
          pubKey: [0, 0, -1],
          reqMask: [0, 0, 1],
          optMask: [0, 0, 0],
          contributesC: [false, false, false],
          colReqC: [false, false, false],
          colOptC: [false, false, false],
          hasFeedback: false,
        );
      case _RecTopology.chain:
        // a(root, pub k1=0), b(child, req k1=0, pub k2=1),
        // c(child, req k2=1, opt k1=0)
        return const _TopologyDef(
          nodeCount: 3,
          keyCount: 2,
          scopeOf: [_scopeRoot, _scopeChild, _scopeChild],
          pubKey: [0, 1, -1],
          reqMask: [0, 1, 2],
          optMask: [0, 0, 1],
          contributesC: [false, false, false],
          colReqC: [false, false, false],
          colOptC: [false, false, false],
          hasFeedback: false,
        );
      case _RecTopology.feedback:
        // x(root, opt K=0, pub L=1), y(root, req L=1, pub K=0)
        return const _TopologyDef(
          nodeCount: 2,
          keyCount: 2,
          scopeOf: [_scopeRoot, _scopeRoot],
          pubKey: [1, 0],
          reqMask: [0, 2],
          optMask: [1, 0],
          contributesC: [false, false],
          colReqC: [false, false],
          colOptC: [false, false],
          hasFeedback: true,
        );
      case _RecTopology.collection:
        // c1(root, pub m1=0, C), c2(child, req m1=0, pub m2=1, C),
        // rs(child, colreq C, pub m3=2, C), ro(root, colopt C)
        return const _TopologyDef(
          nodeCount: 4,
          keyCount: 3,
          scopeOf: [_scopeRoot, _scopeChild, _scopeChild, _scopeRoot],
          pubKey: [0, 1, 2, -1],
          reqMask: [0, 1, 0, 0],
          optMask: [0, 0, 0, 0],
          contributesC: [true, true, true, false],
          colReqC: [false, false, true, false],
          colOptC: [false, false, false, true],
          hasFeedback: false,
        );
      case _RecTopology.held:
        // x(root, pub kX=0), p(root, opt kX=0, pub kP=1), r(child, req kP=1)
        return const _TopologyDef(
          nodeCount: 3,
          keyCount: 2,
          scopeOf: [_scopeRoot, _scopeRoot, _scopeChild],
          pubKey: [0, 1, -1],
          reqMask: [0, 0, 2],
          optMask: [0, 1, 0],
          contributesC: [false, false, false],
          colReqC: [false, false, false],
          colOptC: [false, false, false],
          hasFeedback: false,
        );
    }
  }
}

final _recTopologies = <_RecTopology, _TopologyDef>{
  for (final k in _RecTopology.values) k: _TopologyDef.forKind(k),
};

final class _ReconcileState {
  final _ScopeStatus rootState;
  final _ScopeStatus childState;
  final int registeredMask;
  final int activeMask;
  final int blockedMask;
  final List<int>
  committed; // flat nodeCount * keyCount, 0=none, 1..n=nodeIdx+1
  final int withdrawingMask;
  final int permanentMask;
  final _RecPc pc;
  final _RecPc afterWithdraw;
  final int failedNowMask;
  final int initCallMask;
  final int passes;
  final bool diverged;
  final int failures;
  final int disposeFailures;
  final int removedMask;
  final bool neutral;
  final int unsettledMask;
  final bool held;
  final bool lateAct;
  final String _key;

  _ReconcileState({
    required this.rootState,
    required this.childState,
    required this.registeredMask,
    required this.activeMask,
    required this.blockedMask,
    required List<int> committed,
    required this.withdrawingMask,
    required this.permanentMask,
    required this.pc,
    required this.afterWithdraw,
    required this.failedNowMask,
    required this.initCallMask,
    required this.passes,
    required this.diverged,
    required this.failures,
    required this.disposeFailures,
    required this.removedMask,
    required this.neutral,
    required this.unsettledMask,
    required this.held,
    required this.lateAct,
  }) : committed = List<int>.unmodifiable(committed),
       _key = _buildKey(
         rootState,
         childState,
         registeredMask,
         activeMask,
         blockedMask,
         committed,
         withdrawingMask,
         permanentMask,
         pc,
         afterWithdraw,
         failedNowMask,
         initCallMask,
         passes,
         diverged,
         failures,
         disposeFailures,
         removedMask,
         neutral,
         unsettledMask,
         held,
         lateAct,
       );

  factory _ReconcileState.initial(int nCount, int kCount, bool initialHeld) =>
      _ReconcileState(
        rootState: _ScopeStatus.declared,
        childState: _ScopeStatus.declared,
        registeredMask: 0,
        activeMask: 0,
        blockedMask: 0,
        committed: List<int>.filled(nCount * kCount, 0),
        withdrawingMask: 0,
        permanentMask: 0,
        pc: _RecPc.idle,
        afterWithdraw: _RecPc.check,
        failedNowMask: 0,
        initCallMask: 0,
        passes: 0,
        diverged: false,
        failures: 0,
        disposeFailures: 0,
        removedMask: 0,
        neutral: false,
        unsettledMask: 0,
        held: initialHeld,
        lateAct: false,
      );

  static String _buildKey(
    _ScopeStatus rootState,
    _ScopeStatus childState,
    int registeredMask,
    int activeMask,
    int blockedMask,
    List<int> committed,
    int withdrawingMask,
    int permanentMask,
    _RecPc pc,
    _RecPc afterWithdraw,
    int failedNowMask,
    int initCallMask,
    int passes,
    bool diverged,
    int failures,
    int disposeFailures,
    int removedMask,
    bool neutral,
    int unsettledMask,
    bool held,
    bool lateAct,
  ) =>
      '${rootState.index}${childState.index}|'
      '$registeredMask:$activeMask:$blockedMask:'
      '$withdrawingMask:$permanentMask|'
      '${committed.join()}|'
      '${pc.index}${afterWithdraw.index}|'
      '$failedNowMask:$initCallMask:$passes:${diverged ? 1 : 0}:'
      '$failures:$disposeFailures:$removedMask:${neutral ? 1 : 0}:'
      '$unsettledMask:${held ? 1 : 0}:${lateAct ? 1 : 0}';

  _ScopeStatus scopeStatus(int scope) =>
      scope == _scopeRoot ? rootState : childState;

  bool isRegistered(int n) => (registeredMask & (1 << n)) != 0;
  bool isActive(int n) => (activeMask & (1 << n)) != 0;
  bool isBlocked(int n) => (blockedMask & (1 << n)) != 0;
  bool isWithdrawing(int n) => (withdrawingMask & (1 << n)) != 0;
  bool isPermanent(int n) => (permanentMask & (1 << n)) != 0;
  bool inFailedNow(int n) => (failedNowMask & (1 << n)) != 0;
  bool inInitCall(int n) => (initCallMask & (1 << n)) != 0;
  bool isRemoved(int n) => (removedMask & (1 << n)) != 0;

  _ReconcileState copyWith({
    _ScopeStatus? rootState,
    _ScopeStatus? childState,
    int? registeredMask,
    int? activeMask,
    int? blockedMask,
    List<int>? committed,
    int? withdrawingMask,
    int? permanentMask,
    _RecPc? pc,
    _RecPc? afterWithdraw,
    int? failedNowMask,
    int? initCallMask,
    int? passes,
    bool? diverged,
    int? failures,
    int? disposeFailures,
    int? removedMask,
    bool? neutral,
    int? unsettledMask,
    bool? held,
    bool? lateAct,
  }) => _ReconcileState(
    rootState: rootState ?? this.rootState,
    childState: childState ?? this.childState,
    registeredMask: registeredMask ?? this.registeredMask,
    activeMask: activeMask ?? this.activeMask,
    blockedMask: blockedMask ?? this.blockedMask,
    committed: committed ?? this.committed,
    withdrawingMask: withdrawingMask ?? this.withdrawingMask,
    permanentMask: permanentMask ?? this.permanentMask,
    pc: pc ?? this.pc,
    afterWithdraw: afterWithdraw ?? this.afterWithdraw,
    failedNowMask: failedNowMask ?? this.failedNowMask,
    initCallMask: initCallMask ?? this.initCallMask,
    passes: passes ?? this.passes,
    diverged: diverged ?? this.diverged,
    failures: failures ?? this.failures,
    disposeFailures: disposeFailures ?? this.disposeFailures,
    removedMask: removedMask ?? this.removedMask,
    neutral: neutral ?? this.neutral,
    unsettledMask: unsettledMask ?? this.unsettledMask,
    held: held ?? this.held,
    lateAct: lateAct ?? this.lateAct,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is _ReconcileState && _key == other._key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => _key;
}

TemporalModel<_ReconcileState> _buildReconcileModel({
  required String name,
  required _RecTopology topology,
  required bool initialHeld,
  required int maxFailures,
  required int maxDisposeFailures,
  required _RecFault fault,
  bool withSettles = false,
  bool withHeldProgress = false,
  Set<String>? onlyInvariants,
}) {
  final td = _recTopologies[topology]!;
  final nCount = td.nodeCount;
  final kCount = td.keyCount;
  final maxPasses = nCount + 1;

  bool scopeLive(_ReconcileState s, int sc) =>
      s.scopeStatus(sc) == _ScopeStatus.initialized;

  int binding(_ReconcileState s, int sc, int k) {
    for (var n = 0; n < nCount; n++) {
      if (td.scopeOf[n] == sc &&
          td.pubKey[n] == k &&
          s.isRegistered(n) &&
          s.isActive(n) &&
          !s.isWithdrawing(n)) {
        return n + 1;
      }
    }
    return 0;
  }

  int resolve(_ReconcileState s, int sc, int k, int owner) {
    final here = binding(s, sc, k);
    if (here != 0 && here != owner + 1) return here;
    if (sc == _scopeRoot) return 0;
    final up = binding(s, _scopeRoot, k);
    return up != owner + 1 ? up : 0;
  }

  int rtResolve(_ReconcileState s, int sc, int k, int owner) {
    final up = resolve(s, sc, k, owner);
    if (up != 0 || fault != _RecFault.childVisible) return up;
    if (sc == _scopeRoot) {
      final below = binding(s, _scopeChild, k);
      if (below != 0 && below != owner + 1) return below;
    }
    return up;
  }

  bool memberLive(_ReconcileState s, int m) =>
      s.scopeStatus(td.scopeOf[m]) == _ScopeStatus.declared ||
      s.isRegistered(m);

  int oracleReqMask(_ReconcileState s, int n) {
    var mask = td.reqMask[n];
    if (td.colReqC[n]) {
      for (var m = 0; m < nCount; m++) {
        if (!td.contributesC[m] || m == n) continue;
        if (td.scopeOf[m] <= td.scopeOf[n] && memberLive(s, m)) {
          mask |= (1 << td.pubKey[m]);
        }
      }
    }
    return mask;
  }

  int oracleOptMask(_ReconcileState s, int n) {
    var mask = td.optMask[n];
    if (td.colOptC[n]) {
      for (var m = 0; m < nCount; m++) {
        if (!td.contributesC[m] || m == n) continue;
        if (td.scopeOf[m] <= td.scopeOf[n] && memberLive(s, m)) {
          mask |= (1 << td.pubKey[m]);
        }
      }
    }
    return mask;
  }

  bool inScopeForRt(_ReconcileState s, int m, int readerScope) {
    if (fault == _RecFault.childVisible) return true;
    return td.scopeOf[m] <= readerScope;
  }

  int rtReqMask(_ReconcileState s, int n) {
    var mask = td.reqMask[n];
    if (td.colReqC[n]) {
      for (var m = 0; m < nCount; m++) {
        if (!td.contributesC[m]) continue;
        if (fault != _RecFault.ownMember && m == n) continue;
        if (!inScopeForRt(s, m, td.scopeOf[n])) continue;
        if (fault == _RecFault.captureMembership || memberLive(s, m)) {
          mask |= (1 << td.pubKey[m]);
        }
      }
    }
    return mask;
  }

  int rtOptMask(_ReconcileState s, int n) {
    var mask = td.optMask[n];
    if (td.colOptC[n]) {
      for (var m = 0; m < nCount; m++) {
        if (!td.contributesC[m]) continue;
        if (fault != _RecFault.ownMember && m == n) continue;
        if (!inScopeForRt(s, m, td.scopeOf[n])) continue;
        if (fault == _RecFault.captureMembership || memberLive(s, m)) {
          mask |= (1 << td.pubKey[m]);
        }
      }
    }
    return mask;
  }

  bool oracleChanged(_ReconcileState s, int n) {
    final reads = oracleReqMask(s, n) | oracleOptMask(s, n);
    final off = n * kCount;
    for (var k = 0; k < kCount; k++) {
      final expected = (reads & (1 << k)) != 0
          ? resolve(s, td.scopeOf[n], k, n)
          : 0;
      if (s.committed[off + k] != expected) return true;
    }
    return false;
  }

  bool rtChanged(_ReconcileState s, int n) {
    final reads = rtReqMask(s, n) | rtOptMask(s, n);
    final off = n * kCount;
    for (var k = 0; k < kCount; k++) {
      final expected = (reads & (1 << k)) != 0
          ? rtResolve(s, td.scopeOf[n], k, n)
          : 0;
      if (s.committed[off + k] != expected) return true;
    }
    return false;
  }

  bool oracleSatisfied(_ReconcileState s, int n) {
    final req = oracleReqMask(s, n);
    for (var k = 0; k < kCount; k++) {
      if ((req & (1 << k)) != 0 && resolve(s, td.scopeOf[n], k, n) == 0) {
        return false;
      }
    }
    return true;
  }

  bool rtSatisfied(_ReconcileState s, int n) {
    final req = rtReqMask(s, n);
    for (var k = 0; k < kCount; k++) {
      if ((req & (1 << k)) != 0 && rtResolve(s, td.scopeOf[n], k, n) == 0) {
        return false;
      }
    }
    if (fault == _RecFault.optionalRequired) {
      final opt = rtOptMask(s, n);
      for (var k = 0; k < kCount; k++) {
        if ((opt & (1 << k)) != 0 && rtResolve(s, td.scopeOf[n], k, n) == 0) {
          return false;
        }
      }
    }
    return true;
  }

  bool oracleEligible(_ReconcileState s, int n) =>
      s.isRegistered(n) &&
      !s.isActive(n) &&
      !s.isBlocked(n) &&
      scopeLive(s, td.scopeOf[n]) &&
      !s.inFailedNow(n) &&
      oracleSatisfied(s, n);

  bool rtEligible(_ReconcileState s, int n) {
    final regOk = s.isRegistered(n) || fault == _RecFault.resurrectRemoved;
    if (!regOk || s.isActive(n) || s.isBlocked(n) || s.inFailedNow(n)) {
      return false;
    }
    final scStatus = s.scopeStatus(td.scopeOf[n]);
    final scopeOk =
        scStatus == _ScopeStatus.initialized ||
        (fault == _RecFault.activateWhileHeld &&
            scStatus == _ScopeStatus.requested);
    return scopeOk && rtSatisfied(s, n);
  }

  int closure(_ReconcileState s, int seedMask) {
    var res = seedMask;
    while (true) {
      var next = res;
      for (var m = 0; m < nCount; m++) {
        if (!s.isActive(m)) continue;
        final off = m * kCount;
        for (var k = 0; k < kCount; k++) {
          final target = s.committed[off + k];
          if (target > 0 && (res & (1 << (target - 1))) != 0) {
            next |= (1 << m);
            break;
          }
        }
      }
      if (next == res) return res;
      res = next;
    }
  }

  List<int> commitView(_ReconcileState s, int n) {
    final nextCommitted = List<int>.of(s.committed);
    final req = rtReqMask(s, n);
    final reads = fault == _RecFault.omitOptional
        ? req
        : (req | rtOptMask(s, n));
    final off = n * kCount;
    for (var k = 0; k < kCount; k++) {
      nextCommitted[off + k] = (reads & (1 << k)) != 0
          ? rtResolve(s, td.scopeOf[n], k, n)
          : 0;
    }
    return nextCommitted;
  }

  bool holdOpen(_ReconcileState s, int scope) =>
      s.held && (scope == _scopeRoot || scope == _scopeChild);

  _ReconcileState disposeMutation(_ReconcileState s, int scope) {
    var goneMask = 0;
    for (var n = 0; n < nCount; n++) {
      final inSubtree = scope == _scopeRoot || td.scopeOf[n] == _scopeChild;
      if (inSubtree && s.isRegistered(n)) {
        goneMask |= (1 << n);
      }
    }
    final nextRoot = scope == _scopeRoot ? _ScopeStatus.disposed : s.rootState;
    final nextChild = _ScopeStatus.disposed;
    final nextReg = s.registeredMask & ~(goneMask & ~s.activeMask);
    return s.copyWith(
      rootState: nextRoot,
      childState: nextChild,
      registeredMask: nextReg,
      removedMask: s.removedMask | goneMask,
      withdrawingMask: closure(s, goneMask & s.activeMask),
      permanentMask: goneMask,
      pc: _RecPc.withdraw,
      afterWithdraw: _RecPc.check,
      initCallMask: 0,
      failedNowMask: 0,
      passes: 0,
      diverged: false,
    );
  }

  final allInvariants = <AlwaysProperty<_ReconcileState>>[
    TemporalProperty.invariant('StableTargets', (s) {
      if (s.pc != _RecPc.idle || (s.diverged && td.hasFeedback)) return true;
      for (var n = 0; n < nCount; n++) {
        if (s.isActive(n) && s.isRegistered(n) && oracleChanged(s, n)) {
          return false;
        }
        if (oracleEligible(s, n)) return false;
      }
      return true;
    }),
    TemporalProperty.invariant('OptionalEligibility', (s) {
      if (s.pc != _RecPc.idle) return true;
      for (var n = 0; n < nCount; n++) {
        if (s.isRegistered(n) &&
            !s.isActive(n) &&
            !s.isBlocked(n) &&
            scopeLive(s, td.scopeOf[n]) &&
            !s.inFailedNow(n) &&
            oracleSatisfied(s, n)) {
          return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant('DependentFirst', (s) {
      for (var n = 0; n < nCount; n++) {
        if (!s.isActive(n)) continue;
        final off = n * kCount;
        for (var k = 0; k < kCount; k++) {
          final target = s.committed[off + k];
          if (target > 0 && !s.isActive(target - 1)) return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant('VisibleBinding', (s) {
      for (var n = 0; n < nCount; n++) {
        final off = n * kCount;
        for (var k = 0; k < kCount; k++) {
          final target = s.committed[off + k];
          if (target > 0 && td.scopeOf[target - 1] > td.scopeOf[n]) {
            return false;
          }
        }
      }
      return true;
    }),
    TemporalProperty.invariant('UniqueBinding', (s) {
      for (var sc = 0; sc < 2; sc++) {
        for (var k = 0; k < kCount; k++) {
          var count = 0;
          for (var n = 0; n < nCount; n++) {
            if (td.scopeOf[n] == sc &&
                td.pubKey[n] == k &&
                s.isRegistered(n) &&
                s.isActive(n)) {
              count++;
            }
          }
          if (count > 1) return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant('NoResurrection', (s) {
      for (var n = 0; n < nCount; n++) {
        if (!s.isRemoved(n)) continue;
        if (!s.isWithdrawing(n) && (s.isRegistered(n) || s.isActive(n))) {
          return false;
        }
      }
      return true;
    }),
    TemporalProperty.invariant('NoNeutralReload', (s) => !s.neutral),
    TemporalProperty.invariant('UnsettledFailsInit', (s) {
      if (s.pc == _RecPc.idle && s.diverged) return s.unsettledMask == 0;
      return true;
    }),
    TemporalProperty.invariant('NoActivationWhileRequested', (s) => !s.lateAct),
  ];

  final hasLiveness = withSettles || withHeldProgress;

  return TemporalModel<_ReconcileState>(
    name: name,
    initialStates: [_ReconcileState.initial(nCount, kCount, initialHeld)],
    actions: [
      for (final sc in const [_scopeRoot, _scopeChild]) ...[
        ModelAction.deterministic(
          name: 'InitScope_$sc',
          guard: (s) =>
              s.pc == _RecPc.idle &&
              s.scopeStatus(sc) == _ScopeStatus.declared &&
              (sc == _scopeRoot || s.rootState != _ScopeStatus.disposed),
          step: (s) {
            var initNodes = 0;
            for (var n = 0; n < nCount; n++) {
              if (td.scopeOf[n] == sc) initNodes |= (1 << n);
            }
            return s.copyWith(
              rootState: sc == _scopeRoot ? _ScopeStatus.initialized : null,
              childState: sc == _scopeChild ? _ScopeStatus.initialized : null,
              registeredMask: s.registeredMask | initNodes,
              initCallMask: initNodes,
              pc: _RecPc.dormant,
              failedNowMask: 0,
              passes: 0,
              diverged: false,
            );
          },
        ),
        ModelAction.deterministic(
          name: 'DisposeScope_$sc',
          guard: (s) =>
              s.pc == _RecPc.idle &&
              s.scopeStatus(sc) == _ScopeStatus.initialized &&
              !holdOpen(s, sc),
          step: (s) => disposeMutation(s, sc),
        ),
      ],
      ModelAction.deterministic(
        name: 'HeldRequest',
        guard: (s) =>
            s.pc == _RecPc.idle &&
            s.held &&
            s.childState == _ScopeStatus.initialized,
        step: (s) => s.copyWith(childState: _ScopeStatus.requested),
      ),
      ModelAction.deterministic(
        name: 'CloseHold',
        guard: (s) => s.held,
        step: (s) => s.copyWith(held: false),
      ),
      ModelAction.deterministic(
        name: 'ReleaseHolds',
        guard: (s) =>
            s.pc == _RecPc.idle &&
            s.childState == _ScopeStatus.requested &&
            !s.held,
        step: (s) => disposeMutation(s, _scopeChild),
      ),
      ModelAction.deterministic(
        name: 'FinishWithdraw',
        guard: (s) => s.pc == _RecPc.withdraw && s.withdrawingMask == 0,
        step: (s) => s.copyWith(pc: s.afterWithdraw, permanentMask: 0),
      ),
      ModelAction.deterministic(
        name: 'FinishCheck',
        guard: (s) {
          if (s.pc != _RecPc.check) return false;
          for (var n = 0; n < nCount; n++) {
            if (s.isActive(n) && s.isRegistered(n) && rtChanged(s, n)) {
              return false;
            }
          }
          return true;
        },
        step: (s) => s.copyWith(pc: _RecPc.dormant),
      ),
      ModelAction.deterministic(
        name: 'FinishDormant',
        guard: (s) {
          if (s.pc != _RecPc.dormant) return false;
          for (var n = 0; n < nCount; n++) {
            if (rtEligible(s, n)) return false;
          }
          return true;
        },
        step: (s) {
          var stale = 0;
          for (var n = 0; n < nCount; n++) {
            if (s.isActive(n) && s.isRegistered(n) && rtChanged(s, n)) {
              stale |= (1 << n);
            }
          }
          final own = stale & s.initCallMask;
          if (stale == 0 || fault == _RecFault.skipRecheck) {
            return s.copyWith(pc: _RecPc.idle, initCallMask: 0);
          }
          if (s.passes + 1 < maxPasses) {
            return s.copyWith(pc: _RecPc.check, passes: s.passes + 1);
          }
          if (own != 0 && fault != _RecFault.unsettledSucceeds) {
            var callScope = _scopeRoot;
            for (var n = 0; n < nCount; n++) {
              if (s.inInitCall(n)) {
                callScope = td.scopeOf[n];
                break;
              }
            }
            return s.copyWith(
              withdrawingMask: closure(s, s.initCallMask & s.activeMask),
              permanentMask: s.initCallMask,
              registeredMask:
                  s.registeredMask & ~(s.initCallMask & ~s.activeMask),
              rootState: callScope == _scopeRoot ? _ScopeStatus.declared : null,
              childState: callScope == _scopeChild
                  ? _ScopeStatus.declared
                  : null,
              pc: _RecPc.withdraw,
              afterWithdraw: _RecPc.check,
              failedNowMask: 0,
              passes: 0,
              diverged: false,
              initCallMask: 0,
            );
          }
          return s.copyWith(
            pc: _RecPc.idle,
            diverged: true,
            unsettledMask: own,
            initCallMask: 0,
          );
        },
      ),
      for (var n = 0; n < nCount; n++) ...[
        ModelAction.deterministic(
          name: 'DisposeNode_$n',
          guard: (s) =>
              s.pc == _RecPc.idle &&
              s.isRegistered(n) &&
              scopeLive(s, td.scopeOf[n]),
          step: (s) {
            if (s.isActive(n)) {
              return s.copyWith(
                removedMask: s.removedMask | (1 << n),
                withdrawingMask: closure(s, 1 << n),
                permanentMask: 1 << n,
                pc: _RecPc.withdraw,
                afterWithdraw: _RecPc.check,
                initCallMask: 0,
                failedNowMask: 0,
                passes: 0,
                diverged: false,
              );
            }
            return s.copyWith(
              removedMask: s.removedMask | (1 << n),
              withdrawingMask: 0,
              permanentMask: 0,
              registeredMask: s.registeredMask & ~(1 << n),
              pc: _RecPc.withdraw,
              afterWithdraw: _RecPc.check,
              initCallMask: 0,
              failedNowMask: 0,
              passes: 0,
              diverged: false,
            );
          },
        ),
        ModelAction<_ReconcileState>(
          name: 'ReleaseOne_$n',
          guard: (s) {
            if (s.pc != _RecPc.withdraw || !s.isWithdrawing(n)) return false;
            if (fault != _RecFault.publisherFirst) {
              for (var m = 0; m < nCount; m++) {
                if (m == n || !s.isWithdrawing(m) || !s.isActive(m)) continue;
                final off = m * kCount;
                for (var k = 0; k < kCount; k++) {
                  if (s.committed[off + k] == n + 1) return false;
                }
              }
            }
            return true;
          },
          step: (s) {
            final nextCommitted = List<int>.of(s.committed);
            final off = n * kCount;
            for (var k = 0; k < kCount; k++) {
              nextCommitted[off + k] = 0;
            }
            final nextActive = s.activeMask & ~(1 << n);
            final nextWithdraw = s.withdrawingMask & ~(1 << n);
            final nextReg = s.isPermanent(n)
                ? (s.registeredMask & ~(1 << n))
                : s.registeredMask;
            final ok = s.copyWith(
              activeMask: nextActive,
              committed: nextCommitted,
              withdrawingMask: nextWithdraw,
              registeredMask: nextReg,
            );
            if (s.disposeFailures < maxDisposeFailures && !s.isPermanent(n)) {
              return [
                ok,
                ok.copyWith(
                  blockedMask: s.blockedMask | (1 << n),
                  disposeFailures: s.disposeFailures + 1,
                ),
              ];
            }
            return [ok];
          },
        ),
        ModelAction.deterministic(
          name: 'CheckChanged_$n',
          guard: (s) =>
              s.pc == _RecPc.check &&
              s.isActive(n) &&
              s.isRegistered(n) &&
              (rtChanged(s, n) || fault == _RecFault.rebuildUnchanged),
          step: (s) => s.copyWith(
            neutral: s.neutral || !oracleChanged(s, n),
            withdrawingMask: closure(s, 1 << n),
            pc: _RecPc.withdraw,
            afterWithdraw: _RecPc.check,
          ),
        ),
        ModelAction<_ReconcileState>(
          name: 'ActivateDormant_$n',
          guard: (s) => s.pc == _RecPc.dormant && rtEligible(s, n),
          step: (s) {
            final ok = s.copyWith(
              activeMask: s.activeMask | (1 << n),
              committed: commitView(s, n),
              lateAct:
                  s.lateAct ||
                  s.scopeStatus(td.scopeOf[n]) == _ScopeStatus.requested,
            );
            if (s.failures < maxFailures && !s.inInitCall(n)) {
              return [
                ok,
                s.copyWith(
                  failedNowMask: s.failedNowMask | (1 << n),
                  failures: s.failures + 1,
                ),
              ];
            }
            return [ok];
          },
        ),
      ],
    ],
    fairness: hasLiveness
        ? [
            FairnessConstraint.weakFair('FinishWithdraw'),
            FairnessConstraint.weakFair('FinishCheck'),
            FairnessConstraint.weakFair('FinishDormant'),
            FairnessConstraint.weakFair('CloseHold'),
            FairnessConstraint.weakFair('ReleaseHolds'),
            for (var n = 0; n < nCount; n++) ...[
              FairnessConstraint.weakFair('ReleaseOne_$n'),
              FairnessConstraint.weakFair('CheckChanged_$n'),
              FairnessConstraint.weakFair('ActivateDormant_$n'),
            ],
          ]
        : const [],
    invariants: [
      for (final inv in allInvariants)
        if (onlyInvariants == null || onlyInvariants.contains(inv.name)) inv,
    ],
    liveness: [
      if (withSettles)
        TemporalProperty.leadsTo(
          'Settles',
          prop<_ReconcileState>((s) => s.pc != _RecPc.idle, label: 'notIdle'),
          prop<_ReconcileState>((s) => s.pc == _RecPc.idle, label: 'idle'),
        ),
      if (withHeldProgress)
        TemporalProperty.leadsTo(
          'HeldDisposalCompletes',
          prop<_ReconcileState>(
            (s) => s.childState == _ScopeStatus.requested,
            label: 'requested',
          ),
          prop<_ReconcileState>(
            (s) => s.childState == _ScopeStatus.disposed,
            label: 'disposed',
          ),
        ),
    ],
  );
}

const Set<String> _reconcilePassInvariants = {
  'StableTargets',
  'OptionalEligibility',
  'DependentFirst',
  'VisibleBinding',
  'UniqueBinding',
  'NoResurrection',
  'NoNeutralReload',
  'UnsettledFailsInit',
};

// Top-level Reconcile builders (21 scenarios)
TemporalModel<_ReconcileState> _recG002() => _buildReconcileModel(
  name: 'ReconcileG002',
  topology: _RecTopology.g002,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  onlyInvariants: _reconcilePassInvariants,
);

TemporalModel<_ReconcileState> _recShadow() => _buildReconcileModel(
  name: 'ReconcileShadow',
  topology: _RecTopology.shadow,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  onlyInvariants: _reconcilePassInvariants,
);

TemporalModel<_ReconcileState> _recChain() => _buildReconcileModel(
  name: 'ReconcileChain',
  topology: _RecTopology.chain,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  onlyInvariants: _reconcilePassInvariants,
);

TemporalModel<_ReconcileState> _recFeedback() => _buildReconcileModel(
  name: 'ReconcileFeedback',
  topology: _RecTopology.feedback,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  onlyInvariants: _reconcilePassInvariants,
);

TemporalModel<_ReconcileState> _recCollection() => _buildReconcileModel(
  name: 'ReconcileCollection',
  topology: _RecTopology.collection,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  onlyInvariants: _reconcilePassInvariants,
);

TemporalModel<_ReconcileState> _recHeldConforming() => _buildReconcileModel(
  name: 'ReconcileHeldConforming',
  topology: _RecTopology.held,
  initialHeld: true,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  onlyInvariants: {..._reconcilePassInvariants, 'NoActivationWhileRequested'},
);

TemporalModel<_ReconcileState> _recProgress() => _buildReconcileModel(
  name: 'ReconcileProgress',
  topology: _RecTopology.chain,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  withSettles: true,
  onlyInvariants: const {},
);

TemporalModel<_ReconcileState> _recFeedbackProgress() => _buildReconcileModel(
  name: 'ReconcileFeedbackProgress',
  topology: _RecTopology.feedback,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  withSettles: true,
  onlyInvariants: const {},
);

TemporalModel<_ReconcileState> _recCollectionProgress() => _buildReconcileModel(
  name: 'ReconcileCollectionProgress',
  topology: _RecTopology.collection,
  initialHeld: false,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  withSettles: true,
  onlyInvariants: const {},
);

TemporalModel<_ReconcileState> _recHeldProgress() => _buildReconcileModel(
  name: 'ReconcileHeldProgress',
  topology: _RecTopology.held,
  initialHeld: true,
  maxFailures: 1,
  maxDisposeFailures: 1,
  fault: _RecFault.none,
  withHeldProgress: true,
  onlyInvariants: const {},
);

TemporalModel<_ReconcileState> _recNegSkipRecheck() => _buildReconcileModel(
  name: 'ReconcileNegSkipRecheck',
  topology: _RecTopology.g002,
  initialHeld: false,
  maxFailures: 0,
  maxDisposeFailures: 0,
  fault: _RecFault.skipRecheck,
  onlyInvariants: const {'StableTargets'},
);

TemporalModel<_ReconcileState> _recNegOptionalRequired() =>
    _buildReconcileModel(
      name: 'ReconcileNegOptionalRequired',
      topology: _RecTopology.g002,
      initialHeld: false,
      maxFailures: 0,
      maxDisposeFailures: 0,
      fault: _RecFault.optionalRequired,
      onlyInvariants: const {'OptionalEligibility'},
    );

TemporalModel<_ReconcileState> _recNegPublisherFirst() => _buildReconcileModel(
  name: 'ReconcileNegPublisherFirst',
  topology: _RecTopology.chain,
  initialHeld: false,
  maxFailures: 0,
  maxDisposeFailures: 0,
  fault: _RecFault.publisherFirst,
  onlyInvariants: const {'DependentFirst'},
);

TemporalModel<_ReconcileState> _recNegRebuildUnchanged() =>
    _buildReconcileModel(
      name: 'ReconcileNegRebuildUnchanged',
      topology: _RecTopology.chain,
      initialHeld: false,
      maxFailures: 0,
      maxDisposeFailures: 0,
      fault: _RecFault.rebuildUnchanged,
      onlyInvariants: const {'NoNeutralReload'},
    );

TemporalModel<_ReconcileState> _recNegResurrectRemoved() =>
    _buildReconcileModel(
      name: 'ReconcileNegResurrectRemoved',
      topology: _RecTopology.shadow,
      initialHeld: false,
      maxFailures: 0,
      maxDisposeFailures: 0,
      fault: _RecFault.resurrectRemoved,
      onlyInvariants: const {'NoResurrection'},
    );

TemporalModel<_ReconcileState> _recNegOmitOptional() => _buildReconcileModel(
  name: 'ReconcileNegOmitOptional',
  topology: _RecTopology.g002,
  initialHeld: false,
  maxFailures: 0,
  maxDisposeFailures: 0,
  fault: _RecFault.omitOptional,
  onlyInvariants: const {'StableTargets'},
);

TemporalModel<_ReconcileState> _recNegUnsettledSucceeds() =>
    _buildReconcileModel(
      name: 'ReconcileNegUnsettledSucceeds',
      topology: _RecTopology.feedback,
      initialHeld: false,
      maxFailures: 0,
      maxDisposeFailures: 0,
      fault: _RecFault.unsettledSucceeds,
      onlyInvariants: const {'UnsettledFailsInit'},
    );

TemporalModel<_ReconcileState> _recNegCaptureMembership() =>
    _buildReconcileModel(
      name: 'ReconcileNegCaptureMembership',
      topology: _RecTopology.collection,
      initialHeld: false,
      maxFailures: 0,
      maxDisposeFailures: 0,
      fault: _RecFault.captureMembership,
      onlyInvariants: const {'StableTargets'},
    );

TemporalModel<_ReconcileState> _recNegOwnMember() => _buildReconcileModel(
  name: 'ReconcileNegOwnMember',
  topology: _RecTopology.collection,
  initialHeld: false,
  maxFailures: 0,
  maxDisposeFailures: 0,
  fault: _RecFault.ownMember,
  onlyInvariants: const {'StableTargets'},
);

TemporalModel<_ReconcileState> _recNegChildVisible() => _buildReconcileModel(
  name: 'ReconcileNegChildVisible',
  topology: _RecTopology.collection,
  initialHeld: false,
  maxFailures: 0,
  maxDisposeFailures: 0,
  fault: _RecFault.childVisible,
  onlyInvariants: const {'VisibleBinding'},
);

TemporalModel<_ReconcileState> _recNegActivateWhileHeld() =>
    _buildReconcileModel(
      name: 'ReconcileNegActivateWhileHeld',
      topology: _RecTopology.held,
      initialHeld: true,
      maxFailures: 0,
      maxDisposeFailures: 0,
      fault: _RecFault.activateWhileHeld,
      onlyInvariants: const {'NoActivationWhileRequested'},
    );

void main() {
  group('fp_di Large TLA+ Models Pilot (Integration 16 + Reconcile 21)', () {
    test(
      'Integration.tla: all 16/16 scenarios via verifySuiteParallel',
      () async {
        final scenarios = <ModelScenario<_IntegrationState>>[
          ModelScenario.pass(
            name: 'IntegrationOwnInitialize',
            buildModel: _intOwnInitialize,
          ),
          ModelScenario.pass(
            name: 'IntegrationOwnReconcile',
            buildModel: _intOwnReconcile,
          ),
          ModelScenario.pass(
            name: 'IntegrationWithdrawInitialize',
            buildModel: _intWithdrawInitialize,
          ),
          ModelScenario.pass(
            name: 'IntegrationWithdrawReconcile',
            buildModel: _intWithdrawReconcile,
          ),
          ModelScenario.pass(
            name: 'IntegrationOwnProgress',
            buildModel: _intOwnProgress,
          ),
          ModelScenario.pass(
            name: 'IntegrationWithdrawProgress',
            buildModel: _intWithdrawProgress,
          ),
          ModelScenario.witness(
            name: 'IntegrationWitnessLateToInitialize',
            buildModel: _intWitnessLateToInitialize,
            witnessName: 'WitnessLateToInitialize',
          ),
          ModelScenario.witness(
            name: 'IntegrationWitnessSplitRouting',
            buildModel: _intWitnessSplitRouting,
            witnessName: 'WitnessSplitRouting',
          ),
          ModelScenario.witness(
            name: 'IntegrationWitnessReactivatedAfterFailure',
            buildModel: _intWitnessReactivatedAfterFailure,
            witnessName: 'WitnessReactivatedAfterFailure',
          ),
          ModelScenario.negative(
            name: 'IntegrationNegMisrouteLate',
            buildModel: _intNegMisrouteLate,
            expectation: ModelExpectation.violatesInvariant('RecipientsExact'),
          ),
          ModelScenario.negative(
            name: 'IntegrationNegDropLate',
            buildModel: _intNegDropLate,
            expectation: ModelExpectation.violatesInvariant(
              'NoLostDisposeFailure',
            ),
          ),
          ModelScenario.negative(
            name: 'IntegrationNegSecondCallerOk',
            buildModel: _intNegSecondCallerOk,
            expectation: ModelExpectation.violatesInvariant('CallersAgree'),
          ),
          ModelScenario.negative(
            name: 'IntegrationNegOverlapDispose',
            buildModel: _intNegOverlapDispose,
            expectation: ModelExpectation.violatesInvariant(
              'DisposalAfterRollback',
            ),
          ),
          ModelScenario.negative(
            name: 'IntegrationNegRollbackAtSignal',
            buildModel: _intNegRollbackAtSignal,
            expectation: ModelExpectation.violatesInvariant(
              'SettleBeforeRollback',
            ),
          ),
          ModelScenario.negative(
            name: 'IntegrationNegReactivateEarly',
            buildModel: _intNegReactivateEarly,
            expectation: ModelExpectation.violatesInvariant(
              'NoReactivateBeforeWithdrawal',
            ),
          ),
          ModelScenario.negative(
            name: 'IntegrationNegRollbackAwaitsDispose',
            buildModel: _intNegRollbackAwaitsDispose,
            expectation: ModelExpectation.violatesLiveness(
              'IntegrationCompletes',
            ),
          ),
        ];

        final sw = Stopwatch()..start();
        const checker = ModelChecker(maxStates: 200000, maxDepth: 60);
        final report = await checker.verifySuiteParallel(
          'fp_di_Integration',
          scenarios,
          workers: 4,
        );
        sw.stop();

        print(report.formatSummary());
        report.assertAllMatched();
        print(
          '[Integration.tla] 16/16 matched in ${sw.elapsedMilliseconds}ms '
          '(states=${report.totalStatesExplored}, '
          'transitions=${report.totalTransitionsExplored})',
        );
      },
    );

    test(
      'Reconcile.tla: all 21/21 scenarios via verifySuiteParallel',
      () async {
        final scenarios = <ModelScenario<_ReconcileState>>[
          ModelScenario.pass(name: 'ReconcileG002', buildModel: _recG002),
          ModelScenario.pass(name: 'ReconcileShadow', buildModel: _recShadow),
          ModelScenario.pass(name: 'ReconcileChain', buildModel: _recChain),
          ModelScenario.pass(
            name: 'ReconcileFeedback',
            buildModel: _recFeedback,
          ),
          ModelScenario.pass(
            name: 'ReconcileCollection',
            buildModel: _recCollection,
          ),
          ModelScenario.pass(
            name: 'ReconcileHeldConforming',
            buildModel: _recHeldConforming,
          ),
          ModelScenario.pass(
            name: 'ReconcileProgress',
            buildModel: _recProgress,
          ),
          ModelScenario.pass(
            name: 'ReconcileFeedbackProgress',
            buildModel: _recFeedbackProgress,
          ),
          ModelScenario.pass(
            name: 'ReconcileCollectionProgress',
            buildModel: _recCollectionProgress,
          ),
          ModelScenario.pass(
            name: 'ReconcileHeldProgress',
            buildModel: _recHeldProgress,
          ),
          ModelScenario.negative(
            name: 'ReconcileNegSkipRecheck',
            buildModel: _recNegSkipRecheck,
            expectation: ModelExpectation.violatesInvariant('StableTargets'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegOptionalRequired',
            buildModel: _recNegOptionalRequired,
            expectation: ModelExpectation.violatesInvariant(
              'OptionalEligibility',
            ),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegPublisherFirst',
            buildModel: _recNegPublisherFirst,
            expectation: ModelExpectation.violatesInvariant('DependentFirst'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegRebuildUnchanged',
            buildModel: _recNegRebuildUnchanged,
            expectation: ModelExpectation.violatesInvariant('NoNeutralReload'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegResurrectRemoved',
            buildModel: _recNegResurrectRemoved,
            expectation: ModelExpectation.violatesInvariant('NoResurrection'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegOmitOptional',
            buildModel: _recNegOmitOptional,
            expectation: ModelExpectation.violatesInvariant('StableTargets'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegUnsettledSucceeds',
            buildModel: _recNegUnsettledSucceeds,
            expectation: ModelExpectation.violatesInvariant(
              'UnsettledFailsInit',
            ),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegCaptureMembership',
            buildModel: _recNegCaptureMembership,
            expectation: ModelExpectation.violatesInvariant('StableTargets'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegOwnMember',
            buildModel: _recNegOwnMember,
            expectation: ModelExpectation.violatesInvariant('StableTargets'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegChildVisible',
            buildModel: _recNegChildVisible,
            expectation: ModelExpectation.violatesInvariant('VisibleBinding'),
          ),
          ModelScenario.negative(
            name: 'ReconcileNegActivateWhileHeld',
            buildModel: _recNegActivateWhileHeld,
            expectation: ModelExpectation.violatesInvariant(
              'NoActivationWhileRequested',
            ),
          ),
        ];

        final sw = Stopwatch()..start();
        const checker = ModelChecker(maxStates: 400000, maxDepth: 100);
        final report = await checker.verifySuiteParallel(
          'fp_di_Reconcile',
          scenarios,
          workers: 4,
        );
        sw.stop();

        print(report.formatSummary());
        report.assertAllMatched();
        print(
          '[Reconcile.tla] 21/21 matched in ${sw.elapsedMilliseconds}ms '
          '(states=${report.totalStatesExplored}, '
          'transitions=${report.totalTransitionsExplored})',
        );
      },
    );
  });
}
