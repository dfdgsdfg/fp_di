import 'package:fp_signal/temporal.dart';

/// 2-channel [TemporalSnapshot] specialization for pure [StateMachine]
/// timelines (`S` state and `E` internal events).
typedef StateMachineTemporalSnapshot<S, E> =
    TemporalSnapshot<S, Never, E, Never, Never>;

/// 2-channel immutable algebraic [TemporalSpec] specialization for a
/// [StateMachine] with state [S] and event [E].
typedef StateMachineTemporalSpec<S, E> =
    TemporalSpec<S, Never, E, Never, Never>;

/// Pure capability interface for state machines and view models exposing a
/// governing [temporalSpec].
///
/// Production state machine code does not invoke [temporalSpec]; unreferenced
/// getters are eliminated by release AOT tree-shaking when read only in tests
/// or caller-owned `assert` blocks.
abstract interface class StateMachineTemporalSpecifiable<S, N, E, ExtE, ExtN> {
  /// Governing temporal specification for this machine, or `null` when
  /// unspecified.
  TemporalSpec<S, N, E, ExtE, ExtN>? get temporalSpec;
}

/// Types-only constructor namespace for [StateMachineTemporalSpec] values and
/// `fp_signal` spec lifting bridges.
abstract final class StateMachineTemporalSpecs {
  /// Returns an empty [StateMachineTemporalSpec] containing no properties.
  static StateMachineTemporalSpec<S, E> empty<S, E>({
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.empty(
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Combines all specs in [specs] into one [StateMachineTemporalSpec].
  static StateMachineTemporalSpec<S, E> all<S, E>(
    Iterable<StateMachineTemporalSpec<S, E>> specs, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.all(
    specs,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety-invariant [StateMachineTemporalSpec] asserting [holds]
  /// whenever [when] (if supplied) is satisfied.
  static StateMachineTemporalSpec<S, E> invariant<S, E>(
    String name, {
    bool Function(StateMachineTemporalSnapshot<S, E> snapshot)? when,
    required bool Function(StateMachineTemporalSnapshot<S, E> snapshot) holds,
    String? whenLabel,
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.invariant(
    name,
    when: when,
    holds: holds,
    whenLabel: whenLabel,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety [StateMachineTemporalSpec] asserting [forbidden] never
  /// holds.
  static StateMachineTemporalSpec<S, E> never<S, E>(
    String name,
    bool Function(StateMachineTemporalSnapshot<S, E> snapshot) forbidden, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.never(
    name,
    forbidden,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a transition [StateMachineTemporalSpec] over consecutive
  /// `(prev, next)` committed states.
  static StateMachineTemporalSpec<S, E> transition<S, E>(
    String name,
    bool Function(S prev, S next, StateMachineTemporalSnapshot<S, E> snapshot)
    holds, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.transition(
    name,
    holds,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a Quint-style `always(expr)` [StateMachineTemporalSpec] over
  /// [StateMachineTemporalSnapshot].
  static StateMachineTemporalSpec<S, E> always<S, E>(
    String name,
    TemporalExpr<StateMachineTemporalSnapshot<S, E>> Function(
      TemporalFormulaScope<StateMachineTemporalSnapshot<S, E>> t,
    )
    build, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.always(
    name,
    build,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a liveness-response [StateMachineTemporalSpec] (`trigger ~>`
  /// `target`).
  static StateMachineTemporalSpec<S, E> leadsTo<S, E>(
    String name, {
    required bool Function(StateMachineTemporalSnapshot<S, E> snapshot) trigger,
    required bool Function(StateMachineTemporalSnapshot<S, E> snapshot) target,
    String? triggerLabel,
    String? targetLabel,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.leadsTo(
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

  /// Builds an eventuality [StateMachineTemporalSpec] (`eventually(target)`).
  static StateMachineTemporalSpec<S, E> eventually<S, E>(
    String name,
    bool Function(StateMachineTemporalSnapshot<S, E> snapshot) target, {
    String? label,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => StateMachineTemporalSpec<S, E>.eventually(
    name,
    target,
    label: label,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Lifts a 1-channel [SignalTemporalSpec] over state [S] onto a 2-channel
  /// [StateMachineTemporalSpec].
  static StateMachineTemporalSpec<S, E> fromSignal<S, E>(
    SignalTemporalSpec<S> spec, {
    String? debugLabel,
  }) => spec.liftTo<S, Never, E, Never, Never>(
    (state) => state,
    debugLabel: debugLabel,
  );

  /// Lifts a 1-channel [SignalTemporalSpec] over state [S] onto a 5-channel
  /// host [TemporalSpec].
  static TemporalSpec<S, N, E, ExtE, ExtN> liftSignal<S, N, E, ExtE, ExtN>(
    SignalTemporalSpec<S> spec, {
    String? debugLabel,
  }) => spec.liftTo<S, N, E, ExtE, ExtN>(
    (state) => state,
    debugLabel: debugLabel,
  );

  /// Lifts [host]'s [SignalTemporalSpecifiable.temporalSpec] onto a 5-channel
  /// host [TemporalSpec], or returns `null` when unspecified.
  static TemporalSpec<S, N, E, ExtE, ExtN>? fromSignalHost<S, N, E, ExtE, ExtN>(
    SignalTemporalSpecifiable<S> host, {
    String? debugLabel,
  }) {
    final spec = host.temporalSpec;
    if (spec == null) return null;
    return spec.liftTo<S, N, E, ExtE, ExtN>(
      (state) => state,
      debugLabel: debugLabel,
    );
  }

  /// Lifts a 1-channel [SignalTemporalSpec] governing derived slice [R] via
  /// [project] onto a 5-channel host [TemporalSpec].
  static TemporalSpec<S, N, E, ExtE, ExtN> fromSelector<S, R, N, E, ExtE, ExtN>(
    R? Function(S state) project,
    SignalTemporalSpec<R> spec, {
    String? debugLabel,
  }) => spec.liftTo<S, N, E, ExtE, ExtN>(project, debugLabel: debugLabel);
}

/// Convenience lifting helpers from `fp_signal` [SignalTemporalSpec]s onto
/// `dangular_state_machine` specs.
extension StateMachineSignalSpecLift<T> on SignalTemporalSpec<T> {
  /// Lifts this 1-channel signal spec onto a 2-channel
  /// [StateMachineTemporalSpec].
  StateMachineTemporalSpec<T, E> toStateMachineSpec<E>({String? debugLabel}) =>
      StateMachineTemporalSpecs.fromSignal<T, E>(this, debugLabel: debugLabel);

  /// Lifts this 1-channel signal spec onto a 5-channel host [TemporalSpec].
  TemporalSpec<T, N, E, ExtE, ExtN> toHostStateMachineSpec<N, E, ExtE, ExtN>({
    String? debugLabel,
  }) => StateMachineTemporalSpecs.liftSignal<T, N, E, ExtE, ExtN>(
    this,
    debugLabel: debugLabel,
  );
}
