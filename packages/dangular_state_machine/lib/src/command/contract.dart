import 'dart:async';

import '../cancel/contract.dart';

/// Concurrency and debounce policy controlling how a command handles events.
sealed class CommandPolicy {
  const CommandPolicy._();

  /// Executes each event immediately without queuing or cancellation.
  const factory CommandPolicy.inline() = _Inline;

  /// Allows multiple overlapping executions to run concurrently.
  const factory CommandPolicy.concurrent() = _Concurrent;

  /// Queues events and runs them one at a time in arrival order.
  const factory CommandPolicy.sequential() = _Sequential;

  /// Cancels any active execution when a new event arrives.
  const factory CommandPolicy.restartable() = _Restartable;

  /// Drops incoming events while an execution is already active.
  const factory CommandPolicy.droppable() = _Droppable;

  /// Debounces events by [duration], then runs accepted events sequentially.
  const factory CommandPolicy.debounceSequential([Duration duration]) =
      _DebounceSequential;

  /// Debounces events by [duration], then runs them as restartable.
  const factory CommandPolicy.debounceRestartable([Duration duration]) =
      _DebounceRestartable;

  /// Debounces events by [duration], then drops events while busy.
  const factory CommandPolicy.debounceDroppable([Duration duration]) =
      _DebounceDroppable;

  /// Underlying concurrency strategy for this policy.
  CommandPolicyKind get kind;

  /// Optional debounce interval applied before dispatching an event.
  Duration? get debounce => null;
}

/// Concurrency strategy variants for [CommandPolicy].
enum CommandPolicyKind {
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

final class _Inline extends CommandPolicy {
  const _Inline() : super._();
  @override
  CommandPolicyKind get kind => CommandPolicyKind.inline;
}

final class _Concurrent extends CommandPolicy {
  const _Concurrent() : super._();
  @override
  CommandPolicyKind get kind => CommandPolicyKind.concurrent;
}

final class _Sequential extends CommandPolicy {
  const _Sequential() : super._();
  @override
  CommandPolicyKind get kind => CommandPolicyKind.sequential;
}

final class _Restartable extends CommandPolicy {
  const _Restartable() : super._();
  @override
  CommandPolicyKind get kind => CommandPolicyKind.restartable;
}

final class _Droppable extends CommandPolicy {
  const _Droppable() : super._();
  @override
  CommandPolicyKind get kind => CommandPolicyKind.droppable;
}

final class _DebounceSequential extends CommandPolicy {
  const _DebounceSequential([this.debounce = const Duration(milliseconds: 300)])
    : super._();
  @override
  final Duration debounce;
  @override
  CommandPolicyKind get kind => CommandPolicyKind.sequential;
}

final class _DebounceRestartable extends CommandPolicy {
  const _DebounceRestartable([
    this.debounce = const Duration(milliseconds: 300),
  ]) : super._();
  @override
  final Duration debounce;
  @override
  CommandPolicyKind get kind => CommandPolicyKind.restartable;
}

final class _DebounceDroppable extends CommandPolicy {
  const _DebounceDroppable([this.debounce = const Duration(milliseconds: 300)])
    : super._();
  @override
  final Duration debounce;
  @override
  CommandPolicyKind get kind => CommandPolicyKind.droppable;
}

/// Emits states and binds stream subscriptions scoped to one command run.
abstract interface class CommandEmitter<S> {
  /// Whether emission has ended due to completion or cancellation.
  bool get isDone;

  /// Emits [nextState] if this emitter is still active.
  void call(S nextState);

  /// Subscribes to [stream] until completion, error, or cancellation.
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  });

  /// Subscribes to [stream] and emits states returned by [onData] or [onError].
  Future<void> forEach<T>(
    Stream<T> stream, {
    required S Function(T data) onData,
    S Function(Object error, StackTrace stackTrace)? onError,
  });
}

/// Execution context supplied to a [Command] for a single dispatched event.
abstract interface class CommandContext<S, E> {
  /// Event that triggered this command execution.
  E get event;

  /// Current state value; throws if no state has been emitted yet.
  S get currentState;

  /// Current state value, or `null` when no state has been emitted yet.
  S? get currentStateOrNull;

  /// Whether a state value is currently available.
  bool get hasState;

  /// Emitter for publishing state updates and binding streams.
  CommandEmitter<S> get emit;

  /// Cancellation token for this command invocation.
  CancelToken get cancelToken;

  /// Reports [error] and optional [stackTrace] to the owning state machine.
  void reportError(Object error, [StackTrace? stackTrace]);

  /// Looks up an optional capability of type [T] exposed by the host machine.
  T? capability<T extends Object>();
}

/// Unit of work handling events matching [eventType] or [matches].
abstract class Command<S, E> {
  /// Creates a [Command].
  const Command();

  /// Runtime [Type] of events handled by this command.
  Type get eventType => E;

  /// Whether this command handles [event] in inheritance fallback resolution.
  ///
  /// Returning `true` requires [event] to be assignable to [E].
  bool matches(Object? event) => event is E;

  /// Concurrency and debounce policy applied to incoming events.
  ///
  /// `CommandStateMachine.init` snapshots this getter once per registration,
  /// so overrides must return a constant value.
  CommandPolicy get policy => const CommandPolicy.inline();

  /// Adapts host [context] into a typed [CommandContext<S, E>] once per run.
  ///
  /// Subclasses should wrap `super.bindContext(context)`. Projections in
  /// `CommandContextAlgebra` return `CommandContext` unless paired with a
  /// specialized algebra such as `ViewCommandContextAlgebra`.
  CommandContext<S, E> bindContext(CommandContext<dynamic, dynamic> context) =>
      _TypedContext<S, E>(context);

  /// Runs the primary command logic for [context].
  FutureOr<void> execute(covariant CommandContext<S, E> context);

  /// Hook invoked before [execute].
  FutureOr<void> before(covariant CommandContext<S, E> context) {}

  /// Hook invoked after [before] or [execute] throws an uncaught [error]
  /// while the run is not cancelled.
  FutureOr<void> onError(
    covariant CommandContext<S, E> context,
    Object error,
    StackTrace stackTrace,
  ) {}

  /// Hook invoked after execution or recovery finishes unconditionally.
  FutureOr<void> after(covariant CommandContext<S, E> context) {}
}

final class _TypedContext<S, E> implements CommandContext<S, E> {
  _TypedContext(this.source);
  final CommandContext<dynamic, dynamic> source;
  @override
  late final CommandEmitter<S> emit = _AdaptedCommandEmitter<S>(source.emit);
  @override
  E get event => source.event as E;
  @override
  S get currentState => source.currentState as S;
  @override
  S? get currentStateOrNull => source.currentStateOrNull as S?;
  @override
  bool get hasState => source.hasState;
  @override
  CancelToken get cancelToken => source.cancelToken;
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      source.reportError(error, stackTrace);
  @override
  T? capability<T extends Object>() => source.capability<T>();
}

final class _AdaptedCommandEmitter<S> implements CommandEmitter<S> {
  _AdaptedCommandEmitter(this._source);
  final CommandEmitter<dynamic> _source;

  @override
  bool get isDone => _source.isDone;

  @override
  void call(S nextState) => _source.call(nextState);

  @override
  Future<void> onEach<T>(
    Stream<T> stream, {
    required void Function(T data) onData,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) => _source.onEach<T>(stream, onData: onData, onError: onError);

  @override
  Future<void> forEach<T>(
    Stream<T> stream, {
    required S Function(T data) onData,
    S Function(Object error, StackTrace stackTrace)? onError,
  }) => _source.onEach<T>(
    stream,
    onData: (data) => call(onData(data)),
    onError: onError == null
        ? null
        : (error, stackTrace) => call(onError(error, stackTrace)),
  );
}

/// Wrapper event delegating execution to an inner event of type [E].
abstract interface class DelegatableEvent<E> {
  /// Inner event delegated to the matching command.
  E get event;
}

/// Event carrying a [Completer] settled when handling completes.
abstract interface class CompletableEvent {
  /// Completer completed once the event settles.
  Completer<void> get completer;
}
