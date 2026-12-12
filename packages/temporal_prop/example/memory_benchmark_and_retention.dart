import 'dart:convert';
import 'dart:typed_data';

import 'package:temporal_prop/temporal_prop.dart';

final class _PayloadRecord {
  final Uint8List data;
  _PayloadRecord(int bytes) : data = Uint8List(bytes);
}

final class _LeakySessionCache {
  final List<_PayloadRecord> _active = <_PayloadRecord>[];
  final List<_PayloadRecord> _zombieRetained = <_PayloadRecord>[];
  var _nextSize = 2048;

  void open() => _active.add(_PayloadRecord(_nextSize += 256));

  void closeClean() {
    if (_active.isNotEmpty) _active.removeLast();
  }

  // Bug: aborts move the active entry into a forgotten history list instead of
  // releasing it.
  void abortLeaking() {
    if (_active.isNotEmpty) _zombieRetained.add(_active.removeLast());
  }

  void endSession() => _active.clear();

  int get retainedEntries => _active.length + _zombieRetained.length;
}

Future<void> main() async {
  // 1. OS RSS benchmark with Gen-seeded input.
  const rssRunner = BenchmarkRunner(
    defaultSamples: 3,
    defaultWarmupSamples: 1,
    memorySampler: RssMemorySampler(),
  );
  final rssReport = await rssRunner.runSuite('rss_json_bench', [
    BenchmarkCase.withInput<List<Map<String, Object?>>>(
      name: 'encode_200_docs',
      operations: 200,
      input: Gen.list(
        Gen.jsonObject(maxDepth: 2, maxEntries: 4),
        minLength: 200,
        maxLength: 200,
      ),
      body: (docs) {
        for (final doc in docs) {
          jsonEncode(doc);
        }
      },
    ),
  ], seed: 2026);
  print(rssReport.formatTable().trimRight());

  // 2. VM Service GC-normalized heap & class-filtered allocation profiling.
  final vmSampler = await VmServiceMemorySampler.tryConnect(
    classFilter: (name, _) => name == '_PayloadRecord',
  );
  if (vmSampler != null) {
    try {
      final runner = BenchmarkRunner(
        defaultSamples: 2,
        defaultWarmupSamples: 1,
        memorySampler: vmSampler,
      );
      final retained = <_PayloadRecord>[];
      final vmReport = await runner.runSuite('vm_service_alloc_bench', [
        BenchmarkCase.withSetup<List<_PayloadRecord>>(
          name: 'alloc_payload_records',
          operations: 32,
          setup: () => retained,
          body: (bucket) {
            for (var i = 0; i < 32; i++) {
              bucket.add(_PayloadRecord(4096));
            }
          },
          teardown: (bucket) => bucket.clear(),
        ),
      ]);
      print(vmReport.formatTable().trimRight());
      final top = vmReport.casesOrNull?.topAllocatedClassesBytes;
      if (top != null && top.isNotEmpty) {
        print('Top filtered classes: $top');
      }
    } finally {
      await vmSampler.close();
    }
  }

  // 3. Shrinkable memory retention PBT finding the minimal leaky sequence.
  final generator = TemporalGenerator<_LeakySessionCache>(
    name: 'LeakySessionCache',
    create: (_, _) => _LeakySessionCache(),
    actions: [
      PbtAction.sync('open', (vm) => vm.open()),
      PbtAction.sync('closeClean', (vm) => vm.closeClean()),
      PbtAction.sync('abortLeaking', (vm) => vm.abortLeaking()),
    ],
  );
  final retention = await runMemoryRetentionCheck<_LeakySessionCache>(
    generator: generator,
    measure: (vm) => vm.retainedEntries,
    metricName: 'retainedEntries',
    unit: 'entries',
    runs: 25,
    maxSteps: 12,
    warmupCycles: 1,
    measureCycles: 3,
    onCycleEnd: (vm) => vm.endSession(),
    maxGrowth: 0,
    seed: 2026,
  );
  print(retention.formatSummary().trimRight());
}

extension on BenchmarkSuiteReport {
  BenchmarkMemoryStats? get casesOrNull =>
      results.isEmpty ? null : results.first.memory;
}
