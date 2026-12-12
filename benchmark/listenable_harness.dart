import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

/// Deterministic oracle expectation for a Flutter listenable benchmark case.
final class ListenableWorkloadExpectation {
  /// Expected listener/rebuild count for one timed sample.
  final int expectedCount;

  /// Whether [expectedCount] (`notifications`) must match strictly.
  ///
  /// When `false`, the workload verifies exact final state (`finalValue`)
  /// while surfacing redundant intermediate notifications in reports.
  final bool strictCount;

  /// Expected masked checksum across the sample when [strictCount] is `true`.
  final int? expectedChecksum;

  /// Optional expected final sink value for headless propagation workloads.
  final int? expectedFinalValue;

  /// Creates a [ListenableWorkloadExpectation].
  const ListenableWorkloadExpectation({
    required this.expectedCount,
    this.strictCount = true,
    this.expectedChecksum,
    this.expectedFinalValue,
  });
}

/// Canonical workload configuration and oracles shared across Flutter
/// listenable targets.
final class ListenableWorkloadConfig {
  /// Whether quick mode operation counts are active.
  final bool quick;

  /// Operation count per timed sample keyed by canonical workload name.
  final Map<String, int> operationsByCase;

  /// Oracle expectations keyed by canonical workload name.
  final Map<String, ListenableWorkloadExpectation> expectations;

  const ListenableWorkloadConfig._({
    required this.quick,
    required this.operationsByCase,
    required this.expectations,
  });

  /// Canonical ordered list of Flutter/ValueListenable workload names.
  static const List<String> workloadOrder = <String>[
    'readAttached',
    'readDetached',
    'singleMapPropagate',
    'deepChain10',
    'diamondGlitch',
    'wideFanOut100',
    'widgetRowSlice100',
    'widgetBatchMultiWrite',
    'selectiveInactiveWrite',
    'widgetSelectiveSwitch',
  ];

  /// Builds the canonical configuration and precomputes oracle expectations.
  factory ListenableWorkloadConfig({required bool quick}) {
    final ops = <String, int>{
      'readAttached': quick ? 50000 : 500000,
      'readDetached': quick ? 50000 : 500000,
      'singleMapPropagate': quick ? 5000 : 100000,
      'deepChain10': quick ? 2000 : 50000,
      'diamondGlitch': quick ? 2000 : 50000,
      'wideFanOut100': quick ? 500 : 5000,
      'widgetRowSlice100': quick ? 20 : 100,
      'widgetBatchMultiWrite': quick ? 20 : 100,
      'selectiveInactiveWrite': quick ? 5000 : 100000,
      'widgetSelectiveSwitch': quick ? 20 : 100,
    };

    final expectations = <String, ListenableWorkloadExpectation>{
      'readAttached': _expectConstantRead(ops['readAttached']!, 42),
      'readDetached': _expectConstantRead(ops['readDetached']!, 42),
      'singleMapPropagate': _expectSingleMap(ops['singleMapPropagate']!),
      'deepChain10': _expectDeepChain10(ops['deepChain10']!),
      'diamondGlitch': _expectDiamondGlitch(ops['diamondGlitch']!),
      'wideFanOut100': _expectWideFanOut100(ops['wideFanOut100']!),
      'widgetRowSlice100': ListenableWorkloadExpectation(
        expectedCount: ops['widgetRowSlice100']!,
        expectedFinalValue: ops['widgetRowSlice100'],
      ),
      'widgetBatchMultiWrite': ListenableWorkloadExpectation(
        expectedCount: ops['widgetBatchMultiWrite']!,
      ),
      'selectiveInactiveWrite': const ListenableWorkloadExpectation(
        expectedCount: 0,
        strictCount: false,
        expectedFinalValue: 10,
      ),
      'widgetSelectiveSwitch': ListenableWorkloadExpectation(
        expectedCount: ops['widgetSelectiveSwitch']!,
      ),
    };

    return ListenableWorkloadConfig._(
      quick: quick,
      operationsByCase: Map<String, int>.unmodifiable(ops),
      expectations: Map<String, ListenableWorkloadExpectation>.unmodifiable(
        expectations,
      ),
    );
  }

  /// Returns configured operation count for [caseName].
  int opsFor(String caseName) =>
      operationsByCase[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  /// Returns oracle expectation for [caseName].
  ListenableWorkloadExpectation expectedFor(String caseName) =>
      expectations[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  static ListenableWorkloadExpectation _expectConstantRead(int ops, int val) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      acc = (acc + val) & 0x3fffffff;
    }
    return ListenableWorkloadExpectation(
      expectedCount: 0,
      expectedChecksum: acc,
      expectedFinalValue: val,
    );
  }

  static ListenableWorkloadExpectation _expectSingleMap(int ops) {
    var acc = 0;
    var last = 0;
    for (var i = 1; i <= ops; i++) {
      last = (i * 3 + 1) & 0x3fffffff;
      acc = (acc + last) & 0x3fffffff;
    }
    return ListenableWorkloadExpectation(
      expectedCount: ops,
      expectedChecksum: acc,
      expectedFinalValue: last,
    );
  }

  static ListenableWorkloadExpectation _expectDeepChain10(int ops) {
    var acc = 0;
    var last = 0;
    for (var i = 1; i <= ops; i++) {
      last = (i + 10) & 0x3fffffff;
      acc = (acc + last) & 0x3fffffff;
    }
    return ListenableWorkloadExpectation(
      expectedCount: ops,
      expectedChecksum: acc,
      expectedFinalValue: last,
    );
  }

  static ListenableWorkloadExpectation _expectDiamondGlitch(int ops) {
    var acc = 0;
    var last = 0;
    for (var i = 1; i <= ops; i++) {
      final left = (i * 2) & 0x3fffffff;
      final right = (i * 3) & 0x3fffffff;
      last = (left + right) & 0x3fffffff;
      acc = (acc + last) & 0x3fffffff;
    }
    return ListenableWorkloadExpectation(
      expectedCount: ops,
      strictCount: false,
      expectedChecksum: acc,
      expectedFinalValue: last,
    );
  }

  static ListenableWorkloadExpectation _expectWideFanOut100(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      for (var k = 0; k < 100; k++) {
        acc = (acc + ((i + k) & 0x3fffffff)) & 0x3fffffff;
      }
    }
    return ListenableWorkloadExpectation(
      expectedCount: ops * 100,
      expectedChecksum: acc,
      expectedFinalValue: (ops + 99) & 0x3fffffff,
    );
  }
}

/// Environment-configured execution options for Flutter benchmark test scripts.
final class ListenableBenchEnv {
  /// Whether quick mode is enabled (`LISTENABLE_BENCH_QUICK=1`).
  final bool quick;

  /// Timed sample count (`LISTENABLE_BENCH_SAMPLES`).
  final int samples;

  /// Warmup sample count (`LISTENABLE_BENCH_WARMUP`).
  final int warmupSamples;

  /// Optional JSON output file path (`LISTENABLE_BENCH_OUT_JSON`).
  final String? outJsonPath;

  /// Optional `temporal_prop` artifact dir
  /// (`LISTENABLE_BENCH_ARTIFACT_DIR`).
  final String? artifactDir;

  /// Creates [ListenableBenchEnv].
  const ListenableBenchEnv({
    required this.quick,
    required this.samples,
    required this.warmupSamples,
    required this.outJsonPath,
    required this.artifactDir,
  });

  /// Reads benchmark options from `Platform.environment`.
  factory ListenableBenchEnv.fromPlatform() {
    final env = Platform.environment;
    final quick = env['LISTENABLE_BENCH_QUICK'] == '1';
    final samples = int.tryParse(env['LISTENABLE_BENCH_SAMPLES'] ?? '') ?? 5;
    final warmup = int.tryParse(env['LISTENABLE_BENCH_WARMUP'] ?? '') ?? 2;
    final outJson = env['LISTENABLE_BENCH_OUT_JSON'];
    final artifactDir = env['LISTENABLE_BENCH_ARTIFACT_DIR'];
    return ListenableBenchEnv(
      quick: quick,
      samples: samples < 1 ? 1 : samples,
      warmupSamples: warmup < 0 ? 0 : warmup,
      outJsonPath: (outJson != null && outJson.isNotEmpty) ? outJson : null,
      artifactDir: (artifactDir != null && artifactDir.isNotEmpty)
          ? artifactDir
          : null,
    );
  }
}

/// Adapter contract implemented by each Flutter listenable benchmark target.
abstract interface class ListenableBenchmarkAdapter {
  /// Stable identifier used for artifacts, diffs, and CLI filtering.
  String get targetId;

  /// Human-readable target label.
  String get displayName;

  /// Package version string resolved for this benchmark target.
  String get version;

  /// Builds the canonical 8 [BenchmarkCase] workloads for [config].
  List<BenchmarkCase> buildCases(ListenableWorkloadConfig config);
}

/// Normalized harness executing a [ListenableBenchmarkAdapter] via
/// [BenchmarkRunner], verifying oracle invariants, and writing JSON output.
final class ListenableBenchmarkHarness {
  /// Creates a [ListenableBenchmarkHarness].
  const ListenableBenchmarkHarness();

  /// Executes [adapter] for [env], verifies all oracles, and emits results.
  Future<BenchmarkSuiteReport> runAdapter(
    ListenableBenchmarkAdapter adapter, {
    required ListenableBenchEnv env,
  }) async {
    final config = ListenableWorkloadConfig(quick: env.quick);
    final runner = BenchmarkRunner(
      defaultSamples: env.samples,
      defaultWarmupSamples: env.warmupSamples,
    );
    final suite = await runner.runSuite(
      'listenable_${adapter.targetId}',
      adapter.buildCases(config),
      quick: env.quick,
      seed: 0x6c697374,
      metadata: <String, Object?>{
        'targetId': adapter.targetId,
        'displayName': adapter.displayName,
        'version': adapter.version,
      },
      artifactDir: env.artifactDir,
    );

    for (final result in suite.results) {
      final expected = config.expectedFor(result.name);
      final metrics = result.metrics;
      final finalValue = metrics['finalValue'];
      if (expected.expectedFinalValue != null &&
          finalValue != expected.expectedFinalValue) {
        throw StateError(
          'Final value mismatch on ${adapter.targetId}.${result.name}: '
          'expected ${expected.expectedFinalValue}, got $finalValue',
        );
      }
      if (metrics['finalValueMatches'] == false) {
        throw StateError(
          'Oracle state assertion failed on '
          '${adapter.targetId}.${result.name}',
        );
      }

      final count = metrics['count'];
      if (expected.strictCount && count != expected.expectedCount) {
        throw StateError(
          'Count mismatch on ${adapter.targetId}.${result.name}: '
          'expected ${expected.expectedCount}, got $count',
        );
      }

      if (expected.strictCount && expected.expectedChecksum != null) {
        final checksum = metrics['checksum'];
        if (checksum != expected.expectedChecksum) {
          throw StateError(
            'Checksum mismatch on ${adapter.targetId}.${result.name}: '
            'expected ${expected.expectedChecksum}, got $checksum',
          );
        }
      }
    }

    final payload = <String, Object?>{
      'targetId': adapter.targetId,
      'displayName': adapter.displayName,
      'version': adapter.version,
      'dartVersion': Platform.version,
      'quick': env.quick,
      'oracleVerified': true,
      'suite': suite.toJson(),
    };

    final outPath = env.outJsonPath;
    if (outPath != null) {
      final file = File(outPath)..parent.createSync(recursive: true);
      file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(payload),
      );
    }

    return suite;
  }
}

/// Resolves workspace root containing `pubspec.yaml` and
/// `benchmark/listenable_harness.dart`.
Directory findListenableWorkspaceRoot([Directory? start]) {
  var dir = (start ?? Directory.current).absolute;
  while (!File('${dir.path}/pubspec.yaml').existsSync() ||
      !File('${dir.path}/benchmark/listenable_harness.dart').existsSync()) {
    if (dir.parent.path == dir.path) {
      throw StateError('Workspace root not found');
    }
    dir = dir.parent;
  }
  return dir;
}

/// Reads the `version:` field from a `pubspec.yaml` file at [path].
String readListenablePubspecVersion(
  String path, {
  String fallback = 'unknown',
}) {
  final file = File(path);
  if (!file.existsSync()) return fallback;
  final match = RegExp(
    r'^version:\s*([^\s#]+)',
    multiLine: true,
  ).firstMatch(file.readAsStringSync());
  return match?.group(1) ?? fallback;
}
