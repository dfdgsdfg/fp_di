import 'dart:async';
import 'dart:math';

import 'package:fp_cancel/fp_cancel.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _CancelObsSnapshot {
  const _CancelObsSnapshot({
    required this.rootCancelled,
    required this.rootReason,
    required this.childCancelled,
    required this.childReason,
    required this.childLinked,
    required this.peerCancelled,
    required this.peerReason,
    required this.anyCancelled,
    required this.anyReason,
    required this.allCancelled,
    required this.allReason,
    required this.futureCancelled,
    required this.futureReason,
    required this.futureSettled,
    required this.maxFiresPerListener,
    required this.detachedBeforeCancelFires,
    required this.expectedErrors,
    required this.reportedErrors,
    required this.scopeEntered,
    required this.scopeActive,
    required this.scopeTokenCancelled,
  });

  final bool rootCancelled;
  final CancelReason? rootReason;
  final bool childCancelled;
  final CancelReason? childReason;
  final bool childLinked;
  final bool peerCancelled;
  final CancelReason? peerReason;
  final bool anyCancelled;
  final CancelReason? anyReason;
  final bool allCancelled;
  final CancelReason? allReason;
  final bool futureCancelled;
  final CancelReason? futureReason;
  final bool futureSettled;
  final int maxFiresPerListener;
  final int detachedBeforeCancelFires;
  final int expectedErrors;
  final int reportedErrors;
  final bool scopeEntered;
  final bool scopeActive;
  final bool scopeTokenCancelled;
}

final class _ListenerRecord {
  _ListenerRecord({required this.wasCancelledAtAttach});

  final bool wasCancelledAtAttach;
  bool detached = false;
  int detachedBeforeCancelFires = 0;
  int fires = 0;
  CancelListener? detachHandle;
}

final class _CancelPbtHarness {
  _CancelPbtHarness(this.fuzz) {
    void onErr(Object err, StackTrace _) => reportedErrors.add(err);
    root = CancelSource(onListenerError: onErr);
    child = CancelSource(parent: root.token, onListenerError: onErr);
    peer = CancelSource(onListenerError: onErr);
    anyToken = CancelToken.any([
      child.token,
      peer.token,
    ], onListenerError: onErr);
    allToken = CancelToken.all([
      root.token,
      peer.token,
    ], onListenerError: onErr);
    futureToken = CancelToken.fromFuture(
      futureTrigger.future,
      onListenerError: onErr,
    );
    monitor = _spec.createMonitor(name: 'fp_cancel_pbt');
    monitor.onCreate(initialState: capture());
  }

  static final TemporalSpec<_CancelObsSnapshot, Never, String, Never, Never>
  _spec = TemporalSpec.all([
    TemporalSpec.transition(
      'monotonic_cancellation',
      (prev, next, _) =>
          (!prev.rootCancelled || next.rootCancelled) &&
          (!prev.childCancelled || next.childCancelled) &&
          (!prev.peerCancelled || next.peerCancelled) &&
          (!prev.anyCancelled || next.anyCancelled) &&
          (!prev.allCancelled || next.allCancelled) &&
          (!prev.futureCancelled || next.futureCancelled),
    ),
    TemporalSpec.transition(
      'first_reason_immutable',
      (prev, next, _) =>
          (prev.rootReason == null || next.rootReason == prev.rootReason) &&
          (prev.childReason == null || next.childReason == prev.childReason) &&
          (prev.peerReason == null || next.peerReason == prev.peerReason) &&
          (prev.anyReason == null || next.anyReason == prev.anyReason) &&
          (prev.allReason == null || next.allReason == prev.allReason) &&
          (prev.futureReason == null || next.futureReason == prev.futureReason),
    ),
    TemporalSpec.invariant(
      'exactly_once_listener_delivery',
      when: (s) => s.hasState,
      holds: (s) {
        final st = s.state!;
        return st.maxFiresPerListener <= 1 && st.detachedBeforeCancelFires == 0;
      },
    ),
    TemporalSpec.invariant(
      'parent_propagation_soundness',
      when: (s) => s.hasState,
      holds: (s) {
        final st = s.state!;
        if (st.childLinked && st.rootCancelled) {
          return st.childCancelled && st.childReason != null;
        }
        return true;
      },
    ),
    TemporalSpec.invariant(
      'lattice_truth_invariant',
      when: (s) => s.hasState,
      holds: (s) {
        final st = s.state!;
        return st.anyCancelled == (st.childCancelled || st.peerCancelled) &&
            st.allCancelled == (st.rootCancelled && st.peerCancelled) &&
            (st.anyCancelled == (st.anyReason != null)) &&
            (st.allCancelled == (st.allReason != null));
      },
    ),
    TemporalSpec.invariant(
      'error_isolation_complete',
      when: (s) => s.hasState,
      holds: (s) {
        final st = s.state!;
        return st.reportedErrors == st.expectedErrors;
      },
    ),
    TemporalSpec.leadsTo(
      'scope_exit_cancels_token',
      trigger: (s) => s.hasState && s.state!.scopeActive,
      target: (s) =>
          s.hasState && !s.state!.scopeActive && s.state!.scopeTokenCancelled,
    ),
    TemporalSpec.leadsTo(
      'future_trigger_cancels_token',
      trigger: (s) => s.hasState && s.state!.futureSettled,
      target: (s) => s.hasState && s.state!.futureCancelled,
    ),
  ]);

  final AsyncFuzzController fuzz;
  late final TemporalMonitor<_CancelObsSnapshot, Never, String, Never, Never>
  monitor;
  late final CancelSource root;
  late final CancelSource child;
  late final CancelSource peer;
  late final CancelToken anyToken;
  late final CancelToken allToken;
  final Completer<void> futureTrigger = Completer<void>();
  late final CancelToken futureToken;

  bool childLinked = true;
  bool futureSettled = false;
  bool scopeEntered = false;
  bool scopeActive = false;
  bool disposed = false;
  CancelToken? lastScopeToken;

  int nextTokenIndex = 0;
  int expectedErrors = 0;
  final List<Object> reportedErrors = <Object>[];
  final List<(CancelToken, _ListenerRecord)> records =
      <(CancelToken, _ListenerRecord)>[];

  List<CancelToken> get allTokens => [
    root.token,
    child.token,
    peer.token,
    anyToken,
    allToken,
    futureToken,
  ];

  void recordStep([String? event]) {
    if (event != null) monitor.onEvent(event);
    monitor.onStateChange(capture(), event: event);
  }

  _CancelObsSnapshot capture() {
    var maxFires = 0;
    var detachedFires = 0;
    for (final (_, rec) in records) {
      if (rec.fires > maxFires) maxFires = rec.fires;
      detachedFires += rec.detachedBeforeCancelFires;
    }
    return _CancelObsSnapshot(
      rootCancelled: root.isCancelled,
      rootReason: root.reason,
      childCancelled: child.isCancelled,
      childReason: child.reason,
      childLinked: childLinked,
      peerCancelled: peer.isCancelled,
      peerReason: peer.reason,
      anyCancelled: anyToken.isCancelled,
      anyReason: anyToken.reason,
      allCancelled: allToken.isCancelled,
      allReason: allToken.reason,
      futureCancelled: futureToken.isCancelled,
      futureReason: futureToken.reason,
      futureSettled: futureSettled,
      maxFiresPerListener: maxFires,
      detachedBeforeCancelFires: detachedFires,
      expectedErrors: expectedErrors,
      reportedErrors: reportedErrors.length,
      scopeEntered: scopeEntered,
      scopeActive: scopeActive,
      scopeTokenCancelled: lastScopeToken?.isCancelled ?? false,
    );
  }

  void attachListener(int tokenIdx, {required bool throwing}) {
    final token = allTokens[tokenIdx % allTokens.length];
    final wasCancelled = token.isCancelled;
    final rec = _ListenerRecord(wasCancelledAtAttach: wasCancelled);
    records.add((token, rec));
    if (throwing && wasCancelled) {
      expectedErrors++;
    }
    rec.detachHandle = token.addListener(() {
      if (rec.detached && !rec.wasCancelledAtAttach) {
        rec.detachedBeforeCancelFires++;
      }
      rec.fires++;
      if (throwing) {
        if (!wasCancelled) expectedErrors++;
        throw StateError('listener-err-$tokenIdx');
      }
    });
  }

  void detachActiveListener(Random rng) {
    final active = [
      for (final (token, rec) in records)
        if (!rec.detached && !token.isCancelled) rec,
    ];
    if (active.isEmpty) return;
    final pick = active[rng.nextInt(active.length)];
    pick.detached = true;
    pick.detachHandle?.call();
  }
}

enum _ModelReason { none, r1, r2 }

enum _ScopePhase { idle, running, exited }

final class _CancelModelState {
  const _CancelModelState({
    required this.parentReason,
    required this.childReason,
    required this.childLinked,
    required this.peerReason,
    required this.anyAttached,
    required this.anyLatchedReason,
    required this.anyObservers,
    required this.allAttached,
    required this.allLatched,
    required this.allObservers,
    required this.scopePhase,
    required this.scopeTokenCancelled,
    required this.sawDetachedSurvive,
    required this.sawZeroLeakDetach,
    required this.sawAllCombined,
  });

  final _ModelReason parentReason;
  final _ModelReason childReason;
  final bool childLinked;
  final _ModelReason peerReason;
  final bool anyAttached;
  final _ModelReason anyLatchedReason;
  final int anyObservers;
  final bool allAttached;
  final bool allLatched;
  final int allObservers;
  final _ScopePhase scopePhase;
  final bool scopeTokenCancelled;
  final bool sawDetachedSurvive;
  final bool sawZeroLeakDetach;
  final bool sawAllCombined;

  bool get anyTruth =>
      childReason != _ModelReason.none || peerReason != _ModelReason.none;

  bool get allTruth =>
      parentReason != _ModelReason.none && peerReason != _ModelReason.none;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CancelModelState &&
          parentReason == other.parentReason &&
          childReason == other.childReason &&
          childLinked == other.childLinked &&
          peerReason == other.peerReason &&
          anyAttached == other.anyAttached &&
          anyLatchedReason == other.anyLatchedReason &&
          anyObservers == other.anyObservers &&
          allAttached == other.allAttached &&
          allLatched == other.allLatched &&
          allObservers == other.allObservers &&
          scopePhase == other.scopePhase &&
          scopeTokenCancelled == other.scopeTokenCancelled &&
          sawDetachedSurvive == other.sawDetachedSurvive &&
          sawZeroLeakDetach == other.sawZeroLeakDetach &&
          sawAllCombined == other.sawAllCombined;

  @override
  int get hashCode => Object.hash(
    parentReason,
    childReason,
    childLinked,
    peerReason,
    anyAttached,
    anyLatchedReason,
    anyObservers,
    allAttached,
    allLatched,
    allObservers,
    scopePhase,
    scopeTokenCancelled,
    sawDetachedSurvive,
    sawZeroLeakDetach,
    sawAllCombined,
  );

  _CancelModelState copyWith({
    _ModelReason? parentReason,
    _ModelReason? childReason,
    bool? childLinked,
    _ModelReason? peerReason,
    bool? anyAttached,
    _ModelReason? anyLatchedReason,
    int? anyObservers,
    bool? allAttached,
    bool? allLatched,
    int? allObservers,
    _ScopePhase? scopePhase,
    bool? scopeTokenCancelled,
    bool? sawDetachedSurvive,
    bool? sawZeroLeakDetach,
    bool? sawAllCombined,
  }) => _CancelModelState(
    parentReason: parentReason ?? this.parentReason,
    childReason: childReason ?? this.childReason,
    childLinked: childLinked ?? this.childLinked,
    peerReason: peerReason ?? this.peerReason,
    anyAttached: anyAttached ?? this.anyAttached,
    anyLatchedReason: anyLatchedReason ?? this.anyLatchedReason,
    anyObservers: anyObservers ?? this.anyObservers,
    allAttached: allAttached ?? this.allAttached,
    allLatched: allLatched ?? this.allLatched,
    allObservers: allObservers ?? this.allObservers,
    scopePhase: scopePhase ?? this.scopePhase,
    scopeTokenCancelled: scopeTokenCancelled ?? this.scopeTokenCancelled,
    sawDetachedSurvive: sawDetachedSurvive ?? this.sawDetachedSurvive,
    sawZeroLeakDetach: sawZeroLeakDetach ?? this.sawZeroLeakDetach,
    sawAllCombined: sawAllCombined ?? this.sawAllCombined,
  );

  @override
  String toString() =>
      'CancelModel(parent=${parentReason.name}, child=${childReason.name}'
      '${childLinked ? "" : "[detached]"}, peer=${peerReason.name}, '
      'any=(att=$anyAttached,obs=$anyObservers,lat=${anyLatchedReason.name}), '
      'all=(att=$allAttached,obs=$allObservers,lat=$allLatched), '
      'scope=${scopePhase.name}:$scopeTokenCancelled)';
}

TemporalModel<_CancelModelState> _buildCancelModel({
  bool injectLeakBug = false,
}) {
  _CancelModelState settleDerived(_CancelModelState next) {
    var out = next;
    if (out.anyAttached &&
        out.anyLatchedReason == _ModelReason.none &&
        out.anyTruth) {
      final reason = out.childReason != _ModelReason.none
          ? out.childReason
          : out.peerReason;
      out = out.copyWith(anyAttached: false, anyLatchedReason: reason);
    }
    if (out.allAttached && !out.allLatched && out.allTruth) {
      out = out.copyWith(
        allAttached: false,
        allLatched: true,
        sawAllCombined: true,
      );
    }
    if (out.scopePhase == _ScopePhase.running &&
        out.parentReason != _ModelReason.none) {
      out = out.copyWith(scopeTokenCancelled: true);
    }
    return out;
  }

  return TemporalModel<_CancelModelState>(
    name: injectLeakBug ? 'fp_cancel_leak_fault' : 'fp_cancel_lattice_model',
    initialStates: const [
      _CancelModelState(
        parentReason: _ModelReason.none,
        childReason: _ModelReason.none,
        childLinked: true,
        peerReason: _ModelReason.none,
        anyAttached: false,
        anyLatchedReason: _ModelReason.none,
        anyObservers: 0,
        allAttached: false,
        allLatched: false,
        allObservers: 0,
        scopePhase: _ScopePhase.idle,
        scopeTokenCancelled: false,
        sawDetachedSurvive: false,
        sawZeroLeakDetach: false,
        sawAllCombined: false,
      ),
    ],
    actions: [
      for (final reason in [_ModelReason.r1, _ModelReason.r2])
        ModelAction<_CancelModelState>.deterministic(
          name: 'CancelParent:${reason.name}',
          step: (s) {
            final nextParent = s.parentReason == _ModelReason.none
                ? reason
                : s.parentReason;
            final propagateChild =
                s.childLinked && s.parentReason == _ModelReason.none;
            final nextChild =
                (propagateChild && s.childReason == _ModelReason.none)
                ? nextParent
                : s.childReason;
            final nextChildLinked =
                s.childLinked && s.parentReason == _ModelReason.none
                ? false
                : s.childLinked;
            return settleDerived(
              s.copyWith(
                parentReason: nextParent,
                childReason: nextChild,
                childLinked: nextChildLinked,
              ),
            );
          },
        ),
      for (final reason in [_ModelReason.r1, _ModelReason.r2])
        ModelAction<_CancelModelState>.deterministic(
          name: 'CancelChild:${reason.name}',
          step: (s) {
            if (s.childReason != _ModelReason.none) return s;
            return settleDerived(
              s.copyWith(childReason: reason, childLinked: false),
            );
          },
        ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'DisposeChild',
        guard: (s) => s.childLinked,
        step: (s) => s.copyWith(childLinked: false),
      ),
      for (final reason in [_ModelReason.r1, _ModelReason.r2])
        ModelAction<_CancelModelState>.deterministic(
          name: 'CancelPeer:${reason.name}',
          step: (s) {
            if (s.peerReason != _ModelReason.none) return s;
            return settleDerived(s.copyWith(peerReason: reason));
          },
        ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'MarkDetachedSurvives',
        guard: (s) =>
            !s.childLinked &&
            s.parentReason != _ModelReason.none &&
            s.childReason == _ModelReason.none &&
            !s.sawDetachedSurvive,
        step: (s) => s.copyWith(sawDetachedSurvive: true),
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'AttachAny',
        guard: (s) =>
            s.anyObservers < 2 && s.anyLatchedReason == _ModelReason.none,
        step: (s) {
          if (s.anyTruth) {
            final r = s.childReason != _ModelReason.none
                ? s.childReason
                : s.peerReason;
            return s.copyWith(anyLatchedReason: r, anyAttached: false);
          }
          return s.copyWith(
            anyObservers: s.anyObservers + 1,
            anyAttached: true,
          );
        },
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'DetachAny',
        guard: (s) => s.anyObservers > 0,
        step: (s) {
          final nextObs = s.anyObservers - 1;
          final nextAtt = injectLeakBug
              ? s.anyAttached
              : (nextObs > 0 && s.anyLatchedReason == _ModelReason.none);
          return s.copyWith(
            anyObservers: nextObs,
            anyAttached: nextAtt,
            sawZeroLeakDetach:
                s.sawZeroLeakDetach || (nextObs == 0 && !nextAtt),
          );
        },
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'PollAny',
        guard: (s) => s.anyLatchedReason == _ModelReason.none && s.anyTruth,
        step: (s) => s.copyWith(
          anyLatchedReason: s.childReason != _ModelReason.none
              ? s.childReason
              : s.peerReason,
          anyAttached: false,
        ),
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'AttachAll',
        guard: (s) => s.allObservers < 2 && !s.allLatched,
        step: (s) {
          if (s.allTruth) {
            return s.copyWith(
              allLatched: true,
              allAttached: false,
              sawAllCombined: true,
            );
          }
          return s.copyWith(
            allObservers: s.allObservers + 1,
            allAttached: true,
          );
        },
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'DetachAll',
        guard: (s) => s.allObservers > 0,
        step: (s) {
          final nextObs = s.allObservers - 1;
          return s.copyWith(
            allObservers: nextObs,
            allAttached: nextObs > 0 && !s.allLatched,
          );
        },
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'PollAll',
        guard: (s) => !s.allLatched && s.allTruth,
        step: (s) => s.copyWith(
          allLatched: true,
          allAttached: false,
          sawAllCombined: true,
        ),
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'EnterScope',
        guard: (s) => s.scopePhase == _ScopePhase.idle,
        step: (s) => s.copyWith(
          scopePhase: _ScopePhase.running,
          scopeTokenCancelled: s.parentReason != _ModelReason.none,
        ),
      ),
      ModelAction<_CancelModelState>.deterministic(
        name: 'ExitScope',
        guard: (s) => s.scopePhase == _ScopePhase.running,
        step: (s) => s.copyWith(
          scopePhase: _ScopePhase.exited,
          scopeTokenCancelled: true,
        ),
      ),
    ],
    fairness: [FairnessConstraint.weakFair('ExitScope')],
    invariants: [
      TemporalProperty.always(
        'ZeroDanglingHandles',
        prop<_CancelModelState>(
          (s) =>
              (s.anyAttached ==
                  (s.anyObservers > 0 &&
                      s.anyLatchedReason == _ModelReason.none)) &&
              (s.allAttached == (s.allObservers > 0 && !s.allLatched)),
          label: 'attached <=> live observers & unlatched',
        ),
      ),
      TemporalProperty.always(
        'ScopeExitAlwaysCancels',
        prop<_CancelModelState>(
          (s) => s.scopePhase != _ScopePhase.exited || s.scopeTokenCancelled,
          label: 'scope.exited => tokenCancelled',
        ),
      ),
      TemporalProperty.always(
        'LatchedMatchesSources',
        prop<_CancelModelState>(
          (s) =>
              (s.anyLatchedReason == _ModelReason.none || s.anyTruth) &&
              (!s.allLatched || s.allTruth),
          label: 'latched => source truth',
        ),
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'MonotonicAndFirstReasonStable',
        prop<ModelStepContext<_CancelModelState>>((ctx) {
          final p = ctx.prevState;
          final n = ctx.state;
          final parentOk =
              p.parentReason == _ModelReason.none ||
              n.parentReason == p.parentReason;
          final childOk =
              p.childReason == _ModelReason.none ||
              n.childReason == p.childReason;
          final peerOk =
              p.peerReason == _ModelReason.none || n.peerReason == p.peerReason;
          final anyOk =
              p.anyLatchedReason == _ModelReason.none ||
              n.anyLatchedReason == p.anyLatchedReason;
          final allOk = !p.allLatched || n.allLatched;
          final scopeOk = !p.scopeTokenCancelled || n.scopeTokenCancelled;
          return parentOk && childOk && peerOk && anyOk && allOk && scopeOk;
        }, label: 'monotonic & first-reason immutable'),
      ),
    ],
    pathInvariants: [
      TemporalProperty.always(
        'DetachNeverCancels',
        prop<ModelPathContext<_CancelModelState>>((ctx) {
          if (ctx.actionName != 'DisposeChild') return true;
          return ctx.state.childReason == ctx.prevState?.childReason;
        }, label: 'DisposeChild preserves childReason'),
      ),
    ],
    liveness: [
      TemporalProperty.leadsTo(
        'ScopeEventuallyCancels',
        prop<_CancelModelState>((s) => s.scopePhase == _ScopePhase.running),
        prop<_CancelModelState>(
          (s) => s.scopePhase == _ScopePhase.exited && s.scopeTokenCancelled,
        ),
      ),
    ],
    witnesses: [
      ModelWitness<_CancelModelState>(
        name: 'DetachedChildSurvivesParentCancel',
        predicate: (s) => s.sawDetachedSurvive,
      ),
      ModelWitness<_CancelModelState>(
        name: 'LazyAttachDetachZeroLeak',
        predicate: (s) => s.sawZeroLeakDetach,
      ),
      ModelWitness<_CancelModelState>(
        name: 'AllMeetLatchesOnlyWhenBothCancelled',
        predicate: (s) => s.sawAllCombined && s.allLatched && s.allTruth,
      ),
    ],
  );
}

void main() {
  group(
    'V-T-FP-CNL-005 Temporal monitor PBT & explicit-state model checking',
    () {
      test(
        'stateful PBT satisfies TemporalSpec invariants & liveness under async '
        'interleaving',
        () async {
          await temporalPropertyTest<_CancelPbtHarness>(
            create: (_, fuzz) => _CancelPbtHarness(fuzz),
            actions: [
              PbtAction<_CancelPbtHarness>(
                name: 'cancelRoot',
                run: (h, rng, _) {
                  h.root.cancel(ExternalCancelReason('root-${rng.nextInt(3)}'));
                  h.childLinked = false;
                  h.recordStep('cancelRoot');
                },
              ),
              PbtAction<_CancelPbtHarness>(
                name: 'cancelChild',
                run: (h, rng, _) {
                  h.child.cancel(
                    ExternalCancelReason('child-${rng.nextInt(3)}'),
                  );
                  h.childLinked = false;
                  h.recordStep('cancelChild');
                },
              ),
              PbtAction<_CancelPbtHarness>.sync('disposeChild', (h) {
                h.childLinked = false;
                h.child.dispose();
                h.recordStep('disposeChild');
              }, guard: (h) => h.childLinked),
              PbtAction<_CancelPbtHarness>(
                name: 'cancelPeer',
                run: (h, rng, _) {
                  h.peer.cancel(ExternalCancelReason('peer-${rng.nextInt(3)}'));
                  h.recordStep('cancelPeer');
                },
              ),
              PbtAction<_CancelPbtHarness>(
                name: 'attachListener',
                weight: 2,
                run: (h, rng, _) {
                  h.attachListener(
                    rng.nextInt(h.allTokens.length),
                    throwing: rng.nextBool(),
                  );
                  h.recordStep('attachListener');
                },
              ),
              PbtAction<_CancelPbtHarness>(
                name: 'detachActiveListener',
                run: (h, rng, _) {
                  h.detachActiveListener(rng);
                  h.recordStep('detachActiveListener');
                },
              ),
              PbtAction<_CancelPbtHarness>(
                name: 'enterAsyncScope',
                guard: (h) => !h.scopeActive,
                run: (h, _, fuzz) {
                  h.scopeEntered = true;
                  h.scopeActive = true;
                  final scopeFuture = CancelScope.run<void>(
                    (scope) {
                      h.lastScopeToken = scope.token;
                      final wait = fuzz.schedule<void>(
                        'scope-work',
                        () {},
                        onError: () => StateError('scope-work-err'),
                      );
                      return wait;
                    },
                    parent: h.root.token,
                    onListenerError: (err, _) => h.reportedErrors.add(err),
                  );
                  if (scopeFuture is Future<void>) {
                    unawaited(
                      scopeFuture.then<void>(
                        (_) {
                          h.scopeActive = false;
                          h.recordStep('scopeDone');
                        },
                        onError: (Object _, StackTrace _) {
                          h.scopeActive = false;
                          h.recordStep('scopeErrorExit');
                        },
                      ),
                    );
                  } else {
                    h.scopeActive = false;
                  }
                  h.recordStep('enterAsyncScope');
                },
              ),
              PbtAction<_CancelPbtHarness>(
                name: 'settleFutureTrigger',
                guard: (h) => !h.futureSettled,
                run: (h, rng, _) {
                  h.futureSettled = true;
                  if (rng.nextBool()) {
                    h.futureTrigger.complete();
                  } else {
                    h.futureTrigger.completeError(StateError('future-err'));
                  }
                  unawaited(
                    h.futureToken.whenCancelled.then<void>((_) {
                      if (!h.disposed) h.recordStep('futureLatched');
                    }),
                  );
                  h.recordStep('settleFutureTrigger');
                },
              ),
            ],
            dispose: (h) async {
              if (h.futureSettled && !h.futureToken.isCancelled) {
                await AsyncFuzzController.flushMicrotasks();
                h.recordStep('futureFlushed');
              }
              h.disposed = true;
              h.child.dispose();
              h.monitor.onDispose();
            },
            runs: 100,
            maxSteps: 28,
            seed: 0xCA4CE2,
            interleaving: AsyncInterleavingMode.mixed,
            asyncErrorProbability: 0.25,
            drainBeforeCheck: true,
            checkQuiescence: true,
            requireTriggered: [
              'scope_exit_cancels_token',
              'future_trigger_cancels_token',
            ],
          );
        },
      );

      test('explicit-state ModelChecker verifies safety, weak-fair liveness, '
          'reachability witnesses, and catches leak injection', () {
        const checker = ModelChecker(maxStates: 50000, maxDepth: 40);
        final cleanResult = checker.verify(_buildCancelModel());
        expect(cleanResult.passed, isTrue, reason: cleanResult.formatReport());
        expect(cleanResult.truncated, isFalse);
        expect(
          cleanResult.witnesses.keys,
          containsAll([
            'DetachedChildSurvivesParentCancel',
            'LazyAttachDetachZeroLeak',
            'AllMeetLatchesOnlyWhenBothCancelled',
          ]),
        );

        final faultResult = checker.verify(
          _buildCancelModel(injectLeakBug: true),
        );
        expect(faultResult.passed, isFalse);
        expect(faultResult.violatedProperty, 'ZeroDanglingHandles');
        expect(faultResult.counterexample, isNotEmpty);
      });
    },
  );
}
