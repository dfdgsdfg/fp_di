## 0.1.2

- Added `TemporalZoneSession.unregisterMonitor` and lightweight archived coverage summaries so disposed `TemporalMonitor` instances (along with hosts, state payloads, trace snapshots, and closures) are released immediately while preserving `aggregateCoverage()`, `coverageByMonitor()`, and equal-name vacuity tracking.
- Cleared `TemporalZoneSession._owningZone` in `disposeAllMonitors()`, guarded `TemporalZoneSession.registerMonitor` against late registration after `disposeAllMonitors()`, and prevented `TemporalMonitor` from scheduling new `within: Duration` liveness timers after `disposeMonitor()`.
- Annotated hot fast paths (`TraceRingBuffer.add`, `_recordStep`, `PastEvaluator` leaf evaluators, `PastStateKey` bit operations) with `@pragma('vm:prefer-inline')` and split cold violation/timer/archive paths with `@pragma('vm:never-inline')` to reduce per-step overhead.

## 0.1.1

- Added `bool hasInitialState = false` across `TemporalSink.onCreate`, `TemporalMonitor.onCreate`, `TemporalRegistry.attachSpec`, and `TemporalHostMixin.initTemporalMonitor` to record explicit initial `null` states for nullable state types, guarding non-nullable `S` with `ArgumentError`.
- Added `TemporalSnapshot.hasPrevState` (and optional constructor parameter), updated `TemporalSnapshot.isStateTransition` to check `hasPrevState && hasState`, and refined `TemporalSnapshot.mapChannels` for nullable state projections and parent-stutter suppression.

## 0.1.0

- Extracted the zero-dependency pure-Dart temporal contract and runtime monitoring core from `temporal_prop`:
  - `package:temporal_prop_core/contract.dart` (`formula.dart` + `trace.dart`): immutable `TemporalSpec`, `TemporalExpr`, `TemporalProperty`, `TemporalSnapshot`, `TraceRingBuffer`, and `TemporalViolation` with zero dependency on the runtime engine.
  - `package:temporal_prop_core/temporal_prop_core.dart` (+ `runtime.dart`): `TemporalMonitor`, `TemporalSpecRuntime.createMonitor`, `TemporalRegistry`, `TemporalHostMixin`, `TemporalTestZone`, and `PastEvaluator`.
