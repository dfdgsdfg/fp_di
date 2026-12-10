import 'dart:async';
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

  /// Computes [BenchmarkSampleStats] from non-empty [samples].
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
    final raw = List<double>.unmodifiable([
      for (final s in samples) s.toDouble(),
    ]);
    final sorted = List<double>.of(raw)..sort();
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
      samples: raw,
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
    final stats = BenchmarkSampleStats.fromSamples(sampleElapsedMs, unit: 'ms');
    final safeOps = operations <= 0 ? 1 : operations;
    final safeMedianMs = stats.median <= 0 ? 1e-6 : stats.median;
    final opsPerSec = safeOps * 1000.0 / safeMedianMs;
    final usPerOp = stats.median * 1000.0 / safeOps;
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

  final Future<BenchmarkCaseResult> Function(
    int defaultWarmupSamples,
    int defaultSamples,
  )
  _run;

  const BenchmarkCase._({
    required this.name,
    required this.operations,
    this.warmupSamples,
    this.samples,
    this.maxMedianMs,
    required Future<BenchmarkCaseResult> Function(
      int defaultWarmupSamples,
      int defaultSamples,
    )
    run,
  }) : _run = run;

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
  }) => BenchmarkCase._(
    name: name,
    operations: operations,
    warmupSamples: warmupSamples,
    samples: samples,
    maxMedianMs: maxMedianMs,
    run: (defaultWarmupSamples, defaultSamples) async {
      final warmups = warmupSamples ?? defaultWarmupSamples;
      final sampleCount = samples ?? defaultSamples;
      if (sampleCount < 1) {
        throw ArgumentError.value(sampleCount, 'samples', 'Must be >= 1');
      }
      for (var i = 0; i < warmups; i++) {
        (warmup ?? body)();
      }
      final recorded = <double>[];
      for (var i = 0; i < sampleCount; i++) {
        final sw = Stopwatch()..start();
        body();
        sw.stop();
        recorded.add(sw.elapsedMicroseconds / 1000.0);
      }
      return BenchmarkCaseResult.fromElapsedMs(
        name: name,
        operations: operations,
        sampleElapsedMs: recorded,
        warmupSamples: warmups,
        maxMedianMs: maxMedianMs,
        metrics: metrics?.call() ?? const <String, Object?>{},
      );
    },
  );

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
  }) => BenchmarkCase._(
    name: name,
    operations: operations,
    warmupSamples: warmupSamples,
    samples: samples,
    maxMedianMs: maxMedianMs,
    run: (defaultWarmupSamples, defaultSamples) async {
      final warmups = warmupSamples ?? defaultWarmupSamples;
      final sampleCount = samples ?? defaultSamples;
      if (sampleCount < 1) {
        throw ArgumentError.value(sampleCount, 'samples', 'Must be >= 1');
      }
      for (var i = 0; i < warmups; i++) {
        await (warmup ?? body)();
      }
      final recorded = <double>[];
      for (var i = 0; i < sampleCount; i++) {
        final sw = Stopwatch()..start();
        await body();
        sw.stop();
        recorded.add(sw.elapsedMicroseconds / 1000.0);
      }
      return BenchmarkCaseResult.fromElapsedMs(
        name: name,
        operations: operations,
        sampleElapsedMs: recorded,
        warmupSamples: warmups,
        maxMedianMs: maxMedianMs,
        metrics: metrics?.call() ?? const <String, Object?>{},
      );
    },
  );

  /// Wraps a custom measurement routine returning a [BenchmarkCaseResult].
  factory BenchmarkCase.custom({
    required String name,
    int operations = 1,
    double? maxMedianMs,
    required FutureOr<BenchmarkCaseResult> Function() run,
  }) => BenchmarkCase._(
    name: name,
    operations: operations,
    maxMedianMs: maxMedianMs,
    run: (_, _) async => await run(),
  );

  Future<BenchmarkCaseResult> _execute({
    required int defaultWarmupSamples,
    required int defaultSamples,
  }) => _run(defaultWarmupSamples, defaultSamples);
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
  });

  /// Runs [cases] sequentially and emits an artifact bundle when [artifactDir]
  /// (or `TEMPORAL_HUNT_OUT_DIR`) is provided.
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

    final effectiveWarmup = quick ? 0 : defaultWarmupSamples;
    final effectiveSamples = quick ? 1 : defaultSamples;
    final results = <BenchmarkCaseResult>[];
    for (final c in cases) {
      onCaseStart?.call(c.name);
      results.add(
        await c._execute(
          defaultWarmupSamples: effectiveWarmup,
          defaultSamples: effectiveSamples,
        ),
      );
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
