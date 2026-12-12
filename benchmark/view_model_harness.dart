import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

/// Deterministic oracle expectation for a Flutter ViewModel benchmark case.
final class ViewModelWorkloadExpectation {
  /// Expected event/rebuild/dispose count for one timed sample.
  final int expectedCount;

  /// Whether [expectedCount] (`count`) must match strictly.
  final bool strictCount;

  /// Expected masked checksum across the sample when non-null.
  final int? expectedChecksum;

  /// Expected final value reported for oracle validation.
  final int? expectedFinalValue;

  /// Expected zero child widget rebuilds (set on `notificationDelivery`).
  final int? expectedWidgetRebuilds;

  /// Creates a [ViewModelWorkloadExpectation].
  const ViewModelWorkloadExpectation({
    required this.expectedCount,
    this.strictCount = true,
    this.expectedChecksum,
    this.expectedFinalValue,
    this.expectedWidgetRebuilds,
  });
}

/// Canonical workload configuration and oracles shared across Flutter
/// ViewModel targets.
final class ViewModelWorkloadConfig {
  /// Whether quick mode operation counts are active.
  final bool quick;

  /// Operation count per timed sample keyed by canonical workload name.
  final Map<String, int> operationsByCase;

  /// Oracle expectations keyed by canonical workload name.
  final Map<String, ViewModelWorkloadExpectation> expectations;

  const ViewModelWorkloadConfig._({
    required this.quick,
    required this.operationsByCase,
    required this.expectations,
  });

  /// Canonical ordered list of Flutter ViewModel workload names.
  static const List<String> workloadOrder = <String>[
    'widgetSliceRebuild50',
    'commandStatusCycle',
    'notificationDelivery',
    'multiSliceBatchFrame',
    'scopeMountChurn',
  ];

  /// Builds canonical workload counts and precomputed oracle expectations.
  factory ViewModelWorkloadConfig({required bool quick}) {
    final ops = <String, int>{
      'widgetSliceRebuild50': quick ? 20 : 100,
      'commandStatusCycle': quick ? 20 : 100,
      'notificationDelivery': quick ? 30 : 200,
      'multiSliceBatchFrame': quick ? 20 : 100,
      'scopeMountChurn': quick ? 10 : 50,
    };

    final sliceOps = ops['widgetSliceRebuild50']!;
    final cmdOps = ops['commandStatusCycle']!;
    final scopeOps = ops['scopeMountChurn']!;

    final expectations = <String, ViewModelWorkloadExpectation>{
      'widgetSliceRebuild50': ViewModelWorkloadExpectation(
        expectedCount: sliceOps,
        expectedFinalValue: sliceOps,
      ),
      'commandStatusCycle': ViewModelWorkloadExpectation(
        expectedCount: cmdOps,
        expectedFinalValue: cmdOps,
      ),
      'notificationDelivery': _expectNotifications(
        ops['notificationDelivery']!,
      ),
      'multiSliceBatchFrame': _expectMultiSliceBatch(
        ops['multiSliceBatchFrame']!,
      ),
      'scopeMountChurn': ViewModelWorkloadExpectation(
        expectedCount: scopeOps,
        expectedFinalValue: scopeOps,
      ),
    };

    return ViewModelWorkloadConfig._(
      quick: quick,
      operationsByCase: Map<String, int>.unmodifiable(ops),
      expectations: Map<String, ViewModelWorkloadExpectation>.unmodifiable(
        expectations,
      ),
    );
  }

  /// Returns configured operation count for [caseName].
  int opsFor(String caseName) =>
      operationsByCase[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  /// Returns oracle expectation for [caseName].
  ViewModelWorkloadExpectation expectedFor(String caseName) =>
      expectations[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  static ViewModelWorkloadExpectation _expectNotifications(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      acc = (acc + i) & 0x3fffffff;
    }
    return ViewModelWorkloadExpectation(
      expectedCount: ops,
      expectedChecksum: acc,
      expectedFinalValue: ops,
      expectedWidgetRebuilds: 0,
    );
  }

  static ViewModelWorkloadExpectation _expectMultiSliceBatch(int ops) {
    var acc = 0;
    var last = 0;
    for (var v = 1; v <= ops; v++) {
      final a = v;
      final b = v + 1;
      final c = v + 2;
      final d = v + 3;
      final ab = a + b;
      final cd = c + d;
      final ac = a + c;
      last = a + b + c + d;
      acc = (acc + ab + cd + ac + last) & 0x3fffffff;
    }
    return ViewModelWorkloadExpectation(
      expectedCount: ops * 4,
      expectedChecksum: acc,
      expectedFinalValue: last,
    );
  }
}

/// Environment-configured execution options for ViewModel widget test targets.
final class ViewModelBenchEnv {
  /// Whether quick mode is enabled (`VM_BENCH_QUICK=1`).
  final bool quick;

  /// Timed sample count (`VM_BENCH_SAMPLES`).
  final int samples;

  /// Warmup sample count (`VM_BENCH_WARMUP`).
  final int warmupSamples;

  /// Optional JSON output file path (`VM_BENCH_OUT_JSON`).
  final String? outJsonPath;

  /// Optional `temporal_prop` artifact directory (`VM_BENCH_ARTIFACT_DIR`).
  final String? artifactDir;

  /// Creates a [ViewModelBenchEnv].
  const ViewModelBenchEnv({
    required this.quick,
    required this.samples,
    required this.warmupSamples,
    required this.outJsonPath,
    required this.artifactDir,
  });

  /// Reads benchmark options from `Platform.environment`.
  factory ViewModelBenchEnv.fromPlatform() {
    final env = Platform.environment;
    final quick = env['VM_BENCH_QUICK'] == '1';
    final samples = int.tryParse(env['VM_BENCH_SAMPLES'] ?? '') ?? 5;
    final warmup = int.tryParse(env['VM_BENCH_WARMUP'] ?? '') ?? 2;
    final outJson = env['VM_BENCH_OUT_JSON'];
    final artifactDir = env['VM_BENCH_ARTIFACT_DIR'];
    return ViewModelBenchEnv(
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

/// Adapter contract implemented by each Flutter ViewModel benchmark target.
abstract interface class ViewModelBenchmarkAdapter {
  /// Stable identifier used for artifacts, diffs, and CLI filtering.
  String get targetId;

  /// Human-readable target label.
  String get displayName;

  /// Package version string resolved for this benchmark target.
  String get version;

  /// Builds the canonical 5 [BenchmarkCase] workloads for [config].
  List<BenchmarkCase> buildCases(ViewModelWorkloadConfig config);
}

/// Normalized harness executing a [ViewModelBenchmarkAdapter] via
/// [BenchmarkRunner], verifying oracle invariants, and writing JSON output.
final class ViewModelBenchmarkHarness {
  /// Creates a [ViewModelBenchmarkHarness].
  const ViewModelBenchmarkHarness();

  /// Executes [adapter] for [env], verifies all oracles, and emits JSON.
  Future<BenchmarkSuiteReport> runAdapter(
    ViewModelBenchmarkAdapter adapter, {
    required ViewModelBenchEnv env,
  }) async {
    final config = ViewModelWorkloadConfig(quick: env.quick);
    final runner = BenchmarkRunner(
      defaultSamples: env.samples,
      defaultWarmupSamples: env.warmupSamples,
    );
    final suite = await runner.runSuite(
      'vm_${adapter.targetId}',
      adapter.buildCases(config),
      quick: env.quick,
      seed: 0x766d626d,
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
      if (expected.expectedWidgetRebuilds != null) {
        final rebuilds = metrics['widgetRebuilds'];
        if (rebuilds != expected.expectedWidgetRebuilds) {
          throw StateError(
            'Widget rebuild mismatch on ${adapter.targetId}.${result.name}: '
            'expected ${expected.expectedWidgetRebuilds}, got $rebuilds',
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
/// `benchmark/view_model_harness.dart`.
Directory findVmWorkspaceRoot([Directory? start]) {
  var dir = (start ?? Directory.current).absolute;
  while (!File('${dir.path}/pubspec.yaml').existsSync() ||
      !File('${dir.path}/benchmark/view_model_harness.dart').existsSync()) {
    if (dir.parent.path == dir.path) {
      throw StateError('Workspace root not found');
    }
    dir = dir.parent;
  }
  return dir;
}

/// Reads the `version:` field from a `pubspec.yaml` file at [path].
String readVmPubspecVersion(String path, {String fallback = 'unknown'}) {
  final file = File(path);
  if (!file.existsSync()) return fallback;
  final match = RegExp(
    r'^version:\s*([^\s#]+)',
    multiLine: true,
  ).firstMatch(file.readAsStringSync());
  return match?.group(1) ?? fallback;
}

/// Reads the resolved package version for [packageName] from a `pubspec.lock`.
String readVmLockfileVersion(
  String lockfilePath,
  String packageName, {
  String fallback = 'unknown',
}) {
  final file = File(lockfilePath);
  if (!file.existsSync()) return fallback;
  var inPackages = false;
  var inTarget = false;
  for (final raw in file.readAsLinesSync()) {
    if (raw == 'packages:') {
      inPackages = true;
      continue;
    }
    if (!inPackages) continue;
    if (raw.isNotEmpty && !raw.startsWith(' ')) break;
    if (raw.startsWith('  ') && !raw.startsWith('    ') && raw.endsWith(':')) {
      inTarget = raw.trim() == '$packageName:';
      continue;
    }
    if (inTarget) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('version:')) {
        return trimmed
            .substring('version:'.length)
            .trim()
            .replaceAll('"', '')
            .replaceAll("'", '');
      }
    }
  }
  return fallback;
}
