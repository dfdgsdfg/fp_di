## 0.1.1

- Added `bool hasInitialState = false` across `TemporalSink.onCreate`, `TemporalMonitor.onCreate`, `TemporalRegistry.attachSpec`, and `TemporalHostMixin.initTemporalMonitor` to record explicit initial `null` states for nullable state types, guarding non-nullable `S` with `ArgumentError`.
- Added `TemporalSnapshot.hasPrevState` (and optional constructor parameter), updated `TemporalSnapshot.isStateTransition` to check `hasPrevState && hasState`, and refined `TemporalSnapshot.mapChannels` for nullable state projections and parent-stutter suppression.

## 0.1.0

- Extracted the zero-dependency pure-Dart temporal contract and runtime monitoring core from `temporal_prop`:
  - `package:temporal_prop_core/contract.dart` (`formula.dart` + `trace.dart`): immutable `TemporalSpec`, `TemporalExpr`, `TemporalProperty`, `TemporalSnapshot`, `TraceRingBuffer`, and `TemporalViolation` with zero dependency on the runtime engine.
  - `package:temporal_prop_core/temporal_prop_core.dart` (+ `runtime.dart`): `TemporalMonitor`, `TemporalSpecRuntime.createMonitor`, `TemporalRegistry`, `TemporalHostMixin`, `TemporalTestZone`, and `PastEvaluator`.
