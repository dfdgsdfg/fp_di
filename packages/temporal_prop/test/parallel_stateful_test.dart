import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _StatefulParallelVM
    with TemporalHostMixin<int, void, String, void, void> {
  final bool bugEnabled;
  bool _armed = false;

  _StatefulParallelVM({required this.bugEnabled}) {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.build((spec) {
        spec.invariant(
          'belowThresholdWhenArmed',
          holds: (s) => !s.hasState || !bugEnabled || s.state! < 7,
        );
      });

  void arm() => _armed = true;

  void deposit(int amount) {
    if (_armed) {
      recordTemporal((m) => m.onStateChange(amount));
    }
  }

  void dispose() => disposeTemporalMonitor();
}

TemporalGenerator<_StatefulParallelVM> _buildGenerator({
  required bool buggy,
  List<String> requireTriggered = const [],
}) => TemporalGenerator<_StatefulParallelVM>(
  name: buggy ? 'parallel_buggy_vm' : 'parallel_clean_vm',
  create: (_, _) => _StatefulParallelVM(bugEnabled: buggy),
  actions: [
    PbtAction<_StatefulParallelVM>.guided(
      name: 'arm',
      run: (vm, ctx) {
        ctx.classify('armed');
        ctx.tag('phase', 'arm');
        vm.arm();
      },
    ),
    PbtAction.withInput<_StatefulParallelVM, int>(
      name: 'deposit',
      input: Gen.integer(min: 0, max: 300),
      run: (vm, amount, ctx) {
        ctx.classify('deposited');
        if (amount >= 150) {
          ctx.classify('large_deposit');
        }
        vm.deposit(amount);
      },
    ),
  ],
  dispose: (vm) => vm.dispose(),
  defaultRuns: 30,
  defaultMaxSteps: 10,
  requireTriggered: requireTriggered,
);

TemporalGenerator<_StatefulParallelVM> _cleanBuilder() =>
    _buildGenerator(buggy: false);

TemporalGenerator<_StatefulParallelVM> _buggyBuilder() =>
    _buildGenerator(buggy: true);

TemporalGenerator<_StatefulParallelVM> _requiredVacuousBuilder() =>
    _buildGenerator(
      buggy: false,
      requireTriggered: const ['nonExistentProperty'],
    );

TemporalGenerator<_StatefulParallelVM> _requiredCleanBuilder() =>
    _buildGenerator(
      buggy: false,
      requireTriggered: const ['belowThresholdWhenArmed'],
    );

void main() {
  group('TP-PAR Stateful Parallel Execution', () {
    test('V-T-TP-PAR-003 clean multi-worker run matches single-isolate report '
        'and merges coverage, stats, and global vacuity', () async {
      final seqReport = await temporalPropertyTestParallel<_StatefulParallelVM>(
        buildGenerator: _cleanBuilder,
        runs: 24,
        maxSteps: 8,
        seed: 31415,
        workers: 1,
      );
      final parReport = await temporalPropertyTestParallel<_StatefulParallelVM>(
        buildGenerator: _cleanBuilder,
        runs: 24,
        maxSteps: 8,
        seed: 31415,
        workers: 3,
      );

      expect(parReport.toJson(), equals(seqReport.toJson()));

      final vacOk = await runTemporalGeneratorParallel<_StatefulParallelVM>(
        buildGenerator: _requiredCleanBuilder,
        runs: 24,
        maxSteps: 8,
        seed: 31415,
        workers: 3,
      );
      expect(vacOk.passed, isTrue);

      final vacFail = await runTemporalGeneratorParallel<_StatefulParallelVM>(
        buildGenerator: _requiredVacuousBuilder,
        runs: 12,
        maxSteps: 6,
        seed: 11,
        workers: 3,
      );
      expect(vacFail.passed, isFalse);
      expect(vacFail.vacuityFailure, isNotNull);
      expect(
        vacFail.vacuityFailure!.untriggeredProperties,
        contains('nonExistentProperty'),
      );
    });

    test(
      'V-T-TP-PAR-003 failing stateful campaign cancels siblings, shrinks '
      'with shrinkPath, and lowestRunIndex matches sequential index',
      () async {
        final seqFail = await runTemporalGenerator(
          _buggyBuilder(),
          runs: 60,
          maxSteps: 10,
          seed: 2026,
        );
        expect(seqFail.passed, isFalse);

        final parLow = await runTemporalGeneratorParallel<_StatefulParallelVM>(
          buildGenerator: _buggyBuilder,
          runs: 60,
          maxSteps: 10,
          seed: 2026,
          workers: 4,
          failurePolicy: ParallelFailurePolicy.lowestRunIndex,
        );
        expect(parLow.passed, isFalse);
        expect(parLow.failure!.runIndex, seqFail.failure!.runIndex);
        expect(parLow.failure!.createSeed, seqFail.failure!.createSeed);

        final parFast = await runTemporalGeneratorParallel<_StatefulParallelVM>(
          buildGenerator: _buggyBuilder,
          runs: 60,
          maxSteps: 10,
          seed: 2026,
          workers: 4,
          failurePolicy: ParallelFailurePolicy.failFast,
        );
        expect(parFast.passed, isFalse);
        final failure = parFast.failure!;
        expect(failure.violation.propertyName, 'belowThresholdWhenArmed');
        expect(failure.minimalSteps.length, 2);
        final inputStep = failure.minimalSteps.last as RecordedInputStep;
        expect(inputStep.shrinkPath, isNotEmpty);
        expect(inputStep.description, 'deposit(7)');

        final roundTripped = TemporalCounterexampleRecord.fromJsonString(
          parFast.counterexample!.toJsonString(),
        );
        final replayed = await replayCounterexample(
          _buggyBuilder(),
          roundTripped,
        );
        expect(replayed, isNotNull);
        expect(replayed!.propertyName, 'belowThresholdWhenArmed');
      },
    );
  });
}
