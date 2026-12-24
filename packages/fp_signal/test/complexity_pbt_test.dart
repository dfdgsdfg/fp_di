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

    test('selective DAGs perform zero inactive-branch evals and <= 1 eval/node '
        'per batch', () {
      final selectiveGen = Gen.combine5(
        Gen.boolean(),
        _signalDagGen(maxRoots: 3, maxDerived: 6),
        _signalDagGen(maxRoots: 3, maxDerived: 6),
        Gen.boolean(),
        Gen.list(
          Gen.combine3(
            Gen.boolean(),
            Gen.boolean(),
            Gen.integer(min: -15, max: 15),
          ),
          minLength: 2,
          maxLength: 8,
        ),
      );

      forAll(
        selectiveGen,
        (
          (
            bool initCond,
            _SignalDagSpec trueSpec,
            _SignalDagSpec falseSpec,
            bool initNullIsPresent,
            List<(bool toggleCond, bool inactiveOnly, int delta)> steps,
          )
          input,
        ) {
          final (initCond, trueSpec, falseSpec, initNullPresent, steps) = input;
          final cond = MutableSignal<bool>(initCond);
          final nullable = MutableSignal<int?>(initNullPresent ? 42 : null);

          final trueRoots = [
            for (final v in trueSpec.initialRoots) MutableSignal<int>(v),
          ];
          final falseRoots = [
            for (final v in falseSpec.initialRoots) MutableSignal<int>(v),
          ];
          final trueSignals = <Signal<int>>[...trueRoots];
          final falseSignals = <Signal<int>>[...falseRoots];
          final trueEvals = List<int>.filled(trueSpec.derived.length, 0);
          final falseEvals = List<int>.filled(falseSpec.derived.length, 0);

          void buildSubDag(
            _SignalDagSpec spec,
            List<Signal<int>> sigs,
            List<int> evals,
          ) {
            for (var i = 0; i < spec.derived.length; i++) {
              final d = spec.derived[i];
              if (d.isBinary) {
                sigs.add(
                  CombiningSignal2<int, int, int>(
                    source1: sigs[d.left],
                    source2: sigs[d.right],
                    combiner: (a, b) {
                      evals[i]++;
                      return (a + b) & 0x3fffffff;
                    },
                  ),
                );
              } else {
                sigs.add(
                  sigs[d.left].map<int>((x) {
                    evals[i]++;
                    return (x + d.offset) & 0x3fffffff;
                  }),
                );
              }
            }
          }

          buildSubDag(trueSpec, trueSignals, trueEvals);
          buildSubDag(falseSpec, falseSignals, falseEvals);

          final onFalse = nullable.orElse(falseSignals.last);
          final sink = cond.choose(onTrue: trueSignals.last, onFalse: onFalse);
          var notifications = 0;
          void onSink() => notifications++;
          sink.addListener(onSink);

          try {
            final trueVals = List<int>.of(trueSpec.initialRoots);
            final falseVals = List<int>.of(falseSpec.initialRoots);
            bool oracleCond = initCond;
            int? oracleNull = initNullPresent ? 42 : null;

            int evalWholeOracle() {
              if (oracleCond) {
                return _evalOracle(trueSpec, trueVals);
              }
              return oracleNull ?? _evalOracle(falseSpec, falseVals);
            }

            expect(sink.value, evalWholeOracle());
            for (final (toggleCond, inactiveOnly, delta) in steps) {
              trueEvals.fillRange(0, trueEvals.length, 0);
              falseEvals.fillRange(0, falseEvals.length, 0);
              notifications = 0;

              if (inactiveOnly) {
                SignalBatch.run(() {
                  if (oracleCond) {
                    oracleNull = oracleNull == null ? null : delta;
                    nullable.value = oracleNull;
                    falseVals[0] += delta;
                    falseRoots[0].value = falseVals[0];
                  } else {
                    trueVals[0] += delta;
                    trueRoots[0].value = trueVals[0];
                    if (oracleNull != null) {
                      falseVals[0] += delta;
                      falseRoots[0].value = falseVals[0];
                    }
                  }
                });
                for (final c in trueEvals) {
                  expect(c, 0);
                }
                for (final c in falseEvals) {
                  expect(c, 0);
                }
                expect(notifications, 0);
              } else {
                final nextCond = toggleCond ? !oracleCond : oracleCond;
                SignalBatch.run(() {
                  oracleCond = nextCond;
                  cond.value = nextCond;
                  if (nextCond) {
                    trueVals[0] += delta;
                    trueRoots[0].value = trueVals[0];
                  } else {
                    oracleNull = toggleCond ? null : oracleNull;
                    nullable.value = oracleNull;
                    falseVals[0] += delta;
                    falseRoots[0].value = falseVals[0];
                  }
                });
                for (final c in trueEvals) {
                  expect(c, lessThanOrEqualTo(1));
                }
                for (final c in falseEvals) {
                  expect(c, lessThanOrEqualTo(1));
                }
                expect(notifications, lessThanOrEqualTo(1));
              }
              expect(sink.value, evalWholeOracle());
            }
          } finally {
            sink.removeListener(onSink);
            cond.dispose();
            nullable.dispose();
            for (final r in trueRoots) {
              r.dispose();
            }
            for (final r in falseRoots) {
              r.dispose();
            }
          }
        },
        runs: 120,
        seed: 0x51004,
      );
    });

    test(
      'distinct early-cutoff prevents downstream evaluations on equal outputs',
      () {
        bool sameParity(int a, int b) => a.isEven == b.isEven;
        final cutoffGen = Gen.combine3(
          Gen.integer(min: 0, max: 20),
          _signalDagGen(maxRoots: 1, maxDerived: 8),
          Gen.list(
            Gen.combine2(Gen.boolean(), Gen.integer(min: 1, max: 9)),
            minLength: 2,
            maxLength: 8,
          ),
        );

        forAll(
          cutoffGen,
          (
            (int initVal, _SignalDagSpec dagSpec, List<(bool, int)> steps)
            input,
          ) {
            final (initVal, dagSpec, steps) = input;
            final raw = MutableSignal<int>(initVal);
            final distinctGate = raw.distinct(equals: sameParity);
            final signals = <Signal<int>>[distinctGate];
            final evalCounts = List<int>.filled(dagSpec.derived.length, 0);

            for (var i = 0; i < dagSpec.derived.length; i++) {
              final d = dagSpec.derived[i];
              if (d.isBinary) {
                signals.add(
                  CombiningSignal2<int, int, int>(
                    source1: signals[d.left % signals.length],
                    source2: signals[d.right % signals.length],
                    combiner: (a, b) {
                      evalCounts[i]++;
                      return (a + b) & 0x3fffffff;
                    },
                  ),
                );
              } else {
                signals.add(
                  signals[d.left % signals.length].map<int>((x) {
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
              var oracleGateVal = initVal;
              for (final (flipParity, magnitude) in steps) {
                evalCounts.fillRange(0, evalCounts.length, 0);
                notifications = 0;
                final prevEven = raw.value.isEven;
                final stepDelta = flipParity
                    ? (magnitude.isOdd ? magnitude : magnitude + 1)
                    : (magnitude.isEven ? magnitude : magnitude + 1);
                final nextRaw = raw.value + stepDelta;
                raw.value = nextRaw;

                final parityChanged = prevEven != nextRaw.isEven;
                if (!parityChanged) {
                  for (final c in evalCounts) {
                    expect(c, 0);
                  }
                  expect(notifications, 0);
                } else {
                  oracleGateVal = nextRaw;
                  for (final c in evalCounts) {
                    expect(c, lessThanOrEqualTo(1));
                  }
                  expect(notifications, lessThanOrEqualTo(1));
                }
                expect(distinctGate.value, oracleGateVal);
              }
            } finally {
              sink.removeListener(onSink);
              raw.dispose();
            }
          },
          runs: 120,
          seed: 0x51005,
        );
      },
    );
  });
}
