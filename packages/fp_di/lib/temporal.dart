/// Pure-Dart temporal contracts for `fp_di`.
///
/// Import this library to declare immutable [DiTemporalSpec] invariants and
/// liveness contracts over [ScopeTemporalEvent] and `ScopeState` values with
/// zero runtime monitors, timers, or Flutter dependencies.
///
/// For live observation in tests or `assert`-guarded debug hosts, import
/// `package:fp_di/testing.dart`.
library;

export 'package:temporal_prop_core/contract.dart'
    show
        SnapshotProperty,
        TemporalExpr,
        TemporalFormulaScope,
        TemporalProperty,
        TemporalSnapshot,
        TemporalSpec,
        TemporalStepKind,
        TemporalTransitionStatus,
        TemporalViolation;

export 'src/temporal/di_temporal_spec.dart';
export 'src/temporal/scope_temporal_event.dart';
