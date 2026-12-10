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
        throwsA(isA<BenchmarkSuiteFailure>()),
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
  });
}
