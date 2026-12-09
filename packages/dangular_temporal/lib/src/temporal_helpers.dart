import 'package:temporal_prop/temporal_prop.dart';

/// Records an external event on [host]'s temporal monitor in debug builds.
@pragma('vm:prefer-inline')
void recordTemporalExternalEvent<S, N, E, ExtE, ExtN>(
  Object host,
  ExtE event, {
  String? label,
}) {
  assert(() {
    TemporalRegistry.record<S, N, E, ExtE, ExtN>(
      host,
      (m) => m.onExternalEvent(event, label: label),
    );
    return true;
  }());
}

/// Records an external notification on [host]'s monitor in debug builds.
@pragma('vm:prefer-inline')
void recordTemporalExternalNotification<S, N, E, ExtE, ExtN>(
  Object host,
  ExtN notification, {
  String? label,
}) {
  assert(() {
    TemporalRegistry.record<S, N, E, ExtE, ExtN>(
      host,
      (m) => m.onExternalNotification(notification, label: label),
    );
    return true;
  }());
}

/// Returns the [TemporalMonitor] attached to [host] in debug builds, if any.
@pragma('vm:prefer-inline')
TemporalMonitor<S, N, E, ExtE, ExtN>? temporalMonitorOf<S, N, E, ExtE, ExtN>(
  Object host,
) {
  TemporalMonitor<S, N, E, ExtE, ExtN>? result;
  assert(() {
    result = TemporalRegistry.monitorOf<S, N, E, ExtE, ExtN>(host);
    return true;
  }());
  return result;
}
