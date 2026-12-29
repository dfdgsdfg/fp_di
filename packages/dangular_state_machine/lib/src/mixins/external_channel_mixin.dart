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
  List<_ExternalNotificationTap>? _externalNotificationTaps;
  bool _externalDisposerRegistered = false;
  late final _ExternalEmitterAdapter<EN> _emitterAdapter =
      _ExternalEmitterAdapter<EN>(this);
  late final _ExternalEmitterAdapter<EN> _cleanupEmitterAdapter =
      _ExternalEmitterAdapter<EN>(this, forCleanup: true);

  void _ensureExternalDisposer() {
    if (_externalDisposerRegistered) return;
    _externalDisposerRegistered = true;
    registerDisposer(() {
      _externalNotificationTaps = null;
      final controller = _externalController;
      _externalController = null;
      if (controller != null && !controller.isClosed) {
        unawaited(controller.close());
      }
    });
  }

  @override
  Stream<EN> get externalNotifications {
    var controller = _externalController;
    if (controller == null) {
      if (isDisposing || isDisposed) {
        return const Stream.empty();
      }
      _ensureExternalDisposer();
      controller = StreamController<EN>.broadcast();
      _externalController = controller;
    }
    return controller.stream;
  }

  @override
  void onExternalEvent(EE event) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    if (event != null) {
      _notifyExternalEvent(event as Object);
    }
    try {
      handleExternalEvent(event);
    } catch (error, stack) {
      reportError(error, stack);
    }
  }

  void _notifyExternalEvent(Object event) {
    notifyRegisteredObservers(this, (observer) {
      if (observer is ExternalChannelObserver) {
        observer.onExternalEvent(this, event);
      }
    });
  }

  void _notifyExternalNotification(Object notification) {
    notifyRegisteredObservers(this, (observer) {
      if (observer is ExternalChannelObserver) {
        observer.onExternalNotification(this, notification);
      }
    });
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
    final taps = _externalNotificationTaps;
    if (taps != null && taps.isNotEmpty) {
      for (final tap in List<_ExternalNotificationTap>.of(taps)) {
        tap.onNotification(notification);
      }
    }
    if (notification != null) {
      _notifyExternalNotification(notification as Object);
    }
  }

  void _emitExternalNotificationForCleanup(EN notification) {
    if (isDisposed) return;
    // Do not call externalNotifications here because registerDisposer invokes
    // disposers immediately while disposing.
    final controller = _externalController;
    if (controller != null && !controller.isClosed) {
      controller.add(notification);
    }
    final taps = _externalNotificationTaps;
    if (taps != null && taps.isNotEmpty) {
      for (final tap in List<_ExternalNotificationTap>.of(taps)) {
        tap.onNotification(notification);
      }
    }
    if (notification != null) {
      _notifyExternalNotification(notification as Object);
    }
  }

  @override
  T? capability<T extends Object>() {
    if (isCapabilityLookupClosed(this)) return null;
    final registered = super.capability<T>();
    if (registered != null) return registered;
    final adapter = isDisposing ? _cleanupEmitterAdapter : _emitterAdapter;
    if (T != Object && adapter is T) {
      return adapter as T;
    }
    return null;
  }
}

final class _ExternalEmitterAdapter<EN>
    implements ExternalNotificationEmitter<EN> {
  _ExternalEmitterAdapter(this._host, {this.forCleanup = false});
  final ExternalChannelMixin<dynamic, EN, dynamic, dynamic> _host;
  final bool forCleanup;

  @override
  void emitExternalNotification(EN notification) {
    if (forCleanup) {
      _host._emitExternalNotificationForCleanup(notification);
    } else {
      _host.emitExternalNotification(notification);
    }
  }
}

final class _ExternalNotificationTap {
  _ExternalNotificationTap(this.onNotification);

  final void Function(Object? notification) onNotification;
}

void _noopExternalTap() {}

/// Package-internal tap observing synchronous external notifications emitted by
/// [host] during finite model discovery.
void Function() attachExternalNotificationTap<EN>(
  ExternalChannelMixin<dynamic, dynamic, dynamic, dynamic> host,
  void Function(EN notification) onNotification,
) {
  if (host.isDisposing || host.isDisposed) {
    return _noopExternalTap;
  }
  host._ensureExternalDisposer();
  final tap = _ExternalNotificationTap((Object? notification) {
    if (notification is EN) {
      onNotification(notification);
    }
  });
  (host._externalNotificationTaps ??= <_ExternalNotificationTap>[]).add(tap);
  return () {
    final taps = host._externalNotificationTaps;
    if (taps != null && taps.remove(tap) && taps.isEmpty) {
      host._externalNotificationTaps = null;
    }
  };
}
