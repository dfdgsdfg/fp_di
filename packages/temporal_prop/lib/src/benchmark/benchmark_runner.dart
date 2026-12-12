import 'dart:async';
import 'dart:math';

import '../pbt/artifact_bundle.dart';
import '../pbt/artifact_writer.dart';
import '../pbt/gen.dart';
import 'benchmark_report.dart';
import 'memory_sampler.dart';

typedef _CaseRunner =
    FutureOr<BenchmarkCaseResult> Function({
      required int defaultWarmupSamples,
      required int defaultSamples,
      required bool quick,
      required int? suiteSeed,
      required MemorySampler? suiteMemorySampler,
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

  /// Optional median RSS delta budget in bytes.
  final int? maxRssDeltaBytes;

  /// Optional median VM live-heap delta budget in bytes.
  final int? maxHeapDeltaBytes;

  /// Optional median allocated bytes budget.
  final int? maxAllocatedBytes;

  /// Optional upper-bound budgets applied to numeric entries in `metrics`.
  final Map<String, double> metricBudgets;

  /// Optional per-case memory sampler overriding
  /// [BenchmarkRunner.memorySampler].
  final MemorySampler? memorySampler;

  final _CaseRunner _run;

  const BenchmarkCase._({
    required this.name,
    required this.operations,
    this.warmupSamples,
    this.samples,
    this.maxMedianMs,
    this.maxRssDeltaBytes,
    this.maxHeapDeltaBytes,
    this.maxAllocatedBytes,
    this.metricBudgets = const <String, double>{},
    this.memorySampler,
    required _CaseRunner run,
  }) : _run = run;

  static void _validateCaseConfig({
    required int operations,
    int? warmupSamples,
    int? samples,
    double? maxMedianMs,
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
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

  static Future<BenchmarkCaseResult> _runFastPath<S>({
    required String name,
    required int operations,
    required int warmups,
    required int sampleCount,
    required double? maxMedianMs,
    required int? maxRssDeltaBytes,
    required int? maxHeapDeltaBytes,
    required int? maxAllocatedBytes,
    required Map<String, double> metricBudgets,
    required MemorySampler? sampler,
    required FutureOr<S> Function() prepare,
    required FutureOr<void> Function(S state) body,
    FutureOr<void> Function(S state)? warmup,
    FutureOr<void> Function(S state)? teardown,
    Map<String, Object?> Function(S state)? metrics,
  }) async {
    final state = await prepare();
    try {
      final Object? Function(S state) invokeWarmup = warmup ?? body;
      for (var i = 0; i < warmups; i++) {
        final w = invokeWarmup(state);
        if (w is Future) {
          await w;
        }
      }
      final Object? Function(S state) invokeBody = body;
      final recorded = <double>[];
      final memorySamples = sampler == null ? null : <MemorySample>[];
      for (var i = 0; i < sampleCount; i++) {
        MemorySnapshot? before;
        if (sampler != null) {
          final rawBefore = sampler.captureBefore();
          before = rawBefore is Future<MemorySnapshot>
              ? await rawBefore
              : rawBefore;
        }
        final sw = Stopwatch()..start();
        final r = invokeBody(state);
        if (r is Future) {
          await r;
        }
        sw.stop();
        if (sampler != null && before != null) {
          final rawAfter = sampler.captureAfter();
          final after = rawAfter is Future<MemorySnapshot>
              ? await rawAfter
              : rawAfter;
          memorySamples!.add(MemorySample.between(before, after));
        }
        recorded.add(sw.elapsedMicroseconds / 1000.0);
      }
      final memoryStats =
          (sampler != null && memorySamples != null && memorySamples.isNotEmpty)
          ? BenchmarkMemoryStats.fromSamples(
              sampler: sampler.name,
              samples: memorySamples,
            )
          : null;
      return BenchmarkCaseResult.fromElapsedMs(
        name: name,
        operations: operations,
        sampleElapsedMs: recorded,
        warmupSamples: warmups,
        maxMedianMs: maxMedianMs,
        maxRssDeltaBytes: maxRssDeltaBytes,
        maxHeapDeltaBytes: maxHeapDeltaBytes,
        maxAllocatedBytes: maxAllocatedBytes,
        metricBudgets: metricBudgets,
        memory: memoryStats,
        metrics: metrics?.call(state) ?? const <String, Object?>{},
      );
    } finally {
      await teardown?.call(state);
    }
  }

  /// Defines a synchronous benchmark case timed with [Stopwatch] without any
  /// `Future` or microtask scheduling overhead inside the timed loop.
  factory BenchmarkCase.sync({
    required String name,
    required int operations,
    required void Function() body,
    void Function()? warmup,
    int? warmupSamples,
    int? samples,
    double? maxMedianMs,
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
    Map<String, num> metricBudgets = const <String, num>{},
    MemorySampler? memorySampler,
    Map<String, Object?> Function()? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
    );
    final frozenMetricBudgets = BenchmarkCaseResult.freezeMetricBudgets(
      metricBudgets,
    );
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: frozenMetricBudgets,
      memorySampler: memorySampler,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
            required suiteMemorySampler,
          }) {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            final sampler = memorySampler ?? suiteMemorySampler;
            if (sampler != null) {
              return _runFastPath<Null>(
                name: name,
                operations: operations,
                warmups: warmups,
                sampleCount: sampleCount,
                maxMedianMs: maxMedianMs,
                maxRssDeltaBytes: maxRssDeltaBytes,
                maxHeapDeltaBytes: maxHeapDeltaBytes,
                maxAllocatedBytes: maxAllocatedBytes,
                metricBudgets: frozenMetricBudgets,
                sampler: sampler,
                prepare: () => null,
                warmup: warmup == null ? null : (_) => warmup(),
                body: (_) => body(),
                metrics: metrics == null ? null : (_) => metrics(),
              );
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
              maxRssDeltaBytes: maxRssDeltaBytes,
              maxHeapDeltaBytes: maxHeapDeltaBytes,
              maxAllocatedBytes: maxAllocatedBytes,
              metricBudgets: frozenMetricBudgets,
              metrics: metrics?.call() ?? const <String, Object?>{},
            );
          },
    );
  }

  /// Defines an asynchronous benchmark case timed with [Stopwatch] across
  /// `await body()` per sample.
  factory BenchmarkCase.async({
    required String name,
    required int operations,
    required Future<void> Function() body,
    Future<void> Function()? warmup,
    int? warmupSamples,
    int? samples,
    double? maxMedianMs,
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
    Map<String, num> metricBudgets = const <String, num>{},
    MemorySampler? memorySampler,
    Map<String, Object?> Function()? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
    );
    final frozenMetricBudgets = BenchmarkCaseResult.freezeMetricBudgets(
      metricBudgets,
    );
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: frozenMetricBudgets,
      memorySampler: memorySampler,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
            required suiteMemorySampler,
          }) async {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            final sampler = memorySampler ?? suiteMemorySampler;
            for (var i = 0; i < warmups; i++) {
              await (warmup ?? body)();
            }
            final recorded = <double>[];
            final memorySamples = sampler == null ? null : <MemorySample>[];
            for (var i = 0; i < sampleCount; i++) {
              final before = sampler == null
                  ? null
                  : await sampler.captureBefore();
              final sw = Stopwatch()..start();
              await body();
              sw.stop();
              if (sampler != null && before != null) {
                final after = await sampler.captureAfter();
                memorySamples!.add(MemorySample.between(before, after));
              }
              recorded.add(sw.elapsedMicroseconds / 1000.0);
            }
            final memoryStats =
                (sampler != null &&
                    memorySamples != null &&
                    memorySamples.isNotEmpty)
                ? BenchmarkMemoryStats.fromSamples(
                    sampler: sampler.name,
                    samples: memorySamples,
                  )
                : null;
            return BenchmarkCaseResult.fromElapsedMs(
              name: name,
              operations: operations,
              sampleElapsedMs: recorded,
              warmupSamples: warmups,
              maxMedianMs: maxMedianMs,
              maxRssDeltaBytes: maxRssDeltaBytes,
              maxHeapDeltaBytes: maxHeapDeltaBytes,
              maxAllocatedBytes: maxAllocatedBytes,
              metricBudgets: frozenMetricBudgets,
              memory: memoryStats,
              metrics: metrics?.call() ?? const <String, Object?>{},
            );
          },
    );
  }

  /// Defines a benchmark case that prepares [S] once outside [Stopwatch] and
  /// always runs [teardown] in `finally`.
  ///
  /// Uses a fast-path check so synchronous [body] invocations do not suspend to
  /// the microtask queue inside the timed window.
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
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
    Map<String, num> metricBudgets = const <String, num>{},
    MemorySampler? memorySampler,
    Map<String, Object?> Function(S state)? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
    );
    final frozenMetricBudgets = BenchmarkCaseResult.freezeMetricBudgets(
      metricBudgets,
    );
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: frozenMetricBudgets,
      memorySampler: memorySampler,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
            required suiteMemorySampler,
          }) {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            return _runFastPath<S>(
              name: name,
              operations: operations,
              warmups: warmups,
              sampleCount: sampleCount,
              maxMedianMs: maxMedianMs,
              maxRssDeltaBytes: maxRssDeltaBytes,
              maxHeapDeltaBytes: maxHeapDeltaBytes,
              maxAllocatedBytes: maxAllocatedBytes,
              metricBudgets: frozenMetricBudgets,
              sampler: memorySampler ?? suiteMemorySampler,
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
  ///
  /// Uses a fast-path check so synchronous [body] invocations do not suspend to
  /// the microtask queue inside the timed window.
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
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
    Map<String, num> metricBudgets = const <String, num>{},
    MemorySampler? memorySampler,
    Map<String, Object?> Function(I value)? metrics,
  }) {
    _validateCaseConfig(
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
    );
    if (inputSize < 0) {
      throw ArgumentError.value(inputSize, 'inputSize', 'Must be >= 0');
    }
    final frozenMetricBudgets = BenchmarkCaseResult.freezeMetricBudgets(
      metricBudgets,
    );
    return BenchmarkCase._(
      name: name,
      operations: operations,
      warmupSamples: warmupSamples,
      samples: samples,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: frozenMetricBudgets,
      memorySampler: memorySampler,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
            required suiteMemorySampler,
          }) {
            final warmups = quick ? 0 : (warmupSamples ?? defaultWarmupSamples);
            final sampleCount = quick ? 1 : (samples ?? defaultSamples);
            final effectiveSeed = seed ?? suiteSeed ?? 0;
            return _runFastPath<I>(
              name: name,
              operations: operations,
              warmups: warmups,
              sampleCount: sampleCount,
              maxMedianMs: maxMedianMs,
              maxRssDeltaBytes: maxRssDeltaBytes,
              maxHeapDeltaBytes: maxHeapDeltaBytes,
              maxAllocatedBytes: maxAllocatedBytes,
              metricBudgets: frozenMetricBudgets,
              sampler: memorySampler ?? suiteMemorySampler,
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
  /// applying configured latency, memory, and custom metric budgets when
  /// supplied.
  factory BenchmarkCase.custom({
    required String name,
    int operations = 1,
    double? maxMedianMs,
    int? maxRssDeltaBytes,
    int? maxHeapDeltaBytes,
    int? maxAllocatedBytes,
    Map<String, num> metricBudgets = const <String, num>{},
    required FutureOr<BenchmarkCaseResult> Function() run,
  }) {
    _validateCaseConfig(
      operations: operations,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
    );
    final frozenMetricBudgets = BenchmarkCaseResult.freezeMetricBudgets(
      metricBudgets,
    );
    int? stricterInt(int? a, int? b) {
      if (a == null) return b;
      if (b == null) return a;
      return a < b ? a : b;
    }

    return BenchmarkCase._(
      name: name,
      operations: operations,
      maxMedianMs: maxMedianMs,
      maxRssDeltaBytes: maxRssDeltaBytes,
      maxHeapDeltaBytes: maxHeapDeltaBytes,
      maxAllocatedBytes: maxAllocatedBytes,
      metricBudgets: frozenMetricBudgets,
      run:
          ({
            required defaultWarmupSamples,
            required defaultSamples,
            required quick,
            required suiteSeed,
            required suiteMemorySampler,
          }) async {
            final result = await run();
            final effectiveMs = maxMedianMs == null
                ? result.maxMedianMs
                : (result.maxMedianMs == null ||
                          maxMedianMs < result.maxMedianMs!
                      ? maxMedianMs
                      : result.maxMedianMs);
            final effectiveRss = stricterInt(
              maxRssDeltaBytes,
              result.maxRssDeltaBytes,
            );
            final effectiveHeap = stricterInt(
              maxHeapDeltaBytes,
              result.maxHeapDeltaBytes,
            );
            final effectiveAlloc = stricterInt(
              maxAllocatedBytes,
              result.maxAllocatedBytes,
            );
            final mergedMetricBudgets = <String, double>{
              ...result.metricBudgets,
            };
            for (final entry in frozenMetricBudgets.entries) {
              final existing = mergedMetricBudgets[entry.key];
              mergedMetricBudgets[entry.key] = existing == null
                  ? entry.value
                  : (existing < entry.value ? existing : entry.value);
            }
            if (effectiveMs == result.maxMedianMs &&
                effectiveRss == result.maxRssDeltaBytes &&
                effectiveHeap == result.maxHeapDeltaBytes &&
                effectiveAlloc == result.maxAllocatedBytes &&
                frozenMetricBudgets.isEmpty) {
              return result;
            }
            return result.withBudgets(
              maxMedianMs: effectiveMs,
              maxRssDeltaBytes: effectiveRss,
              maxHeapDeltaBytes: effectiveHeap,
              maxAllocatedBytes: effectiveAlloc,
              metricBudgets: mergedMetricBudgets,
            );
          },
    );
  }

  FutureOr<BenchmarkCaseResult> _execute({
    required int defaultWarmupSamples,
    required int defaultSamples,
    required bool quick,
    required int? suiteSeed,
    required MemorySampler? suiteMemorySampler,
  }) => _run(
    defaultWarmupSamples: defaultWarmupSamples,
    defaultSamples: defaultSamples,
    quick: quick,
    suiteSeed: suiteSeed,
    suiteMemorySampler: suiteMemorySampler,
  );
}

/// Sequential runner executing [BenchmarkCase] workloads with warmup,
/// multi-sample latency and memory statistics, and optional
/// [TemporalArtifactBundle] emission.
final class BenchmarkRunner {
  /// Default number of timed samples per case in full mode.
  final int defaultSamples;

  /// Default number of warmup iterations before timed sampling.
  final int defaultWarmupSamples;

  /// Default memory sampler applied to cases that do not specify one.
  final MemorySampler? memorySampler;

  /// Creates a [BenchmarkRunner].
  const BenchmarkRunner({
    this.defaultSamples = 3,
    this.defaultWarmupSamples = 1,
    this.memorySampler,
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
            suiteMemorySampler: memorySampler,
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
