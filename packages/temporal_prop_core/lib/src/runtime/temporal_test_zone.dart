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

/// Active zone context used by tests and the PBT runner to capture violations,
/// check quiescence, and aggregate vacuity coverage across all monitors created
/// inside the zone.
final class TemporalZoneSession {
  /// Whether reported violations throw immediately instead of only collecting.
  final bool throwOnViolation;

  /// Violations recorded during this session.
  final List<TemporalViolation> violations = <TemporalViolation>[];

  /// Monitors registered within this session.
  final List<ManagedTemporalMonitor> monitors = <ManagedTemporalMonitor>[];
  Zone? _owningZone;

  /// Creates a zone session controlling violation handling.
  TemporalZoneSession({required this.throwOnViolation});

  /// Registers [monitor] with this session if not already present.
  void registerMonitor(ManagedTemporalMonitor monitor) {
    if (!monitors.contains(monitor)) {
      monitors.add(monitor);
    }
  }

  /// Records [violation] and rethrows it when [throwOnViolation] is `true`.
  void reportViolation(TemporalViolation violation) {
    violations.add(violation);
    if (throwOnViolation) {
      throw violation;
    }
  }

  /// Runs [ManagedTemporalMonitor.checkQuiescence] on every registered monitor.
  void checkAllQuiescence() {
    (_owningZone ?? Zone.current).run(() {
      for (final monitor in List<ManagedTemporalMonitor>.of(monitors)) {
        monitor.checkQuiescence();
      }
    });
  }

  /// Coverage indexed by monitor identity, including monitors with equal names.
  Map<ManagedTemporalMonitor, Map<String, TemporalPropertyCoverage>>
  coverageByMonitor() => Map.unmodifiable({
    for (final monitor in monitors) monitor: monitor.coverage,
  });

  /// Disposes every monitor registered in this session.
  void disposeAllMonitors() {
    for (final monitor in List<ManagedTemporalMonitor>.of(monitors)) {
      monitor.disposeMonitor();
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
