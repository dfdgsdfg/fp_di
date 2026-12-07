import 'dart:async';

import '../state_machine_base.dart';

/// Capability interface for emitting outbound external notifications.
abstract interface class ExternalNotificationEmitter<EN> {
  /// Emits an external [notification] to subscribed listeners.
  void emitExternalNotification(EN notification);
}

/// Mixin adding inbound external events and outbound notification channels.
mixin ExternalChannelMixin<EE, EN, S, E> on StateMachineBase<S, E>
    implements ExternalNotificationEmitter<EN> {
  StreamController<EN>? _externalController;

  /// Broadcast stream of outbound external notifications.
  Stream<EN> get externalNotifications {
    var controller = _externalController;
    if (controller == null) {
      controller = StreamController<EN>.broadcast();
      _externalController = controller;
      registerDisposer(() {
        unawaited(controller!.close());
      });
    }
    return controller.stream;
  }

  /// Override to map inbound mediator events to domain events.
  void onExternalEvent(EE event);

  @override
  void emitExternalNotification(EN notification) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    // Create the channel even when the first notification has no listeners.
    externalNotifications;
    _externalController!.add(notification);
  }

  @override
  T? capability<T extends Object>() {
    if (T == ExternalNotificationEmitter<EN>) return this as T;
    return super.capability<T>();
  }
}
