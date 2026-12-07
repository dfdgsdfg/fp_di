/// Capability interface exposing mutable shadow state of type [U].
abstract interface class ShadowStateAccess<U> {
  /// Current shadow state value.
  U get shadowState;

  /// Updates the shadow state to [value].
  set shadowState(U value);
}

/// Capability interface for emitting outbound external notifications.
abstract interface class ExternalNotificationEmitter<EN> {
  /// Emits an external [notification] to subscribed listeners.
  void emitExternalNotification(EN notification);
}
