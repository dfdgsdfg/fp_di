import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _FakeMemorySampler implements MemorySampler {
  final List<MemorySnapshot> _befores;
  final List<MemorySnapshot> _afters;
  final List<String> events = <String>[];
  var _beforeIdx = 0;
  var _afterIdx = 0;

  @override
  final String name;

  _FakeMemorySampler({
    required List<MemorySnapshot> befores,
    required List<MemorySnapshot> afters,
  }) : name = 'fake_mem',
       _befores = befores,
       _afters = afters;

  @override
  MemorySnapshot captureBefore() {
    events.add('before');
    return _befores[_beforeIdx++ % _befores.length];
  }

  @override
  MemorySnapshot captureAfter() {
    events.add('after');
    return _afters[_afterIdx++ % _afters.length];
  }

  @override
  void close() {
    events.add('close');
  }
}

final class _ThrowingCloseSampler implements MemorySampler {
  bool closed = false;

  @override
  String get name => 'throwing_close';

  @override
  MemorySnapshot captureBefore() => const MemorySnapshot();

  @override
  MemorySnapshot captureAfter() => const MemorySnapshot();

  @override
  void close() {
    closed = true;
    throw StateError('close failed');
  }
}

final class _TrackedAllocMarker {
  final int id;
  final List<int> payload;
  _TrackedAllocMarker(this.id) : payload = List<int>.filled(64, id);
}

final class _RetainingHolder {
  Object? leaked;
}

final _globalRetainingHolder = _RetainingHolder();

final class _VictimResource {
  final String tag;
  _VictimResource(this.tag);
}

WeakReference<_VictimResource> _allocateTrackedVictim({
  required DisposalLeakTracker tracker,
  required bool disposeCleanly,
  required bool retainGlobally,
  required String tag,
}) {
  final victim = _VictimResource(tag);
  tracker.trackCreated(victim, label: tag);
  if (retainGlobally) {
    _globalRetainingHolder.leaked = victim;
  }
  if (disposeCleanly) {
    tracker.trackDisposed(victim);
  }
  return WeakReference<_VictimResource>(victim);
}

final class _TrackedDisposedVm {
  final DisposalLeakTracker tracker;
  final List<_VictimResource> _active = <_VictimResource>[];
  var _seq = 0;

  _TrackedDisposedVm(this.tracker);

  void open() {
    final res = _VictimResource('res_${++_seq}');
    tracker.trackCreated(res, label: res.tag);
    _active.add(res);
  }

  void closeClean() {
    if (_active.isEmpty) return;
    final res = _active.removeLast();
    tracker.trackDisposed(res);
  }

  void closeWithZombieRef() {
    if (_active.isEmpty) return;
    final res = _active.removeLast();
    // Disposed via tracker, yet still secretly retained by global holder!
    _globalRetainingHolder.leaked = res;
    tracker.trackDisposed(res);
  }

  void disposeAll() {
    while (_active.isNotEmpty) {
      tracker.trackDisposed(_active.removeLast());
    }
  }
}

final class _StatefulCacheVm {
  final List<int> _active = <int>[];
  final List<int> _leaked = <int>[];
  var _seq = 0;

  void open() => _active.add(++_seq);

  void closeClean() {
    if (_active.isNotEmpty) _active.removeLast();
  }

  void abortWithLeak() {
    if (_active.isNotEmpty) _leaked.add(_active.removeLast());
  }

  void clearActive() => _active.clear();

  int get retainedEntries => _active.length + _leaked.length;
}

final class _StaticLeakyVm {
  static final List<int> globalRegistry = <int>[];
  var _closed = false;

  void registerAndForget() => globalRegistry.add(1);

  void closeCleanly() => _closed = true;

  bool get isClosed => _closed;
}

final class _RealHeapLeakyVm {
  final List<Uint8List> _active = <Uint8List>[];
  final List<Uint8List> _retainedLeak = <Uint8List>[];

  void alloc() => _active.add(Uint8List(256 * 1024));

  void release() {
    if (_active.isNotEmpty) _active.removeLast();
  }

  void retainLeak() {
    if (_active.isNotEmpty) {
      _retainedLeak.add(_active.removeLast());
    }
  }

  void clearActive() => _active.clear();
}

void main() {
  group('BenchmarkSampleStats & MemorySample', () {
    test('allows negative deltas when allowNegative is true and rejects them '
        'by default', () {
      expect(
        () => BenchmarkSampleStats.fromSamples(const [-128, 256]),
        throwsArgumentError,
      );

      final signed = BenchmarkSampleStats.fromSamples(
        const [-1024, 512, 0],
        unit: 'bytes',
        allowNegative: true,
      );
      expect(signed.unit, 'bytes');
      expect(signed.min, -1024.0);
      expect(signed.max, 512.0);
      expect(signed.median, 0.0);
      expect(signed.mean, closeTo(-170.6667, 1e-3));
    });

    test('computes signed and peak metrics from MemorySnapshot pairs', () {
      final before = MemorySnapshot(
        rssBytes: 20 * 1024 * 1024,
        maxRssBytes: 22 * 1024 * 1024,
        heapUsageBytes: 8 * 1024 * 1024,
        externalUsageBytes: 1024,
      );
      final after = MemorySnapshot(
        rssBytes: 19 * 1024 * 1024,
        maxRssBytes: 24 * 1024 * 1024,
        heapUsageBytes: 7 * 1024 * 1024,
        externalUsageBytes: 2048,
        allocatedBytes: 65536,
        allocatedInstances: 120,
        classAllocatedBytes: {'pkg::Item': 65536},
        classAllocatedInstances: {'pkg::Item': 120},
      );
      final sample = MemorySample.between(before, after);
      expect(sample.rssDeltaBytes, -1024 * 1024);
      expect(sample.peakRssBytes, 24 * 1024 * 1024);
      expect(sample.heapDeltaBytes, -1024 * 1024);
      expect(sample.liveHeapBytes, 7 * 1024 * 1024);
      expect(sample.externalDeltaBytes, 1024);
      expect(sample.allocatedBytes, 65536);
      expect(sample.allocatedInstances, 120);
      expect(sample.classAllocatedBytes, {'pkg::Item': 65536});
      expect(const MemorySnapshot().isEmpty, isTrue);
      expect(after.isEmpty, isFalse);
    });
  });

  group('BenchmarkRunner with MemorySampler & BenchmarkDiff', () {
    test('invokes captureBefore/captureAfter strictly outside Stopwatch and '
        'enforces memory budgets', () async {
      final sampler = _FakeMemorySampler(
        befores: const [
          MemorySnapshot(
            rssBytes: 10000,
            maxRssBytes: 10000,
            heapUsageBytes: 5000,
          ),
          MemorySnapshot(
            rssBytes: 10000,
            maxRssBytes: 10000,
            heapUsageBytes: 5000,
          ),
        ],
        afters: const [
          MemorySnapshot(
            rssBytes: 18192,
            maxRssBytes: 20000,
            heapUsageBytes: 9096,
            allocatedBytes: 16384,
            allocatedInstances: 40,
            classAllocatedBytes: {'pkg::Foo': 16384},
          ),
          MemorySnapshot(
            rssBytes: 26384,
            maxRssBytes: 28000,
            heapUsageBytes: 13192,
            allocatedBytes: 32768,
            allocatedInstances: 80,
            classAllocatedBytes: {'pkg::Foo': 32768},
          ),
        ],
      );

      final events = <String>[];
      const runner = BenchmarkRunner(
        defaultSamples: 2,
        defaultWarmupSamples: 1,
      );
      final report = await runner.runSuite('mem_budget_suite', [
        BenchmarkCase.sync(
          name: 'sync_tracked',
          operations: 10,
          warmup: () => events.add('warmup'),
          body: () {
            events.add('body_${sampler.events.length}');
          },
          memorySampler: sampler,
          maxRssDeltaBytes: 20000,
          maxHeapDeltaBytes: 10000,
          maxAllocatedBytes: 30000,
        ),
        BenchmarkCase.withInput<int>(
          name: 'input_over_budget',
          operations: 5,
          input: Gen.constant(7),
          body: (_) {},
          memorySampler: sampler,
          maxAllocatedBytes: 1000,
        ),
        BenchmarkCase.sync(
          name: 'unmeasured_budget',
          operations: 5,
          body: () {},
          maxHeapDeltaBytes: 1024,
        ),
      ]);

      // Warmup happened once before the first before/after pair.
      expect(events.first, 'warmup');
      expect(sampler.events.take(4).toList(), [
        'before',
        'after',
        'before',
        'after',
      ]);

      final tracked = report.caseByName('sync_tracked');
      expect(tracked.passed, isTrue);
      expect(tracked.memory, isNotNull);
      expect(tracked.memory!.sampler, 'fake_mem');
      expect(tracked.memory!.rssDeltaBytes!.median, 12288.0);
      expect(tracked.memory!.heapDeltaBytes!.median, 6144.0);
      expect(tracked.memory!.allocatedBytes!.median, 24576.0);
      expect(tracked.memory!.topAllocatedClassesBytes['pkg::Foo'], 24576);

      expect(report.caseByName('input_over_budget').passed, isFalse);
      expect(report.caseByName('unmeasured_budget').passed, isFalse);
      expect(report.allPassed, isFalse);
      expect(
        () => report.assertAllPassed(),
        throwsA(
          isA<BenchmarkSuiteFailure>().having(
            (e) => e.message.toString(),
            'message',
            allOf(
              contains('input_over_budget'),
              contains('unmeasured_budget'),
              contains('unmeasured'),
            ),
          ),
        ),
      );

      final table = report.formatTable();
      expect(table, contains('RSSΔ(KB)'));
      expect(table, contains('HeapΔ(KB)'));
      expect(table, contains('Alloc(KB)'));
    });

    test('supports RssMemorySampler across sync, async, withSetup, withInput, '
        'and custom cases and emits memory columns in CSV/Markdown', () async {
      final dir = await Directory.systemTemp.createTemp('temporal-rss-bench-');
      try {
        const rss = RssMemorySampler();
        const runner = BenchmarkRunner(
          defaultSamples: 2,
          defaultWarmupSamples: 1,
          memorySampler: rss,
        );
        final report = await runner.runSuite(
          'rss_suite',
          [
            BenchmarkCase.sync(
              name: 'sync_case',
              operations: 100,
              body: () => List<int>.filled(1024, 1),
            ),
            BenchmarkCase.async(
              name: 'async_case',
              operations: 50,
              body: () async => List<int>.filled(512, 2),
            ),
            BenchmarkCase.withSetup<List<int>>(
              name: 'setup_case',
              operations: 20,
              setup: () => List<int>.filled(256, 3),
              body: (buf) {
                if (buf.isEmpty) throw StateError('empty');
              },
            ),
            BenchmarkCase.withInput<List<int>>(
              name: 'input_case',
              operations: 10,
              input: Gen.list(Gen.integer(min: 0, max: 100), minLength: 10),
              body: (xs) {
                if (xs.length < 10) throw StateError('short');
              },
            ),
            BenchmarkCase.custom(
              name: 'custom_case',
              operations: 10,
              maxRssDeltaBytes: 1000000,
              run: () => BenchmarkCaseResult.fromElapsedMs(
                name: 'custom_case',
                operations: 10,
                sampleElapsedMs: const [1.0, 2.0],
                memory: BenchmarkMemoryStats.fromSamples(
                  sampler: 'rss',
                  samples: [
                    MemorySample(rssDeltaBytes: 4096, peakRssBytes: 16384),
                  ],
                ),
              ),
            ),
          ],
          seed: 99,
          artifactDir: dir.path,
        );
        expect(report.allPassed, isTrue);
        for (final r in report.results) {
          expect(r.memory, isNotNull);
          expect(r.memory!.rssDeltaBytes, isNotNull);
          expect(r.memory!.peakRssBytes!.max, greaterThan(0));
        }

        final csv = File('${dir.path}/benchmarks.csv').readAsStringSync();
        expect(
          csv,
          contains(
            'rssDeltaMedianBytes,peakRssMaxBytes,heapDeltaMedianBytes,'
            'liveHeapMedianBytes,allocatedMedianBytes,allocatedInstancesMedian',
          ),
        );
        final md = File('${dir.path}/report.md').readAsStringSync();
        expect(md, contains('RSS Δ (KB)'));
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('BenchmarkDiff compares memory regressions and improvements while '
        'preserving latency-only JSON compatibility', () {
      BenchmarkSuiteReport makeReport({
        required double ms,
        int? allocBytes,
        int? heapDelta,
      }) {
        final now = DateTime.utc(2026, 12, 12);
        return BenchmarkSuiteReport(
          suiteName: 'diff_suite',
          quick: false,
          startedAt: now,
          completedAt: now.add(const Duration(milliseconds: 5)),
          results: [
            BenchmarkCaseResult.fromElapsedMs(
              name: 'work',
              operations: 100,
              sampleElapsedMs: [ms],
              memory: (allocBytes == null && heapDelta == null)
                  ? null
                  : BenchmarkMemoryStats.fromSamples(
                      sampler: 'vm_service',
                      samples: [
                        MemorySample(
                          allocatedBytes: allocBytes,
                          heapDeltaBytes: heapDelta,
                        ),
                      ],
                    ),
            ),
          ],
        );
      }

      // Latency-only backward compatibility.
      final latDiff = BenchmarkDiff.compareReports(
        makeReport(ms: 10.0),
        makeReport(ms: 10.0),
      );
      final latJson = latDiff.toJson();
      expect(latJson.containsKey('hasMemoryRegressions'), isFalse);
      final latCaseJson =
          (latJson['cases'] as List).first as Map<String, Object?>;
      expect(latCaseJson.containsKey('memoryRegressed'), isFalse);
      expect(latCaseJson.containsKey('beforeAllocatedBytes'), isFalse);

      // Memory regression (allocation doubled while latency stayed identical).
      final regDiff = BenchmarkDiff.compareReports(
        makeReport(ms: 10.0, allocBytes: 10000, heapDelta: 5000),
        makeReport(ms: 10.0, allocBytes: 20000, heapDelta: 5000),
      );
      expect(regDiff.hasMemoryRegressions, isTrue);
      expect(regDiff.hasRegressions, isTrue);
      expect(regDiff.memoryRegressions.single.name, 'work');
      expect(regDiff.memoryRegressions.single.allocatedRatio, 2.0);
      expect(regDiff.formatSummary(), contains('alloc='));

      // Memory improvement (heap delta halved while latency stayed identical).
      final impDiff = BenchmarkDiff.compareReports(
        makeReport(ms: 10.0, allocBytes: 20000),
        makeReport(ms: 10.0, allocBytes: 10000),
      );
      expect(impDiff.hasMemoryRegressions, isFalse);
      expect(impDiff.improved, isTrue);
      expect(impDiff.memoryImprovements.single.allocatedRatio, 0.5);

      // Zero/tiny baseline regression beyond minMemoryBaselineBytes.
      final fromZero = BenchmarkDiff.compareReports(
        makeReport(ms: 10.0, allocBytes: 0),
        makeReport(ms: 10.0, allocBytes: 16384),
        minMemoryBaselineBytes: 4096,
      );
      expect(fromZero.hasMemoryRegressions, isTrue);
    });
  });

  group('VmServiceMemorySampler (live Dart VM)', () {
    test('captures GC-normalized live heap and classFilter-scoped allocations '
        'and closes cleanly', () async {
      final sampler = await VmServiceMemorySampler.connect(
        classFilter: (name, _) => name == '_TrackedAllocMarker',
      );
      try {
        final sink = <_TrackedAllocMarker>[];
        final runner = BenchmarkRunner(
          defaultSamples: 2,
          defaultWarmupSamples: 1,
          memorySampler: sampler,
        );
        final report = await runner.runSuite('vm_service_suite', [
          BenchmarkCase.withSetup<List<_TrackedAllocMarker>>(
            name: 'alloc_markers',
            operations: 150,
            setup: () => sink,
            body: (bucket) {
              for (var i = 0; i < 150; i++) {
                bucket.add(_TrackedAllocMarker(i));
              }
            },
            teardown: (bucket) => bucket.clear(),
          ),
        ]);
        final res = report.caseByName('alloc_markers');
        expect(res.memory, isNotNull);
        expect(res.memory!.sampler, 'vm_service');
        expect(res.memory!.liveHeapBytes, isNotNull);
        expect(res.memory!.liveHeapBytes!.median, greaterThan(0));
        expect(res.memory!.allocatedInstances, isNotNull);
        expect(
          res.memory!.allocatedInstances!.median,
          greaterThanOrEqualTo(150),
        );
        expect(res.memory!.allocatedBytes, isNotNull);
        expect(res.memory!.allocatedBytes!.median, greaterThan(0));
        expect(
          res.memory!.topAllocatedClassesBytes.keys.any(
            (k) =>
                k.endsWith('::_TrackedAllocMarker') ||
                k == '_TrackedAllocMarker',
          ),
          isTrue,
        );
      } finally {
        await sampler.close();
      }
    });

    test('connects to explicit isolateId or remote getVM over '
        'serviceWebSocketUri and rejects blank isolateId', () async {
      await expectLater(
        () => VmServiceMemorySampler.connect(isolateId: '  '),
        throwsArgumentError,
      );

      final currentIsolateId = developer.Service.getIsolateId(Isolate.current);
      expect(currentIsolateId, isNotNull);

      final explicitSampler = await VmServiceMemorySampler.connect(
        isolateId: currentIsolateId,
        collectClassAllocations: false,
      );
      try {
        expect(explicitSampler.isolateId, currentIsolateId);
        final snap = await explicitSampler.captureAfter();
        expect(snap.heapUsageBytes, greaterThan(0));
      } finally {
        await explicitSampler.close();
      }

      var info = await developer.Service.getInfo();
      var enabledHere = false;
      if (info.serverWebSocketUri == null) {
        info = await developer.Service.controlWebServer(
          enable: true,
          silenceOutput: true,
        );
        enabledHere = info.serverWebSocketUri != null;
      }
      try {
        final wsUri = info.serverWebSocketUri!;
        final remoteSampler = await VmServiceMemorySampler.connect(
          serviceWebSocketUri: wsUri,
          collectClassAllocations: false,
        );
        try {
          expect(remoteSampler.isolateId, isNotEmpty);
          final snap = await remoteSampler.captureAfter();
          expect(snap.heapUsageBytes, greaterThan(0));
        } finally {
          await remoteSampler.close();
        }
      } finally {
        if (enabledHere) {
          await developer.Service.controlWebServer(
            enable: false,
            silenceOutput: true,
          );
        }
      }
    });
  });

  group('CompositeMemorySampler & metricBudgets', () {
    test(
      'CompositeMemorySampler merges snapshots, sums overlapping class maps, '
      'and closes every child even on error',
      () async {
        final s1 = _FakeMemorySampler(
          befores: const [MemorySnapshot(rssBytes: 1000, heapUsageBytes: 2000)],
          afters: const [
            MemorySnapshot(
              rssBytes: 2000,
              heapUsageBytes: 2500,
              classAllocatedBytes: {'A': 100, 'B': 50},
              classAllocatedInstances: {'A': 2, 'B': 1},
            ),
          ],
        );
        final s2 = _ThrowingCloseSampler();
        final s3 = _FakeMemorySampler(
          befores: const [MemorySnapshot(externalUsageBytes: 300)],
          afters: const [
            MemorySnapshot(
              externalUsageBytes: 900,
              allocatedBytes: 400,
              allocatedInstances: 5,
              classAllocatedBytes: {'A': 40, 'C': 260},
              classAllocatedInstances: {'A': 1, 'C': 4},
            ),
          ],
        );

        final composite = CompositeMemorySampler([s1, s2, s3]);
        expect(composite.name, 'fake_mem+throwing_close+fake_mem');
        final before = await composite.captureBefore();
        final after = await composite.captureAfter();
        final sample = MemorySample.between(before, after);
        expect(sample.rssDeltaBytes, 1000);
        expect(sample.heapDeltaBytes, 500);
        expect(sample.externalDeltaBytes, 600);
        expect(sample.allocatedBytes, 400);
        expect(sample.classAllocatedBytes, {'A': 140, 'B': 50, 'C': 260});
        expect(sample.classAllocatedInstances, {'A': 3, 'B': 1, 'C': 4});

        await expectLater(() => composite.close(), throwsStateError);
        expect(s1.events, contains('close'));
        expect(s3.events, contains('close'));
        expect(s2.closed, isTrue);
      },
    );

    test('BenchmarkCase metricBudgets enforces numeric upper bounds and fails '
        'unmeasured metrics', () async {
      const runner = BenchmarkRunner(
        defaultSamples: 1,
        defaultWarmupSamples: 0,
      );
      final report = await runner.runSuite('metric_budget_suite', [
        BenchmarkCase.sync(
          name: 'within_budget',
          operations: 5,
          body: () {},
          metricBudgets: const {'retainedEntries': 2},
          metrics: () => const {'retainedEntries': 2},
        ),
        BenchmarkCase.withInput<int>(
          name: 'over_budget',
          operations: 5,
          input: Gen.constant(1),
          body: (_) {},
          metricBudgets: const {'retainedEntries': 1},
          metrics: (_) => const {'retainedEntries': 4},
        ),
        BenchmarkCase.custom(
          name: 'missing_metric',
          operations: 5,
          metricBudgets: const {'retainedEntries': 0},
          run: () => BenchmarkCaseResult.fromElapsedMs(
            name: 'missing_metric',
            operations: 5,
            sampleElapsedMs: const [1.0],
          ),
        ),
      ]);

      expect(report.caseByName('within_budget').passed, isTrue);
      expect(report.caseByName('over_budget').passed, isFalse);
      expect(report.caseByName('missing_metric').passed, isFalse);
      expect(
        () => report.assertAllPassed(),
        throwsA(
          isA<BenchmarkSuiteFailure>().having(
            (e) => e.message.toString(),
            'message',
            allOf(
              contains('metric retainedEntries=4.0, budget=1.0'),
              contains('metric retainedEntries=unmeasured, budget=0.0'),
            ),
          ),
        ),
      );
    });
  });

  group('memoryRetentionPropertyTest & runMemoryRetentionCheck', () {
    test('passes clean generator and detects + shrinks leaky sequence via '
        'deterministic measure', () async {
      final cleanGen = TemporalGenerator<_StatefulCacheVm>(
        name: 'CleanCache',
        create: (_, _) => _StatefulCacheVm(),
        actions: [
          PbtAction.sync('open', (vm) => vm.open()),
          PbtAction.sync('closeClean', (vm) => vm.closeClean()),
        ],
      );
      final passReport = await memoryRetentionPropertyTest<_StatefulCacheVm>(
        generator: cleanGen,
        measure: (vm) => vm.retainedEntries,
        metricName: 'retainedEntries',
        unit: 'entries',
        runs: 15,
        maxSteps: 10,
        warmupCycles: 1,
        measureCycles: 3,
        onCycleEnd: (vm) {
          while (vm.retainedEntries > 0) {
            vm.closeClean();
          }
        },
        maxGrowth: 0,
        seed: 42,
      );
      expect(passReport.passed, isTrue);
      expect(passReport.maxObservedGrowth, 0);

      final dir = await Directory.systemTemp.createTemp('temporal-ret-test-');
      try {
        final leakyGen = TemporalGenerator<_StatefulCacheVm>(
          name: 'LeakyCache',
          create: (_, _) => _StatefulCacheVm(),
          actions: [
            PbtAction.sync('open', (vm) => vm.open()),
            PbtAction.sync('closeClean', (vm) => vm.closeClean()),
            PbtAction.sync('abortWithLeak', (vm) => vm.abortWithLeak()),
          ],
        );

        MemoryRetentionFailure? failure;
        try {
          await memoryRetentionPropertyTest<_StatefulCacheVm>(
            generator: leakyGen,
            measure: (vm) => vm.retainedEntries,
            metricName: 'retainedEntries',
            unit: 'entries',
            runs: 30,
            maxSteps: 12,
            warmupCycles: 1,
            measureCycles: 3,
            onCycleEnd: (vm) => vm.clearActive(),
            maxGrowth: 0,
            seed: 2026,
            artifactDir: dir.path,
          );
        } on MemoryRetentionFailure catch (e) {
          failure = e;
        }
        expect(failure, isNotNull);
        final ce = failure!.counterexample;
        expect(ce.totalGrowth, greaterThan(0));
        expect(ce.shrunkStepCount, lessThanOrEqualTo(ce.originalStepCount));
        expect(ce.minimalSteps.map((s) => s.description).toList(), [
          'open',
          'abortWithLeak',
        ]);
        expect(File('${dir.path}/manifest.json').existsSync(), isTrue);
        expect(File('${dir.path}/report.json').existsSync(), isTrue);
        expect(File('${dir.path}/report.md').existsSync(), isTrue);
        expect(File('${dir.path}/counterexample.json').existsSync(), isTrue);

        final parsedCe =
            jsonDecode(
                  File('${dir.path}/counterexample.json').readAsStringSync(),
                )
                as Map<String, Object?>;
        expect(parsedCe['propertyName'], 'MemoryRetention(retainedEntries)');
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test(
      'freshVmPerCycle detects static/global leaks surviving VM dispose',
      () async {
        _StaticLeakyVm.globalRegistry.clear();
        try {
          final gen = TemporalGenerator<_StaticLeakyVm>(
            name: 'StaticLeakVm',
            create: (_, _) => _StaticLeakyVm(),
            actions: [
              PbtAction.sync(
                'registerAndForget',
                (vm) => vm.registerAndForget(),
              ),
              PbtAction.sync('closeCleanly', (vm) => vm.closeCleanly()),
            ],
            dispose: (vm) => vm.closeCleanly(),
          );
          final report = await runMemoryRetentionCheck<_StaticLeakyVm>(
            generator: gen,
            measure: (_) => _StaticLeakyVm.globalRegistry.length,
            metricName: 'globalRegistry',
            unit: 'entries',
            runs: 10,
            maxSteps: 6,
            warmupCycles: 1,
            measureCycles: 3,
            freshVmPerCycle: true,
            maxGrowth: 0,
            seed: 17,
          );
          expect(report.passed, isFalse);
          expect(report.counterexample, isNotNull);
          expect(
            report.counterexample!.minimalSteps
                .whereType<RecordedActionStep>()
                .map((s) => s.actionName)
                .toList(),
            ['registerAndForget'],
          );
        } finally {
          _StaticLeakyVm.globalRegistry.clear();
        }
      },
    );

    test(
      'detects real VM live-heap retention leak via VmServiceMemorySampler',
      () async {
        final sampler = await VmServiceMemorySampler.connect(
          collectClassAllocations: false,
        );
        try {
          final gen = TemporalGenerator<_RealHeapLeakyVm>(
            name: 'RealHeapLeak',
            create: (_, _) => _RealHeapLeakyVm(),
            actions: [
              PbtAction.sync('alloc', (vm) => vm.alloc()),
              PbtAction.sync('release', (vm) => vm.release()),
              PbtAction.sync('retainLeak', (vm) => vm.retainLeak()),
            ],
          );
          final report = await runMemoryRetentionCheck<_RealHeapLeakyVm>(
            generator: gen,
            memorySampler: sampler,
            samplerMetric: RetentionMetricKind.liveHeapBytes,
            runs: 25,
            maxSteps: 8,
            warmupCycles: 1,
            measureCycles: 3,
            onCycleEnd: (vm) => vm.clearActive(),
            maxGrowth: 200 * 1024,
            requireMonotonicGrowth: true,
            seed: 7,
          );
          expect(report.passed, isFalse);
          expect(report.counterexample, isNotNull);
          expect(report.counterexample!.totalGrowth, greaterThan(200 * 1024));
          expect(
            report.counterexample!.minimalSteps.map((s) => s.description),
            ['alloc', 'retainLeak'],
          );
        } finally {
          await sampler.close();
        }
      },
    );

    test('emits onTrialComplete/onShrinkStep hooks, round-trips counterexample '
        'JSON, and replays fixed vs reproducing VMs', () async {
      final trials = <MemoryRetentionTrialEvent>[];
      final shrinks = <({int attempt, int stepCount, bool accepted})>[];

      final leakyGen = TemporalGenerator<_StatefulCacheVm>(
        name: 'ReplayableLeak',
        create: (_, _) => _StatefulCacheVm(),
        actions: [
          PbtAction.sync('open', (vm) => vm.open()),
          PbtAction.sync('closeClean', (vm) => vm.closeClean()),
          PbtAction.sync('abortWithLeak', (vm) => vm.abortWithLeak()),
        ],
      );

      final report = await runMemoryRetentionCheck<_StatefulCacheVm>(
        generator: leakyGen,
        measure: (vm) => vm.retainedEntries,
        metricName: 'retainedEntries',
        unit: 'entries',
        runs: 25,
        maxSteps: 10,
        warmupCycles: 1,
        measureCycles: 3,
        onCycleEnd: (vm) => vm.clearActive(),
        maxGrowth: 0,
        seed: 2026,
        onTrialComplete: trials.add,
        onShrinkStep: (attempt, stepCount, accepted) => shrinks.add((
          attempt: attempt,
          stepCount: stepCount,
          accepted: accepted,
        )),
      );
      expect(report.passed, isFalse);
      expect(trials, isNotEmpty);
      expect(trials.last.violated, isTrue);
      expect(shrinks, isNotEmpty);
      expect(shrinks.any((s) => s.accepted), isTrue);

      final restored = MemoryRetentionCounterexample.fromJsonString(
        report.counterexample!.toJsonString(),
      );
      expect(
        restored.minimalSteps.length,
        report.counterexample!.shrunkStepCount,
      );

      final reproduced =
          await replayMemoryRetentionCounterexample<_StatefulCacheVm>(
            counterexample: restored,
            generator: leakyGen,
            measure: (vm) => vm.retainedEntries,
            onCycleEnd: (vm) => vm.clearActive(),
            maxGrowth: 0,
          );
      expect(reproduced.reproduced, isTrue);
      expect(reproduced.totalGrowth, greaterThan(0));

      final fixedGen = TemporalGenerator<_StatefulCacheVm>(
        name: 'FixedReplay',
        create: (_, _) => _StatefulCacheVm(),
        actions: [
          PbtAction.sync('open', (vm) => vm.open()),
          PbtAction.sync('closeClean', (vm) => vm.closeClean()),
          // Bug fixed: abort now delegates cleanly to closeClean().
          PbtAction.sync('abortWithLeak', (vm) => vm.closeClean()),
        ],
      );
      final fixed = await replayMemoryRetentionCounterexample<_StatefulCacheVm>(
        counterexample: restored,
        generator: fixedGen,
        measure: (vm) => vm.retainedEntries,
        onCycleEnd: (vm) => vm.clearActive(),
        maxGrowth: 0,
      );
      expect(fixed.reproduced, isFalse);
      expect(fixed.totalGrowth, 0);
    });

    test(
      'forceGc sweeps unretained weak targets while getRetainingPath resolves '
      'exact global holder chains',
      () async {
        final sampler = await VmServiceMemorySampler.connect(
          collectClassAllocations: false,
        );
        _globalRetainingHolder.leaked = null;
        try {
          final leaked = _VictimResource('held_target');
          _globalRetainingHolder.leaked = leaked;
          final path = await sampler.getRetainingPath(leaked, limit: 10);
          expect(path, isNotNull);
          expect(path!.gcRootType, isNotEmpty);
          expect(path.elements, isNotEmpty);
          final chain = path.formatChain();
          expect(chain, contains('_RetainingHolder.leaked'));
          expect(chain, contains('_VictimResource'));

          final weakPath = await sampler.getRetainingPathForWeakRef(
            WeakReference<_VictimResource>(leaked),
            limit: 10,
          );
          expect(weakPath, isNotNull);
          expect(weakPath!.formatChain(), contains('_RetainingHolder.leaked'));
        } finally {
          _globalRetainingHolder.leaked = null;
          await sampler.close();
        }
      },
    );
  });

  group('DisposalLeakTracker (notDisposed + notGced + retainingPath)', () {
    test('reports finalizedCount for collected objects and catches both '
        'notDisposed and notGced leaks with retaining paths', () async {
      final sampler = await VmServiceMemorySampler.connect(
        collectClassAllocations: false,
      );
      _globalRetainingHolder.leaked = null;
      try {
        final cleanTracker = DisposalLeakTracker();
        final cleanRef = _allocateTrackedVictim(
          tracker: cleanTracker,
          disposeCleanly: true,
          retainGlobally: false,
          tag: 'clean_one',
        );
        final cleanReport = await cleanTracker.collectLeaks(
          vmServiceSampler: sampler,
        );
        expect(cleanReport.hasLeaks, isFalse);
        expect(cleanReport.createdCount, 1);
        expect(cleanReport.disposedCount, 1);
        expect(cleanReport.finalizedCount, 1);
        expect(cleanRef.target, isNull);

        final leakyTracker = DisposalLeakTracker();
        leakyTracker.markStep(1, 'open_undisposed');
        final undisposedHolder = <_VictimResource>[];
        final v1 = _VictimResource('never_disposed');
        leakyTracker.trackCreated(v1, label: 'never_disposed');
        undisposedHolder.add(v1);

        leakyTracker.markStep(2, 'dispose_retained');
        final leakedRef = _allocateTrackedVictim(
          tracker: leakyTracker,
          disposeCleanly: true,
          retainGlobally: true,
          tag: 'ZombieVictim',
        );
        final cleanRef2 = _allocateTrackedVictim(
          tracker: leakyTracker,
          disposeCleanly: true,
          retainGlobally: false,
          tag: 'clean_two',
        );

        final leakReport = await leakyTracker.collectLeaks(
          vmServiceSampler: sampler,
        );
        expect(leakReport.hasLeaks, isTrue);
        expect(leakReport.createdCount, 3);
        expect(leakReport.disposedCount, 2);
        expect(leakReport.finalizedCount, 1);
        expect(cleanRef2.target, isNull);
        expect(leakedRef.target, isNotNull);

        expect(leakReport.notDisposed, hasLength(1));
        expect(
          leakReport.notDisposed.single.kind,
          DisposalLeakKind.notDisposed,
        );
        expect(leakReport.notDisposed.single.label, 'never_disposed');
        expect(leakReport.notDisposed.single.createdStep, 1);

        expect(leakReport.notGced, hasLength(1));
        final notGced = leakReport.notGced.single;
        expect(notGced.kind, DisposalLeakKind.notGced);
        expect(notGced.label, 'ZombieVictim');
        expect(notGced.disposedStep, 2);
        expect(notGced.disposedAction, 'dispose_retained');
        expect(notGced.retainingPath, isNotNull);
        expect(
          notGced.retainingPath!.formatChain(),
          contains('_RetainingHolder.leaked'),
        );

        // JSON round-trip preserves kind and retainingPath.
        final decoded = DisposalLeak.fromJson(notGced.toJson());
        expect(decoded.kind, DisposalLeakKind.notGced);
        expect(
          decoded.retainingPath!.formatChain(),
          notGced.retainingPath!.formatChain(),
        );
        undisposedHolder.clear();
      } finally {
        _globalRetainingHolder.leaked = null;
        await sampler.close();
      }
    });

    test('memoryRetentionPropertyTest catches notGced leaks with '
        'DisposalLeakTracker and shrinks to minimal step sequence', () async {
      _globalRetainingHolder.leaked = null;
      final tracker = DisposalLeakTracker();
      final gen = TemporalGenerator<_TrackedDisposedVm>(
        name: 'NotGcedZombieVm',
        create: (_, _) => _TrackedDisposedVm(tracker),
        actions: [
          PbtAction.sync('open', (vm) => vm.open()),
          PbtAction.sync('closeClean', (vm) => vm.closeClean()),
          PbtAction.sync('closeWithZombieRef', (vm) => vm.closeWithZombieRef()),
        ],
        dispose: (vm) {
          vm.disposeAll();
        },
      );

      MemoryRetentionFailure? failure;
      try {
        await memoryRetentionPropertyTest<_TrackedDisposedVm>(
          generator: gen,
          disposalTracker: tracker,
          onCycleEnd: (_) => _globalRetainingHolder.leaked = null,
          runs: 25,
          maxSteps: 10,
          warmupCycles: 0,
          measureCycles: 1,
          seed: 2026,
        );
      } on MemoryRetentionFailure catch (e) {
        failure = e;
      } finally {
        _globalRetainingHolder.leaked = null;
      }

      // Notice: if onCycleEnd clears global holder, clean run shouldn't fail;
      // verify now WITHOUT clearing in onCycleEnd so the notGced leak shrinks!
      expect(failure, isNull);

      try {
        try {
          await memoryRetentionPropertyTest<_TrackedDisposedVm>(
            generator: gen,
            disposalTracker: tracker,
            runs: 25,
            maxSteps: 10,
            warmupCycles: 0,
            measureCycles: 1,
            seed: 2026,
          );
        } on MemoryRetentionFailure catch (e) {
          failure = e;
        } finally {
          _globalRetainingHolder.leaked = null;
        }
      } finally {
        _globalRetainingHolder.leaked = null;
      }

      expect(failure, isNotNull);
      final ce = failure!.counterexample;
      expect(ce.minimalSteps.map((s) => s.description).toList(), [
        'open',
        'closeWithZombieRef',
      ]);
      expect(ce.disposalLeaks, hasLength(1));
      expect(ce.disposalLeaks.single.kind, DisposalLeakKind.notGced);
      expect(ce.disposalLeaks.single.retainingPath, isNotNull);
      expect(
        ce.disposalLeaks.single.retainingPath!.formatChain(),
        contains('_RetainingHolder.leaked'),
      );

      final roundTrip = MemoryRetentionCounterexample.fromJsonString(
        ce.toJsonString(),
      );
      expect(roundTrip.disposalLeaks, hasLength(1));
      expect(
        roundTrip.disposalLeaks.single.retainingPath!.formatChain(),
        ce.disposalLeaks.single.retainingPath!.formatChain(),
      );
    });

    test('collectLeaks falls back to reachabilityBarrier GC when VM Service '
        'is disabled', () async {
      _globalRetainingHolder.leaked = null;
      final tracker = DisposalLeakTracker();
      try {
        tracker.markStep(1, 'dispose_without_vm_service');
        final cleanRef = _allocateTrackedVictim(
          tracker: tracker,
          disposeCleanly: true,
          retainGlobally: false,
          tag: 'clean_fallback',
        );
        final leakedRef = _allocateTrackedVictim(
          tracker: tracker,
          disposeCleanly: true,
          retainGlobally: true,
          tag: 'zombie_fallback',
        );

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 2,
        );
        expect(cleanRef.target, isNull);
        expect(leakedRef.target, isNotNull);
        expect(report.notDisposed, isEmpty);
        expect(report.notGced, hasLength(1));
        expect(report.notGced.single.label, 'zombie_fallback');
        expect(report.notGced.single.retainingPath, isNull);
      } finally {
        _globalRetainingHolder.leaked = null;
        tracker.reset();
      }
    });

    test('validates arguments cleanly', () async {
      final gen = TemporalGenerator<_StatefulCacheVm>(
        name: 'ArgCheck',
        create: (_, _) => _StatefulCacheVm(),
        actions: [PbtAction.sync('open', (vm) => vm.open())],
      );
      await expectLater(
        () => runMemoryRetentionCheck<_StatefulCacheVm>(
          generator: gen,
          maxGrowth: 0,
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => runMemoryRetentionCheck<_StatefulCacheVm>(
          generator: gen,
          measure: (vm) => vm.retainedEntries,
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => runMemoryRetentionCheck<_StatefulCacheVm>(
          generator: gen,
          measure: (vm) => vm.retainedEntries,
          memorySampler: const RssMemorySampler(),
          maxGrowth: 0,
        ),
        throwsArgumentError,
      );
    });
  });
}
