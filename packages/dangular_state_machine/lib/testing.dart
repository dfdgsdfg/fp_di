/// Test-only temporal observation utilities for `dangular_state_machine`.
///
/// Import this entrypoint inside tests or debug-only test harnesses; never
/// import it in production libraries.
library;

export 'package:fp_signal/testing.dart';
export 'package:temporal_prop_core/runtime.dart'
    show TemporalMonitor, TemporalRegistry, TemporalTestZone;

export 'src/testing/coordination_temporal_observer.dart';
export 'src/testing/state_machine_temporal_observer.dart';
export 'temporal.dart';
