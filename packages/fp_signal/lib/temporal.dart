/// Pure contract-only temporal specification surface for `fp_signal`.
///
/// Exports 1-channel signal temporal contracts ([SignalTemporalSpec],
/// [SignalTemporalSpecs], [SignalTemporalSpecifiable],
/// [SignalTemporalSpecLift]) alongside explicit contract-only types from
/// `package:temporal_prop_core/contract.dart` with zero runtime monitors.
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

export 'src/temporal/signal_temporal.dart';
