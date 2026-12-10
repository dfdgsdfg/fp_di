import 'dart:convert';

import '../pbt/artifact_bundle.dart';
import '../pbt/artifact_writer.dart';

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

/// Measured outcome for one benchmark case execution.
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
    return BenchmarkCaseResult._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      elapsedMs: elapsedMs,
      opsPerSec: opsPerSec,
      usPerOp: usPerOp,
      maxMedianMs: maxMedianMs,
      passed: maxMedianMs == null || elapsedMs.median <= maxMedianMs,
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

  static void _validateBudget(double? maxMedianMs) {
    if (maxMedianMs != null && (!maxMedianMs.isFinite || maxMedianMs <= 0)) {
      throw ArgumentError.value(
        maxMedianMs,
        'maxMedianMs',
        'Must be finite and > 0',
      );
    }
  }
}

/// Assertion raised by [BenchmarkSuiteReport.assertAllPassed] when any case
/// exceeds its configured median latency budget.
final class BenchmarkSuiteFailure extends AssertionError {
  /// Suite identifier.
  final String suiteName;

  /// Names of failing benchmark cases.
  final List<String> failedCases;

  /// Creates a [BenchmarkSuiteFailure].
  BenchmarkSuiteFailure({
    required this.suiteName,
    required List<String> failedCases,
    required String message,
  }) : failedCases = List<String>.unmodifiable(failedCases),
       super(message);
}

/// Aggregated report produced by benchmark suite execution.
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

  /// Formats a human-readable summary of all benchmark cases.
  String formatSummary() => formatTable();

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
