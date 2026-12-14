import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:temporal_prop_core/runtime.dart';
import 'package:temporal_prop_core/trace.dart';

import '../model_checker/model_checker.dart';
import '../model_checker/model_spec.dart';
import '../pbt/async_fuzz_controller.dart';
import '../pbt/property_runner.dart';
import '../pbt/temporal_generator.dart';

/// Refinement mapping between an abstract [TemporalModel] over states [M] and
/// a concrete ViewModel [VM].
///
/// [abstractOf] must be a pure projection of the concrete VM onto a model
/// state. Each key of [actions] must be the name of a [ModelAction] in
/// [model]; the bound [PbtAction] drives the matching concrete behavior.
///
/// Refinement steps are atomic: the checker runs one bound action, flushes
/// microtasks, and then reads [abstractOf]. Pending [AsyncFuzzController]
/// operations change the abstract state only through bound actions (for
/// example a `complete` model action bound to `fuzz.completeAt(0)`).
final class TemporalRefinement<VM, M> {
  /// Abstract model that the concrete ViewModel refines.
  final TemporalModel<M> model;

  /// Factory creating a fresh concrete ViewModel instance for each run.
  final VM Function(Random rng, AsyncFuzzController fuzz) create;

  /// Pure projection from the concrete ViewModel to its abstract model state.
  final M Function(VM vm) abstractOf;

  /// Concrete PBT actions keyed by their matching [ModelAction] name.
  final Map<String, PbtAction<VM>> actions;

  /// Optional cleanup callback invoked after each run completes.
  final FutureOr<void> Function(VM vm)? dispose;

  /// Interleaving mode used by [toGenerator] when none is given.
  final AsyncInterleavingMode interleaving;

  /// Async error probability used by [toGenerator] when none is given.
  final double asyncErrorProbability;

  /// Creates a refinement mapping between [model] and a concrete [VM].
  const TemporalRefinement({
    required this.model,
    required this.create,
    required this.abstractOf,
    required this.actions,
    this.dispose,
    this.interleaving = AsyncInterleavingMode.mixed,
    this.asyncErrorProbability = 0.25,
  });

  /// Model action names that have a concrete binding, in [actions] order.
  List<String> get boundActionNames =>
      List<String>.unmodifiable(actions.keys.where(_modelActionNames.contains));

  Set<String> get _modelActionNames => {for (final a in model.actions) a.name};

  /// Throws [ArgumentError] when a key of [actions] is not a model action.
  void validateBindings() {
    final known = _modelActionNames;
    for (final name in actions.keys) {
      if (!known.contains(name)) {
        throw ArgumentError.value(
          name,
          'actions',
          'Action binding "$name" does not name a ModelAction of '
              '"${model.name}". Known actions: ${known.join(', ')}',
        );
      }
    }
  }

  /// Returns `true` when a model action named [actionName] is enabled at
  /// [state] and has at least one successor.
  bool isModelEnabled(String actionName, M state) {
    for (final a in model.actions) {
      if (a.name == actionName && a.isEnabled(state)) {
        if (a.step(state).isNotEmpty) return true;
      }
    }
    return false;
  }

  /// All model successors of [state] under actions named [actionName]
  /// (empty when no such action is enabled).
  List<M> allowedNextStates(String actionName, M state) =>
      _successors(model, actionName, state);

  /// Derives a model-guided [TemporalGenerator] from this refinement.
  ///
  /// Each bound action keeps its weight and body, and its effective guard
  /// becomes `modelAction.isEnabled(abstractOf(vm)) && userGuard(vm)`.
  ///
  /// When [useBfsPrefixes] is `true`, the generator precomputes shortest BFS
  /// action prefixes with [prefixChecker] that reach states matching
  /// [prefixTarget] (all non-initial states when `null`). Each run replays
  /// one seeded prefix before its random steps. Prefixes that contain an
  /// unbound action are dropped. With zero prefixes, runs start at the
  /// initial state.
  TemporalGenerator<VM> toGenerator({
    String? name,
    bool useBfsPrefixes = false,
    bool Function(M state)? prefixTarget,
    int maxPrefixes = 32,
    ModelChecker prefixChecker = const ModelChecker(),
    int defaultRuns = 100,
    int defaultMaxSteps = 25,
    AsyncInterleavingMode? interleaving,
    double? asyncErrorProbability,
    bool drainBeforeCheck = true,
    bool checkQuiescence = true,
    List<String> requireTriggered = const [],
  }) {
    validateBindings();
    final names = boundActionNames;
    if (names.isEmpty) {
      throw ArgumentError.value(
        actions,
        'actions',
        'TemporalRefinement has no action bound to a model action',
      );
    }
    final indexOf = {for (var i = 0; i < names.length; i++) names[i]: i};
    final guarded = <PbtAction<VM>>[
      for (final actionName in names)
        _modelGuarded(actionName, actions[actionName]!),
    ];

    var prefixes = const <List<int>>[];
    if (useBfsPrefixes) {
      final raw = prefixChecker.extractShortestPrefixes<M>(
        model,
        target: prefixTarget,
        maxPrefixes: maxPrefixes,
      );
      prefixes = List<List<int>>.unmodifiable([
        for (final p in raw)
          if (p.isNotEmpty && p.every(indexOf.containsKey))
            List<int>.unmodifiable([for (final a in p) indexOf[a]!]),
      ]);
    }

    return TemporalGenerator<VM>(
      name: name ?? 'Refinement(${model.name})',
      create: create,
      actions: guarded,
      dispose: dispose,
      interleaving: interleaving ?? this.interleaving,
      asyncErrorProbability:
          asyncErrorProbability ?? this.asyncErrorProbability,
      defaultRuns: defaultRuns,
      defaultMaxSteps: defaultMaxSteps,
      drainBeforeCheck: drainBeforeCheck,
      checkQuiescence: checkQuiescence,
      requireTriggered: requireTriggered,
      initialPrefixes: prefixes,
    );
  }

  PbtAction<VM> _modelGuarded(String actionName, PbtAction<VM> bound) =>
      PbtAction<VM>.guided(
        name: actionName,
        weight: bound.weight,
        guard: (vm) =>
            isModelEnabled(actionName, abstractOf(vm)) && bound.isEnabled(vm),
        run: bound.execute,
      );
}

/// Category of a refinement mismatch.
enum RefinementFailureKind {
  /// `abstractOf(vm)` after creation is not a model initial state.
  initialState,

  /// A concrete step reached an abstract state that the model action does
  /// not allow (and that is not a permitted stutter).
  illegalTransition,

  /// The model guard and the concrete guard disagree (`checkGuards: true`).
  guardMismatch,

  /// An attached `TemporalMonitor` reported a [TemporalViolation].
  temporalViolation,
}

/// One concrete step that does not conform to the model.
final class RefinementMismatch<M> {
  /// Classification of the refinement failure.
  final RefinementFailureKind kind;

  /// Number of executed actions before the mismatch was observed.
  final int stepIndex;

  /// Abstract state before the step (`null` for
  /// [RefinementFailureKind.initialState]).
  final M? prevState;

  /// Name of the action executed (or disagreeing) at this step.
  final String? actionName;

  /// Abstract state observed after the step.
  final M actualNextState;

  /// States the model allows after [prevState] under [actionName]. For an
  /// initial-state mismatch, the model initial states.
  final List<M> allowedNextStates;

  /// Human-readable explanation of the mismatch.
  final String reason;

  /// Monitor violation when [kind] is
  /// [RefinementFailureKind.temporalViolation].
  final TemporalViolation? temporalViolation;

  /// Creates a mismatch record for one concrete refinement failure.
  const RefinementMismatch({
    required this.kind,
    required this.stepIndex,
    required this.prevState,
    required this.actionName,
    required this.actualNextState,
    required this.allowedNextStates,
    required this.reason,
    this.temporalViolation,
  });

  /// Alias of [prevState] using the spec notation `prevM`.
  M? get prevM => prevState;

  /// Alias of [actualNextState] using the spec notation `actualNextM`.
  M get actualNextM => actualNextState;

  bool _sameDefectAs(RefinementMismatch<M> other) {
    if (kind != other.kind) return false;
    if (kind == RefinementFailureKind.temporalViolation) {
      return temporalViolation?.propertyName ==
          other.temporalViolation?.propertyName;
    }
    return actionName == other.actionName;
  }

  @override
  String toString() =>
      '[${kind.name}] step #$stepIndex ${actionName ?? '<Init>'}: '
      '$prevState -> $actualNextState (allowed: $allowedNextStates) :: $reason';
}

/// Shrunk refinement failure produced by [runRefinementCheck].
final class RefinementFailure<M> {
  /// Detailed mismatch recorded on the failing step.
  final RefinementMismatch<M> mismatch;

  /// Master seed used for the refinement check run.
  final int seed;

  /// Seed passed to `TemporalRefinement.create` for the failing run.
  final int createSeed;

  /// Zero-based index of the failing run.
  final int runIndex;

  /// Number of steps executed before shrinking.
  final int originalStepCount;

  /// DDMin-shrunk concrete action sequence that still reproduces the same
  /// failure kind (and action or property name).
  final List<RecordedPbtStep> minimalSteps;

  /// Creates a shrunk refinement failure report.
  const RefinementFailure({
    required this.mismatch,
    required this.seed,
    required this.createSeed,
    required this.runIndex,
    required this.originalStepCount,
    required this.minimalSteps,
  });

  /// Classification of the mismatch.
  RefinementFailureKind get kind => mismatch.kind;

  /// Abstract state prior to the failing step.
  M? get prevState => mismatch.prevState;

  /// Alias of [prevState] matching spec notation `prevM`.
  M? get prevM => mismatch.prevState;

  /// Name of the failing or disagreeing action, if any.
  String? get actionName => mismatch.actionName;

  /// Abstract state observed after the failing step.
  M get actualNextState => mismatch.actualNextState;

  /// Alias of [actualNextState] matching spec notation `actualNextM`.
  M get actualNextM => mismatch.actualNextState;

  /// Model states permitted at the failing step.
  List<M> get allowedNextStates => mismatch.allowedNextStates;

  /// Explanation of the mismatch.
  String get reason => mismatch.reason;

  /// Monitor violation associated with this failure, if any.
  TemporalViolation? get temporalViolation => mismatch.temporalViolation;

  /// Action names of [minimalSteps], in order.
  List<String> get minimalActionNames =>
      List<String>.unmodifiable([for (final s in minimalSteps) s.description]);

  /// Formats a multi-line diagnostic report for this refinement failure.
  String formatReport() {
    final buf = StringBuffer()
      ..writeln(
        '[RefinementFailure] ${kind.name} seed=$seed, run=#$runIndex '
        '(shrunk $originalStepCount steps -> ${minimalSteps.length} steps)',
      )
      ..writeln('  Reason: $reason')
      ..writeln('  Action: ${actionName ?? '<Init>'}')
      ..writeln('  prevM: $prevState')
      ..writeln('  actualNextM: $actualNextState')
      ..writeln('  allowedNextStates: $allowedNextStates')
      ..writeln('  Minimal Action Sequence:');
    for (var i = 0; i < minimalSteps.length; i++) {
      buf.writeln('    ${i + 1}. ${minimalSteps[i].description}');
    }
    final v = temporalViolation;
    if (v != null) {
      buf
        ..writeln()
        ..write(v.message);
    }
    return buf.toString();
  }

  @override
  String toString() => formatReport();
}

/// Result of [runRefinementCheck].
final class RefinementCheckResult<M> {
  /// Whether all runs conformed to the abstract model.
  final bool passed;

  /// Effective master PRNG seed used for this check.
  final int seed;

  /// Number of runs completed before finishing or failing.
  final int runsCompleted;

  /// Total number of concrete steps executed across all runs.
  final int totalSteps;

  /// Per-action attempt, guard-block, and execution statistics.
  final Map<String, PbtActionStats> actionStats;

  /// Shrunk failure details when [passed] is `false`.
  final RefinementFailure<M>? failure;

  /// Creates the summary result of a refinement check.
  const RefinementCheckResult({
    required this.passed,
    required this.seed,
    required this.runsCompleted,
    required this.totalSteps,
    required this.actionStats,
    this.failure,
  });

  /// Formats a human-readable summary or failure report.
  String formatReport() {
    if (!passed) return failure!.formatReport();
    final buf = StringBuffer()
      ..writeln(
        '[RefinementCheck] PASSED: $runsCompleted runs, $totalSteps steps '
        '(seed=$seed)',
      );
    for (final stat in actionStats.values) {
      buf.writeln('  - $stat');
    }
    return buf.toString();
  }

  @override
  String toString() => formatReport();
}

/// Runs randomized step-by-step refinement conformance checks of
/// [refinement]'s concrete VM against its model.
///
/// For each run, the checker creates a fresh VM inside a [TemporalTestZone],
/// requires `abstractOf(vm)` to be a model initial state, and then executes
/// up to [maxSteps] bound actions chosen by their concrete guards. After each
/// action it requires `abstractOf(vm)` to be a model successor of the
/// previous abstract state (or, when [allowStuttering] is `true`, equal to
/// it), and it reports any attached `TemporalMonitor` violation. When
/// [checkGuards] is `true`, it also requires the model guard and the
/// concrete guard of every bound action to agree at every reached state.
///
/// Liveness obligations that are still open when a run ends are not
/// failures: the run length is arbitrary, and `dispose` runs only for
/// cleanup. Use [TemporalRefinement.toGenerator] for quiescence checks.
///
/// On failure with [shrink] set, DDMin and single-step removal minimize the
/// action sequence while preserving the failure kind and its action (or
/// property) name.
Future<RefinementCheckResult<M>> runRefinementCheck<VM, M>(
  TemporalRefinement<VM, M> refinement, {
  int runs = 100,
  int maxSteps = 25,
  int? seed,
  bool allowStuttering = false,
  bool checkGuards = false,
  bool shrink = true,
}) async {
  if (runs <= 0) throw ArgumentError.value(runs, 'runs', 'must be positive');
  if (maxSteps <= 0) {
    throw ArgumentError.value(maxSteps, 'maxSteps', 'must be positive');
  }
  refinement.validateBindings();
  final names = refinement.boundActionNames;
  if (names.isEmpty) {
    throw ArgumentError.value(
      refinement.actions,
      'refinement.actions',
      'TemporalRefinement has no action bound to a model action',
    );
  }
  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final masterRng = Random(effectiveSeed);
  final stats = <String, PbtActionStats>{
    for (final n in names) n: PbtActionStats(actionName: n),
  };
  var totalSteps = 0;

  for (var runIndex = 0; runIndex < runs; runIndex++) {
    final runSeed = masterRng.nextInt(0x7fffffff);
    final runRng = Random(runSeed);
    final createSeed = runRng.nextInt(0x7fffffff);

    final outcome = await _executeRefinement<VM, M>(
      refinement: refinement,
      names: names,
      createSeed: createSeed,
      allowStuttering: allowStuttering,
      checkGuards: checkGuards,
      runRng: runRng,
      maxSteps: maxSteps,
      stats: stats,
    );
    totalSteps += outcome.steps.length;

    final mismatch = outcome.mismatch;
    if (mismatch == null) continue;

    var minimalSteps = outcome.steps;
    var minimalMismatch = mismatch;
    if (shrink && minimalSteps.isNotEmpty) {
      RefinementMismatch<M>? best;
      Future<bool> reproduces(List<RecordedActionStep> candidate) async {
        try {
          final replay = await _executeRefinement<VM, M>(
            refinement: refinement,
            names: names,
            createSeed: createSeed,
            allowStuttering: allowStuttering,
            checkGuards: checkGuards,
            replay: candidate,
          );
          final m = replay.mismatch;
          if (m != null && m._sameDefectAs(mismatch)) {
            best = m;
            return true;
          }
          return false;
        } catch (_) {
          return false;
        }
      }

      minimalSteps = await _ddmin(minimalSteps, reproduces);
      minimalMismatch = best ?? mismatch;
    }

    return RefinementCheckResult<M>(
      passed: false,
      seed: effectiveSeed,
      runsCompleted: runIndex,
      totalSteps: totalSteps,
      actionStats: Map<String, PbtActionStats>.unmodifiable(stats),
      failure: RefinementFailure<M>(
        mismatch: minimalMismatch,
        seed: effectiveSeed,
        createSeed: createSeed,
        runIndex: runIndex,
        originalStepCount: outcome.steps.length,
        minimalSteps: List<RecordedPbtStep>.unmodifiable(minimalSteps),
      ),
    );
  }

  return RefinementCheckResult<M>(
    passed: true,
    seed: effectiveSeed,
    runsCompleted: runs,
    totalSteps: totalSteps,
    actionStats: Map<String, PbtActionStats>.unmodifiable(stats),
  );
}

List<M> _successors<M>(TemporalModel<M> model, String actionName, M state) {
  final out = <M>{};
  for (final a in model.actions) {
    if (a.name == actionName && a.isEnabled(state)) {
      out.addAll(a.step(state));
    }
  }
  return List<M>.unmodifiable(out);
}

/// Executes one refinement run, either randomly ([runRng]) or by replaying
/// recorded steps ([replay]).
Future<({List<RecordedActionStep> steps, RefinementMismatch<M>? mismatch})>
_executeRefinement<VM, M>({
  required TemporalRefinement<VM, M> refinement,
  required List<String> names,
  required int createSeed,
  required bool allowStuttering,
  required bool checkGuards,
  Random? runRng,
  int maxSteps = 0,
  List<RecordedActionStep>? replay,
  Map<String, PbtActionStats>? stats,
}) async {
  final steps = <RecordedActionStep>[];
  final fuzz = AsyncFuzzController();
  final model = refinement.model;
  RefinementMismatch<M>? mismatch;

  RefinementMismatch<M>? guardCheck(VM vm, M state, int stepIndex) {
    for (final n in names) {
      final modelEnabled = refinement.isModelEnabled(n, state);
      final concreteEnabled = refinement.actions[n]!.isEnabled(vm);
      if (modelEnabled != concreteEnabled) {
        return RefinementMismatch<M>(
          kind: RefinementFailureKind.guardMismatch,
          stepIndex: stepIndex,
          prevState: state,
          actionName: n,
          actualNextState: state,
          allowedNextStates: _successors(model, n, state),
          reason:
              'Guard mismatch for "$n": model enabled=$modelEnabled, '
              'concrete enabled=$concreteEnabled',
        );
      }
    }
    return null;
  }

  RefinementMismatch<M>? violationCheck(
    M? prev,
    String? actionName,
    M actual,
    int stepIndex,
  ) {
    final violations = TemporalTestZone.current!.violations;
    if (violations.isEmpty) return null;
    final v = violations.first;
    return RefinementMismatch<M>(
      kind: RefinementFailureKind.temporalViolation,
      stepIndex: stepIndex,
      prevState: prev,
      actionName: actionName,
      actualNextState: actual,
      allowedNextStates: prev == null || actionName == null
          ? const []
          : _successors(model, actionName, prev),
      reason:
          'TemporalViolation of "${v.propertyName}" (${v.propertyKind}): '
          '${v.reason}',
      temporalViolation: v,
    );
  }

  await TemporalTestZone.runManaged<void>(() async {
    final vm = refinement.create(Random(createSeed), fuzz);
    try {
      await AsyncFuzzController.flushMicrotasks();
      var current = refinement.abstractOf(vm);
      if (!model.initialStates.contains(current)) {
        mismatch = RefinementMismatch<M>(
          kind: RefinementFailureKind.initialState,
          stepIndex: 0,
          prevState: null,
          actionName: null,
          actualNextState: current,
          allowedNextStates: List<M>.unmodifiable(
            LinkedHashSet<M>.of(model.initialStates),
          ),
          reason: 'abstractOf(vm) after creation is not a model initial state',
        );
        return;
      }
      mismatch = violationCheck(null, null, current, 0);
      if (mismatch != null) return;
      if (checkGuards) {
        mismatch = guardCheck(vm, current, 0);
        if (mismatch != null) return;
      }

      final budget = replay?.length ?? 1 + runRng!.nextInt(maxSteps);
      for (var s = 0; s < budget; s++) {
        final int actionIndex;
        final int stepSeed;
        if (replay != null) {
          final recorded = replay[s];
          actionIndex = recorded.actionIndex;
          stepSeed = recorded.stepSeed;
          if (!refinement.actions[names[actionIndex]]!.isEnabled(vm)) continue;
        } else {
          final enabled = <int>[];
          var totalWeight = 0;
          for (var i = 0; i < names.length; i++) {
            final bound = refinement.actions[names[i]]!;
            final stat = stats?[names[i]];
            stat?.attempts++;
            if (bound.isEnabled(vm)) {
              enabled.add(i);
              totalWeight += bound.weight;
            } else {
              stat?.guardBlocked++;
            }
          }
          if (enabled.isEmpty) break;
          var roll = runRng!.nextInt(totalWeight);
          var chosen = enabled.last;
          for (final i in enabled) {
            roll -= refinement.actions[names[i]]!.weight;
            if (roll < 0) {
              chosen = i;
              break;
            }
          }
          actionIndex = chosen;
          stepSeed = runRng.nextInt(0x7fffffff);
        }

        final actionName = names[actionIndex];
        final bound = refinement.actions[actionName]!;
        stats?[actionName]?.executed++;
        steps.add(
          RecordedActionStep(
            actionIndex: actionIndex,
            stepSeed: stepSeed,
            description: actionName,
          ),
        );
        final prev = current;
        await awaitBoundedPbtAction(
          bound.execute(
            vm,
            PbtContext(
              rng: Random(stepSeed),
              fuzz: fuzz,
              onClassify: (_) {},
              onTag: (_, _) {},
            ),
          ),
          fuzz,
          actionName,
        );
        await AsyncFuzzController.flushMicrotasks();
        current = refinement.abstractOf(vm);

        final allowed = _successors(model, actionName, prev);
        final stutter = allowStuttering && current == prev;
        if (!allowed.contains(current) && !stutter) {
          mismatch = RefinementMismatch<M>(
            kind: RefinementFailureKind.illegalTransition,
            stepIndex: steps.length,
            prevState: prev,
            actionName: actionName,
            actualNextState: current,
            allowedNextStates: allowed,
            reason: allowed.isEmpty
                ? (current == prev
                      ? 'Model action "$actionName" is not enabled at $prev, '
                            'but the concrete action was enabled with '
                            'allowStuttering=false'
                      : 'Model action "$actionName" is not enabled at $prev, '
                            'but the concrete step changed the abstract state')
                : 'abstractOf(vm) after "$actionName" is not a model '
                      'successor of $prev',
          );
          return;
        }
        mismatch = violationCheck(prev, actionName, current, steps.length);
        if (mismatch != null) return;
        if (checkGuards) {
          mismatch = guardCheck(vm, current, steps.length);
          if (mismatch != null) return;
        }
      }
    } finally {
      // Liveness obligations still open when a run is cut off are not
      // refinement failures, so violations raised by dispose are ignored.
      final disposeVm = refinement.dispose;
      if (disposeVm != null) {
        await disposeVm(vm);
        await AsyncFuzzController.flushMicrotasks();
      }
      TemporalTestZone.current!.disposeAllMonitors();
    }
  });

  return (steps: steps, mismatch: mismatch);
}

/// DDMin chunk removal followed by single-step removal to a fixpoint.
Future<List<T>> _ddmin<T>(
  List<T> steps,
  Future<bool> Function(List<T> candidate) reproduces,
) async {
  var current = List<T>.of(steps);

  var chunkCount = 2;
  while (current.length >= 2 && chunkCount <= current.length) {
    final chunkSize = (current.length / chunkCount).ceil();
    var reduced = false;
    for (var start = 0; start < current.length; start += chunkSize) {
      final end = min(start + chunkSize, current.length);
      final candidate = <T>[
        ...current.sublist(0, start),
        ...current.sublist(end),
      ];
      if (await reproduces(candidate)) {
        current = candidate;
        chunkCount = max(2, chunkCount - 1);
        reduced = true;
        break;
      }
    }
    if (!reduced) {
      if (chunkCount == current.length) break;
      chunkCount = min(current.length, chunkCount * 2);
    }
  }

  var changed = true;
  while (changed && current.isNotEmpty) {
    changed = false;
    for (var i = current.length - 1; i >= 0; i--) {
      final candidate = List<T>.of(current)..removeAt(i);
      if (await reproduces(candidate)) {
        current = candidate;
        changed = true;
        break;
      }
    }
  }
  return current;
}

// ---------------------------------------------------------------------------
// Quint-style offline trace validation
// ---------------------------------------------------------------------------

/// Result of [validateTrace].
final class TraceValidationResult<M> {
  /// Whether the entire trace conformed to the model.
  final bool isValid;

  /// Index of the first invalid trace step, or `null` when [isValid].
  final int? firstInvalidIndex;

  /// Why the step at [firstInvalidIndex] is invalid.
  final String? reason;

  /// States the model allows at [firstInvalidIndex]: the initial states for
  /// index 0, otherwise the successors of the previous state under the
  /// recorded action (empty when that action is unknown or disabled).
  final List<M> allowedNextStates;

  /// Number of steps accepted as stuttering steps.
  final int stutterSteps;

  /// Creates an offline trace validation result.
  const TraceValidationResult({
    required this.isValid,
    this.firstInvalidIndex,
    this.reason,
    this.allowedNextStates = const [],
    this.stutterSteps = 0,
  });

  @override
  String toString() => isValid
      ? 'TraceValidationResult(valid, stutterSteps=$stutterSteps)'
      : 'TraceValidationResult(invalid at #$firstInvalidIndex: $reason; '
            'allowed: $allowedNextStates)';
}

/// Validates a recorded abstract [trace] against [model].
///
/// The first step must hold a model initial state (its action name is
/// ignored). Each later step must name a model action enabled at the
/// previous state whose successors contain the step state. When
/// [allowStuttering] is `true`, a step whose state equals the previous state
/// is valid with any action name, including `null` or an unknown name.
///
/// An empty trace is invalid with `firstInvalidIndex == 0`.
TraceValidationResult<M> validateTrace<M>(
  TemporalModel<M> model,
  List<ModelTraceStep<M>> trace, {
  bool allowStuttering = false,
}) {
  final initial = List<M>.unmodifiable(
    LinkedHashSet<M>.of(model.initialStates),
  );
  if (trace.isEmpty) {
    return TraceValidationResult<M>(
      isValid: false,
      firstInvalidIndex: 0,
      reason: 'Trace is empty',
      allowedNextStates: initial,
    );
  }
  if (!initial.contains(trace.first.state)) {
    return TraceValidationResult<M>(
      isValid: false,
      firstInvalidIndex: 0,
      reason: 'State ${trace.first.state} is not a model initial state',
      allowedNextStates: initial,
    );
  }

  final known = {for (final a in model.actions) a.name};
  var stutters = 0;
  for (var i = 1; i < trace.length; i++) {
    final prev = trace[i - 1].state;
    final step = trace[i];
    final isStutter = step.state == prev;
    final actionName = step.actionName;

    final allowed = actionName == null || !known.contains(actionName)
        ? <M>[]
        : _successors(model, actionName, prev);
    if (allowed.contains(step.state)) continue;
    if (allowStuttering && isStutter) {
      stutters++;
      continue;
    }

    final String reason;
    if (actionName == null) {
      reason = 'Step has no action name';
    } else if (!known.contains(actionName)) {
      reason = 'Unknown model action "$actionName"';
    } else if (allowed.isEmpty) {
      reason = 'Model action "$actionName" is not enabled at $prev';
    } else {
      reason =
          'State ${step.state} is not a successor of $prev under '
          '"$actionName"';
    }
    return TraceValidationResult<M>(
      isValid: false,
      firstInvalidIndex: i,
      reason: isStutter && !allowStuttering
          ? '$reason (stuttering step rejected: allowStuttering is false)'
          : reason,
      allowedNextStates: allowed,
      stutterSteps: stutters,
    );
  }
  return TraceValidationResult<M>(isValid: true, stutterSteps: stutters);
}

// ---------------------------------------------------------------------------
// Counterexample replay
// ---------------------------------------------------------------------------

/// Classification of a model counterexample replayed on a concrete VM.
enum ReplayOutcome {
  /// The concrete VM reported a [TemporalViolation] (or, with
  /// `confirmOnAbstractMatch`, reached the abstract safety violation).
  confirmed,

  /// `abstractOf(vm)` differed from the model trace, or a bound action was
  /// disabled on the concrete VM.
  diverged,

  /// The concrete VM matched every model state without a violation.
  notReproduced,
}

/// Result of [replayModelCounterexample].
final class CounterexampleReplayResult<M> {
  /// Classification of the replay run.
  final ReplayOutcome outcome;

  /// Model property that the replayed counterexample violates.
  final String? modelProperty;

  /// Unrolled model trace that the replay followed.
  final List<ModelTraceStep<M>> replayedTrace;

  /// Number of unrolled trace steps whose abstract state matched.
  final int matchedSteps;

  /// Index into [replayedTrace] of the first diverging step.
  final int? divergedStepIndex;

  /// Index into the original counterexample of the first diverging step.
  final int? divergedCounterexampleIndex;

  /// Model state expected at [divergedStepIndex], if any.
  final M? expectedState;

  /// Concrete abstract state observed at [divergedStepIndex], if any.
  final M? actualState;

  /// First concrete [TemporalViolation], when [outcome] is
  /// [ReplayOutcome.confirmed] by a monitor.
  final TemporalViolation? violation;

  /// Index into [replayedTrace] at which [violation] occurred.
  final int? violationStepIndex;

  /// Human-readable summary of the replay outcome.
  final String reason;

  /// Creates the result of replaying a model counterexample.
  const CounterexampleReplayResult({
    required this.outcome,
    required this.modelProperty,
    required this.replayedTrace,
    required this.matchedSteps,
    required this.reason,
    this.divergedStepIndex,
    this.divergedCounterexampleIndex,
    this.expectedState,
    this.actualState,
    this.violation,
    this.violationStepIndex,
  });

  /// Whether [outcome] is [ReplayOutcome.confirmed].
  bool get isConfirmed => outcome == ReplayOutcome.confirmed;

  /// Whether [outcome] is [ReplayOutcome.diverged].
  bool get isDiverged => outcome == ReplayOutcome.diverged;

  /// Whether [outcome] is [ReplayOutcome.notReproduced].
  bool get isNotReproduced => outcome == ReplayOutcome.notReproduced;

  /// Formats a human-readable counterexample replay report.
  String formatReport() {
    final buf = StringBuffer()
      ..writeln(
        '[CounterexampleReplay] ${outcome.name.toUpperCase()} :: '
        '$modelProperty (${replayedTrace.length} steps, '
        'matched=$matchedSteps)',
      )
      ..writeln('  Reason: $reason');
    if (divergedStepIndex != null) {
      buf
        ..writeln('  Diverged at #$divergedStepIndex')
        ..writeln('    expected: $expectedState')
        ..writeln('    actual:   $actualState');
    }
    final v = violation;
    if (v != null) {
      buf
        ..writeln()
        ..write(v.message);
    }
    return buf.toString();
  }

  @override
  String toString() => formatReport();
}

/// Replays a failing [modelResult] counterexample on a fresh concrete VM of
/// [refinement] inside a [TemporalTestZone].
///
/// The replay follows the safety prefix once. For a liveness lasso
/// (`lassoLoopStartIndex != null`), it follows the prefix up to the loop
/// start and then [lassoUnrolls] repetitions of the cycle. After a lasso it
/// checks monitor quiescence, so unresolved concrete liveness obligations
/// count as violations.
///
/// Classification, in order:
/// 1. [ReplayOutcome.confirmed] when an attached monitor reports a
///    [TemporalViolation] before any divergence.
/// 2. [ReplayOutcome.diverged] when a bound concrete guard is disabled or
///    `abstractOf(vm)` differs from the model trace state.
/// 3. [ReplayOutcome.confirmed] when [confirmOnAbstractMatch] is `true`, the
///    counterexample is a safety trace, and every state matched (the
///    concrete VM reached the abstract violation).
/// 4. [ReplayOutcome.notReproduced] otherwise.
///
/// Throws [ArgumentError] when [modelResult] passed, its counterexample is
/// empty, a step after the first has no action name or an unbound action
/// name, or [lassoUnrolls] is less than 1.
Future<CounterexampleReplayResult<M>> replayModelCounterexample<VM, M>(
  TemporalRefinement<VM, M> refinement,
  ModelCheckResult<M> modelResult, {
  int lassoUnrolls = 2,
  int seed = 0,
  bool confirmOnAbstractMatch = false,
}) async {
  if (modelResult.passed) {
    throw ArgumentError.value(
      modelResult.modelName,
      'modelResult',
      'Cannot replay a passing ModelCheckResult',
    );
  }
  final cx = modelResult.counterexample;
  if (cx.isEmpty) {
    throw ArgumentError.value(
      modelResult.modelName,
      'modelResult',
      'ModelCheckResult has an empty counterexample',
    );
  }
  if (lassoUnrolls < 1) {
    throw ArgumentError.value(lassoUnrolls, 'lassoUnrolls', 'must be >= 1');
  }
  for (var i = 1; i < cx.length; i++) {
    final name = cx[i].actionName;
    if (name == null || !refinement.actions.containsKey(name)) {
      throw ArgumentError.value(
        name,
        'modelResult',
        'Counterexample step #$i action "$name" has no binding in '
            'TemporalRefinement.actions',
      );
    }
  }

  // Unroll the counterexample.
  final loopStart = modelResult.lassoLoopStartIndex;
  final isLasso = loopStart != null;
  final trace = <ModelTraceStep<M>>[];
  final originIndex = <int>[];
  if (!isLasso) {
    trace.addAll(cx);
    originIndex.addAll([for (var i = 0; i < cx.length; i++) i]);
  } else {
    for (var i = 0; i <= loopStart; i++) {
      trace.add(cx[i]);
      originIndex.add(i);
    }
    final cycleLength = cx.length - loopStart - 1;
    for (var r = 0; r < (cycleLength == 0 ? 0 : lassoUnrolls); r++) {
      for (var i = loopStart + 1; i < cx.length; i++) {
        trace.add(
          ModelTraceStep<M>(
            index: trace.length,
            actionName: cx[i].actionName,
            state: cx[i].state,
          ),
        );
        originIndex.add(i);
      }
    }
  }
  final replayed = List<ModelTraceStep<M>>.unmodifiable(trace);

  CounterexampleReplayResult<M>? result;
  final fuzz = AsyncFuzzController();
  final stepRng = Random(seed);

  CounterexampleReplayResult<M> diverged(
    int i,
    M actual,
    String reason, {
    TemporalViolation? violation,
  }) => CounterexampleReplayResult<M>(
    outcome: ReplayOutcome.diverged,
    modelProperty: modelResult.violatedProperty,
    replayedTrace: replayed,
    matchedSteps: i,
    reason: reason,
    divergedStepIndex: i,
    divergedCounterexampleIndex: originIndex[i],
    expectedState: replayed[i].state,
    actualState: actual,
    violation: violation,
    violationStepIndex: violation == null ? null : i,
  );

  CounterexampleReplayResult<M>? confirmedByMonitor(int i, int matched) {
    final violations = TemporalTestZone.current!.violations;
    if (violations.isEmpty) return null;
    final expectedProp = modelResult.violatedProperty;
    for (final v in violations) {
      if (expectedProp == null || v.propertyName == expectedProp) {
        return CounterexampleReplayResult<M>(
          outcome: ReplayOutcome.confirmed,
          modelProperty: modelResult.violatedProperty,
          replayedTrace: replayed,
          matchedSteps: matched,
          reason:
              'Concrete TemporalViolation of "${v.propertyName}" at replay '
              'step #$i',
          violation: v,
          violationStepIndex: i,
        );
      }
    }
    return null;
  }

  await TemporalTestZone.runManaged<void>(() async {
    final vm = refinement.create(Random(seed), fuzz);
    try {
      await AsyncFuzzController.flushMicrotasks();
      var actual = refinement.abstractOf(vm);
      if (actual != replayed[0].state) {
        final firstViolation = TemporalTestZone.current!.violations.isEmpty
            ? null
            : TemporalTestZone.current!.violations.first;
        result = diverged(
          0,
          actual,
          'Initial abstractOf(vm) differs from the model trace',
          violation: firstViolation,
        );
        return;
      }
      result = confirmedByMonitor(0, 1);
      if (result != null) return;

      for (var i = 1; i < replayed.length; i++) {
        final name = replayed[i].actionName!;
        final bound = refinement.actions[name]!;
        if (!bound.isEnabled(vm)) {
          result = diverged(
            i,
            actual,
            'Concrete guard of "$name" is disabled at replay step #$i',
          );
          return;
        }
        await awaitBoundedPbtAction(
          bound.execute(
            vm,
            PbtContext(
              rng: Random(stepRng.nextInt(0x7fffffff)),
              fuzz: fuzz,
              onClassify: (_) {},
              onTag: (_, _) {},
            ),
          ),
          fuzz,
          name,
        );
        await AsyncFuzzController.flushMicrotasks();
        actual = refinement.abstractOf(vm);
        if (actual != replayed[i].state) {
          final firstViolation = TemporalTestZone.current!.violations.isEmpty
              ? null
              : TemporalTestZone.current!.violations.first;
          result = diverged(
            i,
            actual,
            'abstractOf(vm) after "$name" differs from the model trace',
            violation: firstViolation,
          );
          return;
        }
        result = confirmedByMonitor(i, i + 1);
        if (result != null) return;
      }

      if (isLasso) {
        TemporalTestZone.current!.checkAllQuiescence();
        result = confirmedByMonitor(replayed.length - 1, replayed.length);
        if (result != null) return;
      }

      result = CounterexampleReplayResult<M>(
        outcome: confirmOnAbstractMatch && !isLasso
            ? ReplayOutcome.confirmed
            : ReplayOutcome.notReproduced,
        modelProperty: modelResult.violatedProperty,
        replayedTrace: replayed,
        matchedSteps: replayed.length,
        reason: confirmOnAbstractMatch && !isLasso
            ? 'Concrete VM reached the abstract safety violation state'
            : 'Concrete VM matched every model state without a '
                  'TemporalViolation',
      );
    } finally {
      final disposeVm = refinement.dispose;
      if (disposeVm != null) {
        await disposeVm(vm);
        await AsyncFuzzController.flushMicrotasks();
      }
      TemporalTestZone.current!.disposeAllMonitors();
    }
  });

  return result!;
}
