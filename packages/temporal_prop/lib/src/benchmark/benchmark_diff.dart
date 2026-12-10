import 'dart:convert';

import 'benchmark_report.dart';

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
