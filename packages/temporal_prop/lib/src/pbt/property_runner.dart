import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:temporal_prop_core/runtime.dart';
import 'package:temporal_prop_core/trace.dart';

import 'artifact_bundle.dart';
import 'artifact_writer.dart';
import 'async_fuzz_controller.dart';
import 'gen.dart';
import 'initial_state_spec.dart';
import 'shrink_tree.dart';
import 'temporal_generator.dart';

/// How the PBT runner interleaves actions with pending async operations.
enum AsyncInterleavingMode {
  /// Wait for microtasks after every step; complete pending ops before next
  /// action.
  sequential,

  /// Fire actions without waiting for pending ops to drain, randomly
  /// interleaving completions out-of-order.
  concurrent,

  /// Mix both sequential bursts and out-of-order async completions.
  mixed,
}

/// A single fuzzable action executable on [VM] during stateful PBT.
/// Returned futures must not await pending controller operations. Use a
/// detached action for controller-driven work. The runner rejects pending
/// controller work while awaiting an action, rather than deadlocking.
final class PbtAction<VM> {
  /// Unique action name reported in traces and statistics.
  final String name;

  /// Relative selection weight when multiple actions are enabled.
  final int weight;

  /// Optional precondition determining whether this action can run.
  final bool Function(VM vm)? guard;
  final FutureOr<void> Function(VM vm, PbtContext ctx) _runGuided;
  final _InputActionSpec<VM>? _inputSpec;

  /// Creates an action receiving `(vm, rng, fuzz)`.
  PbtAction({
    required this.name,
    required FutureOr<void> Function(
      VM vm,
      Random rng,
      AsyncFuzzController fuzz,
    )
    run,
    this.weight = 1,
    this.guard,
  }) : assert(weight > 0, 'weight must be positive'),
       _runGuided = ((vm, ctx) => run(vm, ctx.rng, ctx.fuzz)),
       _inputSpec = null;

  /// Action receiving a full [PbtContext] with `rng`, `fuzz`, `classify`, and
  /// `tag` for Ephyra-style observability.
  const PbtAction.guided({
    required this.name,
    required FutureOr<void> Function(VM vm, PbtContext ctx) run,
    this.weight = 1,
    this.guard,
  }) : assert(weight > 0, 'weight must be positive'),
       _runGuided = run,
       _inputSpec = null;

  const PbtAction._withInputSpec({
    required this.name,
    required FutureOr<void> Function(VM vm, PbtContext ctx) run,
    required _InputActionSpec<VM> inputSpec,
    this.weight = 1,
    this.guard,
  }) : assert(weight > 0, 'weight must be positive'),
       _runGuided = run,
       _inputSpec = inputSpec;

  /// Creates an action paired with a Rose-tree [Gen<A>] input generator,
  /// enabling two-phase joint shrinking (sequence DDMin + payload shrinking).
  static PbtAction<VM> withInput<VM, A>({
    required String name,
    required Gen<A> input,
    required FutureOr<void> Function(VM vm, A input, PbtContext ctx) run,
    int weight = 1,
    bool Function(VM vm)? guard,
    int inputSize = 32,
  }) {
    final spec = _TypedInputSpec<VM, A>(input, run, inputSize);
    return PbtAction<VM>._withInputSpec(
      name: name,
      weight: weight,
      guard: guard,
      inputSpec: spec,
      run: (vm, ctx) {
        final inputSeed = ctx.rng.nextInt(0x7fffffff);
        final value = input.generate(Random(inputSeed), size: inputSize).value;
        return run(vm, value, ctx);
      },
    );
  }

  /// Synchronous action convenience constructor (great for constructor
  /// tear-offs and zero-arg commands without `build_runner`).
  factory PbtAction.sync(
    String name,
    void Function(VM vm) run, {
    int weight = 1,
    bool Function(VM vm)? guard,
  }) => PbtAction<VM>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (vm, _) => run(vm),
  );

  /// Fire-and-forget async action convenience constructor (lets the PBT runner
  /// interleave pending completions via [AsyncFuzzController]).
  factory PbtAction.async(
    String name,
    Future<void> Function(VM vm, Random rng) run, {
    int weight = 1,
    bool Function(VM vm)? guard,
  }) => PbtAction<VM>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (vm, ctx) {
      unawaited(run(vm, ctx.rng));
    },
  );

  /// Returns whether this action's [guard] allows execution on [vm].
  bool isEnabled(VM vm) => guard?.call(vm) ?? true;

  /// Runs this action against [vm] with [ctx].
  FutureOr<void> execute(VM vm, PbtContext ctx) => _runGuided(vm, ctx);
}

/// Deterministic recorded step enabling exact replay, corpus JSON
/// serialization, and DDMin shrinking.
sealed class RecordedPbtStep {
  /// Human-readable description of this step.
  final String description;

  /// Creates a recorded step with [description].
  const RecordedPbtStep(this.description);

  /// Serializes this step to a JSON-compatible map.
  Map<String, Object?> toJson();

  /// Deserializes a [RecordedPbtStep] from [json].
  static RecordedPbtStep fromJson(Map<String, Object?> json) {
    final kind = json['kind'] as String;
    return switch (kind) {
      'action' => RecordedActionStep(
        actionIndex: json['actionIndex'] as int,
        actionName: json['actionName'] as String?,
        stepSeed: json['stepSeed'] as int,
        description: json['description'] as String,
      ),
      'inputAction' => RecordedInputStep(
        actionIndex: json['actionIndex'] as int,
        actionName: json['actionName'] as String?,
        stepSeed: json['stepSeed'] as int,
        inputSize: json['inputSize'] as int? ?? 32,
        shrinkPath: [
          for (final idx
              in (json['shrinkPath'] as List<dynamic>? ?? const <dynamic>[]))
            idx as int,
        ],
        description: json['description'] as String,
      ),
      'completePending' => RecordedCompletePendingStep(
        pendingIndex: json['pendingIndex'] as int,
        asError: json['asError'] as bool,
        description: json['description'] as String,
      ),
      'yield' => const RecordedYieldStep(),
      _ => throw ArgumentError.value(kind, 'kind', 'Unknown RecordedPbtStep'),
    };
  }
}

/// Recorded invocation of a [PbtAction].
final class RecordedActionStep extends RecordedPbtStep {
  /// Index of the action in the generator's action list.
  final int actionIndex;

  /// Name of the invoked action, or `null` in legacy corpus records.
  final String? actionName;

  /// Seed passed to the per-step [Random] instance.
  final int stepSeed;

  /// Creates a recorded action step.
  const RecordedActionStep({
    required this.actionIndex,
    this.actionName,
    required this.stepSeed,
    required String description,
  }) : super(description);

  @override
  /// Serializes this report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'kind': 'action',
    'actionIndex': actionIndex,
    if (actionName != null) 'actionName': actionName,
    'stepSeed': stepSeed,
    'description': description,
  };
}

/// Recorded invocation of a [PbtAction.withInput] action including its
/// deterministic [shrinkPath] into the generated `ShrinkTree`.
final class RecordedInputStep extends RecordedPbtStep {
  /// Index of the action in the generator's action list.
  final int actionIndex;

  /// Name of the invoked action, or `null` when omitted.
  final String? actionName;

  /// Seed used to reconstruct the input `ShrinkTree`.
  final int stepSeed;

  /// Size parameter used to reconstruct the input `ShrinkTree`.
  final int inputSize;

  /// Sequence of child indices walked down the reconstructed `ShrinkTree`.
  final List<int> shrinkPath;

  /// Creates a recorded input action step.
  RecordedInputStep({
    required this.actionIndex,
    this.actionName,
    required this.stepSeed,
    required this.inputSize,
    List<int> shrinkPath = const [],
    required String description,
  }) : shrinkPath = List<int>.unmodifiable(shrinkPath),
       super(description);

  @override
  /// Serializes this step to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'kind': 'inputAction',
    'actionIndex': actionIndex,
    if (actionName != null) 'actionName': actionName,
    'stepSeed': stepSeed,
    'inputSize': inputSize,
    'shrinkPath': shrinkPath,
    'description': description,
  };
}

/// Recorded completion of a pending [AsyncFuzzController] operation.
final class RecordedCompletePendingStep extends RecordedPbtStep {
  /// Index into the pending operation queue at the time of completion.
  final int pendingIndex;

  /// Whether the pending operation was completed with an error.
  final bool asError;

  /// Creates a recorded async-completion step.
  const RecordedCompletePendingStep({
    required this.pendingIndex,
    required this.asError,
    required String description,
  }) : super(description);

  @override
  /// Serializes this report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'kind': 'completePending',
    'pendingIndex': pendingIndex,
    'asError': asError,
    'description': description,
  };
}

/// Recorded microtask yield between PBT steps.
final class RecordedYieldStep extends RecordedPbtStep {
  /// Creates a recorded microtask-yield step.
  const RecordedYieldStep() : super('yield(microtasks)');

  @override
  Map<String, Object?> toJson() => const <String, Object?>{
    'kind': 'yield',
    'description': 'yield(microtasks)',
  };
}

/// Summary report returned when [temporalPropertyTest] passes, including
/// Ephyra-style action guard stats, classification histograms, and vacuity
/// diagnostics.
final class TemporalPropertyTestReport {
  /// Master seed used for the test run.
  final int seed;

  /// Number of test runs completed.
  final int runsCompleted;

  /// Total recorded steps executed across all runs.
  final int totalSteps;

  /// Aggregated coverage per temporal property.
  final Map<String, TemporalPropertyCoverage> coverage;

  /// Aggregated guard and execution counts per action name.
  final Map<String, PbtActionStats> actionStats;

  /// Counts of classification labels recorded via [PbtContext.classify].
  final Map<String, int> classifications;

  /// Categorical tag histograms recorded via [PbtContext.tag].
  final Map<String, Map<String, int>> tags;

  /// Creates a PBT summary report.
  const TemporalPropertyTestReport({
    required this.seed,
    required this.runsCompleted,
    required this.totalSteps,
    required this.coverage,
    this.actionStats = const {},
    this.classifications = const {},
    this.tags = const {},
  });

  /// Properties whose trigger / antecedent never became true across all runs.
  List<String> get vacuousProperties => List<String>.unmodifiable([
    for (final cov in coverage.values)
      if (!cov.wasTriggered) cov.propertyName,
  ]);

  /// Serializes this report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'seed': seed,
    'runsCompleted': runsCompleted,
    'totalSteps': totalSteps,
    'vacuousProperties': vacuousProperties,
    'temporalCoverage': <String, Object?>{
      for (final entry in coverage.entries)
        entry.key: <String, Object?>{
          'kind': entry.value.propertyKind,
          'evaluations': entry.value.evaluations,
          'triggers': entry.value.triggers,
          'resolutions': entry.value.resolutions,
          'violations': entry.value.violations,
          'vacuous': !entry.value.wasTriggered,
        },
    },
    'actionStats': <String, Object?>{
      for (final entry in actionStats.entries) entry.key: entry.value.toJson(),
    },
    'classifications': classifications,
    'tags': tags,
  };

  /// Returns a formatted JSON representation of this report.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of coverage and action statistics.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln(
        '[TemporalPBT] PASSED: $runsCompleted runs, $totalSteps total steps '
        '(seed=$seed)',
      )
      ..writeln('  Property Coverage:');
    for (final cov in coverage.values) {
      final vac = cov.wasTriggered ? '' : ' [VACUOUS]';
      buf.writeln('    - $cov$vac');
    }
    if (actionStats.isNotEmpty) {
      buf.writeln('  Action Stats:');
      for (final stat in actionStats.values) {
        buf.writeln('    - $stat');
      }
    }
    if (classifications.isNotEmpty) {
      buf.writeln('  Classifications: $classifications');
    }
    if (tags.isNotEmpty) {
      buf.writeln('  Tags: $tags');
    }
    return buf.toString();
  }
}

/// Raised when a temporal property fails during [temporalPropertyTest],
/// including the shrunk minimal counterexample sequence and replayable
/// [createSeed].
final class TemporalPropertyFailure extends AssertionError {
  /// Master seed of the failing test run.
  final int seed;

  /// Seed used to instantiate the failing VM instance.
  final int createSeed;

  /// Zero-based index of the failing run.
  final int runIndex;

  /// Step count before DDMin shrinking.
  final int originalStepCount;

  /// Shrunk minimal step sequence that reproduces [violation].
  final List<RecordedPbtStep> minimalSteps;

  /// Temporal property violation observed on [minimalSteps].
  final TemporalViolation violation;

  /// Shrunk Rose-tree child path for the generated initial state, when used.
  final List<int> initialShrinkPath;

  /// Size budget used to sample the generated initial state, if present.
  final int? initialStateSize;

  /// Human-readable description of the shrunk initial state, if present.
  final String? initialStateDescription;

  /// Whether pending async operations were drained before final checks.
  final bool drainBeforeCheck;

  /// Whether quiescence was checked at the end of the run.
  final bool checkQuiescence;

  /// Partial report accumulated up to the failing run, if available.
  final TemporalPropertyTestReport? report;

  /// Creates a [TemporalPropertyFailure].
  TemporalPropertyFailure({
    required this.seed,
    required this.createSeed,
    required this.runIndex,
    required this.originalStepCount,
    required this.minimalSteps,
    required this.violation,
    this.initialShrinkPath = const [],
    this.initialStateSize,
    this.initialStateDescription,
    this.drainBeforeCheck = true,
    this.checkQuiescence = true,
    this.report,
  }) : super(
         _format(
           seed: seed,
           runIndex: runIndex,
           originalStepCount: originalStepCount,
           minimalSteps: minimalSteps,
           violation: violation,
           initialStateDescription: initialStateDescription,
         ),
       );

  /// Converts this failure into a serializable [TemporalCounterexampleRecord].
  TemporalCounterexampleRecord toCounterexampleRecord({
    String generatorName = 'TemporalGenerator',
  }) => TemporalCounterexampleRecord(
    generatorName: generatorName,
    monitorName: violation.monitorName,
    drainBeforeCheck: drainBeforeCheck,
    checkQuiescence: checkQuiescence,
    seed: seed,
    createSeed: createSeed,
    runIndex: runIndex,
    propertyName: violation.propertyName,
    propertyKind: violation.propertyKind,
    reason: violation.reason,
    originalStepCount: originalStepCount,
    steps: minimalSteps,
    initialShrinkPath: initialShrinkPath,
    initialStateSize: initialStateSize,
    initialStateDescription: initialStateDescription,
    formattedTrace: violation.formattedTrace,
  );

  static String _format({
    required int seed,
    required int runIndex,
    required int originalStepCount,
    required List<RecordedPbtStep> minimalSteps,
    required TemporalViolation violation,
    String? initialStateDescription,
  }) {
    final buf = StringBuffer()
      ..writeln(
        '[TemporalPropertyFailure] seed=$seed, run=#$runIndex '
        '(shrunk $originalStepCount steps -> ${minimalSteps.length} steps)',
      );
    if (initialStateDescription != null) {
      buf.writeln('  Initial State: $initialStateDescription');
    }
    buf.writeln('  Minimal Action Sequence:');
    for (var i = 0; i < minimalSteps.length; i++) {
      buf.writeln('    ${i + 1}. ${minimalSteps[i].description}');
    }
    buf
      ..writeln()
      ..write(violation.message);
    return buf.toString();
  }
}

/// Raised when one or more properties listed in `requireTriggered` were never
/// triggered across all PBT runs (vacuous pass guard).
final class TemporalVacuityFailure extends AssertionError {
  /// Master seed of the test run.
  final int seed;

  /// Names of required properties that were never triggered.
  final List<String> untriggeredProperties;

  /// Aggregated coverage across all runs.
  final Map<String, TemporalPropertyCoverage> coverage;

  /// Full report from the vacuous test run, if available.
  final TemporalPropertyTestReport? report;

  /// Creates a [TemporalVacuityFailure].
  TemporalVacuityFailure({
    required this.seed,
    required this.untriggeredProperties,
    required this.coverage,
    this.report,
  }) : super(
         '[TemporalVacuityFailure] seed=$seed\n'
         '  Properties were never triggered (vacuous pass): '
         '${untriggeredProperties.join(', ')}\n'
         '  Observed coverage:\n'
         '${coverage.values.map((c) => '    - $c').join('\n')}',
       );
}

Future<TemporalGeneratorRunResult> _executeGeneratorWithOptionalArtifacts<VM>({
  required String name,
  required String? artifactDir,
  required Map<String, String> sourceHashes,
  required bool throwOnFailure,
  required Future<TemporalPropertyTestReport> Function() execute,
}) async {
  final startedAt = DateTime.now().toUtc();
  if (artifactDir != null) {
    await writeTemporalArtifactManifest(
      TemporalArtifactManifest.running(
        name: name,
        startedAt: startedAt,
        provenance: collectDefaultTemporalProvenance(),
        sourceHashes: sourceHashes,
      ),
      directoryPath: artifactDir,
    );
  }
  TemporalGeneratorRunResult result;
  Object? caughtError;
  StackTrace? caughtStack;

  try {
    final report = await execute();
    result = TemporalGeneratorRunResult(
      generatorName: name,
      passed: true,
      report: report,
    );
  } on TemporalPropertyFailure catch (failure, st) {
    result = TemporalGeneratorRunResult(
      generatorName: name,
      passed: false,
      failure: failure,
      counterexample: failure.toCounterexampleRecord(generatorName: name),
    );
    if (throwOnFailure) {
      caughtError = failure;
      caughtStack = st;
    }
  } on TemporalVacuityFailure catch (vacuity, st) {
    result = TemporalGeneratorRunResult(
      generatorName: name,
      passed: false,
      vacuityFailure: vacuity,
    );
    if (throwOnFailure) {
      caughtError = vacuity;
      caughtStack = st;
    }
  } on Object catch (error) {
    if (artifactDir != null) {
      await writeTemporalArtifactManifest(
        TemporalArtifactManifest(
          name: name,
          status: 'failed',
          startedAt: startedAt,
          completedAt: DateTime.now().toUtc(),
          provenance: <String, Object?>{
            ...collectDefaultTemporalProvenance(),
            'error': '$error',
          },
          sourceHashes: sourceHashes,
          files: const <String>['manifest.json'],
        ),
        directoryPath: artifactDir,
      );
    }
    rethrow;
  }

  if (artifactDir != null) {
    final bundle = result.toArtifactBundle(
      startedAt: startedAt,
      sourceHashes: sourceHashes,
    );
    await writeTemporalArtifactBundle(bundle, directoryPath: artifactDir);
  }
  if (caughtError != null) {
    Error.throwWithStackTrace(caughtError, caughtStack!);
  }
  return result;
}

/// Runs a [TemporalGenerator] against its paired VM/oracle, returning a
/// structured [TemporalGeneratorRunResult] (JSON-ready for Ephyra-style
/// hill-climbing and corpus recording).
///
/// When [artifactDir] is provided on IO platforms, writes a `running`
/// `manifest.json` before starting and finalizes the standard artifact bundle
/// (`manifest.json`, `report.json`, `report.md`, `properties.csv`, and
/// `counterexample.json` on failures) even when [throwOnFailure] rethrows.
Future<TemporalGeneratorRunResult> runTemporalGenerator<VM>(
  TemporalGenerator<VM> generator, {
  int? runs,
  int? maxSteps,
  int? seed,
  bool shrink = true,
  bool throwOnFailure = false,
  String? artifactDir,
  Map<String, String> sourceHashes = const {},
}) => _executeGeneratorWithOptionalArtifacts<VM>(
  name: generator.name,
  artifactDir: artifactDir,
  sourceHashes: sourceHashes,
  throwOnFailure: throwOnFailure,
  execute: () => runTemporalPropertyTest<VM>(
    create: generator.create,
    actions: generator.actions,
    dispose: generator.dispose,
    runs: runs ?? generator.defaultRuns,
    maxSteps: maxSteps ?? generator.defaultMaxSteps,
    seed: seed,
    interleaving: generator.interleaving,
    asyncErrorProbability: generator.asyncErrorProbability,
    drainBeforeCheck: generator.drainBeforeCheck,
    checkQuiescence: generator.checkQuiescence,
    shrink: shrink,
    requireTriggered: generator.requireTriggered,
    initialPrefixes: generator.initialPrefixes,
    initialStateSpec: initialStateSpecOf(generator),
  ),
);

/// Deterministically replays a saved [TemporalCounterexampleRecord] against
/// [generator], returning the reproduced [TemporalViolation] or `null` if the
/// defect has been fixed.
Future<TemporalViolation?> replayCounterexample<VM>(
  TemporalGenerator<VM> generator,
  TemporalCounterexampleRecord record,
) async {
  final spec = initialStateSpecOf(generator);
  if (spec == null && record.initialShrinkPath.isNotEmpty) {
    throw StateError(
      'Counterexample specifies initialShrinkPath, '
      'but generator has no initialState',
    );
  }
  return _replaySteps<VM>(
    steps: record.steps,
    createSeed: record.createSeed,
    create: generator.create,
    actions: generator.actions,
    dispose: generator.dispose,
    drainBeforeCheck: record.drainBeforeCheck,
    checkQuiescence: record.checkQuiescence,
    initialStateSpec: spec,
    initialStateSize: record.initialStateSize ?? spec?.initialStateSize,
    initialShrinkPath: record.initialShrinkPath,
  );
}

/// Runs a stateful property-based test with a generated [initialState] against
/// a real VM/state machine whose attached `TemporalMonitor` acts as the
/// temporal oracle.
///
/// The runner samples [initialState] via `Gen<Init>` on every trial and shrinks
/// it jointly with the action sequence and `PbtAction.withInput` payloads when
/// a [TemporalViolation] occurs.
///
/// When [artifactDir] is provided on IO platforms, writes the standard artifact
/// bundle (`manifest.json`, `report.json`, `report.md`, `properties.csv`, and
/// `counterexample.json` on failures) before returning or rethrowing.
Future<TemporalPropertyTestReport>
temporalPropertyTestWithInitialState<VM, Init>({
  required Gen<Init> initialState,
  required VM Function(Init initial, Random rng, AsyncFuzzController fuzz)
  create,
  required List<PbtAction<VM>> actions,
  FutureOr<void> Function(VM vm)? dispose,
  int initialStateSize = 32,
  int runs = 100,
  int maxSteps = 25,
  int? seed,
  AsyncInterleavingMode interleaving = AsyncInterleavingMode.mixed,
  double asyncErrorProbability = 0.25,
  bool drainBeforeCheck = true,
  bool checkQuiescence = true,
  bool shrink = true,
  List<String> requireTriggered = const [],
  List<List<int>> initialPrefixes = const [],
  String? artifactDir,
  String artifactName = 'TemporalPBT',
  Map<String, String> sourceHashes = const {},
}) async {
  if (initialStateSize < 0) {
    throw ArgumentError.value(
      initialStateSize,
      'initialStateSize',
      'Must be non-negative',
    );
  }
  final spec = TypedInitialStateSpec<VM, Init>(
    initialState,
    create,
    initialStateSize,
  );
  Future<TemporalPropertyTestReport> execute() => runTemporalPropertyTest<VM>(
    create: spec.createFromRng,
    actions: actions,
    dispose: dispose,
    runs: runs,
    maxSteps: maxSteps,
    seed: seed,
    interleaving: interleaving,
    asyncErrorProbability: asyncErrorProbability,
    drainBeforeCheck: drainBeforeCheck,
    checkQuiescence: checkQuiescence,
    shrink: shrink,
    requireTriggered: requireTriggered,
    initialPrefixes: initialPrefixes,
    initialStateSpec: spec,
  );
  if (artifactDir == null) return execute();
  final res = await _executeGeneratorWithOptionalArtifacts<VM>(
    name: artifactName,
    artifactDir: artifactDir,
    sourceHashes: sourceHashes,
    throwOnFailure: true,
    execute: execute,
  );
  return res.report!;
}

/// Runs a stateful property-based test against a real VM/state machine whose
/// attached `TemporalMonitor` acts as the temporal oracle.
///
/// When [initialPrefixes] is non-empty, each run first replays one seeded
/// prefix of action indices into [actions] (for example BFS shortest
/// prefixes from `ModelChecker.extractShortestPrefixes`). The runner flushes
/// microtasks after each prefix action and abandons the rest of the prefix
/// when an action guard is disabled. Prefix steps are recorded as ordinary
/// [RecordedActionStep]s, so shrinking and corpus replay include them. When
/// [initialPrefixes] is empty, the random sequence is the same as before.
///
/// When [artifactDir] is provided on IO platforms, writes a `running`
/// `manifest.json` before starting and finalizes the standard artifact bundle
/// (`manifest.json`, `report.json`, `report.md`, `properties.csv`, and
/// `counterexample.json` on failures) before returning or rethrowing.
Future<TemporalPropertyTestReport> temporalPropertyTest<VM>({
  required VM Function(Random rng, AsyncFuzzController fuzz) create,
  required List<PbtAction<VM>> actions,
  FutureOr<void> Function(VM vm)? dispose,
  int runs = 100,
  int maxSteps = 25,
  int? seed,
  AsyncInterleavingMode interleaving = AsyncInterleavingMode.mixed,
  double asyncErrorProbability = 0.25,
  bool drainBeforeCheck = true,
  bool checkQuiescence = true,
  bool shrink = true,
  List<String> requireTriggered = const [],
  List<List<int>> initialPrefixes = const [],
  String? artifactDir,
  String artifactName = 'TemporalPBT',
  Map<String, String> sourceHashes = const {},
}) async {
  Future<TemporalPropertyTestReport> execute() => runTemporalPropertyTest<VM>(
    create: create,
    actions: actions,
    dispose: dispose,
    runs: runs,
    maxSteps: maxSteps,
    seed: seed,
    interleaving: interleaving,
    asyncErrorProbability: asyncErrorProbability,
    drainBeforeCheck: drainBeforeCheck,
    checkQuiescence: checkQuiescence,
    shrink: shrink,
    requireTriggered: requireTriggered,
    initialPrefixes: initialPrefixes,
  );
  if (artifactDir == null) return execute();
  final res = await _executeGeneratorWithOptionalArtifacts<VM>(
    name: artifactName,
    artifactDir: artifactDir,
    sourceHashes: sourceHashes,
    throwOnFailure: true,
    execute: execute,
  );
  return res.report!;
}

/// Package-internal shared stateful PBT entrypoint supporting an optional
/// [InitialStateSpec].
Future<TemporalPropertyTestReport> runTemporalPropertyTest<VM>({
  required VM Function(Random rng, AsyncFuzzController fuzz) create,
  required List<PbtAction<VM>> actions,
  FutureOr<void> Function(VM vm)? dispose,
  int runs = 100,
  int maxSteps = 25,
  int? seed,
  AsyncInterleavingMode interleaving = AsyncInterleavingMode.mixed,
  double asyncErrorProbability = 0.25,
  bool drainBeforeCheck = true,
  bool checkQuiescence = true,
  bool shrink = true,
  List<String> requireTriggered = const [],
  List<List<int>> initialPrefixes = const [],
  InitialStateSpec<VM>? initialStateSpec,
}) async {
  assert(runs > 0, 'runs must be positive');
  assert(maxSteps > 0, 'maxSteps must be positive');
  assert(actions.isNotEmpty, 'actions must not be empty');
  validateTemporalPrefixes(initialPrefixes, actions.length);

  final effectiveSeed =
      seed ?? DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  final masterRng = Random(effectiveSeed);
  final aggregatedCoverage = <String, TemporalPropertyCoverage>{};
  final aggregatedActionStats = <String, PbtActionStats>{
    for (final a in actions) a.name: PbtActionStats(actionName: a.name),
  };
  final aggregatedClassifications = <String, int>{};
  final aggregatedTags = <String, Map<String, int>>{};
  var totalSteps = 0;
  final requiredCoverage = <({String monitor, String property}), bool>{};

  TemporalPropertyTestReport buildReport(int completedRuns) =>
      TemporalPropertyTestReport(
        seed: effectiveSeed,
        runsCompleted: completedRuns,
        totalSteps: totalSteps,
        coverage: Map<String, TemporalPropertyCoverage>.unmodifiable(
          aggregatedCoverage,
        ),
        actionStats: Map<String, PbtActionStats>.unmodifiable(
          aggregatedActionStats,
        ),
        classifications: Map<String, int>.unmodifiable(
          aggregatedClassifications,
        ),
        tags: Map<String, Map<String, int>>.unmodifiable({
          for (final entry in aggregatedTags.entries)
            entry.key: Map<String, int>.unmodifiable(entry.value),
        }),
      );

  for (var runIndex = 0; runIndex < runs; runIndex++) {
    final runSeed = masterRng.nextInt(0x7fffffff);
    final runRng = Random(runSeed);
    final createSeed = runRng.nextInt(0x7fffffff);

    final result = await _executeRun<VM>(
      createSeed: createSeed,
      runRng: runRng,
      create: create,
      actions: actions,
      dispose: dispose,
      maxSteps: maxSteps,
      interleaving: interleaving,
      asyncErrorProbability: asyncErrorProbability,
      drainBeforeCheck: drainBeforeCheck,
      checkQuiescence: checkQuiescence,
      initialPrefixes: initialPrefixes,
      initialStateSpec: initialStateSpec,
      initialStateSize: initialStateSpec?.initialStateSize,
    );

    totalSteps += result.steps.length;
    for (final entry in result.requiredCoverage.entries) {
      requiredCoverage[entry.key] =
          (requiredCoverage[entry.key] ?? false) || entry.value;
    }

    for (final entry in result.coverage.entries) {
      final existing = aggregatedCoverage.putIfAbsent(
        entry.key,
        () => TemporalPropertyCoverage(
          propertyName: entry.value.propertyName,
          propertyKind: entry.value.propertyKind,
        ),
      );
      existing.mergeFrom(entry.value);
    }
    for (final entry in result.actionStats.entries) {
      aggregatedActionStats
          .putIfAbsent(entry.key, () => PbtActionStats(actionName: entry.key))
          .mergeFrom(entry.value);
    }
    for (final entry in result.classifications.entries) {
      aggregatedClassifications[entry.key] =
          (aggregatedClassifications[entry.key] ?? 0) + entry.value;
    }
    for (final entry in result.tags.entries) {
      final bucket = aggregatedTags.putIfAbsent(
        entry.key,
        () => <String, int>{},
      );
      for (final tagEntry in entry.value.entries) {
        bucket[tagEntry.key] = (bucket[tagEntry.key] ?? 0) + tagEntry.value;
      }
    }

    if (result.violation != null) {
      final originalViolation = result.violation!;
      var minimalSteps = result.steps;
      var minimalViolation = originalViolation;
      final initSize = initialStateSpec?.initialStateSize;
      var minimalInitialPath = const <int>[];
      var minimalInitialDesc = initialStateSpec?.describeValue(
        createSeed,
        initSize!,
        const [],
      );

      if (shrink) {
        final shrunk = await _shrinkSteps<VM>(
          steps: minimalSteps,
          targetProperty: originalViolation.propertyName,
          targetMonitor: originalViolation.monitorName,
          createSeed: createSeed,
          create: create,
          actions: actions,
          dispose: dispose,
          drainBeforeCheck: drainBeforeCheck,
          checkQuiescence: checkQuiescence,
          initialStateSpec: initialStateSpec,
          initialStateSize: initSize,
        );
        minimalSteps = shrunk.steps;
        minimalInitialPath = shrunk.initialShrinkPath;
        minimalInitialDesc = shrunk.initialStateDescription;
        minimalViolation = shrunk.violation ?? originalViolation;
      }

      throw TemporalPropertyFailure(
        seed: effectiveSeed,
        createSeed: createSeed,
        runIndex: runIndex,
        originalStepCount: result.steps.length,
        minimalSteps: minimalSteps,
        violation: minimalViolation,
        initialShrinkPath: minimalInitialPath,
        initialStateSize: initSize,
        initialStateDescription: minimalInitialDesc,
        drainBeforeCheck: drainBeforeCheck,
        checkQuiescence: checkQuiescence,
        report: buildReport(runIndex + 1),
      );
    }
  }

  final finalReport = buildReport(runs);

  // Vacuity check: ensure required properties were actually exercised.
  checkTemporalVacuity(
    seed: effectiveSeed,
    requireTriggered: requireTriggered,
    requiredCoverage: requiredCoverage,
    aggregatedCoverage: aggregatedCoverage,
    report: finalReport,
  );

  return finalReport;
}

/// Evaluates global [requireTriggered] coverage and throws
/// [TemporalVacuityFailure] if any required property had zero triggers.
void checkTemporalVacuity({
  required int seed,
  required List<String> requireTriggered,
  required Map<({String monitor, String property}), bool> requiredCoverage,
  required Map<String, TemporalPropertyCoverage> aggregatedCoverage,
  required TemporalPropertyTestReport report,
}) {
  if (requireTriggered.isEmpty) return;
  final untriggered = <String>[];
  for (final propName in requireTriggered) {
    final matches = requiredCoverage.entries.where(
      (e) =>
          e.key.property == propName ||
          '${e.key.monitor}.${e.key.property}' == propName,
    );
    if (matches.isEmpty || matches.any((e) => !e.value)) {
      untriggered.add(propName);
    }
  }
  if (untriggered.isNotEmpty) {
    throw TemporalVacuityFailure(
      seed: seed,
      untriggeredProperties: untriggered,
      coverage: aggregatedCoverage,
      report: report,
    );
  }
}

/// Package-internal shard result returned by [runTemporalPropertyShard].
sealed class TemporalPropertyShardOutcome {
  /// Creates a stateful shard outcome.
  const TemporalPropertyShardOutcome();
}

/// Passing stateful shard statistics returned by [runTemporalPropertyShard].
final class TemporalPropertyShardPass extends TemporalPropertyShardOutcome {
  /// Partial report aggregated within this shard.
  final TemporalPropertyTestReport report;

  /// Per-(monitor, property) triggered flags observed within this shard.
  final Map<({String monitor, String property}), bool> requiredCoverage;

  /// Creates a passing stateful shard outcome.
  const TemporalPropertyShardPass({
    required this.report,
    required this.requiredCoverage,
  });
}

/// Failing stateful shard outcome returned by [runTemporalPropertyShard].
final class TemporalPropertyShardFailure extends TemporalPropertyShardOutcome {
  /// Failure containing shrunk steps and violation details.
  final TemporalPropertyFailure failure;

  /// Creates a failing stateful shard outcome.
  const TemporalPropertyShardFailure(this.failure);
}

/// Validates that every prefix entry in [initialPrefixes] indexes a valid
/// action in `[0, actionCount)`.
void validateTemporalPrefixes(
  List<List<int>> initialPrefixes,
  int actionCount,
) {
  for (final prefix in initialPrefixes) {
    for (final index in prefix) {
      if (index < 0 || index >= actionCount) {
        throw RangeError.range(
          index,
          0,
          actionCount - 1,
          'initialPrefixes',
          'Prefix action index is out of range',
        );
      }
    }
  }
}

/// Executes a contiguous shard `[startRunIndex, endRunIndex)` of stateful
/// temporal PBT trials with exact seed progression and early failure callback.
Future<TemporalPropertyShardOutcome> runTemporalPropertyShard<VM>({
  required VM Function(Random rng, AsyncFuzzController fuzz) create,
  required List<PbtAction<VM>> actions,
  FutureOr<void> Function(VM vm)? dispose,
  required int effectiveSeed,
  required int startRunIndex,
  required int endRunIndex,
  required int maxSteps,
  AsyncInterleavingMode interleaving = AsyncInterleavingMode.mixed,
  double asyncErrorProbability = 0.25,
  bool drainBeforeCheck = true,
  bool checkQuiescence = true,
  bool shrink = true,
  List<List<int>> initialPrefixes = const [],
  InitialStateSpec<VM>? initialStateSpec,
  void Function(int runIndex)? onFailureDetected,
}) async {
  validateTemporalPrefixes(initialPrefixes, actions.length);
  final masterRng = Random(effectiveSeed);
  for (var i = 0; i < startRunIndex; i++) {
    masterRng.nextInt(0x7fffffff);
  }

  final aggregatedCoverage = <String, TemporalPropertyCoverage>{};
  final aggregatedActionStats = <String, PbtActionStats>{
    for (final a in actions) a.name: PbtActionStats(actionName: a.name),
  };
  final aggregatedClassifications = <String, int>{};
  final aggregatedTags = <String, Map<String, int>>{};
  var totalSteps = 0;
  final requiredCoverage = <({String monitor, String property}), bool>{};

  TemporalPropertyTestReport buildReport(int completedRuns) =>
      TemporalPropertyTestReport(
        seed: effectiveSeed,
        runsCompleted: completedRuns,
        totalSteps: totalSteps,
        coverage: Map<String, TemporalPropertyCoverage>.unmodifiable(
          aggregatedCoverage,
        ),
        actionStats: Map<String, PbtActionStats>.unmodifiable(
          aggregatedActionStats,
        ),
        classifications: Map<String, int>.unmodifiable(
          aggregatedClassifications,
        ),
        tags: Map<String, Map<String, int>>.unmodifiable({
          for (final entry in aggregatedTags.entries)
            entry.key: Map<String, int>.unmodifiable(entry.value),
        }),
      );

  for (var runIndex = startRunIndex; runIndex < endRunIndex; runIndex++) {
    final runSeed = masterRng.nextInt(0x7fffffff);
    final runRng = Random(runSeed);
    final createSeed = runRng.nextInt(0x7fffffff);

    final result = await _executeRun<VM>(
      createSeed: createSeed,
      runRng: runRng,
      create: create,
      actions: actions,
      dispose: dispose,
      maxSteps: maxSteps,
      interleaving: interleaving,
      asyncErrorProbability: asyncErrorProbability,
      drainBeforeCheck: drainBeforeCheck,
      checkQuiescence: checkQuiescence,
      initialPrefixes: initialPrefixes,
      initialStateSpec: initialStateSpec,
      initialStateSize: initialStateSpec?.initialStateSize,
    );

    totalSteps += result.steps.length;
    for (final entry in result.requiredCoverage.entries) {
      requiredCoverage[entry.key] =
          (requiredCoverage[entry.key] ?? false) || entry.value;
    }
    for (final entry in result.coverage.entries) {
      final existing = aggregatedCoverage.putIfAbsent(
        entry.key,
        () => TemporalPropertyCoverage(
          propertyName: entry.value.propertyName,
          propertyKind: entry.value.propertyKind,
        ),
      );
      existing.mergeFrom(entry.value);
    }
    for (final entry in result.actionStats.entries) {
      aggregatedActionStats
          .putIfAbsent(entry.key, () => PbtActionStats(actionName: entry.key))
          .mergeFrom(entry.value);
    }
    for (final entry in result.classifications.entries) {
      aggregatedClassifications[entry.key] =
          (aggregatedClassifications[entry.key] ?? 0) + entry.value;
    }
    for (final entry in result.tags.entries) {
      final bucket = aggregatedTags.putIfAbsent(
        entry.key,
        () => <String, int>{},
      );
      for (final tagEntry in entry.value.entries) {
        bucket[tagEntry.key] = (bucket[tagEntry.key] ?? 0) + tagEntry.value;
      }
    }

    if (result.violation != null) {
      onFailureDetected?.call(runIndex);
      final originalViolation = result.violation!;
      var minimalSteps = result.steps;
      var minimalViolation = originalViolation;
      final initSize = initialStateSpec?.initialStateSize;
      var minimalInitialPath = const <int>[];
      var minimalInitialDesc = initialStateSpec?.describeValue(
        createSeed,
        initSize!,
        const [],
      );

      if (shrink) {
        final shrunk = await _shrinkSteps<VM>(
          steps: minimalSteps,
          targetProperty: originalViolation.propertyName,
          targetMonitor: originalViolation.monitorName,
          createSeed: createSeed,
          create: create,
          actions: actions,
          dispose: dispose,
          drainBeforeCheck: drainBeforeCheck,
          checkQuiescence: checkQuiescence,
          initialStateSpec: initialStateSpec,
          initialStateSize: initSize,
        );
        minimalSteps = shrunk.steps;
        minimalInitialPath = shrunk.initialShrinkPath;
        minimalInitialDesc = shrunk.initialStateDescription;
        minimalViolation = shrunk.violation ?? originalViolation;
      }

      return TemporalPropertyShardFailure(
        TemporalPropertyFailure(
          seed: effectiveSeed,
          createSeed: createSeed,
          runIndex: runIndex,
          originalStepCount: result.steps.length,
          minimalSteps: minimalSteps,
          violation: minimalViolation,
          initialShrinkPath: minimalInitialPath,
          initialStateSize: initSize,
          initialStateDescription: minimalInitialDesc,
          drainBeforeCheck: drainBeforeCheck,
          checkQuiescence: checkQuiescence,
          report: buildReport(runIndex - startRunIndex + 1),
        ),
      );
    }
  }

  return TemporalPropertyShardPass(
    report: buildReport(endRunIndex - startRunIndex),
    requiredCoverage: requiredCoverage,
  );
}

typedef _RunResult = ({
  List<RecordedPbtStep> steps,
  TemporalViolation? violation,
  Map<String, TemporalPropertyCoverage> coverage,
  Map<({String monitor, String property}), bool> requiredCoverage,
  Map<String, PbtActionStats> actionStats,
  Map<String, int> classifications,
  Map<String, Map<String, int>> tags,
});

/// Awaits [pending] returned by a [PbtAction], rejecting actions that appear
/// deadlocked waiting on pending [AsyncFuzzController] work or that never
/// complete.
///
/// Yields a small number of event-loop turns before declaring a controller
/// deadlock so ordinary non-controller `async` actions (such as
/// `await Future.value()`) succeed even while unrelated fuzz ops are pending.
Future<void> awaitBoundedPbtAction(
  FutureOr<void> pending,
  AsyncFuzzController fuzz,
  String actionName, {
  int fuzzDeadlockTurns = 4,
  int maxNonFuzzTurns = 500,
}) {
  if (pending is! Future<void>) return Future<void>.value();
  return _awaitBoundedPbtActionSlow(
    pending,
    fuzz,
    actionName,
    fuzzDeadlockTurns: fuzzDeadlockTurns,
    maxNonFuzzTurns: maxNonFuzzTurns,
  );
}

@pragma('vm:prefer-inline')
FutureOr<void> _awaitBoundedPbtActionFast(
  FutureOr<void> pending,
  AsyncFuzzController fuzz,
  String actionName,
) {
  if (pending is! Future<void>) return null;
  return _awaitBoundedPbtActionSlow(pending, fuzz, actionName);
}

@pragma('vm:never-inline')
Future<void> _awaitBoundedPbtActionSlow(
  Future<void> pending,
  AsyncFuzzController fuzz,
  String actionName, {
  int fuzzDeadlockTurns = 4,
  int maxNonFuzzTurns = 500,
}) async {
  var done = false;
  Object? error;
  StackTrace? stack;
  final observed = pending.then(
    (_) {
      done = true;
    },
    onError: (Object e, StackTrace st) {
      error = e;
      stack = st;
      done = true;
    },
  );
  var turns = 0;
  while (!done) {
    await Future<void>.delayed(Duration.zero);
    turns++;
    if (done) break;
    if (fuzz.hasPending && turns >= fuzzDeadlockTurns) {
      throw StateError(
        'Action $actionName returned a Future with pending fuzz operations; '
        'detach controller-driven work',
      );
    }
    if (turns >= maxNonFuzzTurns) {
      throw StateError(
        'Action $actionName returned a Future that did not complete after '
        '$maxNonFuzzTurns event-loop turns',
      );
    }
  }
  await observed;
  if (error != null) Error.throwWithStackTrace(error!, stack!);
}

Future<_RunResult> _executeRun<VM>({
  required int createSeed,
  Random? runRng,
  List<RecordedPbtStep>? replaySteps,
  required VM Function(Random rng, AsyncFuzzController fuzz) create,
  required List<PbtAction<VM>> actions,
  required FutureOr<void> Function(VM vm)? dispose,
  int maxSteps = 1,
  AsyncInterleavingMode interleaving = AsyncInterleavingMode.mixed,
  double asyncErrorProbability = 0.25,
  required bool drainBeforeCheck,
  required bool checkQuiescence,
  List<List<int>> initialPrefixes = const [],
  InitialStateSpec<VM>? initialStateSpec,
  int? initialStateSize,
  List<int> initialShrinkPath = const [],
}) async {
  if (actions.map((a) => a.name).toSet().length != actions.length) {
    throw StateError('PBT action names must be unique');
  }
  final steps = <RecordedPbtStep>[];
  final fuzz = AsyncFuzzController();
  final stats = <String, PbtActionStats>{
    for (final a in actions) a.name: PbtActionStats(actionName: a.name),
  };
  final classifications = <String, int>{};
  final tags = <String, Map<String, int>>{};

  final managed = await TemporalTestZone.runManaged<void>(() async {
    final session = TemporalTestZone.current!;
    final runCompleter = Completer<void>();
    unawaited(
      runZonedGuarded(
        () async {
          VM? vm;
          var created = false;
          try {
            final instance = initialStateSpec != null
                ? initialStateSpec.createInstance(
                    createSeed,
                    initialStateSize ?? initialStateSpec.initialStateSize,
                    initialShrinkPath,
                    fuzz,
                  )
                : create(Random(createSeed), fuzz);
            vm = instance;
            created = true;
            await AsyncFuzzController.flushMicrotasks();

            void onClassify(String label) {
              classifications[label] = (classifications[label] ?? 0) + 1;
            }

            void onTag(String category, String value) {
              final bucket = tags.putIfAbsent(category, () => <String, int>{});
              bucket[value] = (bucket[value] ?? 0) + 1;
            }

            FutureOr<void> runStep(RecordedPbtStep step) =>
                executeRecordedPbtStep<VM>(
                  instance: instance,
                  actions: actions,
                  fuzz: fuzz,
                  step: step,
                  stats: stats,
                  onClassify: onClassify,
                  onTag: onTag,
                );

            if (replaySteps == null &&
                initialPrefixes.isNotEmpty &&
                session.violations.isEmpty) {
              final rng = runRng!;
              final prefix =
                  initialPrefixes[rng.nextInt(initialPrefixes.length)];
              for (final actionIndex in prefix) {
                if (session.violations.isNotEmpty) break;
                final action = actions[actionIndex];
                final stat = stats[action.name]!;
                stat.attempts++;
                if (!action.isEnabled(instance)) {
                  stat.guardBlocked++;
                  break;
                }
                final step = _recordActionStep(
                  actionIndex: actionIndex,
                  action: action,
                  stepSeed: rng.nextInt(0x7fffffff),
                );
                steps.add(step);
                final res = runStep(step);
                if (res is Future<void>) await res;
                if (session.violations.isNotEmpty) break;
                const yieldStep = RecordedYieldStep();
                steps.add(yieldStep);
                final yieldRes = runStep(yieldStep);
                if (yieldRes is Future<void>) await yieldRes;
              }
            }

            final budget =
                replaySteps?.length ?? (1 + runRng!.nextInt(maxSteps));
            var yieldNext = false;
            for (var i = 0; i < budget || yieldNext; i++) {
              if (session.violations.isNotEmpty) break;
              RecordedPbtStep step;
              if (replaySteps != null) {
                step = replaySteps[i];
              } else if (yieldNext) {
                i--;
                yieldNext = false;
                step = const RecordedYieldStep();
              } else {
                final picked = pickNextRandomPbtStep<VM>(
                  instance: instance,
                  actions: actions,
                  fuzz: fuzz,
                  interleaving: interleaving,
                  asyncErrorProbability: asyncErrorProbability,
                  rng: runRng!,
                  stats: stats,
                );
                if (picked == null) break;
                step = picked.step;
                yieldNext = picked.scheduleYield;
              }
              steps.add(step);
              final stepRes = runStep(step);
              if (stepRes is Future<void>) await stepRes;
            }

            if (session.violations.isEmpty && drainBeforeCheck) {
              await fuzz.drainAll(
                stopWhen: () => session.violations.isNotEmpty,
              );
            }
            if (session.violations.isEmpty && checkQuiescence) {
              session.checkAllQuiescence();
            }
          } catch (err, st) {
            if (!runCompleter.isCompleted) {
              runCompleter.completeError(err, st);
            }
          } finally {
            try {
              if (created && dispose != null) {
                await dispose(vm as VM);
                await AsyncFuzzController.flushMicrotasks();
              }
            } catch (err, st) {
              if (!runCompleter.isCompleted) {
                runCompleter.completeError(err, st);
              }
            } finally {
              session.disposeAllMonitors();
            }
            if (!runCompleter.isCompleted) {
              runCompleter.complete();
            }
          }
        },
        (Object error, StackTrace stack) {
          session.reportViolation(
            TemporalViolation.fromSnapshots(
              monitorName: 'TemporalPBT',
              propertyName: 'unhandledAsyncError',
              propertyKind: 'UnhandledError',
              formulaDescription: 'no unhandled async errors',
              reason: 'Unhandled async error from detached action: $error',
              stepIndex: steps.length,
              trace: const [],
            ),
          );
        },
      ),
    );
    await runCompleter.future;
  });

  final session = managed.session;
  final requiredCoverage = <({String monitor, String property}), bool>{};
  for (final entry in session.coverageByMonitor().entries) {
    for (final cov in entry.value.entries) {
      final key = (monitor: entry.key.name, property: cov.key);
      // Equal monitor names must not hide a vacuous monitor in a trial.
      requiredCoverage[key] =
          (requiredCoverage[key] ?? true) && cov.value.wasTriggered;
    }
  }
  return (
    steps: steps,
    violation: session.violations.isEmpty ? null : session.violations.first,
    coverage: session.aggregateCoverage(),
    requiredCoverage: requiredCoverage,
    actionStats: stats,
    classifications: classifications,
    tags: tags,
  );
}

Future<TemporalViolation?> _replaySteps<VM>({
  required List<RecordedPbtStep> steps,
  required int createSeed,
  required VM Function(Random rng, AsyncFuzzController fuzz) create,
  required List<PbtAction<VM>> actions,
  required FutureOr<void> Function(VM vm)? dispose,
  required bool drainBeforeCheck,
  required bool checkQuiescence,
  InitialStateSpec<VM>? initialStateSpec,
  int? initialStateSize,
  List<int> initialShrinkPath = const [],
}) async => (await _executeRun<VM>(
  createSeed: createSeed,
  replaySteps: steps,
  create: create,
  actions: actions,
  dispose: dispose,
  drainBeforeCheck: drainBeforeCheck,
  checkQuiescence: checkQuiescence,
  initialStateSpec: initialStateSpec,
  initialStateSize: initialStateSize,
  initialShrinkPath: initialShrinkPath,
)).violation;

/// DDMin + single-step + fixpoint Rose-tree shrinking that minimizes [steps],
/// optional generated initial state, and `PbtAction.withInput` payloads while
/// preserving the exact [targetProperty] violation.
Future<
  ({
    List<RecordedPbtStep> steps,
    List<int> initialShrinkPath,
    String? initialStateDescription,
    TemporalViolation? violation,
  })
>
_shrinkSteps<VM>({
  required List<RecordedPbtStep> steps,
  required String targetProperty,
  required String targetMonitor,
  required int createSeed,
  required VM Function(Random rng, AsyncFuzzController fuzz) create,
  required List<PbtAction<VM>> actions,
  required FutureOr<void> Function(VM vm)? dispose,
  required bool drainBeforeCheck,
  required bool checkQuiescence,
  InitialStateSpec<VM>? initialStateSpec,
  int? initialStateSize,
}) async {
  var current = List<RecordedPbtStep>.of(steps);
  var currentInitialPath = const <int>[];
  final effectiveInitSize =
      initialStateSize ?? initialStateSpec?.initialStateSize;
  var currentInitialDesc = initialStateSpec?.describeValue(
    createSeed,
    effectiveInitSize!,
    currentInitialPath,
  );
  TemporalViolation? bestViolation;

  Future<bool> reproduces(
    List<RecordedPbtStep> candidate, {
    List<int>? candidateInitialPath,
    bool catchErrors = true,
  }) async {
    try {
      final v = await _replaySteps<VM>(
        steps: candidate,
        createSeed: createSeed,
        create: create,
        actions: actions,
        dispose: dispose,
        drainBeforeCheck: drainBeforeCheck,
        checkQuiescence: checkQuiescence,
        initialStateSpec: initialStateSpec,
        initialStateSize: effectiveInitSize,
        initialShrinkPath: candidateInitialPath ?? currentInitialPath,
      );
      if (v != null &&
          v.propertyName == targetProperty &&
          v.monitorName == targetMonitor) {
        bestViolation = v;
        return true;
      }
      return false;
    } catch (_) {
      if (!catchErrors) rethrow;
      return false;
    }
  }

  if (!await reproduces(current, catchErrors: false)) {
    throw StateError(
      'Recorded counterexample does not reproduce '
      '$targetMonitor.$targetProperty',
    );
  }

  // Phase 1: DDMin chunk removal.
  var chunkCount = 2;
  while (current.length >= 2 && chunkCount <= current.length) {
    final chunkSize = (current.length / chunkCount).ceil();
    var reduced = false;
    for (var start = 0; start < current.length; start += chunkSize) {
      final end = min(start + chunkSize, current.length);
      final candidate = <RecordedPbtStep>[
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

  Future<List<RecordedPbtStep>> removeRedundantSteps(
    List<RecordedPbtStep> input,
  ) async {
    var result = List<RecordedPbtStep>.of(input);
    var changed = true;
    while (changed && result.isNotEmpty) {
      changed = false;
      for (var i = result.length - 1; i >= 0; i--) {
        final candidate = List<RecordedPbtStep>.of(result)..removeAt(i);
        if (await reproduces(candidate)) {
          result = candidate;
          changed = true;
          break;
        }
      }
    }
    return result;
  }

  // Phase 1b + Phase 2 fixpoint loop: shrinks initial state, removes
  // guard-disabled dead steps, and shrinks coupled payloads jointly.
  const maxValueShrinkSteps = 100;
  const maxFixpointPasses = 6;
  var settled = false;
  for (var pass = 0; pass < maxFixpointPasses; pass++) {
    current = await removeRedundantSteps(current);

    var shrankAny = false;
    if (initialStateSpec != null) {
      final shrunkInit = await initialStateSpec.shrinkInitialState(
        createSeed: createSeed,
        size: effectiveInitSize!,
        currentPath: currentInitialPath,
        reproduces: (candidatePath) =>
            reproduces(current, candidateInitialPath: candidatePath),
        maxSteps: maxValueShrinkSteps,
      );
      if (shrunkInit.shrank) {
        currentInitialPath = shrunkInit.shrinkPath;
        currentInitialDesc = shrunkInit.description;
        shrankAny = true;
      }
    }

    for (var i = 0; i < current.length; i++) {
      final step = current[i];
      if (step is! RecordedInputStep) continue;
      final action = _findActionForStep(
        actions,
        step.actionIndex,
        step.actionName,
      );
      final spec = action?._inputSpec;
      if (action == null || spec == null) continue;
      final shrunkStep = await spec.shrinkStep(
        step: step,
        actionName: action.name,
        reproduces: (candidateStep) {
          final candidate = List<RecordedPbtStep>.of(current);
          candidate[i] = candidateStep;
          return reproduces(candidate);
        },
        maxSteps: maxValueShrinkSteps,
      );
      if (shrunkStep.shrinkPath.length != step.shrinkPath.length ||
          shrunkStep.description != step.description) {
        shrankAny = true;
      }
      current[i] = shrunkStep;
    }

    if (!shrankAny) {
      settled = true;
      break;
    }
  }
  if (!settled) {
    current = await removeRedundantSteps(current);
  }

  return (
    steps: current,
    initialShrinkPath: currentInitialPath,
    initialStateDescription: currentInitialDesc,
    violation: bestViolation,
  );
}

RecordedPbtStep _recordActionStep<VM>({
  required int actionIndex,
  required PbtAction<VM> action,
  required int stepSeed,
}) {
  final spec = action._inputSpec;
  if (spec == null) {
    return RecordedActionStep(
      actionIndex: actionIndex,
      actionName: action.name,
      stepSeed: stepSeed,
      description: action.name,
    );
  }
  return RecordedInputStep(
    actionIndex: actionIndex,
    actionName: action.name,
    stepSeed: stepSeed,
    inputSize: spec.inputSize,
    shrinkPath: const [],
    description: '${action.name}(${spec.describeValue(stepSeed, const [])})',
  );
}

PbtAction<VM>? _findActionForStep<VM>(
  List<PbtAction<VM>> actions,
  int actionIndex,
  String? actionName,
) {
  if (actionName != null) {
    for (final a in actions) {
      if (a.name == actionName) return a;
    }
    return null;
  }
  if (actionIndex >= 0 && actionIndex < actions.length) {
    return actions[actionIndex];
  }
  return null;
}

abstract interface class _InputActionSpec<VM> {
  int get inputSize;

  FutureOr<void> executeStep(
    VM vm,
    PbtContext ctx,
    int stepSeed,
    int inputSize,
    List<int> shrinkPath,
  );

  String describeValue(int stepSeed, List<int> shrinkPath);

  Future<RecordedInputStep> shrinkStep({
    required RecordedInputStep step,
    required String actionName,
    required Future<bool> Function(RecordedInputStep candidate) reproduces,
    required int maxSteps,
  });
}

final class _TypedInputSpec<VM, A> implements _InputActionSpec<VM> {
  final Gen<A> input;
  final FutureOr<void> Function(VM vm, A input, PbtContext ctx) run;
  @override
  final int inputSize;

  const _TypedInputSpec(this.input, this.run, this.inputSize);

  ShrinkTree<A> _resolveTree(int stepSeed, int size, List<int> shrinkPath) {
    var node = input.generate(
      Random(_splitInputStepSeed(stepSeed).inputSeed),
      size: size,
    );
    for (final idx in shrinkPath) {
      node = node.children.elementAt(idx);
    }
    return node;
  }

  @override
  FutureOr<void> executeStep(
    VM vm,
    PbtContext ctx,
    int stepSeed,
    int size,
    List<int> shrinkPath,
  ) => run(vm, _resolveTree(stepSeed, size, shrinkPath).value, ctx);

  @override
  String describeValue(int stepSeed, List<int> shrinkPath) =>
      '${_resolveTree(stepSeed, inputSize, shrinkPath).value}';

  @override
  Future<RecordedInputStep> shrinkStep({
    required RecordedInputStep step,
    required String actionName,
    required Future<bool> Function(RecordedInputStep candidate) reproduces,
    required int maxSteps,
  }) async {
    var node = _resolveTree(step.stepSeed, step.inputSize, step.shrinkPath);
    final path = List<int>.of(step.shrinkPath);
    var currentStep = step;
    var stepsUsed = 0;
    while (stepsUsed < maxSteps) {
      var childIdx = 0;
      var advanced = false;
      for (final child in node.children) {
        final nextPath = List<int>.unmodifiable([...path, childIdx]);
        final candidate = RecordedInputStep(
          actionIndex: step.actionIndex,
          actionName: step.actionName,
          stepSeed: step.stepSeed,
          inputSize: step.inputSize,
          shrinkPath: nextPath,
          description: '$actionName(${child.value})',
        );
        if (await reproduces(candidate)) {
          node = child;
          path.add(childIdx);
          currentStep = candidate;
          stepsUsed++;
          advanced = true;
          break;
        }
        childIdx++;
      }
      if (!advanced) break;
    }
    return currentStep;
  }
}

({int inputSeed, int ctxSeed}) _splitInputStepSeed(int stepSeed) {
  final split = Random(stepSeed);
  return (
    inputSeed: split.nextInt(0x7fffffff),
    ctxSeed: split.nextInt(0x7fffffff),
  );
}

int _pickWeighted<VM>(
  List<int> enabledIndices,
  List<PbtAction<VM>> actions,
  int totalWeight,
  Random rng,
) {
  var roll = rng.nextInt(totalWeight);
  for (final idx in enabledIndices) {
    roll -= actions[idx].weight;
    if (roll < 0) return idx;
  }
  return enabledIndices.last;
}

/// Package-internal helper creating a [RecordedPbtStep] for [action].
RecordedPbtStep recordPbtActionStep<VM>({
  required int actionIndex,
  required PbtAction<VM> action,
  required int stepSeed,
}) => _recordActionStep(
  actionIndex: actionIndex,
  action: action,
  stepSeed: stepSeed,
);

/// Package-internal helper resolving a recorded step's target [PbtAction].
PbtAction<VM> resolveRecordedPbtAction<VM>(
  List<PbtAction<VM>> actions,
  int actionIndex,
  String? actionName,
  String description, {
  bool isInputStep = false,
}) {
  if (actionName != null) {
    final matches = actions.where((a) => a.name == actionName).toList();
    if (matches.length != 1) {
      throw StateError('Missing or ambiguous corpus action: $actionName');
    }
    return matches.single;
  }
  if (actionIndex < 0 || actionIndex >= actions.length) {
    throw StateError(
      'Incompatible legacy corpus action: $description at $actionIndex',
    );
  }
  final expectedName = actions[actionIndex].name;
  final matchesLegacy =
      description == expectedName ||
      (isInputStep && description.startsWith('$expectedName('));
  if (!matchesLegacy) {
    throw StateError(
      'Incompatible legacy corpus action: $description at $actionIndex',
    );
  }
  return actions[actionIndex];
}

void _noopClassify(String _) {}

void _noopTag(String _, String _) {}

/// Package-internal helper executing one [RecordedPbtStep] against [instance].
@pragma('vm:prefer-inline')
FutureOr<void> executeRecordedPbtStep<VM>({
  required VM instance,
  required List<PbtAction<VM>> actions,
  required AsyncFuzzController fuzz,
  required RecordedPbtStep step,
  Map<String, PbtActionStats>? stats,
  Map<String, int>? classifications,
  Map<String, Map<String, int>>? tags,
  void Function(String label)? onClassify,
  void Function(String category, String value)? onTag,
}) {
  PbtContext buildStepContext(int stepSeed) => PbtContext(
    rng: Random(stepSeed),
    fuzz: fuzz,
    onClassify:
        onClassify ??
        (classifications != null
            ? (label) {
                classifications[label] = (classifications[label] ?? 0) + 1;
              }
            : _noopClassify),
    onTag:
        onTag ??
        (tags != null
            ? (category, value) {
                final bucket = tags.putIfAbsent(
                  category,
                  () => <String, int>{},
                );
                bucket[value] = (bucket[value] ?? 0) + 1;
              }
            : _noopTag),
  );

  switch (step) {
    case RecordedActionStep(
      :final actionIndex,
      :final actionName,
      :final stepSeed,
    ):
      final action = resolveRecordedPbtAction(
        actions,
        actionIndex,
        actionName,
        step.description,
      );
      if (!action.isEnabled(instance)) return null;
      if (stats != null) stats[action.name]!.executed++;
      return _awaitBoundedPbtActionFast(
        action.execute(instance, buildStepContext(stepSeed)),
        fuzz,
        action.name,
      );
    case RecordedInputStep(
      :final actionIndex,
      :final actionName,
      :final stepSeed,
      :final inputSize,
      :final shrinkPath,
    ):
      final action = resolveRecordedPbtAction(
        actions,
        actionIndex,
        actionName,
        step.description,
        isInputStep: true,
      );
      if (!action.isEnabled(instance)) return null;
      final spec = action._inputSpec;
      if (spec == null) {
        throw StateError(
          'Action ${action.name} has no Gen input binding for '
          'RecordedInputStep',
        );
      }
      if (stats != null) stats[action.name]!.executed++;
      final splitSeed = _splitInputStepSeed(stepSeed);
      return _awaitBoundedPbtActionFast(
        spec.executeStep(
          instance,
          buildStepContext(splitSeed.ctxSeed),
          stepSeed,
          inputSize,
          shrinkPath,
        ),
        fuzz,
        action.name,
      );
    case RecordedCompletePendingStep(:final pendingIndex, :final asError):
      fuzz.completeAt(pendingIndex, asError: asError);
      return null;
    case RecordedYieldStep():
      return AsyncFuzzController.flushMicrotasks();
  }
}

/// Package-internal helper selecting the next action or async completion step.
({RecordedPbtStep step, bool scheduleYield})? pickNextRandomPbtStep<VM>({
  required VM instance,
  required List<PbtAction<VM>> actions,
  required AsyncFuzzController fuzz,
  required AsyncInterleavingMode interleaving,
  required double asyncErrorProbability,
  required Random rng,
  Map<String, PbtActionStats>? stats,
}) {
  final complete =
      fuzz.hasPending &&
      switch (interleaving) {
        AsyncInterleavingMode.sequential => true,
        AsyncInterleavingMode.concurrent => rng.nextDouble() < 0.45,
        AsyncInterleavingMode.mixed => rng.nextDouble() < 0.55,
      };
  final enabled = <int>[];
  var weight = 0;
  if (!complete) {
    for (var j = 0; j < actions.length; j++) {
      final action = actions[j];
      if (stats != null) stats[action.name]!.attempts++;
      if (action.isEnabled(instance)) {
        enabled.add(j);
        weight += action.weight;
      } else {
        if (stats != null) stats[action.name]!.guardBlocked++;
      }
    }
  }
  if (complete || (enabled.isEmpty && fuzz.hasPending)) {
    final index = complete ? rng.nextInt(fuzz.pendingCount) : 0;
    final asError = complete && rng.nextDouble() < asyncErrorProbability;
    return (
      step: RecordedCompletePendingStep(
        pendingIndex: index,
        asError: asError,
        description: 'complete(#$index${asError ? " [error]" : ""})',
      ),
      scheduleYield: false,
    );
  }
  if (enabled.isEmpty) {
    return null;
  }
  final index = _pickWeighted(enabled, actions, weight, rng);
  return (
    step: _recordActionStep(
      actionIndex: index,
      action: actions[index],
      stepSeed: rng.nextInt(0x7fffffff),
    ),
    scheduleYield:
        interleaving == AsyncInterleavingMode.sequential ||
        (interleaving == AsyncInterleavingMode.mixed && rng.nextBool()),
  );
}
