## 0.1.0

- Extracted the zero-dependency pure-Dart temporal contract and runtime monitoring core from `temporal_prop`:
  - `package:temporal_prop_core/contract.dart` (`formula.dart` + `trace.dart`): immutable `TemporalSpec`, `TemporalExpr`, `TemporalProperty`, `TemporalSnapshot`, `TraceRingBuffer`, and `TemporalViolation` with zero dependency on the runtime engine.
  - `package:temporal_prop_core/temporal_prop_core.dart` (+ `runtime.dart`): `TemporalMonitor`, `TemporalSpecRuntime.createMonitor`, `TemporalRegistry`, `TemporalHostMixin`, `TemporalTestZone`, and `PastEvaluator`.
