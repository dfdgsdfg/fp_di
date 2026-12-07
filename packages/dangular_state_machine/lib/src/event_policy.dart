/// Concurrency and debounce policy controlling how a command handles events.
sealed class EventPolicy {
  const EventPolicy._();

  /// Executes each event immediately without queuing or cancellation.
  const factory EventPolicy.inline() = _Inline;

  /// Allows multiple overlapping executions to run concurrently.
  const factory EventPolicy.concurrent() = _Concurrent;

  /// Queues events and runs them one at a time in arrival order.
  const factory EventPolicy.sequential() = _Sequential;

  /// Cancels any active execution when a new event arrives.
  const factory EventPolicy.restartable() = _Restartable;

  /// Drops incoming events while an execution is already active.
  const factory EventPolicy.droppable() = _Droppable;

  /// Debounces events by [duration], then runs accepted events sequentially.
  const factory EventPolicy.debounceSequential([Duration duration]) =
      _DebounceSequential;

  /// Debounces events by [duration], then runs them as restartable.
  const factory EventPolicy.debounceRestartable([Duration duration]) =
      _DebounceRestartable;

  /// Debounces events by [duration], then drops events while busy.
  const factory EventPolicy.debounceDroppable([Duration duration]) =
      _DebounceDroppable;

  /// Underlying concurrency strategy for this policy.
  EventPolicyKind get kind;

  /// Optional debounce interval applied before dispatching an event.
  Duration? get debounce => null;
}

/// Concurrency strategy variants for [EventPolicy].
enum EventPolicyKind {
  /// Executes events inline on arrival.
  inline,

  /// Runs overlapping executions concurrently.
  concurrent,

  /// Queues executions in order.
  sequential,

  /// Cancels active executions when a newer event arrives.
  restartable,

  /// Ignores new events while busy.
  droppable,
}

final class _Inline extends EventPolicy {
  const _Inline() : super._();
  @override
  EventPolicyKind get kind => EventPolicyKind.inline;
}

final class _Concurrent extends EventPolicy {
  const _Concurrent() : super._();
  @override
  EventPolicyKind get kind => EventPolicyKind.concurrent;
}

final class _Sequential extends EventPolicy {
  const _Sequential() : super._();
  @override
  EventPolicyKind get kind => EventPolicyKind.sequential;
}

final class _Restartable extends EventPolicy {
  const _Restartable() : super._();
  @override
  EventPolicyKind get kind => EventPolicyKind.restartable;
}

final class _Droppable extends EventPolicy {
  const _Droppable() : super._();
  @override
  EventPolicyKind get kind => EventPolicyKind.droppable;
}

final class _DebounceSequential extends EventPolicy {
  const _DebounceSequential([this.debounce = const Duration(milliseconds: 300)])
    : super._();
  @override
  final Duration debounce;
  @override
  EventPolicyKind get kind => EventPolicyKind.sequential;
}

final class _DebounceRestartable extends EventPolicy {
  const _DebounceRestartable([
    this.debounce = const Duration(milliseconds: 300),
  ]) : super._();
  @override
  final Duration debounce;
  @override
  EventPolicyKind get kind => EventPolicyKind.restartable;
}

final class _DebounceDroppable extends EventPolicy {
  const _DebounceDroppable([this.debounce = const Duration(milliseconds: 300)])
    : super._();
  @override
  final Duration debounce;
  @override
  EventPolicyKind get kind => EventPolicyKind.droppable;
}
