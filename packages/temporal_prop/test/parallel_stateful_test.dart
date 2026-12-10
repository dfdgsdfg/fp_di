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
      TemporalSpec.invariant(
        'belowThresholdWhenArmed',
        holds: (s) => !s.hasState || !bugEnabled || s.state! < 7,
      );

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

TemporalGenerator<_StatefulParallelVM> _invalidPrefixBuilder() =>
    TemporalGenerator<_StatefulParallelVM>(
      name: 'invalid_prefix',
      create: (_, _) => _StatefulParallelVM(bugEnabled: false),
      actions: [PbtAction.sync('arm', (vm) => vm.arm())],
      dispose: (vm) => vm.dispose(),
      initialPrefixes: const [
        [],
        [],
        [77],
      ],
    );

final class _InitStateParallelVM
    with TemporalHostMixin<int, void, String, void, void> {
  final int base;
  bool _armed = false;

  _InitStateParallelVM(this.base) {
    initTemporalMonitor(initialState: base);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'combinedUnderForty',
        holds: (s) => !s.hasState || s.state! < 40,
      );

  void arm() => _armed = true;

  void add(int delta) {
    if (_armed) {
      recordTemporal((m) => m.onStateChange(base + delta));
    }
  }

  void dispose() => disposeTemporalMonitor();
}

TemporalGenerator<_InitStateParallelVM> _initParallelBuilder() =>
    TemporalGenerator.withInitialState<_InitStateParallelVM, int>(
      name: 'parallel_with_initial_state',
      initialState: Gen.integer(min: 5, max: 100),
      create: (initial, _, _) => _InitStateParallelVM(initial),
      actions: [
        PbtAction<_InitStateParallelVM>.sync('arm', (vm) => vm.arm()),
        PbtAction.withInput<_InitStateParallelVM, int>(
          name: 'add',
          input: Gen.integer(min: 5, max: 100),
          run: (vm, delta, _) => vm.add(delta),
        ),
      ],
      dispose: (vm) => vm.dispose(),
      defaultRuns: 60,
      defaultMaxSteps: 8,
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

    test(
      'Astra M14 & M15: merges prior shard diagnostics and checks prefixes',
      () async {
        // M14: lowestRunIndex merges completed prefix shards before failure.
        final parLow = await runTemporalGeneratorParallel<_StatefulParallelVM>(
          buildGenerator: _buggyBuilder,
          runs: 60,
          maxSteps: 10,
          seed: 2026,
          workers: 4,
          failurePolicy: ParallelFailurePolicy.lowestRunIndex,
        );
        expect(parLow.passed, isFalse);
        final failure = parLow.failure!;
        expect(failure.report, isNotNull);
        expect(
          failure.report!.runsCompleted,
          greaterThanOrEqualTo(failure.runIndex + 1),
        );

        // M15: invalid initialPrefixes throw RangeError eagerly.
        await expectLater(
          temporalPropertyTestParallel<_StatefulParallelVM>(
            buildGenerator: _invalidPrefixBuilder,
            runs: 2,
            maxSteps: 2,
            seed: 11,
            workers: 2,
          ),
          throwsRangeError,
        );
        await expectLater(
          runTemporalGeneratorParallel<_StatefulParallelVM>(
            buildGenerator: _invalidPrefixBuilder,
            runs: 2,
            maxSteps: 2,
            seed: 11,
            workers: 2,
          ),
          throwsRangeError,
        );
      },
    );

    test(
      'V-T-TP-GEN-006 parallel initialState shrinking works for workers=1 and '
      'workers=2 and replays identically',
      () async {
        final single = await runTemporalGeneratorParallel<_InitStateParallelVM>(
          buildGenerator: _initParallelBuilder,
          runs: 60,
          maxSteps: 8,
          seed: 314,
          workers: 1,
        );
        expect(single.passed, isFalse);
        expect(single.failure!.initialShrinkPath, isNotEmpty);
        expect(single.failure!.initialStateSize, 32);

        final multi = await runTemporalGeneratorParallel<_InitStateParallelVM>(
          buildGenerator: _initParallelBuilder,
          runs: 60,
          maxSteps: 8,
          seed: 314,
          workers: 2,
          failurePolicy: ParallelFailurePolicy.lowestRunIndex,
        );
        expect(multi.passed, isFalse);
        final multiFailure = multi.failure!;
        expect(multiFailure.initialShrinkPath, isNotEmpty);
        expect(multiFailure.initialStateSize, 32);
        expect(multiFailure.minimalSteps.length, 2);
        expect(multiFailure.minimalSteps.first.description, 'arm');

        final roundTripped = TemporalCounterexampleRecord.fromJsonString(
          multi.counterexample!.toJsonString(),
        );
        final replayed = await replayCounterexample(
          _initParallelBuilder(),
          roundTripped,
        );
        expect(replayed, isNotNull);
        expect(replayed!.propertyName, 'combinedUnderForty');
      },
    );
  });
}
