import 'dart:isolate';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Top-level sendable builders and properties required for Isolate.spawn
// ---------------------------------------------------------------------------

Gen<int> _intGen() => Gen.integer(min: -100, max: 100);

void _passingAbsLaw(int n, ForAllContext ctx) {
  ctx.classify(n >= 0 ? 'nonNegative' : 'negative');
  ctx.tag('parity', n.isEven ? 'even' : 'odd');
  if (n.abs() < 0) {
    throw StateError('Impossible abs invariant violation');
  }
}

void _rareHitLaw(int n, ForAllContext ctx) {
  if (n > 85) {
    ctx.classify('rareHigh');
  }
}

Gen<List<int>> _listGen() =>
    Gen.list(Gen.integer(min: 0, max: 50), minLength: 0, maxLength: 10);

void _failOnSumProperty(List<int> xs) {
  final total = xs.fold<int>(0, (a, b) => a + b);
  if (total >= 30) {
    throw StateError('sum too large: $total');
  }
}

final class _NonSendableBox {
  final int value;
  final ReceivePort _unsendable = ReceivePort();

  _NonSendableBox(this.value);

  void close() => _unsendable.close();
}

Gen<_NonSendableBox> _nonSendableGen() =>
    Gen.integer(min: 0, max: 200).map(_NonSendableBox.new);

void _checkNonSendableBox(_NonSendableBox box) {
  try {
    if (box.value >= 19) {
      throw StateError('box threshold exceeded: ${box.value}');
    }
  } finally {
    box.close();
  }
}

void main() {
  group('TP-PAR Stateless Parallel Execution', () {
    test('V-T-TP-PAR-001 partitionRuns produces contiguous shards and matches '
        'single-isolate seed sequence bit-for-bit', () async {
      final shards = partitionRuns(10, 4);
      expect(shards, [
        const ParallelShardRange(
          workerIndex: 0,
          startRunIndex: 0,
          endRunIndex: 3,
        ),
        const ParallelShardRange(
          workerIndex: 1,
          startRunIndex: 3,
          endRunIndex: 6,
        ),
        const ParallelShardRange(
          workerIndex: 2,
          startRunIndex: 6,
          endRunIndex: 8,
        ),
        const ParallelShardRange(
          workerIndex: 3,
          startRunIndex: 8,
          endRunIndex: 10,
        ),
      ]);
      expect(shards.fold<int>(0, (s, r) => s + r.length), 10);

      final clamped = partitionRuns(2, 8);
      expect(clamped.length, 2);
      expect(clamped[0].length, 1);
      expect(clamped[1].length, 1);

      final seqReport = await forAllGuidedParallel<int>(
        buildGen: _intGen,
        property: _passingAbsLaw,
        runs: 60,
        seed: 2026,
        workers: 1,
      );
      final parReport = await forAllGuidedParallel<int>(
        buildGen: _intGen,
        property: _passingAbsLaw,
        runs: 60,
        seed: 2026,
        workers: 4,
      );

      expect(parReport.seed, seqReport.seed);
      expect(parReport.runsCompleted, seqReport.runsCompleted);
      expect(parReport.classifications, seqReport.classifications);
      expect(parReport.tags, seqReport.tags);
    });

    test('V-T-TP-PAR-001 unsendable local closure raises ParallelIsolateError '
        'and cleans up ports without hanging', () async {
      final localPort = ReceivePort();
      addTearDown(localPort.close);

      await expectLater(
        () => forAllParallel<int>(
          buildGen: _intGen,
          property: (value) {
            // Capture a non-sendable ReceivePort intentionally.
            if (value == -999999) {
              localPort.sendPort.send(value);
            }
          },
          runs: 20,
          seed: 1,
          workers: 2,
        ),
        throwsA(isA<ParallelIsolateError>()),
      );
    });

    test(
      'V-T-TP-PAR-002 coordinator replays and shrinks non-sendable T locally',
      () async {
        StatelessPropertyFailure<_NonSendableBox>? caught;
        try {
          await forAllParallel<_NonSendableBox>(
            buildGen: _nonSendableGen,
            property: _checkNonSendableBox,
            runs: 80,
            seed: 42,
            workers: 4,
            failurePolicy: ParallelFailurePolicy.failFast,
          );
          fail('Expected StatelessPropertyFailure');
        } on StatelessPropertyFailure<_NonSendableBox> catch (e) {
          caught = e;
        }

        expect(caught.seed, 42);
        expect(caught.shrunkValue.value, 19);
        expect(caught.shrinkSteps, greaterThan(0));
        // Close the replayed original/shrunk instances created on coordinator.
        caught.originalValue.close();
        caught.shrunkValue.close();
      },
    );

    test('V-T-TP-PAR-002 lowestRunIndex matches exact sequential failing trial '
        'and global requireClassified merges across shards', () async {
      StatelessPropertyFailure<List<int>>? seqFail;
      try {
        await forAllAsync<List<int>>(
          _listGen(),
          _failOnSumProperty,
          runs: 80,
          seed: 99,
        );
        fail('Expected sequential failure');
      } on StatelessPropertyFailure<List<int>> catch (e) {
        seqFail = e;
      }

      StatelessPropertyFailure<List<int>>? parFail;
      try {
        await forAllParallel<List<int>>(
          buildGen: _listGen,
          property: _failOnSumProperty,
          runs: 80,
          seed: 99,
          workers: 4,
          failurePolicy: ParallelFailurePolicy.lowestRunIndex,
        );
        fail('Expected parallel lowestRunIndex failure');
      } on StatelessPropertyFailure<List<int>> catch (e) {
        parFail = e;
      }

      expect(parFail.runIndex, seqFail.runIndex);
      expect(parFail.originalValue, seqFail.originalValue);
      expect(parFail.shrunkValue, seqFail.shrunkValue);

      // Global vacuity passes when hits occur across distinct shards.
      final guided = await forAllGuidedParallel<int>(
        buildGen: _intGen,
        property: _rareHitLaw,
        runs: 80,
        seed: 7,
        workers: 4,
        requireClassified: const ['rareHigh'],
      );
      expect(guided.classifications['rareHigh'], greaterThan(0));

      await expectLater(
        () => forAllGuidedParallel<int>(
          buildGen: _intGen,
          property: _rareHitLaw,
          runs: 40,
          seed: 7,
          workers: 4,
          requireClassified: const ['missingLabel'],
        ),
        throwsA(isA<PropertyVacuityFailure>()),
      );
    });
  });
}
