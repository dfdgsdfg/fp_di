import 'dart:convert';

import 'benchmark_report.dart';

/// Before/after median comparison for one benchmark case across latency and
/// optional memory measurements.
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

  /// Baseline median OS RSS delta in bytes, when collected.
  final double? beforeRssDeltaBytes;

  /// Candidate median OS RSS delta in bytes, when collected.
  final double? afterRssDeltaBytes;

  /// Ratio `afterRssDeltaBytes / beforeRssDeltaBytes` when positive.
  final double? rssDeltaRatio;

  /// Baseline median VM live-heap delta in bytes, when collected.
  final double? beforeHeapDeltaBytes;

  /// Candidate median VM live-heap delta in bytes, when collected.
  final double? afterHeapDeltaBytes;

  /// Ratio `afterHeapDeltaBytes / beforeHeapDeltaBytes` when positive.
  final double? heapDeltaRatio;

  /// Baseline median allocated bytes, when collected.
  final double? beforeAllocatedBytes;

  /// Candidate median allocated bytes, when collected.
  final double? afterAllocatedBytes;

  /// Ratio `afterAllocatedBytes / beforeAllocatedBytes` when positive.
  final double? allocatedRatio;

  /// Whether memory usage regressed beyond `memoryRegressionThreshold`.
  final bool memoryRegressed;

  /// Whether memory usage improved beyond `memoryImprovementThreshold`.
  final bool memoryImproved;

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
    this.beforeRssDeltaBytes,
    this.afterRssDeltaBytes,
    this.rssDeltaRatio,
    this.beforeHeapDeltaBytes,
    this.afterHeapDeltaBytes,
    this.heapDeltaRatio,
    this.beforeAllocatedBytes,
    this.afterAllocatedBytes,
    this.allocatedRatio,
    this.memoryRegressed = false,
    this.memoryImproved = false,
  });

  /// Serializes this case comparison to JSON, omitting uncollected memory
  /// fields for latency-only backward compatibility.
  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'beforeMedianMs': beforeMedianMs,
    'afterMedianMs': afterMedianMs,
    'deltaMs': deltaMs,
    'medianRatio': medianRatio,
    'speedup': speedup,
    'regressed': regressed,
    'improved': improved,
    if (beforeRssDeltaBytes != null) 'beforeRssDeltaBytes': beforeRssDeltaBytes,
    if (afterRssDeltaBytes != null) 'afterRssDeltaBytes': afterRssDeltaBytes,
    if (rssDeltaRatio != null) 'rssDeltaRatio': rssDeltaRatio,
    if (beforeHeapDeltaBytes != null)
      'beforeHeapDeltaBytes': beforeHeapDeltaBytes,
    if (afterHeapDeltaBytes != null) 'afterHeapDeltaBytes': afterHeapDeltaBytes,
    if (heapDeltaRatio != null) 'heapDeltaRatio': heapDeltaRatio,
    if (beforeAllocatedBytes != null)
      'beforeAllocatedBytes': beforeAllocatedBytes,
    if (afterAllocatedBytes != null) 'afterAllocatedBytes': afterAllocatedBytes,
    if (allocatedRatio != null) 'allocatedRatio': allocatedRatio,
    if (_hasAnyMemory) 'memoryRegressed': memoryRegressed,
    if (_hasAnyMemory) 'memoryImproved': memoryImproved,
  };

  bool get _hasAnyMemory =>
      (beforeRssDeltaBytes != null && afterRssDeltaBytes != null) ||
      (beforeHeapDeltaBytes != null && afterHeapDeltaBytes != null) ||
      (beforeAllocatedBytes != null && afterAllocatedBytes != null);
}

/// Before/after comparison of two [BenchmarkSuiteReport] JSON maps.
final class BenchmarkDiff {
  /// Comparisons for cases shared between baseline and candidate reports.
  final List<BenchmarkCaseDiff> cases;

  /// Case names added in the candidate report.
  final List<String> addedCases;

  /// Case names removed since the baseline report.
  final List<String> removedCases;

  /// Relative latency slowdown tolerance before marking a case [regressed].
  final double regressionThreshold;

  /// Relative latency speedup tolerance required to mark a case [improved].
  final double improvementThreshold;

  /// Relative memory growth tolerance before marking a case
  /// [BenchmarkCaseDiff.memoryRegressed].
  final double memoryRegressionThreshold;

  /// Relative memory reduction tolerance required to mark a case
  /// [BenchmarkCaseDiff.memoryImproved].
  final double memoryImprovementThreshold;

  /// Minimum baseline bytes required before computing relative memory ratios.
  final int minMemoryBaselineBytes;

  /// Creates a [BenchmarkDiff].
  BenchmarkDiff({
    required List<BenchmarkCaseDiff> cases,
    required List<String> addedCases,
    required List<String> removedCases,
    required this.regressionThreshold,
    required this.improvementThreshold,
    this.memoryRegressionThreshold = 0.10,
    this.memoryImprovementThreshold = 0.10,
    this.minMemoryBaselineBytes = 4096,
  }) : cases = List<BenchmarkCaseDiff>.unmodifiable(cases),
       addedCases = List<String>.unmodifiable(addedCases),
       removedCases = List<String>.unmodifiable(removedCases);

  /// Whether any shared case regressed in latency or memory.
  bool get hasRegressions => cases.any((c) => c.regressed || c.memoryRegressed);

  /// Whether any shared case regressed in memory beyond
  /// [memoryRegressionThreshold].
  bool get hasMemoryRegressions => cases.any((c) => c.memoryRegressed);

  /// Whether no case regressed in latency or memory and at least one case
  /// improved.
  bool get improved =>
      !hasRegressions && cases.any((c) => c.improved || c.memoryImproved);

  /// Subset of [cases] where latency `regressed == true`.
  List<BenchmarkCaseDiff> get regressions =>
      List<BenchmarkCaseDiff>.unmodifiable([
        for (final c in cases)
          if (c.regressed) c,
      ]);

  /// Subset of [cases] where `memoryRegressed == true`.
  List<BenchmarkCaseDiff> get memoryRegressions =>
      List<BenchmarkCaseDiff>.unmodifiable([
        for (final c in cases)
          if (c.memoryRegressed) c,
      ]);

  /// Subset of [cases] where latency `improved == true`.
  List<BenchmarkCaseDiff> get improvements =>
      List<BenchmarkCaseDiff>.unmodifiable([
        for (final c in cases)
          if (c.improved) c,
      ]);

  /// Subset of [cases] where `memoryImproved == true`.
  List<BenchmarkCaseDiff> get memoryImprovements =>
      List<BenchmarkCaseDiff>.unmodifiable([
        for (final c in cases)
          if (c.memoryImproved) c,
      ]);

  /// Compares two [BenchmarkSuiteReport] instances directly.
  static BenchmarkDiff compareReports(
    BenchmarkSuiteReport before,
    BenchmarkSuiteReport after, {
    double regressionThreshold = 0.05,
    double improvementThreshold = 0.05,
    double memoryRegressionThreshold = 0.10,
    double memoryImprovementThreshold = 0.10,
    int minMemoryBaselineBytes = 4096,
  }) => compare(
    before.toJson(),
    after.toJson(),
    regressionThreshold: regressionThreshold,
    improvementThreshold: improvementThreshold,
    memoryRegressionThreshold: memoryRegressionThreshold,
    memoryImprovementThreshold: memoryImprovementThreshold,
    minMemoryBaselineBytes: minMemoryBaselineBytes,
  );

  /// Compares baseline [before] and candidate [after] `report.json` payloads.
  static BenchmarkDiff compare(
    Map<String, Object?> before,
    Map<String, Object?> after, {
    double regressionThreshold = 0.05,
    double improvementThreshold = 0.05,
    double memoryRegressionThreshold = 0.10,
    double memoryImprovementThreshold = 0.10,
    int minMemoryBaselineBytes = 4096,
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
    if (!memoryRegressionThreshold.isFinite || memoryRegressionThreshold < 0) {
      throw ArgumentError.value(
        memoryRegressionThreshold,
        'memoryRegressionThreshold',
        'Must be finite and >= 0',
      );
    }
    if (!memoryImprovementThreshold.isFinite ||
        memoryImprovementThreshold < 0 ||
        memoryImprovementThreshold >= 1) {
      throw ArgumentError.value(
        memoryImprovementThreshold,
        'memoryImprovementThreshold',
        'Must be finite in [0, 1)',
      );
    }
    if (minMemoryBaselineBytes < 0) {
      throw ArgumentError.value(
        minMemoryBaselineBytes,
        'minMemoryBaselineBytes',
        'Must be >= 0',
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

    double? positiveRatio(double? a, double? b) {
      if (a == null || b == null) return null;
      if (a <= 0 && b <= 0) return 1.0;
      if (a <= 0) return null;
      return b / a;
    }

    ({bool regressed, bool improved}) evalMemoryDelta(double? a, double? b) {
      if (a == null || b == null) return (regressed: false, improved: false);
      if (a >= minMemoryBaselineBytes && a > 0) {
        final ratio = b / a;
        return (
          regressed: ratio > 1.0 + memoryRegressionThreshold,
          improved: b >= 0 && ratio < 1.0 - memoryImprovementThreshold,
        );
      }
      final floor = minMemoryBaselineBytes * (1.0 + memoryRegressionThreshold);
      return (regressed: b > floor, improved: false);
    }

    final comparisons = <BenchmarkCaseDiff>[];
    for (final name in sharedNames) {
      final bEntry = beforeMap[name]!;
      final aEntry = afterMap[name]!;
      final beforeMedian = bEntry.medianMs;
      final afterMedian = aEntry.medianMs;
      final safeBefore = beforeMedian <= 0 ? 1e-6 : beforeMedian;
      final safeAfter = afterMedian <= 0 ? 1e-6 : afterMedian;
      final ratio = afterMedian <= 0 && beforeMedian <= 0
          ? 1.0
          : safeAfter / safeBefore;
      final speedup = afterMedian <= 0 && beforeMedian <= 0
          ? 1.0
          : safeBefore / safeAfter;

      final allocPair =
          (bEntry.allocatedBytes != null && aEntry.allocatedBytes != null)
          ? (bEntry.allocatedBytes, aEntry.allocatedBytes)
          : null;
      final heapPair =
          (bEntry.heapDeltaBytes != null && aEntry.heapDeltaBytes != null)
          ? (bEntry.heapDeltaBytes, aEntry.heapDeltaBytes)
          : null;
      final rssPair =
          (bEntry.rssDeltaBytes != null && aEntry.rssDeltaBytes != null)
          ? (bEntry.rssDeltaBytes, aEntry.rssDeltaBytes)
          : null;
      final primaryMem = allocPair ?? heapPair ?? rssPair;
      final memEval = primaryMem == null
          ? (regressed: false, improved: false)
          : evalMemoryDelta(primaryMem.$1, primaryMem.$2);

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
          beforeRssDeltaBytes: bEntry.rssDeltaBytes,
          afterRssDeltaBytes: aEntry.rssDeltaBytes,
          rssDeltaRatio: positiveRatio(
            bEntry.rssDeltaBytes,
            aEntry.rssDeltaBytes,
          ),
          beforeHeapDeltaBytes: bEntry.heapDeltaBytes,
          afterHeapDeltaBytes: aEntry.heapDeltaBytes,
          heapDeltaRatio: positiveRatio(
            bEntry.heapDeltaBytes,
            aEntry.heapDeltaBytes,
          ),
          beforeAllocatedBytes: bEntry.allocatedBytes,
          afterAllocatedBytes: aEntry.allocatedBytes,
          allocatedRatio: positiveRatio(
            bEntry.allocatedBytes,
            aEntry.allocatedBytes,
          ),
          memoryRegressed: memEval.regressed,
          memoryImproved: memEval.improved,
        ),
      );
    }

    return BenchmarkDiff(
      cases: comparisons,
      addedCases: added,
      removedCases: removed,
      regressionThreshold: regressionThreshold,
      improvementThreshold: improvementThreshold,
      memoryRegressionThreshold: memoryRegressionThreshold,
      memoryImprovementThreshold: memoryImprovementThreshold,
      minMemoryBaselineBytes: minMemoryBaselineBytes,
    );
  }

  static double? _readStatMedian(Object? rawStat) {
    if (rawStat is! Map) return null;
    final median = rawStat['median'];
    return (median is num && median.isFinite) ? median.toDouble() : null;
  }

  static Map<
    String,
    ({
      double medianMs,
      double? rssDeltaBytes,
      double? heapDeltaBytes,
      double? allocatedBytes,
    })
  >
  _indexBenchmarks(Object? rawList) {
    final map =
        <
          String,
          ({
            double medianMs,
            double? rssDeltaBytes,
            double? heapDeltaBytes,
            double? allocatedBytes,
          })
        >{};
    if (rawList is! List) return map;
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final name = entry['name'];
      final median = _readStatMedian(entry['elapsedMs']);
      if (name is! String || median == null) continue;
      final memory = entry['memory'];
      map[name] = (
        medianMs: median,
        rssDeltaBytes: memory is Map
            ? _readStatMedian(memory['rssDeltaBytes'])
            : null,
        heapDeltaBytes: memory is Map
            ? _readStatMedian(memory['heapDeltaBytes'])
            : null,
        allocatedBytes: memory is Map
            ? _readStatMedian(memory['allocatedBytes'])
            : null,
      );
    }
    return map;
  }

  /// Serializes this comparison to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'improved': improved,
    'hasRegressions': hasRegressions,
    if (cases.any((c) => c._hasAnyMemory))
      'hasMemoryRegressions': hasMemoryRegressions,
    'regressionThreshold': regressionThreshold,
    'improvementThreshold': improvementThreshold,
    if (cases.any((c) => c._hasAnyMemory)) ...<String, Object?>{
      'memoryRegressionThreshold': memoryRegressionThreshold,
      'memoryImprovementThreshold': memoryImprovementThreshold,
      'minMemoryBaselineBytes': minMemoryBaselineBytes,
    },
    if (addedCases.isNotEmpty) 'addedCases': addedCases,
    if (removedCases.isNotEmpty) 'removedCases': removedCases,
    'cases': [for (final c in cases) c.toJson()],
  };

  /// Returns formatted indented JSON for this diff.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of latency and memory changes across
  /// cases.
  String formatSummary() {
    final buf = StringBuffer()
      ..writeln(
        '[BenchmarkDiff] improved=$improved hasRegressions=$hasRegressions',
      );
    for (final c in cases) {
      final isBad = c.regressed || c.memoryRegressed;
      final isGood = c.improved || c.memoryImproved;
      final marker = isBad ? 'REGRESSED' : (isGood ? 'IMPROVED' : 'UNCHANGED');
      final memParts = <String>[];
      void addMemPart(String label, double? beforeB, double? afterB) {
        if (beforeB == null || afterB == null) return;
        memParts.add(
          '$label=${(beforeB / 1024.0).toStringAsFixed(1)}KB->'
          '${(afterB / 1024.0).toStringAsFixed(1)}KB',
        );
      }

      addMemPart('alloc', c.beforeAllocatedBytes, c.afterAllocatedBytes);
      addMemPart('heapΔ', c.beforeHeapDeltaBytes, c.afterHeapDeltaBytes);
      addMemPart('rssΔ', c.beforeRssDeltaBytes, c.afterRssDeltaBytes);
      final memSuffix = memParts.isEmpty ? '' : ' [${memParts.join(', ')}]';
      buf.writeln(
        '  [$marker] ${c.name}: '
        '${c.beforeMedianMs.toStringAsFixed(3)}ms -> '
        '${c.afterMedianMs.toStringAsFixed(3)}ms '
        '(${c.speedup.toStringAsFixed(2)}x)$memSuffix',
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
