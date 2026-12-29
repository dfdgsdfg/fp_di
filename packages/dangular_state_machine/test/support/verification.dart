/// Pure-Dart temporal verification engine for `dangular_state_machine`.
///
/// Kept isolated from runtime barrels so production apps incur zero
/// `ModelChecker` or `TemporalGenerator` overhead.
library;

export 'package:temporal_prop/temporal_prop.dart'
    show
        AsyncFuzzController,
        AsyncInterleavingMode,
        CounterexampleReplayResult,
        FairnessConstraint,
        ModelAction,
        ModelCheckResult,
        ModelChecker,
        ModelPathContext,
        ModelStepContext,
        ModelTraceStep,
        PbtAction,
        PbtActionStats,
        PbtContext,
        RefinementCheckResult,
        RefinementFailureKind,
        ReplayOutcome,
        SnapshotProjector,
        TemporalGenerator,
        TemporalGeneratorRunResult,
        TemporalModel,
        TemporalRefinement,
        TemporalSnapshot,
        TemporalSpec,
        TemporalStepKind,
        TemporalTestZone,
        TemporalTransitionStatus,
        TemporalViolation;

export 'package:dangular_state_machine/temporal.dart';
export 'package:dangular_state_machine/testing.dart';
export 'verification/atomic_pbt_actions.dart';
export 'verification/direct_finite_model.dart';
export 'verification/event_probe.dart';
export 'verification/state_machine_pbt_config.dart';
export 'verification/state_machine_verifier.dart';
export 'verification/temporal_model_binding.dart';
