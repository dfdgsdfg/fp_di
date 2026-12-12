import 'dart:convert';

import '../pbt/artifact_bundle.dart';
import '../pbt/artifact_writer.dart';
import 'memory_sampler.dart';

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

  /// Computes [BenchmarkSampleStats] from non-empty, finite [samples].
  ///
  /// Rejects negative values unless [allowNegative] is `true`.
  factory BenchmarkSampleStats.fromSamples(
    List<num> samples, {
    String unit = 'ms',
    bool allowNegative = false,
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
      if (!v.isFinite || (!allowNegative && v < 0)) {
        throw ArgumentError.value(
          samples[i],
          'samples[$i]',
          allowNegative
              ? 'Must be a finite number'
              : 'Must be a finite non-negative number',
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

/// Aggregated memory statistics collected across timed benchmark samples.
final class BenchmarkMemoryStats {
  /// Identifier of the [MemorySampler] that captured these readings.
  final String sampler;

  /// Signed OS RSS delta (`after - before`) in bytes across samples.
  final BenchmarkSampleStats? rssDeltaBytes;

  /// Peak OS RSS in bytes observed across samples.
  final BenchmarkSampleStats? peakRssBytes;

  /// Signed VM live heap delta (`after - before`) in bytes across samples.
  final BenchmarkSampleStats? heapDeltaBytes;

  /// Live VM heap usage in bytes after each sample.
  final BenchmarkSampleStats? liveHeapBytes;

  /// Signed external native memory delta (`after - before`) in bytes.
  final BenchmarkSampleStats? externalDeltaBytes;

  /// Allocated bytes captured during each sample window.
  final BenchmarkSampleStats? allocatedBytes;

  /// Allocated object instance count captured during each sample window.
  final BenchmarkSampleStats? allocatedInstances;

  /// Median per-class allocated bytes for top allocated classes.
  final Map<String, int> topAllocatedClassesBytes;

  /// Creates a [BenchmarkMemoryStats].
  BenchmarkMemoryStats({
    required this.sampler,
    this.rssDeltaBytes,
    this.peakRssBytes,
    this.heapDeltaBytes,
    this.liveHeapBytes,
    this.externalDeltaBytes,
    this.allocatedBytes,
    this.allocatedInstances,
    Map<String, int> topAllocatedClassesBytes = const <String, int>{},
  }) : topAllocatedClassesBytes = Map<String, int>.unmodifiable(
         topAllocatedClassesBytes,
       );

  /// Aggregates [samples] produced by [sampler].
  factory BenchmarkMemoryStats.fromSamples({
    required String sampler,
    required List<MemorySample> samples,
    int topClasses = 10,
  }) {
    if (samples.isEmpty) {
      throw ArgumentError.value(
        samples,
        'samples',
        'Must contain at least one MemorySample',
      );
    }
    if (topClasses < 0) {
      throw ArgumentError.value(topClasses, 'topClasses', 'Must be >= 0');
    }

    BenchmarkSampleStats? collect(
      int? Function(MemorySample s) pick, {
      required String unit,
      required bool allowNegative,
    }) {
      final values = <num>[];
      for (final sample in samples) {
        final v = pick(sample);
        if (v != null) values.add(v);
      }
      if (values.isEmpty) return null;
      return BenchmarkSampleStats.fromSamples(
        values,
        unit: unit,
        allowNegative: allowNegative,
      );
    }

    final topMap = <String, int>{};
    if (topClasses > 0) {
      final classKeys = <String>{
        for (final s in samples) ...s.classAllocatedBytes.keys,
      };
      final ranked = <({String name, int medianBytes})>[];
      for (final key in classKeys) {
        final values = <int>[
          for (final s in samples) s.classAllocatedBytes[key] ?? 0,
        ]..sort();
        final mid = values.length ~/ 2;
        final median = values.length.isOdd
            ? values[mid]
            : ((values[mid - 1] + values[mid]) / 2.0).round();
        if (median > 0) {
          ranked.add((name: key, medianBytes: median));
        }
      }
      ranked.sort((a, b) => b.medianBytes.compareTo(a.medianBytes));
      for (final entry in ranked.take(topClasses)) {
        topMap[entry.name] = entry.medianBytes;
      }
    }

    return BenchmarkMemoryStats(
      sampler: sampler,
      rssDeltaBytes: collect(
        (s) => s.rssDeltaBytes,
        unit: 'bytes',
        allowNegative: true,
      ),
      peakRssBytes: collect(
        (s) => s.peakRssBytes,
        unit: 'bytes',
        allowNegative: false,
      ),
      heapDeltaBytes: collect(
        (s) => s.heapDeltaBytes,
        unit: 'bytes',
        allowNegative: true,
      ),
      liveHeapBytes: collect(
        (s) => s.liveHeapBytes,
        unit: 'bytes',
        allowNegative: false,
      ),
      externalDeltaBytes: collect(
        (s) => s.externalDeltaBytes,
        unit: 'bytes',
        allowNegative: true,
      ),
      allocatedBytes: collect(
        (s) => s.allocatedBytes,
        unit: 'bytes',
        allowNegative: false,
      ),
      allocatedInstances: collect(
        (s) => s.allocatedInstances,
        unit: 'count',
        allowNegative: false,
      ),
      topAllocatedClassesBytes: topMap,
    );
  }

  /// Serializes populated memory statistics to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'sampler': sampler,
    if (rssDeltaBytes != null) 'rssDeltaBytes': rssDeltaBytes!.toJson(),
    if (peakRssBytes != null) 'peakRssBytes': peakRssBytes!.toJson(),
    if (heapDeltaBytes != null) 'heapDeltaBytes': heapDeltaBytes!.toJson(),
    if (liveHeapBytes != null) 'liveHeapBytes': liveHeapBytes!.toJson(),
    if (externalDeltaBytes != null)
      'externalDeltaBytes': externalDeltaBytes!.toJson(),
    if (allocatedBytes != null) 'allocatedBytes': allocatedBytes!.toJson(),
    if (allocatedInstances != null)
      'allocatedInstances': allocatedInstances!.toJson(),
    if (topAllocatedClassesBytes.isNotEmpty)
      'topAllocatedClassesBytes': topAllocatedClassesBytes,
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

  /// Optional median RSS delta budget in bytes.
  final int? maxRssDeltaBytes;

  /// Optional median VM live-heap delta budget in bytes.
  final int? maxHeapDeltaBytes;

  /// Optional median allocated bytes budget.
  final int? maxAllocatedBytes;

  /// Optional upper-bound budgets applied to numeric entries in [metrics].
  final Map<String, double> metricBudgets;

  /// Whether [elapsedMs].median and all configured latency, memory, and custom
  /// metric budgets passed.
  final bool passed;

  /// Optional aggregated memory profile for this benchmark case.
  final BenchmarkMemoryStats? memory;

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
    required this.maxRssDeltaBytes,
    required this.maxHeapDeltaBytes,
    required this.maxAllocatedBytes,
    required this.metricBudgets,
    required this.passed,
    required this.memory,
    required this.metrics,
  });

  /// Constructs a [BenchmarkCaseResult] from raw per-sample millisecond
  /// timings and optional [memory] measurements.
  factory BenchmarkCaseResult.fromElapsedMs({
    required String name,
    required int operations,
    required List<double> sampleElapsedMs,
    int warmupSamples = 0,
    double? maxMedianMs,
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
    Map<String, num> metricBudgets = const <String, num>{},
    BenchmarkMemoryStats? memory,
    Map<String, Object?> metrics = const <String, Object?>{},
  }) {
    if (operations < 1) {
      throw ArgumentError.value(operations, 'operations', 'Must be >= 1');
    }
    if (warmupSamples < 0) {
      throw ArgumentError.value(warmupSamples, 'warmupSamples', 'Must be >= 0');
    }
    _validateBudgets(
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
    );
    final frozenBudgets = freezeMetricBudgets(metricBudgets);
    final frozenMetrics = Map<String, Object?>.unmodifiable(metrics);
    final stats = BenchmarkSampleStats.fromSamples(sampleElapsedMs, unit: 'ms');
    final safeMedianMs = stats.median <= 0 ? 1e-6 : stats.median;
    final opsPerSec = operations * 1000.0 / safeMedianMs;
    final usPerOp = stats.median * 1000.0 / operations;
    final passed = _passesAllBudgets(
      elapsedMs: stats,
      memory: memory,
      metrics: frozenMetrics,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: frozenBudgets,
    );
    return BenchmarkCaseResult._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      elapsedMs: stats,
      opsPerSec: opsPerSec,
      usPerOp: usPerOp,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: frozenBudgets,
      passed: passed,
      memory: memory,
      metrics: frozenMetrics,
    );
  }

  /// Validates and freezes a numeric metric budget map for
  /// [BenchmarkCaseResult] and [BenchmarkCase].
  static Map<String, double> freezeMetricBudgets(Map<String, num> budgets) {
    if (budgets.isEmpty) return const <String, double>{};
    final out = <String, double>{};
    for (final entry in budgets.entries) {
      final v = entry.value.toDouble();
      if (!v.isFinite) {
        throw ArgumentError.value(
          entry.value,
          'metricBudgets[${entry.key}]',
          'Must be finite',
        );
      }
      out[entry.key] = v;
    }
    return Map<String, double>.unmodifiable(out);
  }

  /// Returns a copy of this result evaluated against [maxMedianMs] while
  /// preserving any existing memory and custom metric budgets.
  BenchmarkCaseResult withBudget(double? maxMedianMs) => withBudgets(
    maxMedianMs: maxMedianMs,
    maxRssDeltaBytes: maxRssDeltaBytes,
    maxHeapDeltaBytes: maxHeapDeltaBytes,
    maxAllocatedBytes: maxAllocatedBytes,
    metricBudgets: metricBudgets,
  );

  /// Returns a copy of this result evaluated against the supplied latency,
  /// memory, and custom metric budgets.
  BenchmarkCaseResult withBudgets({
    double? maxMedianMs,
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
    Map<String, num>? metricBudgets,
  }) {
    _validateBudgets(
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
    );
    final resolvedBudgets = metricBudgets == null
        ? this.metricBudgets
        : freezeMetricBudgets(metricBudgets);
    return BenchmarkCaseResult._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      elapsedMs: elapsedMs,
      opsPerSec: opsPerSec,
      usPerOp: usPerOp,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: resolvedBudgets,
      passed: _passesAllBudgets(
        elapsedMs: elapsedMs,
        memory: memory,
        metrics: metrics,
        maxMedianMs: maxMedianMs,
        maxRssDeltaBytes: maxRssDeltaBytes,
        maxHeapDeltaBytes: maxHeapDeltaBytes,
        maxAllocatedBytes: maxAllocatedBytes,
        metricBudgets: resolvedBudgets,
      ),
      memory: memory,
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
    if (maxRssDeltaBytes != null) 'maxRssDeltaBytes': maxRssDeltaBytes,
    if (maxHeapDeltaBytes != null) 'maxHeapDeltaBytes': maxHeapDeltaBytes,
    if (maxAllocatedBytes != null) 'maxAllocatedBytes': maxAllocatedBytes,
    if (metricBudgets.isNotEmpty) 'metricBudgets': metricBudgets,
    'passed': passed,
    if (memory != null) 'memory': memory!.toJson(),
    if (metrics.isNotEmpty) 'metrics': metrics,
  };

  static bool _passesAllBudgets({
    required BenchmarkSampleStats elapsedMs,
    required BenchmarkMemoryStats? memory,
    required Map<String, Object?> metrics,
    required double? maxMedianMs,
    required int? maxRssDeltaBytes,
    required int? maxHeapDeltaBytes,
    required int? maxAllocatedBytes,
    required Map<String, double> metricBudgets,
  }) {
    if (maxMedianMs != null && elapsedMs.median > maxMedianMs) return false;
    if (maxRssDeltaBytes != null) {
      final rss = memory?.rssDeltaBytes;
      if (rss == null || rss.median > maxRssDeltaBytes) return false;
    }
    if (maxHeapDeltaBytes != null) {
      final heap = memory?.heapDeltaBytes;
      if (heap == null || heap.median > maxHeapDeltaBytes) return false;
    }
    if (maxAllocatedBytes != null) {
      final alloc = memory?.allocatedBytes;
      if (alloc == null || alloc.median > maxAllocatedBytes) return false;
    }
    for (final entry in metricBudgets.entries) {
      final raw = metrics[entry.key];
      if (raw is! num) return false;
      final actual = raw.toDouble();
      if (!actual.isFinite || actual > entry.value) return false;
    }
    return true;
  }

  static void _validateBudgets({
    double? maxMedianMs,
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
  }) {
    if (maxMedianMs != null && (!maxMedianMs.isFinite || maxMedianMs <= 0)) {
      throw ArgumentError.value(
        maxMedianMs,
        'maxMedianMs',
        'Must be finite and > 0',
      );
    }
    if (maxRssDeltaBytes != null && maxRssDeltaBytes < 0) {
      throw ArgumentError.value(
        maxRssDeltaBytes,
        'maxRssDeltaBytes',
        'Must be >= 0',
      );
    }
    if (maxHeapDeltaBytes != null && maxHeapDeltaBytes < 0) {
      throw ArgumentError.value(
        maxHeapDeltaBytes,
        'maxHeapDeltaBytes',
        'Must be >= 0',
      );
    }
    if (maxAllocatedBytes != null && maxAllocatedBytes < 0) {
      throw ArgumentError.value(
        maxAllocatedBytes,
        'maxAllocatedBytes',
        'Must be >= 0',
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

  /// Throws [BenchmarkSuiteFailure] if any case failed its latency or memory
  /// budget.
  void assertAllPassed() {
    final bad = failures;
    if (bad.isEmpty) return;
    final names = [for (final r in bad) r.name];
    final details = <String>[];
    for (final r in bad) {
      final reasons = <String>[];
      if (r.maxMedianMs != null && r.elapsedMs.median > r.maxMedianMs!) {
        final median = r.elapsedMs.median.toStringAsFixed(3);
        reasons.add('median=${median}ms, budget=${r.maxMedianMs}ms');
      }
      void addMemReason(String label, int? budget, BenchmarkSampleStats? stat) {
        if (budget == null) return;
        if (stat == null) {
          reasons.add('$label=unmeasured, budget=${budget}B');
        } else if (stat.median > budget) {
          reasons.add('$label=${stat.median.round()}B, budget=${budget}B');
        }
      }

      addMemReason('rssDelta', r.maxRssDeltaBytes, r.memory?.rssDeltaBytes);
      addMemReason('heapDelta', r.maxHeapDeltaBytes, r.memory?.heapDeltaBytes);
      addMemReason('alloc', r.maxAllocatedBytes, r.memory?.allocatedBytes);
      for (final entry in r.metricBudgets.entries) {
        final raw = r.metrics[entry.key];
        if (raw is! num || !raw.toDouble().isFinite) {
          reasons.add('metric ${entry.key}=unmeasured, budget=${entry.value}');
        } else if (raw.toDouble() > entry.value) {
          reasons.add(
            'metric ${entry.key}=${raw.toDouble()}, budget=${entry.value}',
          );
        }
      }
      details.add('${r.name} (${reasons.join('; ')})');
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
    final hasRss = results.any((r) => r.memory?.rssDeltaBytes != null);
    final hasHeap = results.any((r) => r.memory?.heapDeltaBytes != null);
    final hasAlloc = results.any((r) => r.memory?.allocatedBytes != null);
    final memHeader = StringBuffer();
    if (hasRss) memHeader.write('   RSSΔ(KB)');
    if (hasHeap) memHeader.write('  HeapΔ(KB)');
    if (hasAlloc) memHeader.write('  Alloc(KB)');

    final buf = StringBuffer()
      ..writeln('$suiteName (${quick ? 'quick' : 'full'})')
      ..writeln(
        'Case                       Ops   Median(ms)  Min-Max(ms)'
        '        us/op        ops/s$memHeader',
      );
    for (final r in results) {
      final min = r.elapsedMs.min.toStringAsFixed(3);
      final max = r.elapsedMs.max.toStringAsFixed(3);
      final minMax = '$min-$max';
      final memCols = StringBuffer();
      if (hasRss) {
        final rss = r.memory?.rssDeltaBytes?.median;
        final text = rss == null ? '-' : (rss / 1024.0).toStringAsFixed(1);
        memCols.write(text.padLeft(11));
      }
      if (hasHeap) {
        final heap = r.memory?.heapDeltaBytes?.median;
        final text = heap == null ? '-' : (heap / 1024.0).toStringAsFixed(1);
        memCols.write(text.padLeft(11));
      }
      if (hasAlloc) {
        final alloc = r.memory?.allocatedBytes?.median;
        final text = alloc == null ? '-' : (alloc / 1024.0).toStringAsFixed(1);
        memCols.write(text.padLeft(11));
      }
      buf.writeln(
        '${r.name.padRight(26)}'
        '${'${r.operations}'.padLeft(6)}'
        '${r.elapsedMs.median.toStringAsFixed(3).padLeft(12)}'
        '${minMax.padLeft(15)}'
        '${r.usPerOp.toStringAsFixed(3).padLeft(13)}'
        '${r.opsPerSec.toStringAsFixed(1).padLeft(13)}'
        '$memCols',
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
