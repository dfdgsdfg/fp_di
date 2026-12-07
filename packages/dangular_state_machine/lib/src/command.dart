import 'dart:async';

import 'cancel_token.dart';
import 'event_policy.dart';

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

/// Unit of work handling events of [eventType] on a state machine.
abstract class Command<S, E> {
  /// Creates a [Command].
  const Command();

  /// Runtime [Type] of events handled by this command.
  Type get eventType;

  /// Concurrency and debounce policy applied to incoming events.
  EventPolicy get policy => const EventPolicy.inline();

  /// Reifies this command's event type when the host widens the event type.
  CommandContext<S, E> bindContext(CommandContext<S, dynamic> context) =>
      _TypedContext<S, E>(context);

  /// Runs the primary command logic for [context].
  FutureOr<void> execute(CommandContext<S, E> context);

  /// Hook invoked before [execute].
  FutureOr<void> before(CommandContext<S, E> context) {}

  /// Hook invoked after execution finishes, whether it succeeded or failed.
  FutureOr<void> after(CommandContext<S, E> context) {}

  /// Hook invoked after [execute] finishes without throwing.
  FutureOr<void> afterSuccess(CommandContext<S, E> context) {}

  /// Hook invoked after [execute] or [before] fails with [error].
  FutureOr<void> afterFailure(
    CommandContext<S, E> context,
    Object error,
    StackTrace stackTrace,
  ) {}
}

final class _TypedContext<S, E> implements CommandContext<S, E> {
  _TypedContext(this.source);
  final CommandContext<S, dynamic> source;
  @override
  E get event => source.event as E;
  @override
  S get currentState => source.currentState;
  @override
  S? get currentStateOrNull => source.currentStateOrNull;
  @override
  bool get hasState => source.hasState;
  @override
  CommandEmitter<S> get emit => source.emit;
  @override
  CancelToken get cancelToken => source.cancelToken;
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      source.reportError(error, stackTrace);
  @override
  T? capability<T extends Object>() => source.capability<T>();
}

/// Event carrying a [Completer] settled when handling completes.
abstract interface class CompletableEvent {
  /// Completer completed once the event settles.
  Completer<void> get completer;
}

/// Mixin providing a default [Completer] for [CompletableEvent] types.
mixin CompletableEventMixin implements CompletableEvent {
  @override
  final Completer<void> completer = Completer<void>();
}
