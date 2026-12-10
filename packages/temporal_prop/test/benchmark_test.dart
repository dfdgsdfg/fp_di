import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

void main() {
  group('BenchmarkSampleStats', () {
    test(
      'computes odd/even medians, min, max, mean, p95, and preserves order',
      () {
        final odd = BenchmarkSampleStats.fromSamples(const [90, 10, 30]);
        expect(odd.samples, [90.0, 10.0, 30.0]);
        expect(odd.median, 30.0);
        expect(odd.min, 10.0);
        expect(odd.max, 90.0);
        expect(odd.mean, closeTo(43.3333, 1e-3));
        expect(odd.p95, 90.0);
        expect(odd.unit, 'ms');

        final even = BenchmarkSampleStats.fromSamples(const [90, 10, 31, 20]);
        expect(even.samples, [90.0, 10.0, 31.0, 20.0]);
        expect(even.median, 25.5);
        expect(even.min, 10.0);
        expect(even.max, 90.0);
        expect(even.mean, 37.75);
        expect(even.p95, 90.0);

        expect(
          () => BenchmarkSampleStats.fromSamples(const <num>[]),
          throwsArgumentError,
        );
      },
    );
  });

  group('BenchmarkRunner', () {
    test(
      'executes sync, async, and custom cases with warmup and budget checks',
      () async {
        var syncWarmups = 0;
        var syncRuns = 0;
        var asyncWarmups = 0;
        var asyncRuns = 0;
        final startedCases = <String>[];

        const runner = BenchmarkRunner(
          defaultSamples: 3,
          defaultWarmupSamples: 2,
        );
        final report = await runner.runSuite(
          'sample_suite',
          [
            BenchmarkCase.sync(
              name: 'sync_work',
              operations: 100,
              warmup: () => syncWarmups++,
              body: () => syncRuns++,
              metrics: () => {'runs': syncRuns},
            ),
            BenchmarkCase.async(
              name: 'async_work',
              operations: 50,
              warmup: () async => asyncWarmups++,
              body: () async => asyncRuns++,
              samples: 2,
              warmupSamples: 1,
            ),
            BenchmarkCase.custom(
              name: 'custom_work',
              operations: 10,
              run: () => BenchmarkCaseResult.fromElapsedMs(
                name: 'custom_work',
                operations: 10,
                sampleElapsedMs: const [1.0, 3.0, 2.0],
                metrics: const {'customMetric': 42},
              ),
            ),
          ],
          seed: 7,
          metadata: const {'env': 'test'},
          onCaseStart: startedCases.add,
        );

        expect(startedCases, ['sync_work', 'async_work', 'custom_work']);
        expect(syncWarmups, 2);
        expect(syncRuns, 3);
        expect(asyncWarmups, 1);
        expect(asyncRuns, 2);
        expect(report.allPassed, isTrue);
        report.assertAllPassed();

        final custom = report.caseByName('custom_work');
        expect(custom.elapsedMs.median, 2.0);
        expect(custom.elapsedMs.min, 1.0);
        expect(custom.elapsedMs.max, 3.0);
        expect(custom.usPerOp, 200.0);
        expect(custom.opsPerSec, 5000.0);
        expect(custom.metrics['customMetric'], 42);

        final table = report.formatTable();
        expect(report.formatSummary(), table);
        expect(table, contains('sample_suite (full)'));
        expect(table, contains('sync_work'));
        expect(table, contains('custom_work'));

        final json = report.toJson();
        expect(json['status'], 'passed');
        expect(json['caseCount'], 3);
        expect((json['benchmarks'] as List).length, 3);
      },
    );

    test('quick mode scales default sample count to 1 and fails budget when '
        'exceeded', () async {
      var runs = 0;
      const runner = BenchmarkRunner(
        defaultSamples: 4,
        defaultWarmupSamples: 2,
      );
      final report = await runner.runSuite('budget_suite', [
        BenchmarkCase.sync(name: 'ok_case', operations: 10, body: () => runs++),
        BenchmarkCase.custom(
          name: 'slow_case',
          run: () => BenchmarkCaseResult.fromElapsedMs(
            name: 'slow_case',
            operations: 10,
            sampleElapsedMs: const [12.0],
            maxMedianMs: 5.0,
          ),
        ),
      ], quick: true);

      expect(runs, 1);
      expect(report.quick, isTrue);
      expect(report.allPassed, isFalse);
      expect(report.failures.map((f) => f.name), ['slow_case']);
      expect(
        () => report.assertAllPassed(),
        throwsA(allOf(isA<BenchmarkSuiteFailure>(), isA<AssertionError>())),
      );
    });

    test(
      'emits manifest.json, report.json, report.md, and benchmarks.csv',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'temporal-bench-test-',
        );
        try {
          const runner = BenchmarkRunner(
            defaultSamples: 2,
            defaultWarmupSamples: 0,
          );
          final report = await runner.runSuite('artifact_suite', [
            BenchmarkCase.sync(name: 'noop_case', operations: 20, body: () {}),
          ], artifactDir: dir.path);
          expect(report.allPassed, isTrue);

          final manifest =
              jsonDecode(File('${dir.path}/manifest.json').readAsStringSync())
                  as Map<String, Object?>;
          expect(manifest['status'], 'passed');
          expect(
            (manifest['files'] as List),
            containsAll([
              'manifest.json',
              'report.json',
              'report.md',
              'benchmarks.csv',
            ]),
          );

          final reportMd = File('${dir.path}/report.md').readAsStringSync();
          expect(reportMd, contains('## Benchmarks (1)'));
          expect(reportMd, contains('`noop_case`'));

          final csv = File('${dir.path}/benchmarks.csv').readAsStringSync();
          const expectedHeader =
              'case,operations,samples,medianMs,minMs,maxMs,meanMs,p95Ms,'
              'usPerOp,opsPerSec,passed';
          expect(csv, contains(expectedHeader));
          expect(csv, contains('noop_case,20,2,'));
        } finally {
          await dir.delete(recursive: true);
        }
      },
    );

    test(
      'custom case enforces maxMedianMs and rejects invalid samples',
      () async {
        expect(
          () => BenchmarkSampleStats.fromSamples(const [double.nan]),
          throwsArgumentError,
        );
        expect(
          () => BenchmarkSampleStats.fromSamples(const [double.infinity]),
          throwsArgumentError,
        );
        expect(
          () => BenchmarkSampleStats.fromSamples(const [-0.1]),
          throwsArgumentError,
        );

        const runner = BenchmarkRunner(
          defaultSamples: 1,
          defaultWarmupSamples: 0,
        );
        final report = await runner.runSuite('custom_budget_suite', [
          BenchmarkCase.custom(
            name: 'custom_ok',
            operations: 5,
            maxMedianMs: 10.0,
            run: () => BenchmarkCaseResult.fromElapsedMs(
              name: 'custom_ok',
              operations: 5,
              sampleElapsedMs: const [4.0],
            ),
          ),
          BenchmarkCase.custom(
            name: 'custom_exceeded',
            operations: 5,
            maxMedianMs: 3.0,
            run: () => BenchmarkCaseResult.fromElapsedMs(
              name: 'custom_exceeded',
              operations: 5,
              sampleElapsedMs: const [8.0],
            ),
          ),
        ]);
        expect(report.caseByName('custom_ok').passed, isTrue);
        final exceeded = report.caseByName('custom_exceeded');
        expect(exceeded.passed, isFalse);
        expect(exceeded.maxMedianMs, 3.0);
        expect(report.allPassed, isFalse);
      },
    );

    test('validates duplicate names, quick override scaling, and failed '
        'manifest on crash', () async {
      expect(
        () => BenchmarkRunner(defaultSamples: 0),
        throwsA(isA<AssertionError>()),
      );

      const runner = BenchmarkRunner(
        defaultSamples: 4,
        defaultWarmupSamples: 2,
      );
      await expectLater(
        () => runner.runSuite('dup', [
          BenchmarkCase.sync(name: 'same', operations: 1, body: () {}),
          BenchmarkCase.sync(name: 'same', operations: 1, body: () {}),
        ]),
        throwsArgumentError,
      );

      // quick: true forces 0 warmups and 1 sample even with case overrides.
      var quickWarmups = 0;
      var quickRuns = 0;
      await runner.runSuite('quick_overrides', [
        BenchmarkCase.sync(
          name: 'override_case',
          operations: 1,
          warmupSamples: 5,
          samples: 6,
          warmup: () => quickWarmups++,
          body: () => quickRuns++,
        ),
      ], quick: true);
      expect(quickWarmups, 0);
      expect(quickRuns, 1);

      final dir = await Directory.systemTemp.createTemp(
        'temporal-bench-crash-',
      );
      try {
        await expectLater(
          () => runner.runSuite('crash_suite', [
            BenchmarkCase.sync(
              name: 'boom',
              operations: 1,
              body: () => throw StateError('boom'),
            ),
          ], artifactDir: dir.path),
          throwsStateError,
        );
        final manifest =
            jsonDecode(File('${dir.path}/manifest.json').readAsStringSync())
                as Map<String, Object?>;
        expect(manifest['status'], 'failed');
        expect(manifest['completedAt'], isNotNull);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test(
      'withSetup runs setup/teardown outside Stopwatch even on failure',
      () async {
        final events = <String>[];
        const runner = BenchmarkRunner(
          defaultSamples: 2,
          defaultWarmupSamples: 1,
        );
        final report = await runner.runSuite('setup_suite', [
          BenchmarkCase.withSetup<List<int>>(
            name: 'managed',
            operations: 10,
            setup: () {
              events.add('setup');
              return <int>[1, 2, 3];
            },
            warmup: (s) => events.add('warmup:${s.length}'),
            body: (s) => events.add('body:${s.length}'),
            teardown: (s) {
              events.add('teardown:${s.length}');
              s.clear();
            },
            metrics: (s) => {'len': s.length},
          ),
        ]);
        expect(events, ['setup', 'warmup:3', 'body:3', 'body:3', 'teardown:3']);
        expect(report.caseByName('managed').metrics['len'], 3);

        var cleanedUp = false;
        await expectLater(
          () => runner.runSuite('setup_crash', [
            BenchmarkCase.withSetup<String>(
              name: 'throws_in_body',
              operations: 1,
              setup: () => 'resource',
              body: (_) => throw StateError('failed'),
              teardown: (_) => cleanedUp = true,
            ),
          ]),
          throwsStateError,
        );
        expect(cleanedUp, isTrue);
      },
    );

    test(
      'withInput deterministically samples Gen using runSuite seed',
      () async {
        final seenA = <String>[];
        final seenB = <String>[];
        const runner = BenchmarkRunner(
          defaultSamples: 1,
          defaultWarmupSamples: 0,
        );

        Future<void> runOnce(List<String> sink) async {
          await runner.runSuite('gen_suite', [
            BenchmarkCase.withInput<List<String>>(
              name: 'slugs',
              operations: 5,
              input: Gen.list(Gen.slug(), minLength: 5, maxLength: 5),
              body: (values) => sink.addAll(values),
              metrics: (values) => {'first': values.first},
            ),
          ], seed: 2026);
        }

        await runOnce(seenA);
        await runOnce(seenB);
        expect(seenA, hasLength(5));
        expect(seenA, seenB);
      },
    );

    test('sync and FutureOr fast-path avoid microtask suspension for sync '
        'bodies while awaiting Future bodies', () async {
      final events = <String>[];
      const runner = BenchmarkRunner(
        defaultSamples: 2,
        defaultWarmupSamples: 0,
      );

      await runner.runSuite('fast_path_suite', [
        BenchmarkCase.sync(
          name: 'pure_sync',
          operations: 2,
          body: () {
            final idx = events.where((e) => e.startsWith('sync:')).length;
            events.add('sync:$idx');
            scheduleMicrotask(() => events.add('sync-micro:$idx'));
          },
        ),
        BenchmarkCase.withSetup<int>(
          name: 'fast_path_sync_setup',
          operations: 2,
          setup: () => 0,
          body: (_) {
            final idx = events.where((e) => e.startsWith('setupSync:')).length;
            events.add('setupSync:$idx');
            scheduleMicrotask(() => events.add('setupSync-micro:$idx'));
          },
        ),
        BenchmarkCase.withInput<int>(
          name: 'fast_path_sync_input',
          operations: 2,
          input: Gen.constant(1),
          body: (_) {
            final idx = events.where((e) => e.startsWith('inputSync:')).length;
            events.add('inputSync:$idx');
            scheduleMicrotask(() => events.add('inputSync-micro:$idx'));
          },
        ),
        BenchmarkCase.withSetup<int>(
          name: 'fast_path_mixed',
          operations: 2,
          setup: () => 0,
          body: (_) {
            final idx = events.where((e) => e.startsWith('mixed:')).length;
            events.add('mixed:$idx');
            if (idx == 0) {
              return Future<void>.microtask(() => events.add('mixed-awaited'));
            }
            return null;
          },
        ),
      ]);

      // Pure sync loops run sample 1 before sample 0's microtask executes.
      expect(
        events.indexOf('sync:1'),
        lessThan(events.indexOf('sync-micro:0')),
      );
      expect(
        events.indexOf('setupSync:1'),
        lessThan(events.indexOf('setupSync-micro:0')),
      );
      expect(
        events.indexOf('inputSync:1'),
        lessThan(events.indexOf('inputSync-micro:0')),
      );

      // Future-returning sample 0 is awaited before sample 1 starts.
      expect(
        events.indexOf('mixed-awaited'),
        lessThan(events.indexOf('mixed:1')),
      );
    });
  });

  group('BenchmarkDiff', () {
    test(
      'computes speedup, regressions, added/removed cases, and JSON output',
      () {
        final now = DateTime.utc(2026, 12, 10);
        final before = BenchmarkSuiteReport(
          suiteName: 'bench',
          quick: false,
          startedAt: now,
          completedAt: now.add(const Duration(milliseconds: 20)),
          results: [
            BenchmarkCaseResult.fromElapsedMs(
              name: 'fast_case',
              operations: 100,
              sampleElapsedMs: const [10.0],
            ),
            BenchmarkCaseResult.fromElapsedMs(
              name: 'steady_case',
              operations: 100,
              sampleElapsedMs: const [10.0],
            ),
            BenchmarkCaseResult.fromElapsedMs(
              name: 'legacy_case',
              operations: 100,
              sampleElapsedMs: const [5.0],
            ),
          ],
        );
        final afterFaster = BenchmarkSuiteReport(
          suiteName: 'bench',
          quick: false,
          startedAt: now,
          completedAt: now.add(const Duration(milliseconds: 15)),
          results: [
            BenchmarkCaseResult.fromElapsedMs(
              name: 'fast_case',
              operations: 100,
              sampleElapsedMs: const [5.0],
            ),
            BenchmarkCaseResult.fromElapsedMs(
              name: 'steady_case',
              operations: 100,
              sampleElapsedMs: const [10.2],
            ),
            BenchmarkCaseResult.fromElapsedMs(
              name: 'new_case',
              operations: 100,
              sampleElapsedMs: const [3.0],
            ),
          ],
        );

        final diff = BenchmarkDiff.compareReports(before, afterFaster);
        expect(diff.improved, isTrue);
        expect(diff.hasRegressions, isFalse);
        expect(diff.addedCases, ['new_case']);
        expect(diff.removedCases, ['legacy_case']);
        expect(diff.improvements.map((c) => c.name), ['fast_case']);
        expect(diff.cases.first.speedup, 2.0);
        expect(diff.cases.first.medianRatio, 0.5);
        expect(diff.formatSummary(), contains('[IMPROVED] fast_case'));
        expect(diff.toJson()['improved'], isTrue);

        final regressedReport = BenchmarkSuiteReport(
          suiteName: 'bench',
          quick: false,
          startedAt: now,
          completedAt: now.add(const Duration(milliseconds: 30)),
          results: [
            BenchmarkCaseResult.fromElapsedMs(
              name: 'fast_case',
              operations: 100,
              sampleElapsedMs: const [5.0],
            ),
            BenchmarkCaseResult.fromElapsedMs(
              name: 'steady_case',
              operations: 100,
              sampleElapsedMs: const [12.0],
            ),
          ],
        );
        final regDiff = BenchmarkDiff.compareReports(before, regressedReport);
        expect(regDiff.hasRegressions, isTrue);
        expect(regDiff.improved, isFalse);
        expect(regDiff.regressions.map((c) => c.name), ['steady_case']);
      },
    );
  });
}
