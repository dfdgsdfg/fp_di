import 'dart:async';

import '../cancel/contract.dart';
import '../command/contract.dart';
import '../state/contract.dart';

/// Sink accepting events for processing.
abstract interface class EventSink<E> {
  /// Dispatches [event] without returning a settlement future.
  void add(E event);

  /// Dispatches [event] and returns a future that completes on settlement.
  Future<void> addCompletable(E event);
}

/// Read-only facet exposing an observable [StateSource].
abstract interface class StateReadable<S> {
  /// Observable state source for this machine.
  StateSource<S> get state;
}

/// Lifecycle management facet for initializable and disposable components.
abstract interface class LifecycleManageable {
  /// Whether [init] has been invoked and completed registration.
  bool get isInitialized;

  /// Whether disposal is currently in progress.
  bool get isDisposing;

  /// Whether disposal has finished.
  bool get isDisposed;

  /// Initializes the component and prepares handlers.
  FutureOr<void> init();

  /// Disposes the component and releases resources.
  FutureOr<void> dispose();
}

/// Observer registration facet for lifecycle-aware state machines.
abstract interface class ObserverManageable {
  /// Registers an [observer] to receive lifecycle callbacks.
  void registerObserver(StateMachineObserver observer);

  /// Unregisters a previously registered [observer].
  void unregisterObserver(StateMachineObserver observer);
}

/// Lifecycle-aware event-driven state machine composing ISP facets.
abstract interface class StateMachine<S, E>
    implements
        StateReadable<S>,
        EventSink<E>,
        LifecycleManageable,
        ObserverManageable {}

/// Classification of why a dispatched event settled without starting command
/// or plan execution.
enum UnstartedEventReason {
  /// Rejected because the machine or supervisor was disposing, disposed,
  /// cancelled, or had no active child.
  inactive,

  /// Dropped or aborted by a custom `scheduleEvent` override before running.
  scheduleDropped,

  /// Failed resolution because no registered command or plan matched the event.
  unhandled,

  /// Discarded while waiting in a debounce window because a newer event
  /// superseded it.
  debounced,

  /// Rejected by `CommandPolicy.droppable`, `dropWhileLanes`,
  /// `dropWhileGroups`, `LaneQueueBehavior.dropIfBusy`, or
  /// `LaneQueueBehavior.replaceQueued`.
  policyDropped,

  /// Cancelled before command or plan execution began (for example while
  /// debouncing, waiting on barriers, queued in a `CommandLane`, or during
  /// disposal).
  cancelled,
}

/// Observer receiving lifecycle, event, state, and error callbacks.
///
/// Use `extends StateMachineObserver` or `with StateMachineObserver` to inherit
/// no-op defaults, or `implements StateMachineObserver` to define every
/// callback explicitly.
abstract mixin class StateMachineObserver {
  /// Called when [sm] is created or when this observer is registered.
  void onCreate(StateMachine<dynamic, dynamic> sm) {}

  /// Called before [sm] runs a command for [event].
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}

  /// Called after [sm] transitions from [previous] to [next].
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {}

  /// Called when an [error] and [stackTrace] occur in [sm].
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {}

  /// Called when [sm] completes disposal.
  void onDispose(StateMachine<dynamic, dynamic> sm) {}
}

/// Read-only observer receiving command execution lifecycle callbacks.
///
/// Use `with StateMachineObserver, CommandObserver` (or
/// `extends StateMachineObserver with CommandObserver`) to inherit no-op
/// defaults without shadowing [StateMachineObserver] overrides, or
/// `implements CommandObserver` to implement every callback explicitly.
abstract mixin class CommandObserver implements StateMachineObserver {
  /// Called when [command] starts handling [event] on [sm], before context
  /// binding.
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {}

  /// Called after [command] finishes `after` cleanly without error or
  /// cancellation.
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {}

  /// Called for each uncaught [error] thrown during [command] execution or
  /// cleanup.
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  ) {}

  /// Called synchronously at most once when an active [command] run cancels
  /// with [reason].
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) {}
}
