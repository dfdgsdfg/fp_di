/// Pure-Dart temporal verification engine and [SignalPbtActions] for
/// `fp_signal`.
///
/// Kept isolated from runtime barrels so production apps incur zero
/// `ModelChecker` or `TemporalGenerator` overhead.
library;

export 'package:temporal_prop/temporal_prop.dart'
    show
        AsyncFuzzController,
        AsyncInterleavingMode,
        CounterexampleReplayResult,
        DisposalLeakTracker,
        FairnessConstraint,
        Gen,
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
        TemporalCounterexampleRecord,
        TemporalGenerator,
        TemporalGeneratorRunResult,
        TemporalModel,
        TemporalRefinement,
        TemporalSnapshot,
        TemporalSpec,
        TemporalSpecRuntime,
        TemporalStepKind,
        TemporalTestZone,
        TemporalTransitionStatus,
        TemporalViolation,
        replayCounterexample,
        runTemporalGenerator;

export 'src/verification/atomic_pbt_actions.dart';
export 'temporal.dart';
export 'testing.dart';
