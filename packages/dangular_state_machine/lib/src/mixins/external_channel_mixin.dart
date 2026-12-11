import 'dart:async';

import '../machine/command_state_machine.dart';
import 'contract.dart';

/// Mixin adding inbound external events and outbound notification channels.
mixin ExternalChannelMixin<EE, EN, S, E> on CommandStateMachine<S, E>
    implements
        ExternalEventSink<EE>,
        ExternalNotificationSource<EN>,
        ExternalNotificationEmitter<EN> {
  StreamController<EN>? _externalController;
  void Function(EN notification)? _directExternalNotificationHook;
  late final _ExternalEmitterAdapter<EN> _emitterAdapter =
      _ExternalEmitterAdapter<EN>(this);

  @override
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

  @override
  void onExternalEvent(EE event) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    assert(() {
      recordAnyTemporalAction(this, (m) => m.onExternalEvent(event));
      return true;
    }());
    handleExternalEvent(event);
  }

  /// Subclasses implement inbound external event handling without manually
  /// recording temporal telemetry.
  void handleExternalEvent(EE event);

  @override
  void emitExternalNotification(EN notification) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    // Create the channel even when the first notification has no listeners.
    externalNotifications;
    _externalController!.add(notification);
    _directExternalNotificationHook?.call(notification);
    assert(() {
      recordAnyTemporalAction(
        this,
        (m) => m.onExternalNotification(notification),
      );
      return true;
    }());
  }

  @override
  T? capability<T extends Object>() {
    if (isDisposing || isDisposed) return null;
    final registered = super.capability<T>();
    if (registered != null) return registered;
    if (T != Object && _emitterAdapter is T) {
      return _emitterAdapter as T;
    }
    return null;
  }
}

final class _ExternalEmitterAdapter<EN>
    implements ExternalNotificationEmitter<EN> {
  _ExternalEmitterAdapter(this._host);
  final ExternalNotificationEmitter<EN> _host;

  @override
  void emitExternalNotification(EN notification) =>
      _host.emitExternalNotification(notification);
}

/// Package-internal tap observing synchronous external notifications emitted by
/// [host] during finite model discovery.
void Function() attachExternalNotificationTap<EN>(
  ExternalChannelMixin<dynamic, EN, dynamic, dynamic> host,
  void Function(EN notification) onNotification,
) {
  final previous = host._directExternalNotificationHook;
  host._directExternalNotificationHook = (notification) {
    previous?.call(notification);
    onNotification(notification);
  };
  return () {
    host._directExternalNotificationHook = previous;
  };
}
