import 'dart:async';

import 'package:temporal_prop_core/contract.dart' show TemporalViolation;
import 'package:temporal_prop_core/runtime.dart';

import '../machine/command_state_machine.dart';
import '../state/contract.dart';
import '../temporal/coordination_spec.dart';

/// Violation handler invoked when [CoordinationTemporalObserver] catches a
/// [TemporalViolation] outside a capturing [TemporalTestZone].
typedef CoordinationTemporalViolationHandler =
    void Function(TemporalViolation violation, StackTrace stackTrace);

final class _CoordinationTapRunner {
  _CoordinationTapRunner(this.monitor, this.onViolation);

  final TemporalMonitor<
    CoordinationTraceState,
    Never,
    CoordinationTraceEvent,
    Never,
    Never
  >
  monitor;
  final CoordinationTemporalViolationHandler? onViolation;
  CoordinationTraceState state = CoordinationTraceState.empty;
  bool disposed = false;

  void record(CoordinationTraceEvent event) {
    if (disposed) return;
    state = state.apply(event);
    try {
      monitor.onEvent(event);
      monitor.onStateChange(state);
    } on TemporalViolation catch (violation, stackTrace) {
      final handler = onViolation;
      if (handler != null) {
        handler(violation, stackTrace);
      } else {
        Zone.current.handleUncaughtError(violation, stackTrace);
      }
    }
  }
}

// Built outside attach() so Dart does not share a closure Context holding the
// StateMachine reference after observer.dispose() clears _machine.
CoordinationTap _buildCoordinationTap(
  _CoordinationTapRunner runner,
) => CoordinationTap(
  onRunWaiting: (runId, ancestorRunIds, lane, waitOnRunIds, waitOnGroups) =>
      runner.record(
        CoordinationRunWaiting(
          runId: runId,
          ancestorRunIds: ancestorRunIds,
          lane: lane,
          waitOnRunIds: waitOnRunIds,
          waitOnGroups: waitOnGroups,
        ),
      ),
  onLaneAcquired: (runId, lane, ancestorRunIds) => runner.record(
    CoordinationLaneAcquired(
      runId: runId,
      lane: lane,
      ancestorRunIds: ancestorRunIds,
    ),
  ),
  onRunStarted:
      (runId, event, lane, ancestorRunIds, replacedRunIds, inEnsureCleanup) =>
          runner.record(
            CoordinationRunStarted(
              runId: runId,
              event: event,
              lane: lane,
              ancestorRunIds: ancestorRunIds,
              replacedRunIds: replacedRunIds,
              inEnsureCleanup: inEnsureCleanup,
            ),
          ),
  onRunAfterCompleted: (runId, lane) =>
      runner.record(CoordinationRunAfterCompleted(runId: runId, lane: lane)),
  onEnsureStarted: (runId, lane) =>
      runner.record(CoordinationEnsureStarted(runId: runId, lane: lane)),
  onEnsureCompleted: (runId, lane) =>
      runner.record(CoordinationEnsureCompleted(runId: runId, lane: lane)),
  onLaneReleased: (runId, lane) =>
      runner.record(CoordinationLaneReleased(runId: runId, lane: lane)),
  onLaneQueueReplaced: (runId, replacedRunId, lane, replacedInEnsureCleanup) =>
      runner.record(
        CoordinationLaneQueueReplaced(
          runId: runId,
          replacedRunId: replacedRunId,
          lane: lane,
          replacedInEnsureCleanup: replacedInEnsureCleanup,
        ),
      ),
  onPlanStepStarted: (runId, stepKind, stepIndex) => runner.record(
    CoordinationPlanStepStarted(
      runId: runId,
      stepKind: stepKind,
      stepIndex: stepIndex,
    ),
  ),
  onRecoverStarted: (runId) =>
      runner.record(CoordinationRecoverStarted(runId: runId)),
  onPlanAborted: (runId, outcome) =>
      runner.record(CoordinationPlanAborted(runId: runId, outcome: outcome)),
  onEventDispatched: (dispatchId, event) => runner.record(
    CoordinationEventDispatched(runId: dispatchId, event: event),
  ),
  onEventStarted: (dispatchId) =>
      runner.record(CoordinationEventStarted(runId: dispatchId)),
  onEventUnstartedSettled: (dispatchId, reason) => runner.record(
    CoordinationEventUnstartedSettled(runId: dispatchId, reason: reason),
  ),
  onMachineDisposed: () => runner.record(const CoordinationMachineDisposed()),
);

/// Test-only runtime observer attaching [buildCoordinationTemporalSpec]
/// externally to a [CommandStateMachine] via `attachCoordinationTap`.
final class CoordinationTemporalObserver {
  CoordinationTemporalObserver._(
    this._runner,
    this._detachTap,
    this._registerInRegistry,
    this._registryHost, {
    bool disposed = false,
  }) : _disposed = disposed;

  final _CoordinationTapRunner _runner;
  VoidCallback? _detachTap;
  final bool _registerInRegistry;
  final Object? _registryHost;
  bool _disposed;

  /// Attaches a coordination temporal monitor to [machine].
  static CoordinationTemporalObserver attach(
    CommandStateMachine<dynamic, dynamic> machine, {
    String? name,
    bool registerInRegistry = false,
    bool includeLiveness = false,
    CoordinationTemporalViolationHandler? onTemporalViolation,
  }) {
    final spec = buildCoordinationTemporalSpec(
      machine,
      includeLiveness: includeLiveness,
    );
    final resolvedName = name ?? spec.debugLabel ?? '${machine.runtimeType}';
    if (machine.isDisposing || machine.isDisposed) {
      final monitor = spec.createMonitor(name: resolvedName)..disposeMonitor();
      final runner = _CoordinationTapRunner(monitor, onTemporalViolation)
        ..disposed = true;
      return CoordinationTemporalObserver._(
        runner,
        null,
        false,
        null,
        disposed: true,
      );
    }
    late final TemporalMonitor<
      CoordinationTraceState,
      Never,
      CoordinationTraceEvent,
      Never,
      Never
    >
    monitor;
    Object? registryHost;
    if (registerInRegistry && TemporalRegistry.enabled) {
      registryHost = Object();
      TemporalRegistry.attach<
        CoordinationTraceState,
        Never,
        CoordinationTraceEvent,
        Never,
        Never
      >(
        registryHost,
        build: () {
          monitor = spec.createMonitor(name: resolvedName);
          return monitor;
        },
      );
    } else {
      monitor = spec.createMonitor(name: resolvedName);
    }
    try {
      monitor.onCreate(
        initialState: CoordinationTraceState.empty,
        hasInitialState: true,
      );
    } on TemporalViolation catch (violation, stackTrace) {
      if (onTemporalViolation != null) {
        onTemporalViolation(violation, stackTrace);
      } else {
        Zone.current.handleUncaughtError(violation, stackTrace);
      }
    }
    final runner = _CoordinationTapRunner(monitor, onTemporalViolation);
    final detach = attachCoordinationTap(
      machine,
      _buildCoordinationTap(runner),
    );
    return CoordinationTemporalObserver._(
      runner,
      detach,
      registerInRegistry,
      registryHost,
    );
  }

  /// Underlying [TemporalMonitor] recording coordination trace snapshots.
  TemporalMonitor<
    CoordinationTraceState,
    Never,
    CoordinationTraceEvent,
    Never,
    Never
  >
  get monitor => _runner.monitor;

  /// Current folded [CoordinationTraceState].
  CoordinationTraceState get traceState => _runner.state;

  /// Whether [dispose] has been called on this observer.
  bool get isDisposed => _disposed;

  /// Detaches the coordination tap and disposes the monitor.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _runner.disposed = true;
    final detach = _detachTap;
    _detachTap = null;
    detach?.call();
    final registryHost = _registryHost;
    try {
      _runner.monitor.onDispose();
    } on TemporalViolation catch (violation, stackTrace) {
      final handler = _runner.onViolation;
      if (handler != null) {
        handler(violation, stackTrace);
      } else {
        Zone.current.handleUncaughtError(violation, stackTrace);
      }
    } finally {
      if (_registerInRegistry && registryHost != null) {
        TemporalRegistry.detach(registryHost);
      }
    }
  }
}
