import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';

/// Zone-based Dart async resource tracker feeding [AsyncLifecycleSnapshot] into
/// a host ViewModel's [TemporalMonitor].
///
/// Delegates timer and microtask creation directly to `parent`, keeping full
/// compatibility with `flutter_test`'s `FakeAsync` (`testWidgets` / `tester.pump`).
abstract final class TemporalAsyncZone {
  static final _resources = Expando<_AsyncResources>(
    'temporal async resources',
  );
  static const _hostsKey = #temporalAsyncHosts;
  static const _publishingKey = #temporalAsyncPublishing;

  /// Runs [body] inside a tracked [Zone] in debug/test builds when
  /// [TemporalRegistry.enabled] is `true`. Otherwise, executes [body] directly
  /// without creating a [Zone].
  static R run<R, S, N, E, ExtE, ExtN>(Object host, R Function() body) {
    if (!TemporalRegistry.enabled) {
      return body();
    }

    final existingHosts = Zone.current[_hostsKey] as Set<Object>?;
    if (existingHosts != null && existingHosts.contains(host)) return body();
    final nextHosts = Set<Object>.identity();
    if (existingHosts != null) nextHosts.addAll(existingHosts);
    nextHosts.add(host);
    final resources = _resources[host] ??= _AsyncResources();

    void publish(String label) {
      runZoned(
        () => TemporalRegistry.record<S, N, E, ExtE, ExtN>(
          host,
          (m) => m.onAsyncLifecycle(
            AsyncLifecycleSnapshot(
              activeTimers: resources.activeTimers,
              pendingMicrotasks: resources.pendingMicrotasks,
            ),
            label: label,
          ),
        ),
        zoneValues: const <Object?, Object?>{_publishingKey: true},
      );
    }

    return runZoned<R>(
      body,
      zoneValues: <Object?, Object?>{_hostsKey: nextHosts},
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          if (zone[_publishingKey] == true ||
              zone[TemporalMonitor.internalTimerZoneKey] == true) {
            return parent.createTimer(zone, duration, callback);
          }
          var settled = false;
          late _TrackedTimer tracked;
          final inner = parent.createTimer(zone, duration, () {
            if (!settled) {
              settled = true;
              tracked.clearOnCancel();
              resources.activeTimers--;
              publish('timer.fire');
              callback();
              return;
            }
            callback();
          });
          resources.activeTimers++;
          tracked = _TrackedTimer(
            inner,
            onCancel: () {
              if (!settled) {
                settled = true;
                resources.activeTimers--;
                publish('timer.cancel');
              }
            },
          );
          try {
            publish('timer.create(${duration.inMilliseconds}ms)');
          } catch (_) {
            settled = true;
            tracked.clearOnCancel();
            resources.activeTimers--;
            inner.cancel();
            rethrow;
          }
          return tracked;
        },
        createPeriodicTimer: (self, parent, zone, period, callback) {
          if (zone[_publishingKey] == true ||
              zone[TemporalMonitor.internalTimerZoneKey] == true) {
            return parent.createPeriodicTimer(zone, period, callback);
          }
          var canceled = false;
          late _TrackedTimer tracked;
          final inner = parent.createPeriodicTimer(
            zone,
            period,
            (_) => callback(tracked),
          );
          tracked = _TrackedTimer(
            inner,
            onCancel: () {
              if (!canceled) {
                canceled = true;
                resources.activeTimers--;
                publish('periodicTimer.cancel');
              }
            },
          );
          resources.activeTimers++;
          try {
            publish('periodicTimer.create(${period.inMilliseconds}ms)');
          } catch (_) {
            canceled = true;
            tracked.clearOnCancel();
            resources.activeTimers--;
            inner.cancel();
            rethrow;
          }
          return tracked;
        },
        scheduleMicrotask: (self, parent, zone, callback) {
          if (zone[_publishingKey] == true ||
              zone[TemporalMonitor.internalTimerZoneKey] == true) {
            parent.scheduleMicrotask(zone, callback);
            return;
          }
          resources.pendingMicrotasks++;
          try {
            publish('microtask.schedule');
          } catch (_) {
            resources.pendingMicrotasks--;
            rethrow;
          }
          try {
            parent.scheduleMicrotask(zone, () {
              resources.pendingMicrotasks--;
              publish('microtask.run');
              callback();
            });
          } catch (_) {
            resources.pendingMicrotasks--;
            rethrow;
          }
        },
      ),
    );
  }
}

final class _TrackedTimer implements Timer {
  final Timer _inner;
  void Function()? _onCancel;

  _TrackedTimer(this._inner, {required void Function() onCancel})
    : _onCancel = onCancel;

  void clearOnCancel() {
    _onCancel = null;
  }

  @override
  void cancel() {
    final onCancel = _onCancel;
    _onCancel = null;
    try {
      _inner.cancel();
    } finally {
      onCancel?.call();
    }
  }

  @override
  bool get isActive => _inner.isActive;

  @override
  int get tick => _inner.tick;
}

final class _AsyncResources {
  int activeTimers = 0;
  int pendingMicrotasks = 0;
}
