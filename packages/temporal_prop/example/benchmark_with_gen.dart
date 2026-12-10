import 'dart:convert';
import 'dart:math';

import 'package:temporal_prop/temporal_prop.dart';

({int index, int comparisons}) _binarySearchCount(
  List<int> sorted,
  int target,
) {
  var low = 0;
  var high = sorted.length - 1;
  var comparisons = 0;
  while (low <= high) {
    comparisons++;
    final mid = low + ((high - low) >> 1);
    final value = sorted[mid];
    if (value == target) return (index: mid, comparisons: comparisons);
    if (value < target) {
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  return (index: -1, comparisons: comparisons);
}

Future<void> main() async {
  // Track 1: Flaky-free complexity PBT asserting bounded comparisons.
  final complexityReport = forAll<(List<int>, int)>(
    Gen.combine2(
      Gen.list(Gen.integer(min: -1000, max: 1000), minLength: 1, maxLength: 64),
      Gen.integer(min: -1000, max: 1000),
    ),
    (input) {
      final (rawList, target) = input;
      final sorted = List<int>.of(rawList)..sort();
      final result = _binarySearchCount(sorted, target);
      final maxAllowed = (log(sorted.length) / ln2).ceil() + 1;
      if (result.comparisons > maxAllowed) {
        throw StateError(
          'Expected <= $maxAllowed comparisons for length ${sorted.length}, '
          'got ${result.comparisons}.',
        );
      }
    },
    runs: 200,
    seed: 2026,
  );
  print(complexityReport.formatSummary().trimRight());

  // Track 2: Deterministic Gen-seeded BenchmarkRunner microbenchmark.
  final rng = Random(2026);
  final corpus = <Map<String, Object?>>[
    for (var i = 0; i < 400; i++)
      Gen.jsonObject(maxDepth: 2, maxEntries: 5).generate(rng).value,
  ];

  var bytes = 0;
  const runner = BenchmarkRunner(defaultSamples: 3, defaultWarmupSamples: 1);
  final suite = await runner.runSuite('json_round_trip', [
    BenchmarkCase.sync(
      name: 'json_round_trip_400',
      operations: corpus.length,
      warmup: () {
        for (final doc in corpus.take(40)) {
          jsonDecode(jsonEncode(doc));
        }
      },
      body: () {
        bytes = 0;
        for (final doc in corpus) {
          final encoded = jsonEncode(doc);
          bytes += encoded.length;
          jsonDecode(encoded);
        }
      },
      metrics: () => {'bytes': bytes},
    ),
  ], seed: 2026);
  print(suite.formatTable().trimRight());
}
