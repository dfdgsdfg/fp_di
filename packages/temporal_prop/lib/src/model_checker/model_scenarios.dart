import 'dart:convert';

import '../pbt/artifact_bundle.dart';
import '../pbt/artifact_writer.dart';
import 'model_checker.dart';
import 'model_spec.dart';

/// Expected outcome for one [ModelScenario] inside a verification matrix.
sealed class ModelExpectation {
  /// Creates a scenario expectation.
  const ModelExpectation();

  /// Human-readable description of this expectation.
  String describe();

  /// Expects complete model checking with `passed == true`.
  const factory ModelExpectation.pass({
    bool allowTruncated,
    bool allowConstrained,
    List<String> requireWitnesses,
  }) = ExpectPass;

  /// Expects an invariant violation for [propertyName].
  factory ModelExpectation.violatesInvariant(String propertyName) =>
      ExpectViolation(
        propertyName: propertyName,
        violationKind: 'Invariant',
        requireLasso: false,
      );

  /// Expects a transition violation for [propertyName].
  factory ModelExpectation.violatesTransition(String propertyName) =>
      ExpectViolation(
        propertyName: propertyName,
        violationKind: 'Transition',
        requireLasso: false,
      );

  /// Expects a liveness violation with a closed Lasso counterexample.
  const factory ModelExpectation.violatesLiveness(
    String propertyName, {
    bool requireLasso,
  }) = ExpectViolation._liveness;

  /// Expects a deadlock violation (`violationKind == 'Deadlock'`).
  const factory ModelExpectation.violatesDeadlock() = ExpectDeadlock;

  /// Expects [witnessName] to record a non-empty reachable trace.
  const factory ModelExpectation.reachesWitness(
    String witnessName, {
    bool requireSafetyPass,
    bool allowTruncated,
  }) = ExpectWitness;
}

/// Expectation that [ModelChecker.verify] completes with `passed == true`.
final class ExpectPass extends ModelExpectation {
  /// Whether truncated passes (`maxStates`/`maxDepth` exhausted) count.
  final bool allowTruncated;

  /// Whether constraint-pruned passes (`stateConstraint`/`actionConstraint`)
  /// count.
  final bool allowConstrained;

  /// Optional list of [ModelWitness] names that must also be reached.
  final List<String> requireWitnesses;

  /// Creates an [ExpectPass] contract.
  const ExpectPass({
    this.allowTruncated = false,
    this.allowConstrained = false,
    this.requireWitnesses = const [],
  });

  @override
  String describe() {
    final suffix = requireWitnesses.isEmpty
        ? ''
        : ', witnesses=${requireWitnesses.join(', ')}';
    return 'pass(allowTruncated=$allowTruncated, '
        'allowConstrained=$allowConstrained$suffix)';
  }
}

/// Expectation that [ModelChecker.verify] fails on [propertyName].
final class ExpectViolation extends ModelExpectation {
  /// Expected name of the violated property.
  final String propertyName;

  /// Optional expected `violationKind` (such as `'Invariant'`, `'Transition'`,
  /// `'LeadsTo'`, `'Eventually'`).
  final String? violationKind;

  /// Whether a valid liveness Lasso loop index is required.
  final bool requireLasso;

  final List<String>? _allowedViolationKinds;

  /// Creates an [ExpectViolation] contract.
  const ExpectViolation({
    required this.propertyName,
    this.violationKind,
    this.requireLasso = false,
  }) : _allowedViolationKinds = null;

  const ExpectViolation._liveness(this.propertyName, {this.requireLasso = true})
    : violationKind = null,
      _allowedViolationKinds = const ['LeadsTo', 'Eventually'];

  @override
  String describe() {
    final kind = violationKind == null ? '' : ' ($violationKind)';
    final lasso = requireLasso ? ' [lasso]' : '';
    return 'violates($propertyName$kind)$lasso';
  }
}

/// Expectation that [ModelChecker.verify] fails with a `Deadlock` violation.
final class ExpectDeadlock extends ModelExpectation {
  /// Creates an [ExpectDeadlock] contract.
  const ExpectDeadlock();

  @override
  String describe() => 'violatesDeadlock';
}

/// Expectation that [ModelChecker.verify] finds a shortest BFS witness trace
/// for [witnessName].
final class ExpectWitness extends ModelExpectation {
  /// Name of the [ModelWitness] expected in `result.witnesses`.
  final String witnessName;

  /// Whether all safety and liveness checks must also pass.
  final bool requireSafetyPass;

  /// Whether truncated exploration passes when [requireSafetyPass] is `true`.
  final bool allowTruncated;

  /// Creates an [ExpectWitness] contract.
  const ExpectWitness(
    this.witnessName, {
    this.requireSafetyPass = true,
    this.allowTruncated = false,
  });

  @override
  String describe() =>
      'reachesWitness($witnessName, requireSafetyPass=$requireSafetyPass)';
}

/// Named scenario entry in a Pass / Negative-control / Witness matrix.
final class ModelScenario<S> {
  /// Unique display name identifying this scenario.
  final String name;

  /// Builder returning the [TemporalModel] checked for this scenario.
  final TemporalModel<S> Function() buildModel;

  /// Expected verification outcome for this scenario.
  final ModelExpectation expectation;

  /// Optional per-scenario `ModelChecker.maxStates` override.
  final int? maxStates;

  /// Optional per-scenario `ModelChecker.maxDepth` override.
  final int? maxDepth;

  /// Optional human-readable rationale for this scenario.
  final String? description;

  /// Creates a [ModelScenario].
  const ModelScenario({
    required this.name,
    required this.buildModel,
    required this.expectation,
    this.maxStates,
    this.maxDepth,
    this.description,
  });

  /// Creates a positive conformance scenario expecting `passed == true`.
  factory ModelScenario.pass({
    required String name,
    required TemporalModel<S> Function() buildModel,
    bool allowTruncated = false,
    bool allowConstrained = false,
    List<String> requireWitnesses = const [],
    int? maxStates,
    int? maxDepth,
    String? description,
  }) => ModelScenario<S>(
    name: name,
    buildModel: buildModel,
    expectation: ModelExpectation.pass(
      allowTruncated: allowTruncated,
      allowConstrained: allowConstrained,
      requireWitnesses: requireWitnesses,
    ),
    maxStates: maxStates,
    maxDepth: maxDepth,
    description: description,
  );

  /// Creates a negative-control scenario expecting a specific failure.
  factory ModelScenario.negative({
    required String name,
    required TemporalModel<S> Function() buildModel,
    required ModelExpectation expectation,
    int? maxStates,
    int? maxDepth,
    String? description,
  }) => ModelScenario<S>(
    name: name,
    buildModel: buildModel,
    expectation: expectation,
    maxStates: maxStates,
    maxDepth: maxDepth,
    description: description,
  );

  /// Creates a reachability witness scenario expecting [witnessName].
  factory ModelScenario.witness({
    required String name,
    required TemporalModel<S> Function() buildModel,
    required String witnessName,
    bool requireSafetyPass = true,
    bool allowTruncated = false,
    int? maxStates,
    int? maxDepth,
    String? description,
  }) => ModelScenario<S>(
    name: name,
    buildModel: buildModel,
    expectation: ModelExpectation.reachesWitness(
      witnessName,
      requireSafetyPass: requireSafetyPass,
      allowTruncated: allowTruncated,
    ),
    maxStates: maxStates,
    maxDepth: maxDepth,
    description: description,
  );
}

/// Evaluation result pairing one [ModelScenario] with its [ModelCheckResult].
final class ModelScenarioOutcome<S> {
  /// Name of the checked [ModelScenario].
  final String scenarioName;

  /// Expectation contract evaluated for this scenario.
  final ModelExpectation expectation;

  /// Raw [ModelCheckResult] produced by `ModelChecker.verify`.
  final ModelCheckResult<S> result;

  /// Whether [result] satisfied [expectation].
  final bool matched;

  /// Explanation when [matched] is `false`, or `null` when satisfied.
  final String? mismatchReason;

  /// Creates a scenario outcome.
  const ModelScenarioOutcome({
    required this.scenarioName,
    required this.expectation,
    required this.result,
    required this.matched,
    this.mismatchReason,
  });

  /// Serializes this outcome to a JSON-compatible summary map.
  Map<String, Object?> toJson() => <String, Object?>{
    'scenarioName': scenarioName,
    'modelName': result.modelName,
    'expectation': expectation.describe(),
    'matched': matched,
    if (mismatchReason != null) 'mismatchReason': mismatchReason,
    'passed': result.passed,
    'truncated': result.truncated,
    'constrained': result.constrained,
    'statesExplored': result.statesExplored,
    'transitionsExplored': result.transitionsExplored,
    'maxDepthReached': result.maxDepthReached,
    if (result.violatedProperty != null)
      'violatedProperty': result.violatedProperty,
    if (result.violationKind != null) 'violationKind': result.violationKind,
    if (result.lassoLoopStartIndex != null)
      'lassoLoopStartIndex': result.lassoLoopStartIndex,
    'witnesses': <String, int>{
      for (final entry in result.witnesses.entries)
        entry.key: entry.value.length,
    },
  };

  /// Formats a concise one-line summary of this scenario outcome.
  String formatSummary() {
    final status = matched ? 'OK' : 'MISMATCH';
    final detail = mismatchReason ?? result.formatReport().trim();
    return '[$status] $scenarioName (expected ${expectation.describe()}) -> '
        '$detail';
  }
}

/// Evaluates whether [result] satisfies [expectation] for [scenarioName].
ModelScenarioOutcome<S> evaluateModelExpectation<S>({
  required String scenarioName,
  required ModelExpectation expectation,
  required ModelCheckResult<S> result,
}) {
  String? mismatch;

  switch (expectation) {
    case ExpectPass(
      :final allowTruncated,
      :final allowConstrained,
      :final requireWitnesses,
    ):
      if (!result.passed) {
        mismatch =
            'Expected pass, but violated ${result.violatedProperty} '
            '(${result.violationKind}): ${result.reason}';
      } else if (!allowTruncated && result.truncated) {
        mismatch =
            'Expected complete exploration, but hit truncation limits '
            '(states=${result.statesExplored}, '
            'maxDepth=${result.maxDepthReached})';
      } else if (!allowConstrained && result.constrained) {
        mismatch =
            'Expected unconstrained exploration, but constraints pruned '
            'reachable states or transitions';
      } else {
        final missing = [
          for (final w in requireWitnesses)
            if (result.witnesses[w] == null || result.witnesses[w]!.isEmpty) w,
        ];
        if (missing.isNotEmpty) {
          mismatch = 'Missing required witness trace(s): ${missing.join(', ')}';
        }
      }
    case ExpectViolation(
      :final propertyName,
      :final violationKind,
      :final _allowedViolationKinds,
      :final requireLasso,
    ):
      if (result.passed) {
        mismatch =
            'Expected violation of $propertyName, but verification passed';
      } else if (result.violatedProperty != propertyName) {
        mismatch =
            'Expected violation of "$propertyName", but violated '
            '"${result.violatedProperty}" (${result.violationKind})';
      } else if (violationKind != null &&
          result.violationKind != violationKind) {
        mismatch =
            'Expected violationKind "$violationKind", but got '
            '"${result.violationKind}"';
      } else if (_allowedViolationKinds != null &&
          !_allowedViolationKinds.contains(result.violationKind)) {
        mismatch =
            'Expected liveness violationKind '
            '(${_allowedViolationKinds.join(' or ')}), but got '
            '"${result.violationKind}"';
      } else if (result.counterexample.isEmpty) {
        mismatch = 'Counterexample trace was empty';
      } else if (requireLasso && result.lassoLoopStartIndex == null) {
        mismatch =
            'Expected closed Lasso counterexample, but loop index was null';
      }
    case ExpectDeadlock():
      if (result.passed) {
        mismatch = 'Expected Deadlock, but verification passed';
      } else if (result.violationKind != 'Deadlock') {
        mismatch =
            'Expected Deadlock violationKind, but got '
            '"${result.violationKind}" (${result.violatedProperty})';
      } else if (result.counterexample.isEmpty) {
        mismatch = 'Deadlock counterexample trace was empty';
      }
    case ExpectWitness(
      :final witnessName,
      :final requireSafetyPass,
      :final allowTruncated,
    ):
      final trace = result.witnesses[witnessName];
      if (trace == null || trace.isEmpty) {
        mismatch =
            'Witness "$witnessName" was not reached (passed=${result.passed}, '
            'violated=${result.violatedProperty})';
      } else if (requireSafetyPass && !result.passed) {
        mismatch =
            'Witness "$witnessName" reached, but safety/liveness failed on '
            '${result.violatedProperty}: ${result.reason}';
      } else if (requireSafetyPass && !allowTruncated && result.truncated) {
        mismatch =
            'Witness "$witnessName" reached, but model check truncated '
            'before completion';
      }
  }

  return ModelScenarioOutcome<S>(
    scenarioName: scenarioName,
    expectation: expectation,
    result: result,
    matched: mismatch == null,
    mismatchReason: mismatch,
  );
}

/// Raised by [ModelSuiteReport.assertAllMatched] when one or more scenarios in
/// a verification matrix do not match their [ModelExpectation].
final class ModelSuiteFailure extends AssertionError {
  /// Name of the failing [ModelSuiteReport].
  final String suiteName;

  /// Formatted mismatch summaries for each failing scenario.
  final List<String> failedSummaries;

  /// Creates a [ModelSuiteFailure].
  ModelSuiteFailure({required this.suiteName, required this.failedSummaries})
    : super(
        '[ModelSuiteFailure] $suiteName: ${failedSummaries.length} scenario(s) '
        'failed:\n${failedSummaries.map((s) => '  - $s').join('\n')}',
      );
}

/// Aggregated report produced by `ModelChecker.verifySuite` or
/// `ModelCheckerParallelExtension.verifySuiteParallel`.
final class ModelSuiteReport<S> {
  /// Display name of this scenario suite.
  final String suiteName;

  /// Per-scenario outcomes in declaration order.
  final List<ModelScenarioOutcome<S>> outcomes;

  /// Creates a [ModelSuiteReport].
  ModelSuiteReport({
    required this.suiteName,
    required List<ModelScenarioOutcome<S>> outcomes,
  }) : outcomes = List<ModelScenarioOutcome<S>>.unmodifiable(outcomes);

  /// Whether every scenario matched its expectation.
  bool get allMatched => outcomes.every((o) => o.matched);

  /// Outcomes whose [ModelScenarioOutcome.matched] is `false`.
  List<ModelScenarioOutcome<S>> get failures => List.unmodifiable([
    for (final o in outcomes)
      if (!o.matched) o,
  ]);

  /// Sum of distinct states explored across all scenarios.
  int get totalStatesExplored =>
      outcomes.fold<int>(0, (sum, o) => sum + o.result.statesExplored);

  /// Sum of transitions explored across all scenarios.
  int get totalTransitionsExplored =>
      outcomes.fold<int>(0, (sum, o) => sum + o.result.transitionsExplored);

  /// Throws [ModelSuiteFailure] if any scenario failed its expectation.
  void assertAllMatched() {
    final bad = failures;
    if (bad.isEmpty) return;
    throw ModelSuiteFailure(
      suiteName: suiteName,
      failedSummaries: [for (final o in bad) o.formatSummary()],
    );
  }

  /// Serializes this suite report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'suiteName': suiteName,
    'allMatched': allMatched,
    'scenarioCount': outcomes.length,
    'failedCount': failures.length,
    'totalStatesExplored': totalStatesExplored,
    'totalTransitionsExplored': totalTransitionsExplored,
    'outcomes': [for (final o in outcomes) o.toJson()],
  };

  /// Returns a formatted JSON evidence report string.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Builds a standard [TemporalArtifactBundle] (`manifest.json`,
  /// `report.json`, `report.md`, and `scenarios.csv`) from this suite report.
  TemporalArtifactBundle toArtifactBundle({
    DateTime? startedAt,
    DateTime? completedAt,
    Map<String, Object?>? provenance,
    Map<String, String> sourceHashes = const {},
  }) => TemporalArtifactBundle.fromReportJson(
    toJson(),
    name: suiteName,
    startedAt: startedAt,
    completedAt: completedAt,
    provenance: provenance ?? collectDefaultTemporalProvenance(),
    sourceHashes: sourceHashes,
  );

  /// Formats a human-readable summary table of all scenarios.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln(
        '[ModelSuite] $suiteName :: '
        '${allMatched ? 'ALL MATCHED' : 'FAILED'} '
        '(${outcomes.length - failures.length}/${outcomes.length}, '
        'states=$totalStatesExplored, transitions=$totalTransitionsExplored)',
      );
    for (final outcome in outcomes) {
      buf.writeln('  ${outcome.formatSummary()}');
    }
    return buf.toString();
  }
}
