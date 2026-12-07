import 'dart:async';

/// Signature for zero-argument callbacks.
typedef VoidCallback = void Function();

/// Read-only observable state container.
abstract interface class StateSource<S> {
  /// Current state value, or `null` if no state has been emitted.
  S? get valueOrNull;

  /// Current state value; throws if no state has been emitted.
  S get value;

  /// Whether a state value has been emitted.
  bool get hasValue;

  /// Broadcast stream of emitted state updates.
  Stream<S> get stream;

  /// Registers a synchronous [listener] and returns its detach callback.
  VoidCallback listen(void Function(S state) listener);
}

/// Sink accepting events for processing.
abstract interface class EventSink<E> {
  /// Dispatches [event] without returning a settlement future.
  void add(E event);

  /// Dispatches [event] and returns a future that completes on settlement.
  Future<void> addCompletable(E event);
}

/// Lifecycle-aware event-driven state machine.
abstract interface class StateMachine<S, E> implements EventSink<E> {
  /// Observable state source for this machine.
  StateSource<S> get state;

  /// Whether [init] has been invoked and completed registration.
  bool get isInitialized;

  /// Whether disposal is currently in progress.
  bool get isDisposing;

  /// Whether disposal has finished.
  bool get isDisposed;

  /// Initializes the state machine and registers commands.
  FutureOr<void> init();

  /// Disposes the state machine and releases resources.
  FutureOr<void> dispose();

  /// Registers an [observer] to receive lifecycle callbacks.
  void registerObserver(StateMachineObserver observer);

  /// Unregisters a previously registered [observer].
  void unregisterObserver(StateMachineObserver observer);
}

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
    Object next,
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
