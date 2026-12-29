import 'package:dangular_state_machine/temporal.dart';
import 'package:temporal_prop_core/contract.dart'
    show AlwaysProperty, AtomExpr, PreviouslyExpr, TransitionProperty, allHold;

import '../view_model/contract.dart';

/// Converts [TransitionStatus] values to [TemporalTransitionStatus].
extension TemporalTransitionStatusMapper on TransitionStatus {
  /// Maps this status to its [TemporalTransitionStatus] equivalent.
  TemporalTransitionStatus toTemporalTransitionStatus() => switch (this) {
    TransitionStatus.init => TemporalTransitionStatus.init,
    TransitionStatus.busy => TemporalTransitionStatus.busy,
    TransitionStatus.idle => TemporalTransitionStatus.idle,
    TransitionStatus.failure => TemporalTransitionStatus.failure,
  };
}

/// 3-channel [TemporalSnapshot] specialization for Flutter [ViewModel]
/// timelines (state [S], notification [N], and internal event [E]).
typedef ViewModelTemporalSnapshot<S, N, E> =
    TemporalSnapshot<S, N, E, Never, Never>;

/// 3-channel immutable algebraic [TemporalSpec] specialization for a
/// [ViewModel] with state [S], notification [N], and event [E].
typedef ViewModelTemporalSpec<S, N, E> = TemporalSpec<S, N, E, Never, Never>;

/// Pure capability interface for Flutter view models exposing a governing
/// [temporalSpec].
abstract interface class ViewModelTemporalSpecifiable<S, N, E, ExtE, ExtN>
    implements StateMachineTemporalSpecifiable<S, N, E, ExtE, ExtN> {}

/// Types-only constructor namespace for [ViewModelTemporalSpec] values and
/// `fp_listenable` / `fp_signal` spec lifting bridges.
abstract final class ViewModelTemporalSpecs {
  /// Returns an empty [ViewModelTemporalSpec] containing no properties.
  static ViewModelTemporalSpec<S, N, E> empty<S, N, E>({
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.empty(
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Combines all specs in [specs] into one [ViewModelTemporalSpec].
  static ViewModelTemporalSpec<S, N, E> all<S, N, E>(
    Iterable<ViewModelTemporalSpec<S, N, E>> specs, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.all(
    specs,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety-invariant [ViewModelTemporalSpec] asserting [holds]
  /// whenever [when] (if supplied) is satisfied.
  static ViewModelTemporalSpec<S, N, E> invariant<S, N, E>(
    String name, {
    bool Function(ViewModelTemporalSnapshot<S, N, E> snapshot)? when,
    required bool Function(ViewModelTemporalSnapshot<S, N, E> snapshot) holds,
    String? whenLabel,
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.invariant(
    name,
    when: when,
    holds: holds,
    whenLabel: whenLabel,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety [ViewModelTemporalSpec] asserting [forbidden] never
  /// holds.
  static ViewModelTemporalSpec<S, N, E> never<S, N, E>(
    String name,
    bool Function(ViewModelTemporalSnapshot<S, N, E> snapshot) forbidden, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.never(
    name,
    forbidden,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a transition [ViewModelTemporalSpec] over consecutive
  /// `(prev, next)` committed states.
  static ViewModelTemporalSpec<S, N, E> transition<S, N, E>(
    String name,
    bool Function(S prev, S next, ViewModelTemporalSnapshot<S, N, E> snapshot)
    holds, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.transition(
    name,
    holds,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a Quint-style `always(expr)` [ViewModelTemporalSpec] over
  /// [ViewModelTemporalSnapshot].
  static ViewModelTemporalSpec<S, N, E> always<S, N, E>(
    String name,
    TemporalExpr<ViewModelTemporalSnapshot<S, N, E>> Function(
      TemporalFormulaScope<ViewModelTemporalSnapshot<S, N, E>> t,
    )
    build, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.always(
    name,
    build,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a liveness-response [ViewModelTemporalSpec] (`trigger ~> target`).
  static ViewModelTemporalSpec<S, N, E> leadsTo<S, N, E>(
    String name, {
    required bool Function(ViewModelTemporalSnapshot<S, N, E> snapshot) trigger,
    required bool Function(ViewModelTemporalSnapshot<S, N, E> snapshot) target,
    String? triggerLabel,
    String? targetLabel,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.leadsTo(
    name,
    trigger: trigger,
    target: target,
    triggerLabel: triggerLabel,
    targetLabel: targetLabel,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an eventuality [ViewModelTemporalSpec] (`eventually(target)`).
  static ViewModelTemporalSpec<S, N, E> eventually<S, N, E>(
    String name,
    bool Function(ViewModelTemporalSnapshot<S, N, E> snapshot) target, {
    String? label,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => ViewModelTemporalSpec<S, N, E>.eventually(
    name,
    target,
    label: label,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Lifts a 1-channel [SignalTemporalSpec] over state [S] onto a 3-channel
  /// [ViewModelTemporalSpec].
  static ViewModelTemporalSpec<S, N, E> fromSignal<S, N, E>(
    SignalTemporalSpec<S> spec, {
    String? debugLabel,
  }) => spec.liftTo<S, N, E, Never, Never>(
    (state) => state,
    debugLabel: debugLabel,
  );

  /// Lifts a 1-channel [SignalTemporalSpec] governing derived slice [R] via
  /// [project] onto a 3-channel [ViewModelTemporalSpec].
  static ViewModelTemporalSpec<S, N, E> fromSelector<S, R, N, E>(
    R? Function(S state) project,
    SignalTemporalSpec<R> spec, {
    String? debugLabel,
  }) => spec.liftTo<S, N, E, Never, Never>(project, debugLabel: debugLabel);

  /// Lifts a 1-channel [SignalTemporalSpec] governing [TransitionStatus] onto
  /// a [ViewModelTemporalSpec] evaluating snapshot `status` and consecutive
  /// `(prev, next)` status pairs on [TemporalStepKind.transitionStatus] steps.
  static ViewModelTemporalSpec<S, N, E> fromTransitionSignal<S, N, E>(
    SignalTemporalSpec<TransitionStatus> spec, {
    String? debugLabel,
  }) {
    SignalTemporalSnapshot<TransitionStatus> project(
      ViewModelTemporalSnapshot<S, N, E> s, {
      TransitionStatus? prevStatus,
    }) => SignalTemporalSnapshot<TransitionStatus>(
      stepIndex: s.stepIndex,
      kind: s.kind == TemporalStepKind.transitionStatus
          ? TemporalStepKind.stateChange
          : s.kind,
      prevState: prevStatus,
      hasPrevState: prevStatus != null,
      state: _toTransitionStatus(s.status),
      hasState: true,
      disposed: s.disposed,
      failure: s.failure,
    );

    final lifted = <SnapshotProperty<S, N, E, Never, Never>>[
      for (final p in spec.properties)
        switch (p) {
          TransitionProperty<SignalTemporalSnapshot<TransitionStatus>>(
            :final name,
            :final expr,
            :final isTransition,
          ) =>
            AlwaysProperty<ViewModelTemporalSnapshot<S, N, E>>(
              name,
              allHold<ViewModelTemporalSnapshot<S, N, E>>([
                for (final prev in TransitionStatus.values)
                  PreviouslyExpr<ViewModelTemporalSnapshot<S, N, E>>(
                        AtomExpr<ViewModelTemporalSnapshot<S, N, E>>(
                          (outer) => _toTransitionStatus(outer.status) == prev,
                          label: 'prevStatus==${prev.name}',
                        ),
                      )
                      .and(
                        AtomExpr<ViewModelTemporalSnapshot<S, N, E>>((outer) {
                          if (outer.kind != TemporalStepKind.transitionStatus) {
                            return false;
                          }
                          final inner = project(outer, prevStatus: prev);
                          return isTransition != null
                              ? isTransition(inner)
                              : inner.isStateTransition;
                        }, label: 'isTransition(${prev.name})'),
                      )
                      .implies(
                        expr.contramap<ViewModelTemporalSnapshot<S, N, E>>(
                          (outer) => project(outer, prevStatus: prev),
                        ),
                      ),
              ]),
              when: AtomExpr<ViewModelTemporalSnapshot<S, N, E>>(
                (outer) => outer.kind == TemporalStepKind.transitionStatus,
                label: 'isTransitionStatus',
              ),
            ),
          final other => other.contramap<ViewModelTemporalSnapshot<S, N, E>>(
            project,
          ),
        },
    ];

    return ViewModelTemporalSpec<S, N, E>(
      properties: lifted,
      debugLabel: debugLabel ?? spec.debugLabel,
      maxTraceHistory: spec.maxTraceHistory,
    );
  }
}

TransitionStatus _toTransitionStatus(TemporalTransitionStatus status) =>
    switch (status) {
      TemporalTransitionStatus.init => TransitionStatus.init,
      TemporalTransitionStatus.busy => TransitionStatus.busy,
      TemporalTransitionStatus.idle => TransitionStatus.idle,
      TemporalTransitionStatus.failure => TransitionStatus.failure,
    };
