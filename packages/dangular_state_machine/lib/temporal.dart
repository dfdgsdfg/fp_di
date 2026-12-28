/// Pure contract-only temporal specification surface for
/// `dangular_state_machine`.
///
/// Exports [StateMachineTemporalSpec], [StateMachineTemporalSnapshot],
/// [StateMachineTemporalSpecifiable], [StateMachineTemporalSpecs], and
/// [StateMachineSignalSpecLift] alongside explicit contract-only types from
/// `package:temporal_prop_core/contract.dart` and `package:fp_signal/temporal.dart`
/// with zero runtime monitors.
library;

export 'package:fp_signal/temporal.dart';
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

export 'src/temporal/coordination_spec.dart';
export 'src/temporal/state_machine_temporal.dart';
