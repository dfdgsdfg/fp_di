import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

/// Deterministic oracle expectation for a Flutter router benchmark case.
final class RouterWorkloadExpectation {
  /// Expected operation/transition count for one timed sample.
  final int expectedCount;

  /// Whether [expectedCount] (`count`) must match strictly.
  final bool strictCount;

  /// Expected masked checksum across the sample when non-null.
  final int? expectedChecksum;

  /// Expected final value reported for oracle validation when non-null.
  final int? expectedFinalValue;

  /// Creates a [RouterWorkloadExpectation].
  const RouterWorkloadExpectation({
    required this.expectedCount,
    this.strictCount = true,
    this.expectedChecksum,
    this.expectedFinalValue,
  });
}

/// Canonical workload configuration and oracles for Flutter router targets.
final class RouterWorkloadConfig {
  /// Whether quick mode operation counts are active.
  final bool quick;

  /// Operation count per timed sample keyed by canonical workload name.
  final Map<String, int> operationsByCase;

  /// Oracle expectations keyed by canonical workload name.
  final Map<String, RouterWorkloadExpectation> expectations;

  const RouterWorkloadConfig._({
    required this.quick,
    required this.operationsByCase,
    required this.expectations,
  });

  /// Canonical ordered list of Flutter router workload names.
  static const List<String> workloadOrder = <String>[
    'pushPopSyncCycle',
    'parseResolveMixed',
    'delegateWidgetChurn',
    'sessionProxyChurn',
    'queuedPolicyBurst',
  ];

  /// Builds canonical workload counts and precomputed oracle expectations.
  factory RouterWorkloadConfig({required bool quick}) {
    final ops = <String, int>{
      'pushPopSyncCycle': quick ? 100 : 1000,
      'parseResolveMixed': quick ? 100 : 1000,
      'delegateWidgetChurn': quick ? 20 : 100,
      'sessionProxyChurn': quick ? 30 : 200,
      'queuedPolicyBurst': quick ? 20 : 100,
    };

    final pushPopOps = ops['pushPopSyncCycle']!;
    final parseOps = ops['parseResolveMixed']!;
    final delegateOps = ops['delegateWidgetChurn']!;
    final proxyOps = ops['sessionProxyChurn']!;
    final queueOps = ops['queuedPolicyBurst']!;

    final expectations = <String, RouterWorkloadExpectation>{
      'pushPopSyncCycle': RouterWorkloadExpectation(
        expectedCount: pushPopOps * 2,
        expectedFinalValue: 1,
      ),
      'parseResolveMixed': _expectParseResolve(parseOps),
      'delegateWidgetChurn': RouterWorkloadExpectation(
        expectedCount: delegateOps * 3,
        expectedFinalValue: 1,
      ),
      'sessionProxyChurn': RouterWorkloadExpectation(
        expectedCount: proxyOps * 2,
        expectedFinalValue: proxyOps,
      ),
      'queuedPolicyBurst': RouterWorkloadExpectation(
        expectedCount: queueOps,
        expectedFinalValue: queueOps,
      ),
    };

    return RouterWorkloadConfig._(
      quick: quick,
      operationsByCase: Map<String, int>.unmodifiable(ops),
      expectations: Map<String, RouterWorkloadExpectation>.unmodifiable(
        expectations,
      ),
    );
  }

  /// Returns configured operation count for [caseName].
  int opsFor(String caseName) =>
      operationsByCase[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  /// Returns oracle expectation for [caseName].
  RouterWorkloadExpectation expectedFor(String caseName) =>
      expectations[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  static RouterWorkloadExpectation _expectParseResolve(int ops) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      final tag = switch (i & 3) {
        0 => 1,
        1 => 2,
        2 => 3,
        _ => 4,
      };
      acc = (acc + tag) & 0x3fffffff;
    }
    return RouterWorkloadExpectation(
      expectedCount: ops,
      expectedChecksum: acc,
      expectedFinalValue: ops,
    );
  }
}

/// Environment-configured execution options for router widget test targets.
final class RouterBenchEnv {
  /// Whether quick mode is enabled (`ROUTER_BENCH_QUICK=1`).
  final bool quick;

  /// Timed sample count (`ROUTER_BENCH_SAMPLES`).
  final int samples;

  /// Warmup sample count (`ROUTER_BENCH_WARMUP`).
  final int warmupSamples;

  /// Optional JSON output file path (`ROUTER_BENCH_OUT_JSON`).
  final String? outJsonPath;

  /// Optional `temporal_prop` artifact directory (`ROUTER_BENCH_ARTIFACT_DIR`).
  final String? artifactDir;

  /// Creates a [RouterBenchEnv].
  const RouterBenchEnv({
    required this.quick,
    required this.samples,
    required this.warmupSamples,
    required this.outJsonPath,
    required this.artifactDir,
  });

  /// Reads benchmark options from `Platform.environment`.
  factory RouterBenchEnv.fromPlatform() {
    final env = Platform.environment;
    final quick = env['ROUTER_BENCH_QUICK'] == '1';
    final samples = int.tryParse(env['ROUTER_BENCH_SAMPLES'] ?? '') ?? 5;
    final warmup = int.tryParse(env['ROUTER_BENCH_WARMUP'] ?? '') ?? 2;
    final outJson = env['ROUTER_BENCH_OUT_JSON'];
    final artifactDir = env['ROUTER_BENCH_ARTIFACT_DIR'];
    return RouterBenchEnv(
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

/// Adapter contract implemented by each Flutter router benchmark target.
abstract interface class RouterBenchmarkAdapter {
  /// Stable identifier used for artifacts, diffs, and CLI filtering.
  String get targetId;

  /// Human-readable target label.
  String get displayName;

  /// Package version string resolved for this benchmark target.
  String get version;

  /// Builds the canonical 5 [BenchmarkCase] workloads for [config].
  List<BenchmarkCase> buildCases(RouterWorkloadConfig config);
}

/// Normalized harness executing a [RouterBenchmarkAdapter] via
/// [BenchmarkRunner], verifying oracle invariants, and writing JSON output.
final class RouterBenchmarkHarness {
  /// Creates a [RouterBenchmarkHarness].
  const RouterBenchmarkHarness();

  /// Executes [adapter] for [env], verifies all oracles, and emits JSON.
  Future<BenchmarkSuiteReport> runAdapter(
    RouterBenchmarkAdapter adapter, {
    required RouterBenchEnv env,
  }) async {
    final config = RouterWorkloadConfig(quick: env.quick);
    final runner = BenchmarkRunner(
      defaultSamples: env.samples,
      defaultWarmupSamples: env.warmupSamples,
    );
    final suite = await runner.runSuite(
      'router_${adapter.targetId}',
      adapter.buildCases(config),
      quick: env.quick,
      seed: 0x72747262,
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
/// `benchmark/router_harness.dart`.
Directory findRouterWorkspaceRoot([Directory? start]) {
  var dir = (start ?? Directory.current).absolute;
  while (!File('${dir.path}/pubspec.yaml').existsSync() ||
      !File('${dir.path}/benchmark/router_harness.dart').existsSync()) {
    if (dir.parent.path == dir.path) {
      throw StateError('Workspace root not found');
    }
    dir = dir.parent;
  }
  return dir;
}

/// Reads the `version:` field from a `pubspec.yaml` file at [path].
String readRouterPubspecVersion(String path, {String fallback = 'unknown'}) {
  final file = File(path);
  if (!file.existsSync()) return fallback;
  final match = RegExp(
    r'^version:\s*([^\s#]+)',
    multiLine: true,
  ).firstMatch(file.readAsStringSync());
  return match?.group(1) ?? fallback;
}
