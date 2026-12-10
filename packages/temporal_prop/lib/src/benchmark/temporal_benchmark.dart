import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../pbt/artifact_bundle.dart';
import '../pbt/artifact_writer.dart';
import '../pbt/gen.dart';

/// Summary statistics over ordered benchmark sample measurements.
final class BenchmarkSampleStats {
  /// Raw measurements in original execution order.
  final List<double> samples;

  /// Sample median (midpoint average for even sample counts).
  final double median;

  /// Minimum observed sample.
  final double min;

  /// Maximum observed sample.
  final double max;

  /// Arithmetic mean across [samples].
  final double mean;

  /// Nearest-rank 95th percentile across [samples].
  final double p95;

  /// Measurement unit (for example `'ms'`).
  final String unit;

  const BenchmarkSampleStats._({
    required this.samples,
    required this.median,
    required this.min,
    required this.max,
    required this.mean,
    required this.p95,
    required this.unit,
  });

  /// Computes [BenchmarkSampleStats] from non-empty, finite, non-negative
  /// [samples].
  factory BenchmarkSampleStats.fromSamples(
    List<num> samples, {
    String unit = 'ms',
  }) {
    if (samples.isEmpty) {
      throw ArgumentError.value(
        samples,
        'samples',
        'Must contain at least one sample',
      );
    }
    final raw = <double>[];
    for (var i = 0; i < samples.length; i++) {
      final v = samples[i].toDouble();
      if (!v.isFinite || v < 0) {
        throw ArgumentError.value(
          samples[i],
          'samples[$i]',
          'Must be a finite non-negative number',
        );
      }
      raw.add(v);
    }
    final frozenRaw = List<double>.unmodifiable(raw);
    final sorted = List<double>.of(frozenRaw)..sort();
    final n = sorted.length;
    final middle = n ~/ 2;
    final median = n.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2.0;
    var sum = 0.0;
    for (final v in sorted) {
      sum += v;
    }
    final p95Index = ((0.95 * n).ceil() - 1).clamp(0, n - 1);
    return BenchmarkSampleStats._(
      samples: frozenRaw,
      median: median,
      min: sorted.first,
      max: sorted.last,
      mean: sum / n,
      p95: sorted[p95Index],
      unit: unit,
    );
  }

  /// Serializes these sample statistics to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'unit': unit,
    'samples': samples,
    'median': median,
    'min': min,
    'max': max,
    'mean': mean,
    'p95': p95,
  };
}

/// Measured outcome for one [BenchmarkCase] execution.
final class BenchmarkCaseResult {
  /// Case identifier.
  final String name;

  /// Logical operation count measured per sample.
  final int operations;

  /// Warmup iterations executed before timed samples.
  final int warmupSamples;

  /// Aggregated elapsed time statistics in milliseconds.
  final BenchmarkSampleStats elapsedMs;

  /// Throughput computed as `operations * 1000 / medianMs`.
  final double opsPerSec;

  /// Latency computed as `medianMs * 1000 / operations`.
  final double usPerOp;

  /// Optional median latency budget in milliseconds.
  final double? maxMedianMs;

  /// Whether [elapsedMs].median satisfies [maxMedianMs] (always `true` when
  /// [maxMedianMs] is `null`).
  final bool passed;

  /// Case-specific metric payload preserved in JSON reports.
  final Map<String, Object?> metrics;

  const BenchmarkCaseResult._({
    required this.name,
    required this.operations,
    required this.warmupSamples,
    required this.elapsedMs,
    required this.opsPerSec,
    required this.usPerOp,
    required this.maxMedianMs,
    required this.passed,
    required this.metrics,
  });

  /// Constructs a [BenchmarkCaseResult] from raw per-sample millisecond
  /// timings.
  factory BenchmarkCaseResult.fromElapsedMs({
    required String name,
    required int operations,
    required List<double> sampleElapsedMs,
    int warmupSamples = 0,
    double? maxMedianMs,
    Map<String, Object?> metrics = const <String, Object?>{},
  }) {
    if (operations < 1) {
      throw ArgumentError.value(operations, 'operations', 'Must be >= 1');
    }
    if (warmupSamples < 0) {
      throw ArgumentError.value(warmupSamples, 'warmupSamples', 'Must be >= 0');
    }
    _validateBudget(maxMedianMs);
    final stats = BenchmarkSampleStats.fromSamples(sampleElapsedMs, unit: 'ms');
    final safeMedianMs = stats.median <= 0 ? 1e-6 : stats.median;
    final opsPerSec = operations * 1000.0 / safeMedianMs;
    final usPerOp = stats.median * 1000.0 / operations;
    final passed = maxMedianMs == null || stats.median <= maxMedianMs;
    return BenchmarkCaseResult._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      elapsedMs: stats,
      opsPerSec: opsPerSec,
      usPerOp: usPerOp,
      maxMedianMs: maxMedianMs,
      passed: passed,
      metrics: Map<String, Object?>.unmodifiable(metrics),
    );
  }

  /// Returns a copy of this result evaluated against [maxMedianMs].
  BenchmarkCaseResult withBudget(double? maxMedianMs) {
    _validateBudget(maxMedianMs);
    final budget = maxMedianMs;
    return BenchmarkCaseResult._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      elapsedMs: elapsedMs,
      opsPerSec: opsPerSec,
      usPerOp: usPerOp,
      maxMedianMs: budget,
      passed: budget == null || elapsedMs.median <= budget,
      metrics: metrics,
    );
  }

  /// Serializes this case result to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'operations': operations,
    'warmupSamples': warmupSamples,
    'elapsedMs': elapsedMs.toJson(),
    'opsPerSec': opsPerSec,
    'usPerOp': usPerOp,
    if (maxMedianMs != null) 'maxMedianMs': maxMedianMs,
    'passed': passed,
    if (metrics.isNotEmpty) 'metrics': metrics,
  };
}

void _validateBudget(double? maxMedianMs) {
  if (maxMedianMs != null && (!maxMedianMs.isFinite || maxMedianMs <= 0)) {
    throw ArgumentError.value(
      maxMedianMs,
      'maxMedianMs',
      'Must be finite and > 0',
    );
  }
}

void _validateCaseConfig({
  required int operations,
  int? warmupSamples,
  int? samples,
  double? maxMedianMs,
}) {
  if (operations < 1) {
    throw ArgumentError.value(operations, 'operations', 'Must be >= 1');
  }
  if (warmupSamples != null && warmupSamples < 0) {
    throw ArgumentError.value(warmupSamples, 'warmupSamples', 'Must be >= 0');
  }
  if (samples != null && samples < 1) {
    throw ArgumentError.value(samples, 'samples', 'Must be >= 1');
  }
  _validateBudget(maxMedianMs);
}

typedef _CaseRunner =
    Future<BenchmarkCaseResult> Function({
      required int defaultWarmupSamples,
      required int defaultSamples,
      required bool quick,
      required int? suiteSeed,
    });

/// Definition of one benchmark workload executed by [BenchmarkRunner].
final class BenchmarkCase {
  /// Unique case identifier within a suite.
  final String name;

  /// Logical operations performed per timed sample.
  final int operations;

  /// Optional per-case warmup sample override.
  final int? warmupSamples;

  /// Optional per-case timed sample count override.
  final int? samples;

  /// Optional median millisecond regression budget.
  final double? maxMedianMs;

  final _CaseRunner _run;

  const BenchmarkCase._({
    required this.name,
    required this.operations,
    this.warmupSamples,
    this.samples,
    this.maxMedianMs,
    required _CaseRunner run,
  }) : _run = run;

  static Future<BenchmarkCaseResult> _runLifecycle<S>({
    required String name,
    required int operations,
    required int warmups,
    required int sampleCount,
    required double? maxMedianMs,
    required FutureOr<S> Function() prepare,
    required FutureOr<void> Function(S state) body,
    FutureOr<void> Function(S state)? warmup,
    FutureOr<void> Function(S state)? teardown,
    Map<String, Object?> Function(S state)? metrics,
  }) async {
    final state = await prepare();
    try {
      for (var i = 0; i < warmups; i++) {
        await (warmup ?? body)(state);
      }
      final recorded = <double>[];
      for (var i = 0; i < sampleCount; i++) {
        final sw = Stopwatch()..start();
        await body(state);
        sw.stop();
        recorded.add(sw.elapsedMicroseconds / 1000.0);
      }
      return BenchmarkCaseResult.fromElapsedMs(
        name: name,
        operations: operations,
        sampleElapsedMs: recorded,
        warmupSamples: warmups,
        maxMedianMs: maxMedianMs,
        metrics: metrics?.call(state) ?? const <String, Object?>{},
      );
    } finally {
      await teardown?.call(state);
    }
  }

  /// Defines a synchronous benchmark case timed with [Stopwatch] per sample.
  factory BenchmarkCase.sync({
    required String name,
    required int operations,
    required void Function() body,
    void Function()? warmup,
    int? warmupSamples,
    int? samples,
    double? maxMedianMs,
    Map<String, Object?> Function()? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
    );
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
          }) {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            return _runLifecycle<Null>(
              name: name,
              operations: operations,
              warmups: warmups,
              sampleCount: sampleCount,
              maxMedianMs: maxMedianMs,
              prepare: () => null,
              warmup: warmup == null ? null : (_) => warmup(),
              body: (_) => body(),
              metrics: metrics == null ? null : (_) => metrics(),
            );
          },
    );
  }

  /// Defines an asynchronous benchmark case timed with [Stopwatch] per sample.
  factory BenchmarkCase.async({
    required String name,
    required int operations,
    required Future<void> Function() body,
    Future<void> Function()? warmup,
    int? warmupSamples,
    int? samples,
    double? maxMedianMs,
    Map<String, Object?> Function()? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
    );
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
          }) {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            return _runLifecycle<Null>(
              name: name,
              operations: operations,
              warmups: warmups,
              sampleCount: sampleCount,
              maxMedianMs: maxMedianMs,
              prepare: () => null,
              warmup: warmup == null ? null : (_) => warmup(),
              body: (_) => body(),
              metrics: metrics == null ? null : (_) => metrics(),
            );
          },
    );
  }

  /// Defines a benchmark case that prepares [S] once outside [Stopwatch] and
  /// always runs [teardown] in `finally`.
  static BenchmarkCase withSetup<S>({
    required String name,
    required int operations,
    required FutureOr<S> Function() setup,
    required FutureOr<void> Function(S state) body,
    FutureOr<void> Function(S state)? warmup,
    FutureOr<void> Function(S state)? teardown,
    int? warmupSamples,
    int? samples,
    double? maxMedianMs,
    Map<String, Object?> Function(S state)? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
    );
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
          }) {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            return _runLifecycle<S>(
              name: name,
              operations: operations,
              warmups: warmups,
              sampleCount: sampleCount,
              maxMedianMs: maxMedianMs,
              prepare: setup,
              warmup: warmup,
              body: body,
              teardown: teardown,
              metrics: metrics,
            );
          },
    );
  }

  /// Defines a benchmark case whose input [I] is sampled deterministically
  /// from [Gen] outside [Stopwatch] using [seed] (or
  /// [BenchmarkRunner.runSuite]'s `seed`).
  static BenchmarkCase withInput<I>({
    required String name,
    required int operations,
    required Gen<I> input,
    required FutureOr<void> Function(I value) body,
    FutureOr<void> Function(I value)? warmup,
    FutureOr<void> Function(I value)? teardown,
    int inputSize = 30,
    int? seed,
    int? warmupSamples,
    int? samples,
    double? maxMedianMs,
    Map<String, Object?> Function(I value)? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
    );
    if (inputSize < 0) {
      throw ArgumentError.value(inputSize, 'inputSize', 'Must be >= 0');
    }
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
          }) {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            final effectiveSeed = seed ?? suiteSeed ?? 0;
            return _runLifecycle<I>(
              name: name,
              operations: operations,
              warmups: warmups,
              sampleCount: sampleCount,
              maxMedianMs: maxMedianMs,
              prepare: () =>
                  input.generate(Random(effectiveSeed), size: inputSize).value,
              warmup: warmup,
              body: body,
              teardown: teardown,
              metrics: metrics,
            );
          },
    );
  }

  /// Wraps a custom measurement routine returning a [BenchmarkCaseResult],
  /// applying [maxMedianMs] when supplied.
  factory BenchmarkCase.custom({
    required String name,
    int operations = 1,
    double? maxMedianMs,
    required FutureOr<BenchmarkCaseResult> Function() run,
  }) {
    _validateCaseConfig(operations: operations, maxMedianMs: maxMedianMs);
    return BenchmarkCase._(
      name: name,
      operations: operations,
      maxMedianMs: maxMedianMs,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
          }) async {
            final result = await run();
            if (maxMedianMs == null) return result;
            final existing = result.maxMedianMs;
            final effectiveBudget = existing == null
                ? maxMedianMs
                : (existing < maxMedianMs ? existing : maxMedianMs);
            return result.withBudget(effectiveBudget);
          },
    );
  }

  Future<BenchmarkCaseResult> _execute({
    required int defaultWarmupSamples,
    required int defaultSamples,
    required bool quick,
    required int? suiteSeed,
  }) => _run(
    defaultWarmupSamples: defaultWarmupSamples,
    defaultSamples: defaultSamples,
    quick: quick,
    suiteSeed: suiteSeed,
  );
}

/// Error thrown by [BenchmarkSuiteReport.assertAllPassed] when any case
/// exceeds its configured median latency budget.
final class BenchmarkSuiteFailure extends Error {
  /// Suite identifier.
  final String suiteName;

  /// Names of failing benchmark cases.
  final List<String> failedCases;

  /// Diagnostic summary message.
  final String message;

  /// Creates a [BenchmarkSuiteFailure].
  BenchmarkSuiteFailure({
    required this.suiteName,
    required List<String> failedCases,
    required this.message,
  }) : failedCases = List<String>.unmodifiable(failedCases);

  @override
  String toString() => message;
}

/// Aggregated report produced by [BenchmarkRunner.runSuite].
final class BenchmarkSuiteReport {
  /// Display name of this benchmark suite.
  final String suiteName;

  /// Whether the suite ran in scaled-down `--quick` mode.
  final bool quick;

  /// Optional seed used to construct deterministic benchmark inputs.
  final int? seed;

  /// UTC timestamp when the suite started.
  final DateTime startedAt;

  /// UTC timestamp when the suite finished.
  final DateTime completedAt;

  /// Per-case results in execution order.
  final List<BenchmarkCaseResult> results;

  /// Suite-level metadata included in `report.json`.
  final Map<String, Object?> metadata;

  /// Creates a [BenchmarkSuiteReport].
  BenchmarkSuiteReport({
    required this.suiteName,
    required this.quick,
    this.seed,
    required DateTime startedAt,
    required DateTime completedAt,
    required List<BenchmarkCaseResult> results,
    Map<String, Object?> metadata = const <String, Object?>{},
  }) : startedAt = startedAt.toUtc(),
       completedAt = completedAt.toUtc(),
       results = List<BenchmarkCaseResult>.unmodifiable(results),
       metadata = Map<String, Object?>.unmodifiable(metadata);

  /// Whether every case passed its budget.
  bool get allPassed => results.every((r) => r.passed);

  /// Cases whose [BenchmarkCaseResult.passed] is `false`.
  List<BenchmarkCaseResult> get failures =>
      List<BenchmarkCaseResult>.unmodifiable([
        for (final r in results)
          if (!r.passed) r,
      ]);

  /// Total wall-clock elapsed milliseconds across the suite.
  double get totalElapsedMs =>
      completedAt.difference(startedAt).inMicroseconds / 1000.0;

  /// Looks up a case result by exact [name], throwing [StateError] if absent.
  BenchmarkCaseResult caseByName(String name) {
    for (final r in results) {
      if (r.name == name) return r;
    }
    throw StateError('Benchmark case "$name" not found in $suiteName');
  }

  /// Throws [BenchmarkSuiteFailure] if any case failed its budget.
  void assertAllPassed() {
    final bad = failures;
    if (bad.isEmpty) return;
    final names = [for (final r in bad) r.name];
    final details = <String>[];
    for (final r in bad) {
      final median = r.elapsedMs.median.toStringAsFixed(3);
      details.add('${r.name} (median=${median}ms, budget=${r.maxMedianMs}ms)');
    }
    throw BenchmarkSuiteFailure(
      suiteName: suiteName,
      failedCases: names,
      message:
          '[BenchmarkSuiteFailure] $suiteName: ${bad.length} case(s) '
          'exceeded budget: ${details.join(', ')}',
    );
  }

  /// Serializes this suite report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'suiteName': suiteName,
    'status': allPassed ? 'passed' : 'failed',
    'quick': quick,
    if (seed != null) 'seed': seed,
    'startedAt': startedAt.toIso8601String(),
    'completedAt': completedAt.toIso8601String(),
    'totalElapsedMs': totalElapsedMs,
    'allPassed': allPassed,
    'caseCount': results.length,
    'failedCount': failures.length,
    if (metadata.isNotEmpty) 'metadata': metadata,
    'benchmarks': [for (final r in results) r.toJson()],
  };

  /// Returns formatted indented JSON for this report.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary table of all benchmark cases.
  String formatTable() {
    final buf = StringBuffer()
      ..writeln('$suiteName (${quick ? 'quick' : 'full'})')
      ..writeln(
        'Case                       Ops   Median(ms)  Min-Max(ms)'
        '        us/op        ops/s',
      );
    for (final r in results) {
      final min = r.elapsedMs.min.toStringAsFixed(3);
      final max = r.elapsedMs.max.toStringAsFixed(3);
      final minMax = '$min-$max';
      buf.writeln(
        '${r.name.padRight(26)}'
        '${'${r.operations}'.padLeft(6)}'
        '${r.elapsedMs.median.toStringAsFixed(3).padLeft(12)}'
        '${minMax.padLeft(15)}'
        '${r.usPerOp.toStringAsFixed(3).padLeft(13)}'
        '${r.opsPerSec.toStringAsFixed(1).padLeft(13)}',
      );
    }
    buf.writeln('Total: ${totalElapsedMs.toStringAsFixed(3)} ms');
    return buf.toString();
  }

  /// Builds a standard [TemporalArtifactBundle] (`manifest.json`,
  /// `report.json`, `report.md`, and `benchmarks.csv`).
  TemporalArtifactBundle toArtifactBundle({
    Map<String, Object?>? provenance,
    Map<String, String> sourceHashes = const <String, String>{},
  }) => TemporalArtifactBundle.fromReportJson(
    toJson(),
    name: suiteName,
    startedAt: startedAt,
    completedAt: completedAt,
    provenance: provenance ?? collectDefaultTemporalProvenance(),
    sourceHashes: sourceHashes,
  );
}

/// Before/after median comparison for one benchmark case.
final class BenchmarkCaseDiff {
  /// Case identifier present in both compared reports.
  final String name;

  /// Baseline median latency in milliseconds.
  final double beforeMedianMs;

  /// Candidate median latency in milliseconds.
  final double afterMedianMs;

  /// Signed latency delta (`afterMedianMs - beforeMedianMs`).
  final double deltaMs;

  /// Ratio `afterMedianMs / beforeMedianMs` (lower is faster).
  final double medianRatio;

  /// Speedup multiplier `beforeMedianMs / afterMedianMs` (`> 1.0` is faster).
  final double speedup;

  /// Whether [medianRatio] exceeded `1.0 + regressionThreshold`.
  final bool regressed;

  /// Whether [medianRatio] dropped below `1.0 - improvementThreshold`.
  final bool improved;

  /// Creates a [BenchmarkCaseDiff].
  const BenchmarkCaseDiff({
    required this.name,
    required this.beforeMedianMs,
    required this.afterMedianMs,
    required this.deltaMs,
    required this.medianRatio,
    required this.speedup,
    required this.regressed,
    required this.improved,
  });

  /// Serializes this case comparison to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'beforeMedianMs': beforeMedianMs,
    'afterMedianMs': afterMedianMs,
    'deltaMs': deltaMs,
    'medianRatio': medianRatio,
    'speedup': speedup,
    'regressed': regressed,
    'improved': improved,
  };
}

/// Before/after comparison of two [BenchmarkSuiteReport] JSON maps.
final class BenchmarkDiff {
  /// Comparisons for cases shared between baseline and candidate reports.
  final List<BenchmarkCaseDiff> cases;

  /// Case names added in the candidate report.
  final List<String> addedCases;

  /// Case names removed since the baseline report.
  final List<String> removedCases;

  /// Relative slowdown tolerance before marking a case [regressed].
  final double regressionThreshold;

  /// Relative speedup tolerance required to mark a case [improved].
  final double improvementThreshold;

  /// Creates a [BenchmarkDiff].
  BenchmarkDiff({
    required List<BenchmarkCaseDiff> cases,
    required List<String> addedCases,
    required List<String> removedCases,
    required this.regressionThreshold,
    required this.improvementThreshold,
  }) : cases = List<BenchmarkCaseDiff>.unmodifiable(cases),
       addedCases = List<String>.unmodifiable(addedCases),
       removedCases = List<String>.unmodifiable(removedCases);

  /// Whether any shared case regressed beyond [regressionThreshold].
  bool get hasRegressions => cases.any((c) => c.regressed);

  /// Whether no case regressed and at least one case improved beyond
  /// [improvementThreshold].
  bool get improved => !hasRegressions && cases.any((c) => c.improved);

  /// Subset of [cases] where `regressed == true`.
  List<BenchmarkCaseDiff> get regressions =>
      List<BenchmarkCaseDiff>.unmodifiable([
        for (final c in cases)
          if (c.regressed) c,
      ]);

  /// Subset of [cases] where `improved == true`.
  List<BenchmarkCaseDiff> get improvements =>
      List<BenchmarkCaseDiff>.unmodifiable([
        for (final c in cases)
          if (c.improved) c,
      ]);

  /// Compares two [BenchmarkSuiteReport] instances directly.
  static BenchmarkDiff compareReports(
    BenchmarkSuiteReport before,
    BenchmarkSuiteReport after, {
    double regressionThreshold = 0.05,
    double improvementThreshold = 0.05,
  }) => compare(
    before.toJson(),
    after.toJson(),
    regressionThreshold: regressionThreshold,
    improvementThreshold: improvementThreshold,
  );

  /// Compares baseline [before] and candidate [after] `report.json` payloads.
  static BenchmarkDiff compare(
    Map<String, Object?> before,
    Map<String, Object?> after, {
    double regressionThreshold = 0.05,
    double improvementThreshold = 0.05,
  }) {
    if (!regressionThreshold.isFinite || regressionThreshold < 0) {
      throw ArgumentError.value(
        regressionThreshold,
        'regressionThreshold',
        'Must be finite and >= 0',
      );
    }
    if (!improvementThreshold.isFinite ||
        improvementThreshold < 0 ||
        improvementThreshold >= 1) {
      throw ArgumentError.value(
        improvementThreshold,
        'improvementThreshold',
        'Must be finite in [0, 1)',
      );
    }

    final beforeMap = _indexBenchmarks(before['benchmarks']);
    final afterMap = _indexBenchmarks(after['benchmarks']);
    final sharedNames = <String>[
      for (final name in beforeMap.keys)
        if (afterMap.containsKey(name)) name,
    ];
    final added = <String>[
      for (final name in afterMap.keys)
        if (!beforeMap.containsKey(name)) name,
    ];
    final removed = <String>[
      for (final name in beforeMap.keys)
        if (!afterMap.containsKey(name)) name,
    ];

    final comparisons = <BenchmarkCaseDiff>[];
    for (final name in sharedNames) {
      final beforeMedian = beforeMap[name]!;
      final afterMedian = afterMap[name]!;
      final safeBefore = beforeMedian <= 0 ? 1e-6 : beforeMedian;
      final safeAfter = afterMedian <= 0 ? 1e-6 : afterMedian;
      final ratio = afterMedian <= 0 && beforeMedian <= 0
          ? 1.0
          : safeAfter / safeBefore;
      final speedup = afterMedian <= 0 && beforeMedian <= 0
          ? 1.0
          : safeBefore / safeAfter;
      comparisons.add(
        BenchmarkCaseDiff(
          name: name,
          beforeMedianMs: beforeMedian,
          afterMedianMs: afterMedian,
          deltaMs: afterMedian - beforeMedian,
          medianRatio: ratio,
          speedup: speedup,
          regressed: ratio > 1.0 + regressionThreshold,
          improved: ratio < 1.0 - improvementThreshold,
        ),
      );
    }

    return BenchmarkDiff(
      cases: comparisons,
      addedCases: added,
      removedCases: removed,
      regressionThreshold: regressionThreshold,
      improvementThreshold: improvementThreshold,
    );
  }

  static Map<String, double> _indexBenchmarks(Object? rawList) {
    final map = <String, double>{};
    if (rawList is! List) return map;
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final name = entry['name'];
      final elapsed = entry['elapsedMs'];
      if (name is! String || elapsed is! Map) continue;
      final median = elapsed['median'];
      if (median is num && median.isFinite) {
        map[name] = median.toDouble();
      }
    }
    return map;
  }

  /// Serializes this comparison to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'improved': improved,
    'hasRegressions': hasRegressions,
    'regressionThreshold': regressionThreshold,
    'improvementThreshold': improvementThreshold,
    if (addedCases.isNotEmpty) 'addedCases': addedCases,
    if (removedCases.isNotEmpty) 'removedCases': removedCases,
    'cases': [for (final c in cases) c.toJson()],
  };

  /// Returns formatted indented JSON for this diff.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of latency changes across cases.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln(
        '[BenchmarkDiff] improved=$improved hasRegressions=$hasRegressions',
      );
    for (final c in cases) {
      final marker = c.regressed
          ? 'REGRESSED'
          : (c.improved ? 'IMPROVED' : 'UNCHANGED');
      buf.writeln(
        '  [$marker] ${c.name}: '
        '${c.beforeMedianMs.toStringAsFixed(3)}ms -> '
        '${c.afterMedianMs.toStringAsFixed(3)}ms '
        '(${c.speedup.toStringAsFixed(2)}x)',
      );
    }
    if (addedCases.isNotEmpty) {
      buf.writeln('  Added cases: ${addedCases.join(', ')}');
    }
    if (removedCases.isNotEmpty) {
      buf.writeln('  Removed cases: ${removedCases.join(', ')}');
    }
    return buf.toString();
  }
}

/// Sequential runner executing [BenchmarkCase] workloads with warmup,
/// multi-sample statistics, and optional [TemporalArtifactBundle] emission.
final class BenchmarkRunner {
  /// Default number of timed samples per case in full mode.
  final int defaultSamples;

  /// Default number of warmup iterations before timed sampling.
  final int defaultWarmupSamples;

  /// Creates a [BenchmarkRunner].
  const BenchmarkRunner({
    this.defaultSamples = 3,
    this.defaultWarmupSamples = 1,
  }) : assert(defaultSamples >= 1),
       assert(defaultWarmupSamples >= 0);

  /// Runs [cases] sequentially and emits an artifact bundle when [artifactDir]
  /// (or `TEMPORAL_HUNT_OUT_DIR`) is provided.
  ///
  /// When [quick] is `true`, each non-custom case runs zero warmup iterations
  /// and one timed sample regardless of per-case overrides.
  Future<BenchmarkSuiteReport> runSuite(
    String suiteName,
    List<BenchmarkCase> cases, {
    bool quick = false,
    int? seed,
    Map<String, Object?> metadata = const <String, Object?>{},
    String? artifactDir,
    Map<String, Object?>? provenance,
    Map<String, String> sourceHashes = const <String, String>{},
    void Function(String caseName)? onCaseStart,
  }) async {
    if (defaultSamples < 1) {
      throw ArgumentError.value(
        defaultSamples,
        'defaultSamples',
        'Must be >= 1',
      );
    }
    if (defaultWarmupSamples < 0) {
      throw ArgumentError.value(
        defaultWarmupSamples,
        'defaultWarmupSamples',
        'Must be >= 0',
      );
    }
    final seenNames = <String>{};
    for (final c in cases) {
      if (!seenNames.add(c.name)) {
        throw ArgumentError.value(
          c.name,
          'cases',
          'Duplicate benchmark case name "${c.name}"',
        );
      }
    }

    final startedAt = DateTime.now().toUtc();
    final effectiveArtifactDir = artifactDir ?? readTemporalArtifactDirEnv();
    final resolvedProvenance = provenance ?? collectDefaultTemporalProvenance();
    if (effectiveArtifactDir != null) {
      await writeTemporalArtifactManifest(
        TemporalArtifactManifest.running(
          name: suiteName,
          seed: seed,
          startedAt: startedAt,
          provenance: resolvedProvenance,
          sourceHashes: sourceHashes,
        ),
        directoryPath: effectiveArtifactDir,
      );
    }

    final results = <BenchmarkCaseResult>[];
    try {
      for (final c in cases) {
        onCaseStart?.call(c.name);
        results.add(
          await c._execute(
            defaultWarmupSamples: defaultWarmupSamples,
            defaultSamples: defaultSamples,
            quick: quick,
            suiteSeed: seed,
          ),
        );
      }
    } catch (_) {
      if (effectiveArtifactDir != null) {
        await writeTemporalArtifactManifest(
          TemporalArtifactManifest(
            name: suiteName,
            status: 'failed',
            seed: seed,
            startedAt: startedAt,
            completedAt: DateTime.now().toUtc(),
            provenance: resolvedProvenance,
            sourceHashes: sourceHashes,
            files: const <String>['manifest.json'],
          ),
          directoryPath: effectiveArtifactDir,
        );
      }
      rethrow;
    }

    final completedAt = DateTime.now().toUtc();
    final report = BenchmarkSuiteReport(
      suiteName: suiteName,
      quick: quick,
      seed: seed,
      startedAt: startedAt,
      completedAt: completedAt,
      results: results,
      metadata: metadata,
    );
    if (effectiveArtifactDir != null) {
      await writeTemporalArtifactBundle(
        report.toArtifactBundle(
          provenance: resolvedProvenance,
          sourceHashes: sourceHashes,
        ),
        directoryPath: effectiveArtifactDir,
      );
    }
    return report;
  }
}
