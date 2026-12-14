/// Test and debug-time temporal verification observers for `fp_di`.
///
/// Import this entrypoint inside unit tests, property tests, and optional
/// debug composition roots. Keep production libraries on `package:fp_di/`
/// entrypoints (`fp_di.dart`, `contract.dart`, or `temporal.dart`).
library;

export 'package:temporal_prop_core/runtime.dart'
    show TemporalMonitor, TemporalTestZone, TemporalZoneSession;

export 'src/testing/temporal_scope.dart';
export 'temporal.dart';
