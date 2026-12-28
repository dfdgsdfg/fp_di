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
}
