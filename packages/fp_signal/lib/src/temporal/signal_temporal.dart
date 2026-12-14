import 'package:temporal_prop_core/contract.dart';

/// 1-channel [TemporalSnapshot] specialization for synchronous [Signal]
/// timelines.
typedef SignalTemporalSnapshot<T> =
    TemporalSnapshot<T, Never, Never, Never, Never>;

/// 1-channel immutable algebraic [TemporalSpec] specialization for a
/// synchronous [Signal] of type [T].
typedef SignalTemporalSpec<T> = TemporalSpec<T, Never, Never, Never, Never>;

/// Pure capability interface for domain hosts exposing a governing
/// [temporalSpec].
///
/// Production signal code does not invoke [temporalSpec]; unreferenced getters
/// are eliminated by release AOT tree-shaking when read only in tests or
/// caller-owned `assert` blocks.
abstract interface class SignalTemporalSpecifiable<T> {
  /// Governing temporal specification for [T], or `null` when unspecified.
  SignalTemporalSpec<T>? get temporalSpec;
}

/// Types-only constructor namespace for 1-channel [SignalTemporalSpec] values.
abstract final class SignalTemporalSpecs {
  /// Returns an empty [SignalTemporalSpec] containing no properties.
  static SignalTemporalSpec<T> empty<T>({
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.empty(
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Combines all specs in [specs] into one [SignalTemporalSpec].
  static SignalTemporalSpec<T> all<T>(
    Iterable<SignalTemporalSpec<T>> specs, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.all(
    specs,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety-invariant [SignalTemporalSpec] asserting [holds] whenever
  /// state is present (and optional [when] holds).
  static SignalTemporalSpec<T> invariant<T>(
    String name, {
    bool Function(T value)? when,
    required bool Function(T value) holds,
    String? whenLabel,
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.invariant(
    name,
    when: when == null ? null : (s) => s.hasState && when(s.state as T),
    holds: (s) => !s.hasState || holds(s.state as T),
    whenLabel: whenLabel,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a safety [SignalTemporalSpec] asserting [forbidden] never holds
  /// when state is present.
  static SignalTemporalSpec<T> never<T>(
    String name,
    bool Function(T value) forbidden, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.never(
    name,
    (s) => s.hasState && forbidden(s.state as T),
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a transition [SignalTemporalSpec] over consecutive `(prev, next)`
  /// committed state pairs.
  static SignalTemporalSpec<T> transition<T>(
    String name,
    bool Function(T prev, T next, SignalTemporalSnapshot<T> snapshot) holds, {
    String? label,
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.transition(
    name,
    holds,
    label: label,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a Quint-style `always(expr)` [SignalTemporalSpec] with past-time
  /// combinators over [SignalTemporalSnapshot].
  static SignalTemporalSpec<T> always<T>(
    String name,
    TemporalExpr<SignalTemporalSnapshot<T>> Function(
      TemporalFormulaScope<SignalTemporalSnapshot<T>> t,
    )
    build, {
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.always(
    name,
    build,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds a liveness-response [SignalTemporalSpec] (`trigger ~> target`).
  static SignalTemporalSpec<T> leadsTo<T>(
    String name, {
    required bool Function(T value) trigger,
    required bool Function(T value) target,
    String? triggerLabel,
    String? targetLabel,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.leadsTo(
    name,
    trigger: (s) => s.hasState && trigger(s.state as T),
    target: (s) => s.hasState && target(s.state as T),
    triggerLabel: triggerLabel,
    targetLabel: targetLabel,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );

  /// Builds an eventuality [SignalTemporalSpec] (`eventually(target)`).
  static SignalTemporalSpec<T> eventually<T>(
    String name,
    bool Function(T value) target, {
    String? label,
    int? withinSteps,
    Duration? within,
    bool allowDispose = false,
    String? debugLabel,
    int? maxTraceHistory,
  }) => SignalTemporalSpec<T>.eventually(
    name,
    (s) => s.hasState && target(s.state as T),
    label: label,
    withinSteps: withinSteps,
    within: within,
    allowDispose: allowDispose,
    debugLabel: debugLabel,
    maxTraceHistory: maxTraceHistory,
  );
}

/// Contravariant projection and 5-channel lifting extensions on
/// [SignalTemporalSpec].
extension SignalTemporalSpecLift<T> on SignalTemporalSpec<T> {
  /// Projects this 1-channel spec onto another 1-channel state type [T2].
  SignalTemporalSpec<T2> projectState<T2>(
    T? Function(T2 value) project, {
    String? debugLabel,
  }) => contramapState<T2>(project, debugLabel: debugLabel);

  /// Lifts this 1-channel signal spec onto a 5-channel host spec such as a
  /// state machine or view model contract.
  TemporalSpec<S2, N2, E2, ExtE2, ExtN2> liftTo<S2, N2, E2, ExtE2, ExtN2>(
    T? Function(S2 state) project, {
    String? debugLabel,
  }) => contramap<S2, N2, E2, ExtE2, ExtN2>(
    state: project,
    debugLabel: debugLabel,
  );
}
