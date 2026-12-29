/// Test-only temporal observation utilities for `fp_signal`.
///
/// Import this entrypoint inside tests only; never import it in production
/// libraries.
library;

export 'package:temporal_prop_core/runtime.dart'
    show TemporalMonitor, TemporalSpecRuntime, TemporalTestZone;

export 'src/testing/signal_temporal_observer.dart';
export 'temporal.dart';
