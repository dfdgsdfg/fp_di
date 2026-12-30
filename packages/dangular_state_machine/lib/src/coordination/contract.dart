import 'dart:async';

import 'package:fp_key/contract.dart';

import '../cancel/contract.dart';

/// Non-const identity token grouping commands onto a shared command lane.
///
/// Using a non-const constructor guarantees each [CommandLane] instance keeps
/// unique object identity even when matching [debugLabel] strings appear across
/// separate modules.
final class CommandLane extends UniqueIdentityKey {
  /// Creates a command lane with an optional [debugLabel].
  CommandLane([super.debugLabel]);

  @override
  String toString() => debugLabel == null
      ? 'CommandLane#${identityHashCode(this)}'
      : 'CommandLane($debugLabel)';
}

/// Immutable, composable cross-command dispatch, lane, barrier, and cancel
/// group rules.
final class DispatchPolicy {
  /// Creates an immutable [DispatchPolicy] configuration.
  const DispatchPolicy({
    this.lane,
    this.cancelGroups = const <CancelGroup>{},
    this.cancelsGroups = const <CancelGroup>{},
    this.afterLanes = const <CommandLane>{},
    this.afterGroups = const <CancelGroup>{},
    this.cancelAndAwaitGroups = const <CancelGroup>{},
    this.dropWhileLanes = const <CommandLane>{},
    this.dropWhileGroups = const <CancelGroup>{},
  });

  /// Empty identity dispatch policy performing no additional ordering or
  /// cancellation.
  const factory DispatchPolicy.none() = DispatchPolicy;

  /// Creates a dispatch policy serializing runs FIFO onto [lane].
  factory DispatchPolicy.onLane(CommandLane lane) => DispatchPolicy(lane: lane);

  /// Creates a dispatch policy subscribing runs to cancel when any group in
  /// [groups] cancels.
  factory DispatchPolicy.cancelGroups(Iterable<CancelGroup> groups) =>
      DispatchPolicy(cancelGroups: Set<CancelGroup>.unmodifiable(groups));

  /// Creates a dispatch policy cancelling [groups] when a run starts
  /// executing.
  factory DispatchPolicy.cancelsGroups(Iterable<CancelGroup> groups) =>
      DispatchPolicy(cancelsGroups: Set<CancelGroup>.unmodifiable(groups));

  /// Creates a dispatch policy waiting for active snapshotted runs on [lanes].
  factory DispatchPolicy.afterLanes(Iterable<CommandLane> lanes) =>
      DispatchPolicy(afterLanes: Set<CommandLane>.unmodifiable(lanes));

  /// Creates a dispatch policy waiting for active snapshotted runs in [groups].
  factory DispatchPolicy.afterGroups(Iterable<CancelGroup> groups) =>
      DispatchPolicy(afterGroups: Set<CancelGroup>.unmodifiable(groups));

  /// Creates a dispatch policy cancelling [groups] and awaiting active cleanup.
  factory DispatchPolicy.cancelAndAwaitGroups(Iterable<CancelGroup> groups) =>
      DispatchPolicy(
        cancelAndAwaitGroups: Set<CancelGroup>.unmodifiable(groups),
      );

  /// Creates a dispatch policy dropping admissions while any run on [lanes] is
  /// busy.
  factory DispatchPolicy.dropWhileLanes(Iterable<CommandLane> lanes) =>
      DispatchPolicy(dropWhileLanes: Set<CommandLane>.unmodifiable(lanes));

  /// Creates a dispatch policy dropping admissions while any run in [groups]
  /// runs.
  factory DispatchPolicy.dropWhileGroups(Iterable<CancelGroup> groups) =>
      DispatchPolicy(dropWhileGroups: Set<CancelGroup>.unmodifiable(groups));

  /// Optional FIFO command lane acquired strictly after barriers settle.
  final CommandLane? lane;

  /// Cancel groups whose cancellation cancels admitted runs synchronously.
  final Set<CancelGroup> cancelGroups;

  /// Cancel groups cancelled synchronously when a run starts executing.
  final Set<CancelGroup> cancelsGroups;

  /// Command lanes whose admission-snapshotted active runs must settle first.
  final Set<CommandLane> afterLanes;

  /// Cancel groups whose admission-snapshotted active runs must settle first.
  final Set<CancelGroup> afterGroups;

  /// Cancel groups cancelled at admission whose active runs must settle.
  final Set<CancelGroup> cancelAndAwaitGroups;

  /// Command lanes that reject incoming admissions while non-empty.
  final Set<CommandLane> dropWhileLanes;

  /// Cancel groups that reject incoming admissions while non-empty.
  final Set<CancelGroup> dropWhileGroups;

  /// Whether this policy adds no lane, cancel group, barrier, or drop
  /// constraints.
  bool get isNone =>
      lane == null &&
      cancelGroups.isEmpty &&
      cancelsGroups.isEmpty &&
      afterLanes.isEmpty &&
      afterGroups.isEmpty &&
      cancelAndAwaitGroups.isEmpty &&
      dropWhileLanes.isEmpty &&
      dropWhileGroups.isEmpty;

  /// Combines two dispatch policies, preserving a single [lane].
  ///
  /// Throws [ArgumentError] when both policies specify distinct non-null
  /// lanes.
  DispatchPolicy merge(DispatchPolicy other) {
    final leftLane = lane;
    final rightLane = other.lane;
    if (leftLane != null &&
        rightLane != null &&
        !identical(leftLane, rightLane)) {
      throw ArgumentError(
        'Cannot merge DispatchPolicy with distinct CommandLanes: '
        '$leftLane and $rightLane.',
      );
    }
    return DispatchPolicy(
      lane: leftLane ?? rightLane,
      cancelGroups: _unionSets(cancelGroups, other.cancelGroups),
      cancelsGroups: _unionSets(cancelsGroups, other.cancelsGroups),
      afterLanes: _unionSets(afterLanes, other.afterLanes),
      afterGroups: _unionSets(afterGroups, other.afterGroups),
      cancelAndAwaitGroups: _unionSets(
        cancelAndAwaitGroups,
        other.cancelAndAwaitGroups,
      ),
      dropWhileLanes: _unionSets(dropWhileLanes, other.dropWhileLanes),
      dropWhileGroups: _unionSets(dropWhileGroups, other.dropWhileGroups),
    );
  }

  /// Operator alias for [merge].
  DispatchPolicy operator +(DispatchPolicy other) => merge(other);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DispatchPolicy &&
          identical(lane, other.lane) &&
          _setEquals(cancelGroups, other.cancelGroups) &&
          _setEquals(cancelsGroups, other.cancelsGroups) &&
          _setEquals(afterLanes, other.afterLanes) &&
          _setEquals(afterGroups, other.afterGroups) &&
          _setEquals(cancelAndAwaitGroups, other.cancelAndAwaitGroups) &&
          _setEquals(dropWhileLanes, other.dropWhileLanes) &&
          _setEquals(dropWhileGroups, other.dropWhileGroups);

  @override
  int get hashCode => Object.hash(
    lane,
    Object.hashAllUnordered(cancelGroups),
    Object.hashAllUnordered(cancelsGroups),
    Object.hashAllUnordered(afterLanes),
    Object.hashAllUnordered(afterGroups),
    Object.hashAllUnordered(cancelAndAwaitGroups),
    Object.hashAllUnordered(dropWhileLanes),
    Object.hashAllUnordered(dropWhileGroups),
  );

  @override
  String toString() =>
      'DispatchPolicy(lane: $lane, cancelGroups: $cancelGroups, '
      'cancelsGroups: $cancelsGroups, afterLanes: $afterLanes, '
      'afterGroups: $afterGroups, cancelAndAwaitGroups: $cancelAndAwaitGroups, '
      'dropWhileLanes: $dropWhileLanes, dropWhileGroups: $dropWhileGroups)';
}

Set<T> _unionSets<T>(Set<T> left, Set<T> right) {
  if (left.isEmpty && right.isEmpty) return Set<T>.unmodifiable(const []);
  return Set<T>.unmodifiable(<T>{...left, ...right});
}

bool _setEquals<T>(Set<T> a, Set<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final element in a) {
    if (!b.contains(element)) return false;
  }
  return true;
}

/// Queue admission behavior applied on a fixed [CommandLane] when an
/// incoming event arrives while another run holds or waits on that lane.
///
/// Unlike [CommandPolicy.restartable], lane queue admission policies never
/// cancel an already executing lane holder; they act only on admission and
/// queued waiters sharing the same [CommandLane] and command slot.
enum LaneQueueBehavior {
  /// Appends the incoming run to the lane's FIFO queue (default).
  enqueue,

  /// Drops the incoming run if another non-ancestor run for the same
  /// command slot is already holding or queued on the lane.
  dropIfBusy,

  /// Drops queued pending runs for the same command slot on the lane before
  /// enqueuing the incoming run, without cancelling an active lane holder.
  replaceQueued,
}

/// Behavior when a child dispatch step inside a [CommandPlan] is dropped by
/// policy or dispatch policy rules.
enum PlanDropBehavior {
  /// Stops remaining sequential steps cleanly with [PlanOutcome.dropped].
  abort,

  /// Skips the dropped step and continues with the next step.
  continuePlan,
}

/// Terminal settlement classification of a [CommandPlan] execution.
enum PlanOutcome {
  /// All reachable plan steps completed without aborting.
  completed,

  /// Execution stopped due to a drop policy or a false guard.
  dropped,

  /// Execution was cancelled before finishing.
  cancelled,

  /// Execution failed with an unhandled domain error.
  failed,
}

/// Execution context supplied to [CommandPlan] predicates, branches, and
/// effects.
abstract interface class CommandPlanContext<S, E> {
  /// Current committed state. Throws [StateError] when unseeded.
  S get currentState;

  /// Current committed state, or `null` when unseeded.
  S? get currentStateOrNull;

  /// Whether a state value has been seeded or emitted.
  bool get hasState;

  /// Active cancellation token for the current plan scope.
  CancelToken get cancelToken;

  /// Reports a non-fatal [error] and optional [stackTrace] to the machine.
  void reportError(Object error, [StackTrace? stackTrace]);

  /// Looks up a registered machine capability of type [T].
  T? capability<T extends Object>();
}

/// Immutable selective-first interaction tree AST for sequential command
/// orchestration.
sealed class CommandPlan<S, E> {
  /// Creates a [CommandPlan].
  const CommandPlan();

  /// No-op identity plan.
  const factory CommandPlan.empty() = EmptyCommandPlan<S, E>;

  /// Dispatches [event] through the host machine and awaits its settlement.
  const factory CommandPlan.dispatch(E event, {PlanDropBehavior onDrop}) =
      DispatchCommandPlan<S, E>;

  /// Composes [steps] sequentially, flattening nested sequences and removing
  /// [EmptyCommandPlan] nodes.
  factory CommandPlan.sequence(Iterable<CommandPlan<S, E>> steps) {
    final flat = <CommandPlan<S, E>>[];
    void collect(CommandPlan<S, E> plan) {
      if (plan is EmptyCommandPlan<S, E>) return;
      if (plan is SequenceCommandPlan<S, E>) {
        for (final child in plan.steps) {
          collect(child);
        }
        return;
      }
      flat.add(plan);
    }

    for (final step in steps) {
      collect(step);
    }
    if (flat.isEmpty) return EmptyCommandPlan<S, E>();
    if (flat.length == 1) return flat.single;
    return SequenceCommandPlan<S, E>(
      List<CommandPlan<S, E>>.unmodifiable(flat),
    );
  }

  /// Selective static branch exposing both subtrees in the AST for inspection.
  const factory CommandPlan.when(
    bool Function(CommandPlanContext<S, E> context) predicate, {
    required CommandPlan<S, E> thenPlan,
    CommandPlan<S, E> elsePlan,
  }) = WhenCommandPlan<S, E>;

  /// Dynamic branch choosing the next subtree at runtime.
  const factory CommandPlan.branch(
    CommandPlan<S, E> Function(CommandPlanContext<S, E> context) select,
  ) = BranchCommandPlan<S, E>;

  /// Stops sequential execution with [PlanOutcome.dropped] when [predicate]
  /// returns `false`.
  const factory CommandPlan.guard(
    bool Function(CommandPlanContext<S, E> context) predicate,
  ) = GuardCommandPlan<S, E>;

  /// Awaits an external effect, invoking [onCancel] synchronously if cancelled
  /// before completion, then optionally continuing through [next].
  ///
  /// When [onCancel] returns a [Future], the runner awaits that future before
  /// marking the plan run settled. When [onCancel] is synchronous or omitted,
  /// the plan run settles as cancelled without waiting on the effect future.
  /// Callers that require effect draining before settlement must return a
  /// [Future] from [onCancel].
  static CommandPlan<S, E> awaitEffect<S, E, R>(
    FutureOr<R> Function(CommandPlanContext<S, E> context) run, {
    FutureOr<void> Function()? onCancel,
    CommandPlan<S, E> Function(R result, CommandPlanContext<S, E> context)?
    next,
  }) => AwaitEffectCommandPlan<S, E, R>(run, onCancel: onCancel, next: next);

  /// Intercepts [PlanOutcome.failed] from [body] without catching cancellation
  /// or `TemporalViolation`.
  const factory CommandPlan.recover(
    CommandPlan<S, E> body,
    CommandPlan<S, E> Function(
      Object error,
      StackTrace stackTrace,
      CommandPlanContext<S, E> context,
    )
    onError,
  ) = RecoverCommandPlan<S, E>;

  /// Runs [cleanup] unconditionally under `CancelToken.never` once [body]
  /// starts, holding settlement until [cleanup] finishes.
  const factory CommandPlan.ensure(
    CommandPlan<S, E> body,
    CommandPlan<S, E> cleanup,
  ) = EnsureCommandPlan<S, E>;

  /// Chains [next] after this plan.
  CommandPlan<S, E> then(CommandPlan<S, E> next) =>
      CommandPlan<S, E>.sequence([this, next]);

  /// Attaches a failure recovery fallback [onError] around this plan.
  CommandPlan<S, E> recover(
    CommandPlan<S, E> Function(
      Object error,
      StackTrace stackTrace,
      CommandPlanContext<S, E> context,
    )
    onError,
  ) => CommandPlan<S, E>.recover(this, onError);

  /// Attaches an uninterruptible [cleanup] plan around this plan.
  CommandPlan<S, E> ensure(CommandPlan<S, E> cleanup) =>
      CommandPlan<S, E>.ensure(this, cleanup);
}

/// No-op identity node in a [CommandPlan].
final class EmptyCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates an [EmptyCommandPlan].
  const EmptyCommandPlan();
}

/// Child dispatch node in a [CommandPlan].
final class DispatchCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates a [DispatchCommandPlan] for [event].
  const DispatchCommandPlan(this.event, {this.onDrop = PlanDropBehavior.abort});

  /// Event to dispatch through the owning machine.
  final E event;

  /// Policy applied when admission drops this dispatch.
  final PlanDropBehavior onDrop;
}

/// Flattened sequential composition node in a [CommandPlan].
final class SequenceCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates a [SequenceCommandPlan] with unmodifiable [steps].
  const SequenceCommandPlan(this.steps);

  /// Ordered non-empty child steps.
  final List<CommandPlan<S, E>> steps;
}

/// Selective static branch node exposing both [thenPlan] and [elsePlan].
final class WhenCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates a [WhenCommandPlan].
  const WhenCommandPlan(
    this.predicate, {
    required this.thenPlan,
    this.elsePlan = const EmptyCommandPlan(),
  });

  /// Condition evaluated once after checking cancellation.
  final bool Function(CommandPlanContext<S, E> context) predicate;

  /// Subtree executed when [predicate] returns `true`.
  final CommandPlan<S, E> thenPlan;

  /// Subtree executed when [predicate] returns `false`.
  final CommandPlan<S, E> elsePlan;
}

/// Dynamic branch node selecting the next plan subtree at runtime.
final class BranchCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates a [BranchCommandPlan].
  const BranchCommandPlan(this.select);

  /// Selector returning the subtree to execute.
  final CommandPlan<S, E> Function(CommandPlanContext<S, E> context) select;
}

/// Precondition guard node aborting the sequence when [predicate] is `false`.
final class GuardCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates a [GuardCommandPlan].
  const GuardCommandPlan(this.predicate);

  /// Guard condition returning `true` to continue or `false` to drop.
  final bool Function(CommandPlanContext<S, E> context) predicate;
}

/// External effect node bridging async futures with synchronous cancellation.
final class AwaitEffectCommandPlan<S, E, R> extends CommandPlan<S, E> {
  /// Creates an [AwaitEffectCommandPlan].
  const AwaitEffectCommandPlan(this.run, {this.onCancel, this.next});

  /// Effect callback producing a value of type [R].
  final FutureOr<R> Function(CommandPlanContext<S, E> context) run;

  /// Optional synchronous cancellation callback invoked if cancelled mid-run.
  final FutureOr<void> Function()? onCancel;

  /// Optional continuation mapping the resolved [R] value into the next plan.
  final CommandPlan<S, E> Function(R result, CommandPlanContext<S, E> context)?
  next;

  /// Invokes [fn] with this node's reified effect result type [R].
  T withEffectType<T>(
    T Function<EffectR>(AwaitEffectCommandPlan<S, E, EffectR> plan) fn,
  ) => fn<R>(this);
}

/// Error recovery node catching domain failures from [body].
final class RecoverCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates a [RecoverCommandPlan].
  const RecoverCommandPlan(this.body, this.onError);

  /// Protected plan body.
  final CommandPlan<S, E> body;

  /// Fallback builder invoked only when [body] ends in [PlanOutcome.failed].
  final CommandPlan<S, E> Function(
    Object error,
    StackTrace stackTrace,
    CommandPlanContext<S, E> context,
  )
  onError;
}

/// Uninterruptible finalization node executing [cleanup] once [body] starts.
final class EnsureCommandPlan<S, E> extends CommandPlan<S, E> {
  /// Creates an [EnsureCommandPlan].
  const EnsureCommandPlan(this.body, this.cleanup);

  /// Primary plan body.
  final CommandPlan<S, E> body;

  /// Finalization plan executed under `CancelToken.never`.
  final CommandPlan<S, E> cleanup;
}
