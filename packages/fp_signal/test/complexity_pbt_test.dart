import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

typedef _DerivedSpec = ({bool isBinary, int left, int right, int offset});

typedef _SignalDagSpec = ({
  List<int> initialRoots,
  List<_DerivedSpec> derived,
  List<List<(int rootIdx, int delta)>> batches,
});

Gen<_SignalDagSpec> _signalDagGen({int maxRoots = 4, int maxDerived = 14}) =>
    Gen.sized((size) {
      final rootCap = size <= 0 ? 1 : maxRoots;
      final derivedCap = size <= 0 ? 1 : maxDerived;
      return Gen.combine2(
        Gen.integer(min: 1, max: rootCap),
        Gen.integer(min: 1, max: derivedCap),
      ).flatMap((counts) {
        final rootCount = counts.$1;
        final derivedCount = counts.$2;

        final initGen = Gen.list<int>(
          Gen.integer(min: -50, max: 50),
          minLength: rootCount,
          maxLength: rootCount,
        );

        final nodeSpecsGen = Gen.list<(bool, int, int, int)>(
          Gen.combine4(
            Gen.boolean(),
            Gen.integer(min: 0, max: rootCount + derivedCount),
            Gen.integer(min: 0, max: rootCount + derivedCount),
            Gen.integer(min: 1, max: 7),
          ),
          minLength: derivedCount,
          maxLength: derivedCount,
        );

        final batchesGen = Gen.list<List<(int, int)>>(
          Gen.list<(int, int)>(
            Gen.combine2(
              Gen.integer(min: 0, max: rootCount - 1),
              Gen.integer(min: -20, max: 20),
            ),
            minLength: 1,
            maxLength: 5,
          ),
          minLength: 1,
          maxLength: 4,
        );

        return Gen.combine3(initGen, nodeSpecsGen, batchesGen).map((t) {
          final derived = <_DerivedSpec>[];
          for (var i = 0; i < derivedCount; i++) {
            final poolSize = rootCount + i;
            final raw = t.$2[i];
            derived.add((
              isBinary: raw.$1,
              left: raw.$2 % poolSize,
              right: raw.$3 % poolSize,
              offset: raw.$4,
            ));
          }
          return (initialRoots: t.$1, derived: derived, batches: t.$3);
        });
      });
    });

int _evalOracle(_SignalDagSpec spec, List<int> rootValues) {
  final values = List<int>.of(rootValues);
  for (final d in spec.derived) {
    final v = d.isBinary
        ? (values[d.left] + values[d.right]) & 0x3fffffff
        : (values[d.left] + d.offset) & 0x3fffffff;
    values.add(v);
  }
  return values.last;
}

void main() {
  group('Track 2 fp_signal deterministic complexity PBT', () {
    test(
      'subscribed DAG evaluates each node <= 1x and notifies <= 1x per batch',
      () {
        forAll<_SignalDagSpec>(
          _signalDagGen(),
          (spec) {
            final roots = [
              for (final v in spec.initialRoots) MutableSignal<int>(v),
            ];
            final signals = <Signal<int>>[...roots];
            final evalCounts = List<int>.filled(spec.derived.length, 0);

            for (var i = 0; i < spec.derived.length; i++) {
              final d = spec.derived[i];
              if (d.isBinary) {
                signals.add(
                  CombiningSignal2<int, int, int>(
                    source1: signals[d.left],
                    source2: signals[d.right],
                    combiner: (a, b) {
                      evalCounts[i]++;
                      return (a + b) & 0x3fffffff;
                    },
                  ),
                );
              } else {
                signals.add(
                  signals[d.left].map<int>((x) {
                    evalCounts[i]++;
                    return (x + d.offset) & 0x3fffffff;
                  }),
                );
              }
            }

            final sink = signals.last;
            var notifications = 0;
            void onSink() => notifications++;
            sink.addListener(onSink);

            try {
              final oracleRoots = List<int>.of(spec.initialRoots);
              expect(sink.value, _evalOracle(spec, oracleRoots));

              for (final batch in spec.batches) {
                evalCounts.fillRange(0, evalCounts.length, 0);
                notifications = 0;

                SignalBatch.run(() {
                  for (final (idx, delta) in batch) {
                    oracleRoots[idx] += delta;
                    roots[idx].value = oracleRoots[idx];
                  }
                });

                for (var i = 0; i < evalCounts.length; i++) {
                  expect(evalCounts[i], lessThanOrEqualTo(1));
                }
                expect(notifications, lessThanOrEqualTo(1));
                expect(sink.value, _evalOracle(spec, oracleRoots));
              }
            } finally {
              sink.removeListener(onSink);
              for (final r in roots) {
                r.dispose();
              }
            }
          },
          runs: 150,
          seed: 0x51001,
        );
      },
    );

    test(
      'write-then-revert inside SignalBatch.run incurs zero evals or notify',
      () {
        forAll<_SignalDagSpec>(
          _signalDagGen(),
          (spec) {
            final roots = [
              for (final v in spec.initialRoots) MutableSignal<int>(v),
            ];
            final signals = <Signal<int>>[...roots];
            final evalCounts = List<int>.filled(spec.derived.length, 0);

            for (var i = 0; i < spec.derived.length; i++) {
              final d = spec.derived[i];
              if (d.isBinary) {
                signals.add(
                  CombiningSignal2<int, int, int>(
                    source1: signals[d.left],
                    source2: signals[d.right],
                    combiner: (a, b) {
                      evalCounts[i]++;
                      return (a + b) & 0x3fffffff;
                    },
                  ),
                );
              } else {
                signals.add(
                  signals[d.left].map<int>((x) {
                    evalCounts[i]++;
                    return (x + d.offset) & 0x3fffffff;
                  }),
                );
              }
            }

            final sink = signals.last;
            var notifications = 0;
            void onSink() => notifications++;
            sink.addListener(onSink);

            try {
              expect(sink.value, _evalOracle(spec, spec.initialRoots));
              evalCounts.fillRange(0, evalCounts.length, 0);
              notifications = 0;

              SignalBatch.run(() {
                for (var r = 0; r < roots.length; r++) {
                  roots[r].value = spec.initialRoots[r] + 999;
                }
                for (var r = 0; r < roots.length; r++) {
                  roots[r].value = spec.initialRoots[r];
                }
              });

              for (final c in evalCounts) {
                expect(c, 0);
              }
              expect(notifications, 0);
            } finally {
              sink.removeListener(onSink);
              for (final r in roots) {
                r.dispose();
              }
            }
          },
          runs: 100,
          seed: 0x51002,
        );
      },
    );

    test(
      'unsubscribed DAG does zero work on writes and <= 1 eval/node on read',
      () {
        forAll<_SignalDagSpec>(
          _signalDagGen(),
          (spec) {
            final roots = [
              for (final v in spec.initialRoots) MutableSignal<int>(v),
            ];
            final signals = <Signal<int>>[...roots];
            final evalCounts = List<int>.filled(spec.derived.length, 0);

            for (var i = 0; i < spec.derived.length; i++) {
              final d = spec.derived[i];
              if (d.isBinary) {
                signals.add(
                  CombiningSignal2<int, int, int>(
                    source1: signals[d.left],
                    source2: signals[d.right],
                    combiner: (a, b) {
                      evalCounts[i]++;
                      return (a + b) & 0x3fffffff;
                    },
                  ),
                );
              } else {
                signals.add(
                  signals[d.left].map<int>((x) {
                    evalCounts[i]++;
                    return (x + d.offset) & 0x3fffffff;
                  }),
                );
              }
            }

            try {
              final oracleRoots = List<int>.of(spec.initialRoots);
              for (final batch in spec.batches) {
                SignalBatch.run(() {
                  for (final (idx, delta) in batch) {
                    oracleRoots[idx] += delta;
                    roots[idx].value = oracleRoots[idx];
                  }
                });
              }

              // With zero listeners, no derived combiner should have executed.
              for (final c in evalCounts) {
                expect(c, 0);
              }

              final observed = signals.last.value;
              expect(observed, _evalOracle(spec, oracleRoots));
              for (final c in evalCounts) {
                expect(c, lessThanOrEqualTo(1));
              }
            } finally {
              for (final r in roots) {
                r.dispose();
              }
            }
          },
          runs: 100,
          seed: 0x51003,
        );
      },
    );
  });
}
