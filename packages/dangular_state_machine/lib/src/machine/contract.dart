import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';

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

/// Capability facet for hosts that declare a self-owned [TemporalSpec].
abstract interface class TemporalSpecifiable<S, N, E, ExtE, ExtN> {
  /// Whether this host currently owns an attached [TemporalMonitor].
  bool get hasOwnTemporalMonitor;

  /// Attaches a [TemporalMonitor] from [buildTemporalSpec] in debug builds.
  void attachTemporalMonitor();

  /// Returns the [TemporalSpec] governing this host, or `null`.
  TemporalSpec<S, N, E, ExtE, ExtN>? buildTemporalSpec();
}

/// Lifecycle-aware event-driven state machine composing ISP facets.
abstract interface class StateMachine<S, E>
    implements
        StateReadable<S>,
        EventSink<E>,
        LifecycleManageable,
        ObserverManageable {}

/// Observer receiving lifecycle, event, state, and error callbacks.
abstract interface class StateMachineObserver {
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
abstract interface class CommandObserver implements StateMachineObserver {
  /// Called when [command] starts handling [event] on [sm], before context
  /// binding.
  void onCommandStart(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  );

  /// Called after [command] finishes `after` cleanly without error or
  /// cancellation.
  void onCommandComplete(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
  );

  /// Called for each uncaught [error] thrown during [command] execution or
  /// cleanup.
  void onCommandError(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
  );

  /// Called synchronously at most once when an active [command] run cancels
  /// with [reason].
  void onCommandCancel(
    StateMachine<dynamic, dynamic> sm,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  );
}
