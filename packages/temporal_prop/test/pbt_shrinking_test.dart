import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

typedef _Snap = TemporalSnapshot<int, void, String, void, void>;

/// Minimal stateful VM for verifying PBT shrinking, async fuzzing, and vacuity.
final class _BuggyQueueVM
    with TemporalHostMixin<int, void, String, void, void> {
  final AsyncFuzzController fuzz;
  final bool bugStuckBusyOnError;
  int _value = 0;
  bool _busy = false;

  _BuggyQueueVM(this.fuzz, {required this.bugStuckBusyOnError}) {
    initTemporalMonitor(initialState: _value);
  }

  @override
  List<SnapshotProperty<int, void, String, void, void>>
  buildTemporalProperties() => [
    TemporalProperty.always(
      'nonNegative',
      prop<_Snap>((s) => !s.hasState || s.state! >= 0, label: 'state >= 0'),
    ),
    TemporalProperty.leadsTo(
      'busyResolves',
      prop<_Snap>((s) => s.status.isBusy, label: 'busy'),
      prop<_Snap>(
        (s) => s.status.isIdle || s.status.isFailure,
        label: 'idle || failure',
      ),
    ),
  ];

  void noop() {
    recordTemporal((m) => m.onEvent('noop'));
  }

  void incrementSync() {
    recordTemporal((m) => m.onEvent('inc'));
    _value++;
    recordTemporal((m) => m.onStateChange(_value, event: 'inc'));
  }

  Future<void> runAsyncJob() async {
    if (_busy) return;
    _busy = true;
    recordTemporal((m) => m.onEvent('job'));
    recordTemporal((m) => m.onTransitionStatus(TemporalTransitionStatus.busy));
    try {
      final delta = await fuzz.schedule<int>(
        'job',
        () => 1,
        onError: () => StateError('network'),
      );
      _value += delta;
      recordTemporal((m) => m.onStateChange(_value, event: 'job'));
      _busy = false;
      recordTemporal(
        (m) => m.onTransitionStatus(TemporalTransitionStatus.idle),
      );
    } catch (err) {
      recordTemporal((m) => m.onFailure(err));
      if (!bugStuckBusyOnError) {
        _busy = false;
        recordTemporal(
          (m) => m.onTransitionStatus(TemporalTransitionStatus.failure),
        );
      }
      // When bugStuckBusyOnError == true, _busy stays true and status stays
      // busy!
    }
  }

  void dispose() => disposeTemporalMonitor();
}

void main() {
  group('Stateful PBT + AsyncFuzzController + DDMin Shrinking + Vacuity', () {
    test('shrinks a failing async sequence to '
        'minimal counterexample', () async {
      TemporalPropertyFailure? caught;
      try {
        await temporalPropertyTest<_BuggyQueueVM>(
          runs: 40,
          maxSteps: 20,
          seed: 12345,
          create: (_, fuzz) => _BuggyQueueVM(fuzz, bugStuckBusyOnError: true),
          actions: [
            PbtAction(name: 'noop', weight: 4, run: (vm, _, _) => vm.noop()),
            PbtAction(
              name: 'inc',
              weight: 4,
              run: (vm, _, _) => vm.incrementSync(),
            ),
            PbtAction(
              name: 'runAsyncJob',
              weight: 2,
              run: (vm, _, _) {
                unawaited(vm.runAsyncJob());
              },
            ),
          ],
          dispose: (vm) => vm.dispose(),
          interleaving: AsyncInterleavingMode.mixed,
          asyncErrorProbability: 0.5,
          shrink: true,
        );
      } on TemporalPropertyFailure catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught!.violation.propertyName, 'busyResolves');
      // Minimal counterexample should be [runAsyncJob, complete(job [error])]!
      expect(caught.minimalSteps.length, lessThanOrEqualTo(2));
      expect(
        caught.minimalSteps.map((s) => s.description),
        contains('runAsyncJob'),
      );
    });

    test('passes fixed VM and verifies Vacuity coverage', () async {
      final report = await temporalPropertyTest<_BuggyQueueVM>(
        runs: 50,
        maxSteps: 15,
        seed: 777,
        create: (_, fuzz) => _BuggyQueueVM(fuzz, bugStuckBusyOnError: false),
        actions: [
          PbtAction(name: 'noop', run: (vm, _, _) => vm.noop()),
          PbtAction(name: 'inc', run: (vm, _, _) => vm.incrementSync()),
          PbtAction(
            name: 'runAsyncJob',
            run: (vm, _, _) {
              unawaited(vm.runAsyncJob());
            },
          ),
        ],
        dispose: (vm) => vm.dispose(),
        requireTriggered: ['busyResolves', 'nonNegative'],
      );

      expect(report.runsCompleted, 50);
      expect(report.coverage['busyResolves']!.triggers, greaterThan(0));
      expect(report.coverage['busyResolves']!.resolutions, greaterThan(0));
    });

    test(
      'fails with TemporalVacuityFailure when required property never triggers',
      () async {
        await expectLater(
          () => temporalPropertyTest<_BuggyQueueVM>(
            runs: 10,
            maxSteps: 5,
            seed: 99,
            create: (_, fuzz) =>
                _BuggyQueueVM(fuzz, bugStuckBusyOnError: false),
            actions: [PbtAction(name: 'noop', run: (vm, _, _) => vm.noop())],
            dispose: (vm) => vm.dispose(),
            requireTriggered: ['busyResolves'],
          ),
          throwsA(isA<TemporalVacuityFailure>()),
        );
      },
    );

    test(
      'TemporalGenerator collects actionStats, classify/tag, diffs, and replays JSON corpus',
      () async {
        TemporalGenerator<_BuggyQueueVM> makeGen({
          required String name,
          required bool buggy,
          required bool allowJob,
        }) => TemporalGenerator<_BuggyQueueVM>(
          name: name,
          create: (_, fuzz) => _BuggyQueueVM(fuzz, bugStuckBusyOnError: buggy),
          actions: [
            PbtAction<_BuggyQueueVM>.guided(
              name: 'noop',
              run: (vm, ctx) {
                ctx.classify('did_noop');
                vm.noop();
              },
            ),
            PbtAction<_BuggyQueueVM>.guided(
              name: 'runAsyncJob',
              guard: (_) => allowJob,
              run: (vm, ctx) {
                ctx.classify('did_job');
                ctx.tag('job', 'started');
                unawaited(vm.runAsyncJob());
              },
            ),
          ],
          dispose: (vm) => vm.dispose(),
          asyncErrorProbability: 0.5,
          defaultRuns: 20,
          defaultMaxSteps: 10,
        );

        // 1. Shallow generator (guard blocks runAsyncJob) -> busyResolves is
        // vacuous.
        final shallowRes = await runTemporalGenerator(
          makeGen(name: 'shallow', buggy: false, allowJob: false),
          seed: 7,
        );
        expect(shallowRes.passed, isTrue);
        expect(shallowRes.report!.vacuousProperties, contains('busyResolves'));
        expect(shallowRes.report!.actionStats['runAsyncJob']!.executed, 0);
        expect(
          shallowRes.report!.actionStats['runAsyncJob']!.guardBlocked,
          greaterThan(0),
        );

        // 2. Improved generator (allows runAsyncJob) -> diff shows improvement!
        final guidedRes = await runTemporalGenerator(
          makeGen(name: 'guided', buggy: false, allowJob: true),
          seed: 7,
        );
        expect(guidedRes.passed, isTrue);
        expect(
          guidedRes.report!.vacuousProperties,
          isNot(contains('busyResolves')),
        );
        expect(guidedRes.report!.classifications['did_job'], greaterThan(0));
        expect(guidedRes.report!.tags['job']?['started'], greaterThan(0));

        final diff = TemporalPbtDiff.compare(
          shallowRes.toJson(),
          guidedRes.toJson(),
        );
        expect(diff.improved, isTrue);
        expect(diff.resolvedVacuousProperties, contains('busyResolves'));
        expect(diff.newClassifications, contains('did_job'));

        // 3. Buggy VM produces JSON counterexample that replays
        // deterministically.
        final buggyGen = makeGen(
          name: 'guided_buggy',
          buggy: true,
          allowJob: true,
        );
        final failRes = await runTemporalGenerator(buggyGen, seed: 123);
        expect(failRes.passed, isFalse);
        expect(failRes.counterexample, isNotNull);

        final roundTripped = TemporalCounterexampleRecord.fromJsonString(
          failRes.counterexample!.toJsonString(),
        );
        final replayedBug = await replayCounterexample(buggyGen, roundTripped);
        expect(replayedBug, isNotNull);
        expect(replayedBug!.propertyName, 'busyResolves');

        // Replaying same corpus record against fixed VM yields null (fixed!).
        final fixedGen = makeGen(
          name: 'guided_fixed',
          buggy: false,
          allowJob: true,
        );
        final replayedFixed = await replayCounterexample(
          fixedGen,
          roundTripped,
        );
        expect(replayedFixed, isNull);
      },
    );

    test(
      'V-T-TP-GEN-004 PbtAction.withInput shrinks sequence and payload jointly '
      'and replays via shrinkPath JSON corpus',
      () async {
        final gen = TemporalGenerator<_PayloadThresholdVM>(
          name: 'payload_joint_shrink',
          create: (_, _) => _PayloadThresholdVM(),
          actions: [
            PbtAction<_PayloadThresholdVM>.sync('noop', (vm) => vm.noop()),
            PbtAction<_PayloadThresholdVM>.sync('arm', (vm) => vm.arm()),
            PbtAction.withInput<_PayloadThresholdVM, int>(
              name: 'deposit',
              input: Gen.integer(min: 0, max: 500),
              run: (vm, amount, _) => vm.deposit(amount),
            ),
          ],
          dispose: (vm) => vm.dispose(),
          defaultRuns: 80,
          defaultMaxSteps: 12,
        );

        final failRes = await runTemporalGenerator(gen, seed: 2026);
        expect(failRes.passed, isFalse);
        final failure = failRes.failure!;
        expect(failure.violation.propertyName, 'belowThresholdWhenArmed');
        expect(failure.minimalSteps.length, 2);
        expect(failure.minimalSteps.first.description, 'arm');
        final inputStep = failure.minimalSteps.last as RecordedInputStep;
        expect(inputStep.actionName, 'deposit');
        expect(inputStep.shrinkPath, isNotEmpty);
        expect(inputStep.description, 'deposit(7)');

        final roundTripped = TemporalCounterexampleRecord.fromJsonString(
          failRes.counterexample!.toJsonString(),
        );
        expect(roundTripped.steps.last, isA<RecordedInputStep>());
        final replayed = await replayCounterexample(gen, roundTripped);
        expect(replayed, isNotNull);
        expect(replayed!.propertyName, 'belowThresholdWhenArmed');
      },
    );
  });
}

final class _PayloadThresholdVM
    with TemporalHostMixin<int, void, String, void, void> {
  bool _armed = false;

  _PayloadThresholdVM() {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.build((spec) {
        spec.invariant(
          'belowThresholdWhenArmed',
          holds: (s) => !s.hasState || s.state! < 7,
        );
      });

  void noop() {}

  void arm() => _armed = true;

  void deposit(int amount) {
    if (_armed) {
      recordTemporal((m) => m.onStateChange(amount));
    }
  }

  void dispose() => disposeTemporalMonitor();
}
