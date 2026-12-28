import '../machine/contract.dart';

/// Capability interface exposing mutable shadow state of type [U].
abstract interface class ShadowStateAccess<U> {
  /// Current shadow state value.
  U get shadowState;

  /// Updates the shadow state to [value].
  set shadowState(U value);
}

/// Capability interface for accepting inbound external mediator events.
abstract interface class ExternalEventSink<EE> {
  /// Handles an inbound external [event].
  void onExternalEvent(EE event);
}

/// Capability interface for observing outbound external notifications.
abstract interface class ExternalNotificationSource<EN> {
  /// Broadcast stream of outbound external notifications.
  Stream<EN> get externalNotifications;
}

/// Capability interface for emitting outbound external notifications.
abstract interface class ExternalNotificationEmitter<EN> {
  /// Emits an external [notification] to subscribed listeners.
  void emitExternalNotification(EN notification);
}

/// Capability interface for controlling periodic event dispatch.
abstract interface class PeriodicEventControllable {
  /// Default interval used when [startPeriodicEvent] omits a duration.
  Duration get periodicInterval;

  /// Starts periodic event dispatch every [interval] or [periodicInterval].
  void startPeriodicEvent([Duration? interval]);

  /// Cancels any active periodic event timer.
  void stopPeriodicEvent();
}

/// Pure-Dart observer receiving inbound and outbound external channel activity.
///
/// Use `with StateMachineObserver, ExternalChannelObserver` to inherit no-op
/// defaults, or `implements ExternalChannelObserver` to define every callback
/// explicitly.
abstract mixin class ExternalChannelObserver implements StateMachineObserver {
  /// Called when [sm] receives an inbound [externalEvent].
  void onExternalEvent(
    StateMachine<dynamic, dynamic> sm,
    Object externalEvent,
  ) {}

  /// Called after [sm] emits an outbound [externalNotification].
  void onExternalNotification(
    StateMachine<dynamic, dynamic> sm,
    Object externalNotification,
  ) {}
}
