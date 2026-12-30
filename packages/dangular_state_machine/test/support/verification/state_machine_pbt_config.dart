import 'package:temporal_prop/temporal_prop.dart';

/// Configuration controlling command-aware Stateful PBT execution.
final class StateMachinePbtConfig {
  /// Creates a [StateMachinePbtConfig].
  const StateMachinePbtConfig({
    this.runs = 100,
    this.maxSteps = 25,
    this.seed,
    this.interleaving = AsyncInterleavingMode.mixed,
    this.asyncErrorProbability = 0.25,
    this.policyStressBurst = false,
    this.burstSize = 3,
    this.includeMidFlightDispose = false,
    this.useBfsPrefixes = false,
    this.requireTriggered = const [],
    this.drainBeforeCheck = true,
    this.checkQuiescence = true,
    this.shrink = true,
    this.allowMissingSpec = false,
    this.monitorCoordination = false,
    this.coordinationLiveness = false,
    this.synthesizeCoordination = false,
    this.synthesizeCancelGroups = false,
    this.synthesizePlans = false,
  }) : assert(runs > 0, 'runs must be positive'),
       assert(maxSteps > 0, 'maxSteps must be positive'),
       assert(burstSize >= 2, 'burstSize must be at least 2');

  /// Number of randomized trials executed per `checkProperties()` call.
  final int runs;

  /// Maximum random steps per trial.
  final int maxSteps;

  /// Optional master seed for reproducible PBT runs.
  final int? seed;

  /// Strategy for interleaving actions with `AsyncFuzzController` completions.
  final AsyncInterleavingMode interleaving;

  /// Probability of completing pending async operations with an error.
  final double asyncErrorProbability;

  /// Whether to synthesize rapid back-to-back dispatch bursts stressing
  /// `restartable`, `droppable`, `sequential`, and `debounce*` commands.
  final bool policyStressBurst;

  /// Number of back-to-back events dispatched per stress burst step.
  final int burstSize;

  /// Whether to include a mid-flight `dispose()` action probing cancellation.
  final bool includeMidFlightDispose;

  /// Whether Track B PBT seeds shortest BFS prefixes from `TemporalModel`.
  final bool useBfsPrefixes;

  /// Property names that must trigger at least once (vacuity guard).
  final List<String> requireTriggered;

  /// Whether pending async fuzz operations drain before final oracle checks.
  final bool drainBeforeCheck;

  /// Whether monitor quiescence is checked at the end of each trial.
  final bool checkQuiescence;

  /// Whether failing counterexamples shrink via DDMin.
  final bool shrink;

  /// Whether `checkProperties()` allows running when no [TemporalSpec] resolves
  /// for the target machine.
  final bool allowMissingSpec;

  /// Whether to attach `CoordinationTemporalObserver` automatically during
  /// verifier runs.
  final bool monitorCoordination;

  /// Whether to enable `lane_releases` and `ensure_completes` liveness checks
  /// on the auto-attached `CoordinationTemporalObserver`.
  final bool coordinationLiveness;

  /// Whether to enable automatic coordination monitoring, `cancelGroup`
  /// actions, `runPlan` actions, and synthesized token cancellation actions.
  final bool synthesizeCoordination;

  /// Whether to synthesize `cancelGroup` actions for discovered cancel groups.
  final bool synthesizeCancelGroups;

  /// Whether to synthesize `runPlan` actions using deadlock-free topology
  /// rules and optional `CancelSource` cancellation tokens.
  final bool synthesizePlans;

  /// Whether coordination monitoring is active under this configuration.
  bool get effectiveMonitorCoordination =>
      monitorCoordination || coordinationLiveness || synthesizeCoordination;

  /// Whether `cancelGroup` synthesis is active under this configuration.
  bool get effectiveSynthesizeCancelGroups =>
      synthesizeCancelGroups || synthesizeCoordination;

  /// Whether `runPlan` synthesis is active under this configuration.
  bool get effectiveSynthesizePlans =>
      synthesizePlans || synthesizeCoordination;
}
