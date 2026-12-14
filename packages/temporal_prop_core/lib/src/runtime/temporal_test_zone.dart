import 'dart:async';

import '../trace/trace_buffer.dart';

/// Coverage counters collected for a single temporal property.
final class TemporalPropertyCoverage {
  /// Name of the tracked property.
  final String propertyName;

  /// Category label of the tracked property (e.g. `Always`, `LeadsTo`).
  final String propertyKind;

  /// Total number of steps on which the property was evaluated.
  int evaluations = 0;

  /// Number of steps on which the property guard or trigger fired.
  int triggers = 0;

  /// Number of liveness obligations resolved for this property.
  int resolutions = 0;

  /// Number of violations recorded for this property.
  int violations = 0;

  /// Creates coverage counters for [propertyName] of kind [propertyKind].
  TemporalPropertyCoverage({
    required this.propertyName,
    required this.propertyKind,
  });

  /// Whether the property was triggered at least once.
  bool get wasTriggered => triggers > 0;

  /// Adds all counters from [other] into this instance.
  void mergeFrom(TemporalPropertyCoverage other) {
    evaluations += other.evaluations;
    triggers += other.triggers;
    resolutions += other.resolutions;
    violations += other.violations;
  }

  @override
  String toString() =>
      '$propertyName ($propertyKind): evals=$evaluations, '
      'triggers=$triggers, resolutions=$resolutions, violations=$violations';
}

/// Internal interface implemented by [TemporalMonitor] so [TemporalTestZone]
/// can inspect monitors without knowing their generic parameters.
abstract interface class ManagedTemporalMonitor {
  /// Display name of the monitor.
  String get name;

  /// Per-property coverage counters collected by this monitor.
  Map<String, TemporalPropertyCoverage> get coverage;

  /// Checks whether any liveness obligations remain open at quiescence.
  void checkQuiescence();

  /// Cancels internal timers and releases monitor resources.
  void disposeMonitor();
}

final class _ArchivedMonitorCoverage implements ManagedTemporalMonitor {
  @override
  final String name;
  final Map<String, TemporalPropertyCoverage> _coverage;

  _ArchivedMonitorCoverage({
    required this.name,
    required Map<String, TemporalPropertyCoverage> coverage,
  }) : _coverage = coverage;

  @override
  Map<String, TemporalPropertyCoverage> get coverage =>
      Map<String, TemporalPropertyCoverage>.unmodifiable(_coverage);

  void mergeFrom(Map<String, TemporalPropertyCoverage> other) {
    for (final entry in other.entries) {
      final existing = _coverage.putIfAbsent(
        entry.key,
        () => TemporalPropertyCoverage(
          propertyName: entry.value.propertyName,
          propertyKind: entry.value.propertyKind,
        ),
      );
      existing.mergeFrom(entry.value);
    }
  }

  @override
  void checkQuiescence() {}

  @override
  void disposeMonitor() {}
}

/// Active zone context used by tests and the PBT runner to capture violations,
/// check quiescence, and aggregate vacuity coverage across all monitors created
/// inside the zone.
final class TemporalZoneSession {
  /// Whether reported violations throw immediately instead of only collecting.
  final bool throwOnViolation;

  /// Violations recorded during this session.
  final List<TemporalViolation> violations = <TemporalViolation>[];

  /// Monitors registered within this session (live monitors and lightweight
  /// archived coverage summaries for disposed monitors).
  final List<ManagedTemporalMonitor> monitors = <ManagedTemporalMonitor>[];
  final Map<String, _ArchivedMonitorCoverage> _archivedMonitors =
      <String, _ArchivedMonitorCoverage>{};
  Zone? _owningZone;
  bool _disposed = false;

  /// Creates a zone session controlling violation handling.
  TemporalZoneSession({required this.throwOnViolation});

  /// Registers [monitor] with this session if active and not already present.
  ///
  /// When [disposeAllMonitors] has already run on this session, [monitor] is
  /// disposed immediately and not retained.
  void registerMonitor(ManagedTemporalMonitor monitor) {
    if (monitor is _ArchivedMonitorCoverage) return;
    if (_disposed) {
      monitor.disposeMonitor();
      return;
    }
    if (!monitors.contains(monitor)) {
      monitors.add(monitor);
    }
  }

  /// Detaches a disposed [monitor] from this session and archives its
  /// coverage counters without retaining the monitor, host, state payloads,
  /// trace snapshots, or closures.
  void unregisterMonitor(ManagedTemporalMonitor monitor) {
    if (monitor is _ArchivedMonitorCoverage) return;
    if (!monitors.remove(monitor)) return;
    _archiveMonitorCoverage(monitor);
  }

  @pragma('vm:never-inline')
  void _archiveMonitorCoverage(ManagedTemporalMonitor monitor) {
    final cov = monitor.coverage;
    final sortedEntries = cov.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final keyBuf = StringBuffer('${monitor.name.length}:${monitor.name}|');
    for (final entry in sortedEntries) {
      keyBuf.write(
        '${entry.key.length}:${entry.key}=${entry.value.wasTriggered ? 1 : 0};',
      );
    }
    final key = keyBuf.toString();

    final existing = _archivedMonitors[key];
    if (existing != null) {
      existing.mergeFrom(cov);
      return;
    }

    final cloned = <String, TemporalPropertyCoverage>{};
    for (final entry in cov.entries) {
      final copy = TemporalPropertyCoverage(
        propertyName: entry.value.propertyName,
        propertyKind: entry.value.propertyKind,
      )..mergeFrom(entry.value);
      cloned[entry.key] = copy;
    }
    final archived = _ArchivedMonitorCoverage(
      name: monitor.name,
      coverage: cloned,
    );
    _archivedMonitors[key] = archived;
    monitors.add(archived);
  }

  /// Records [violation] and rethrows it when [throwOnViolation] is `true`.
  @pragma('vm:never-inline')
  void reportViolation(TemporalViolation violation) {
    violations.add(violation);
    if (throwOnViolation) {
      throw violation;
    }
  }

  /// Runs [ManagedTemporalMonitor.checkQuiescence] on every active monitor.
  void checkAllQuiescence() {
    (_owningZone ?? Zone.current).run(() {
      for (final monitor in List<ManagedTemporalMonitor>.of(monitors)) {
        if (monitor is _ArchivedMonitorCoverage) continue;
        monitor.checkQuiescence();
      }
    });
  }

  /// Coverage indexed by monitor identity, including monitors with equal names.
  Map<ManagedTemporalMonitor, Map<String, TemporalPropertyCoverage>>
  coverageByMonitor() => Map.unmodifiable({
    for (final monitor in monitors) monitor: monitor.coverage,
  });

  /// Disposes every active monitor registered in this session and clears the
  /// owning zone reference.
  void disposeAllMonitors() {
    Object? firstError;
    StackTrace? firstStack;
    try {
      _disposed = true;
      final live = <ManagedTemporalMonitor>[
        for (final monitor in monitors)
          if (monitor is! _ArchivedMonitorCoverage) monitor,
      ];
      for (final monitor in live) {
        try {
          monitor.disposeMonitor();
        } catch (error, stackTrace) {
          if (firstError == null) {
            firstError = error;
            firstStack = stackTrace;
          }
        } finally {
          unregisterMonitor(monitor);
        }
      }
    } finally {
      _owningZone = null;
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  /// Aggregates coverage counters by property name across all monitors.
  Map<String, TemporalPropertyCoverage> aggregateCoverage() {
    final result = <String, TemporalPropertyCoverage>{};
    for (final monitor in monitors) {
      for (final entry in monitor.coverage.entries) {
        final existing = result.putIfAbsent(
          entry.key,
          () => TemporalPropertyCoverage(
            propertyName: entry.value.propertyName,
            propertyKind: entry.value.propertyKind,
          ),
        );
        existing.mergeFrom(entry.value);
      }
    }
    return result;
  }
}

/// Zone utilities for testing, negative controls, and PBT integration.
abstract final class TemporalTestZone {
  static const Symbol _zoneKey = #temporal_prop_zone_session;

  /// Returns the currently active [TemporalZoneSession], if any.
  static TemporalZoneSession? get current =>
      Zone.current[_zoneKey] as TemporalZoneSession?;

  /// Runs [body] inside a capture zone where [TemporalViolation]s are collected
  /// instead of immediately throwing. Useful for negative control tests.
  static Future<List<TemporalViolation>> capture(
    FutureOr<void> Function() body, {
    bool checkQuiescenceAtEnd = false,
  }) async {
    final session = TemporalZoneSession(throwOnViolation: false);
    await runZoned(() async {
      session._owningZone = Zone.current;
      try {
        await body();
        if (checkQuiescenceAtEnd) {
          session.checkAllQuiescence();
        }
      } finally {
        session.disposeAllMonitors();
      }
    }, zoneValues: {_zoneKey: session});
    return List<TemporalViolation>.unmodifiable(session.violations);
  }

  /// Runs [body] inside a managed session, returning both the body result and
  /// the [TemporalZoneSession] (monitors, violations, coverage).
  static Future<({T result, TemporalZoneSession session})> runManaged<T>(
    FutureOr<T> Function() body, {
    bool throwOnViolation = false,
  }) async {
    final session = TemporalZoneSession(throwOnViolation: throwOnViolation);
    final result = await runZoned(() async {
      session._owningZone = Zone.current;
      try {
        return await body();
      } catch (_) {
        session.disposeAllMonitors();
        rethrow;
      }
    }, zoneValues: {_zoneKey: session});
    return (result: result, session: session);
  }
}
