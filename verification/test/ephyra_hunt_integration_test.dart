import 'package:fp_di/src/runtime/runtime_faults.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import '../hunt/dangular_sm_hunt_generator.dart';
import '../hunt/fp_cancel_hunt_generator.dart';
import '../hunt/fp_di_hunt_generator.dart';
import '../hunt/fp_signal_hunt_generator.dart';

void main() {
  tearDown(RuntimeFaults.reset);

  group('Ephyra-style hunt & JSON corpus replay', () {
    test('fp_di: guided resolves shallow vacuity and improves diff', () async {
      final shallow = await runTemporalGenerator(
        buildShallowFpDiGenerator(),
        seed: 2026,
        runs: 25,
      );
      final guided = await runTemporalGenerator(
        buildGuidedFpDiGenerator(),
        seed: 2026,
        runs: 25,
      );

      expect(shallow.passed, isTrue, reason: shallow.failure?.toString());
      expect(guided.passed, isTrue, reason: guided.failure?.toString());
      expect(
        shallow.report!.vacuousProperties,
        containsAll(['NoDisposalWhileHeld', 'LazyReadConsistent']),
      );
      expect(guided.report!.vacuousProperties, isEmpty);

      final diff = TemporalPbtDiff.compare(shallow.toJson(), guided.toJson());
      expect(diff.improved, isTrue);
      expect(
        diff.resolvedVacuousProperties,
        containsAll(['NoDisposalWhileHeld', 'LazyReadConsistent']),
      );
      expect(diff.newClassifications, contains('dispose_while_held'));
    });

    test(
      'fp_signal: guided resolves shallow vacuity and improves diff',
      () async {
        final shallow = await runTemporalGenerator(
          buildShallowFpSignalGenerator(),
          seed: 2026,
          runs: 25,
        );
        final guided = await runTemporalGenerator(
          buildGuidedFpSignalGenerator(),
          seed: 2026,
          runs: 25,
        );

        expect(shallow.passed, isTrue, reason: shallow.failure?.toString());
        expect(guided.passed, isTrue, reason: guided.failure?.toString());
        expect(
          shallow.report!.vacuousProperties,
          containsAll(['DetachedReadFresh', 'ReentrantOnlyWhenAttached']),
        );
        expect(guided.report!.vacuousProperties, isEmpty);

        final diff = TemporalPbtDiff.compare(shallow.toJson(), guided.toJson());
        expect(diff.improved, isTrue);
        expect(
          diff.resolvedVacuousProperties,
          containsAll(['DetachedReadFresh', 'ReentrantOnlyWhenAttached']),
        );
        expect(diff.newClassifications, contains('batch_coalesce'));
      },
    );

    test('fp_di: captures JSON counterexample for RuntimeDefect.queueWithHolds '
        'and replays deterministically', () async {
      final buggyGen = buildGuidedFpDiGenerator(
        defect: RuntimeDefect.queueWithHolds,
      );
      final failRes = await runTemporalGenerator(
        buggyGen,
        seed: 42,
        runs: 25,
        throwOnFailure: false,
      );
      RuntimeFaults.reset();

      expect(failRes.passed, isFalse);
      expect(failRes.failure, isNotNull);
      expect(
        failRes.failure!.violation.propertyName,
        equals('NoDisposalWhileHeld'),
      );
      expect(failRes.counterexample, isNotNull);

      final decoded = TemporalCounterexampleRecord.fromJsonString(
        failRes.counterexample!.toJsonString(),
      );

      final replayedBug = await replayCounterexample(buggyGen, decoded);
      RuntimeFaults.reset();
      expect(replayedBug, isNotNull);
      expect(replayedBug!.propertyName, equals('NoDisposalWhileHeld'));

      final cleanGen = buildGuidedFpDiGenerator(defect: RuntimeDefect.none);
      final replayedClean = await replayCounterexample(cleanGen, decoded);
      expect(replayedClean, isNull);
    });

    test('dangular_state_machine: guided resolves shallow vacuity and improves '
        'diff', () async {
      final shallow = await runTemporalGenerator(
        buildShallowDangularSmGenerator(),
        seed: 2026,
        runs: 25,
        maxSteps: 10,
      );
      final guided = await runTemporalGenerator(
        buildGuidedDangularSmGenerator(),
        seed: 2026,
        runs: 25,
        maxSteps: 14,
      );

      expect(shallow.passed, isTrue, reason: shallow.failure?.toString());
      expect(guided.passed, isTrue, reason: guided.failure?.toString());
      expect(
        shallow.report!.vacuousProperties,
        containsAll([
          'RestartableEnsureSerialized',
          'DebouncedPlanOutcomeConsistent',
          'ReentrantGroupPreserved',
          'RecoverInEnsureClean',
        ]),
      );
      expect(guided.report!.vacuousProperties, isEmpty);

      final diff = TemporalPbtDiff.compare(shallow.toJson(), guided.toJson());
      expect(diff.improved, isTrue);
      expect(
        diff.resolvedVacuousProperties,
        containsAll([
          'RestartableEnsureSerialized',
          'DebouncedPlanOutcomeConsistent',
          'ReentrantGroupPreserved',
          'RecoverInEnsureClean',
        ]),
      );
      expect(diff.newClassifications, contains('restartable_ensure'));
    });

    test(
      'fp_cancel: guided resolves shallow vacuity, improves diff, and replays '
      'injected counterexample deterministically',
      () async {
        final shallow = await runTemporalGenerator(
          buildShallowFpCancelGenerator(),
          seed: 2026,
          runs: 25,
        );
        final guided = await runTemporalGenerator(
          buildGuidedFpCancelGenerator(),
          seed: 2026,
          runs: 25,
        );

        expect(shallow.passed, isTrue, reason: shallow.failure?.toString());
        expect(guided.passed, isTrue, reason: guided.failure?.toString());
        expect(
          shallow.report!.vacuousProperties,
          containsAll([
            'DetachedChildSurvivesParentCancel',
            'CustomBaseLazyDetachClean',
            'TimeoutExpiryCancelsToken',
            'ScopeExitCancelsToken',
            'ZipSiblingCancelledOnError',
          ]),
        );
        expect(guided.report!.vacuousProperties, isEmpty);

        final diff = TemporalPbtDiff.compare(shallow.toJson(), guided.toJson());
        expect(diff.improved, isTrue);
        expect(
          diff.resolvedVacuousProperties,
          containsAll([
            'DetachedChildSurvivesParentCancel',
            'CustomBaseLazyDetachClean',
            'TimeoutExpiryCancelsToken',
            'ScopeExitCancelsToken',
            'ZipSiblingCancelledOnError',
          ]),
        );
        expect(diff.newClassifications, contains('cancel_root_after_dispose'));

        final buggyGen = buildGuidedFpCancelGenerator(
          injectDetachedChildLeak: true,
        );
        final failRes = await runTemporalGenerator(
          buggyGen,
          seed: 42,
          runs: 25,
          throwOnFailure: false,
        );
        expect(failRes.passed, isFalse);
        expect(
          failRes.failure!.violation.propertyName,
          equals('DetachedChildSurvivesParentCancel'),
        );
        final decoded = TemporalCounterexampleRecord.fromJsonString(
          failRes.counterexample!.toJsonString(),
        );
        final replayedBug = await replayCounterexample(buggyGen, decoded);
        expect(replayedBug, isNotNull);
        expect(
          replayedBug!.propertyName,
          equals('DetachedChildSurvivesParentCancel'),
        );
        final replayedClean = await replayCounterexample(
          buildGuidedFpCancelGenerator(),
          decoded,
        );
        expect(replayedClean, isNull);
      },
    );
  });
}
