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

  group('Wave 2 Neon PBT hardening', () {
    test(
      'H3: fixpoint shrink prunes dead steps and shrinks coupled inputs',
      () async {
        // Case 1: payload shrink of setLevel(k -> 0) disables trigger(1).
        final guardGen = TemporalGenerator<_GuardDeadStepVM>(
          name: 'guard_dead_step',
          create: (_, _) => _GuardDeadStepVM(),
          actions: [
            PbtAction.withInput<_GuardDeadStepVM, int>(
              name: 'setLevel',
              input: Gen.integer(min: 0, max: 50),
              run: (vm, v, _) => vm.setLevel(v),
            ),
            PbtAction.withInput<_GuardDeadStepVM, int>(
              name: 'trigger',
              input: Gen.integer(min: 1, max: 20),
              guard: (vm) => vm.level >= 5,
              run: (vm, x, _) => vm.trigger(x),
            ),
          ],
          dispose: (vm) => vm.dispose(),
          initialPrefixes: const [
            [0, 1],
          ],
          defaultRuns: 10,
          defaultMaxSteps: 3,
        );
        final guardFail = await runTemporalGenerator(guardGen, seed: 1);
        expect(guardFail.passed, isFalse);
        expect(guardFail.failure!.minimalSteps, hasLength(1));
        expect(
          guardFail.failure!.minimalSteps.single.description,
          'setLevel(0)',
        );

        // Case 2: coupled setDeposit(10..100) and withdraw(10..100).
        final coupledGen = TemporalGenerator<_CoupledVM>(
          name: 'coupled_inputs',
          create: (_, _) => _CoupledVM(),
          actions: [
            PbtAction.withInput<_CoupledVM, int>(
              name: 'setDeposit',
              input: Gen.integer(min: 10, max: 100),
              run: (vm, d, _) => vm.setDeposit(d),
            ),
            PbtAction.withInput<_CoupledVM, int>(
              name: 'withdraw',
              input: Gen.integer(min: 10, max: 100),
              run: (vm, w, _) => vm.withdraw(w),
            ),
          ],
          dispose: (vm) => vm.dispose(),
          initialPrefixes: const [
            [0, 1],
          ],
          defaultRuns: 10,
          defaultMaxSteps: 2,
        );
        final coupledFail = await runTemporalGenerator(coupledGen, seed: 42);
        expect(coupledFail.passed, isFalse);
        expect(
          coupledFail.failure!.minimalSteps.map((s) => s.description).toList(),
          ['setDeposit(10)', 'withdraw(10)'],
        );
      },
    );

    test(
      'H4: drainAll stops early on violation and preserves shrink',
      () async {
        final drainGen = TemporalGenerator<_DrainMaskVM>(
          name: 'drain_mask',
          create: (_, fuzz) => _DrainMaskVM(fuzz),
          actions: [PbtAction.async('kick', (vm, _) => vm.kick())],
          dispose: (vm) => vm.dispose(),
          defaultRuns: 3,
          defaultMaxSteps: 2,
        );
        final res = await runTemporalGenerator(drainGen, seed: 5);
        expect(res.passed, isFalse);
        expect(res.failure, isNotNull);
        expect(res.failure!.violation.propertyName, 'neverNegative');
      },
    );

    test(
      'M3 & L1: decorrelates withInput rng and replays legacy input steps',
      () async {
        late _DecorrelateVM observedVm;
        final action = PbtAction.withInput<_DecorrelateVM, int>(
          name: 'recordPair',
          input: Gen.integer(min: 0, max: 1000000),
          run: (vm, inputVal, ctx) {
            vm.recordPair(inputVal, ctx.rng.nextInt(1000001));
          },
        );

        await temporalPropertyTest<_DecorrelateVM>(
          create: (_, _) => observedVm = _DecorrelateVM(),
          actions: [action],
          dispose: (vm) => vm.dispose(),
          runs: 6,
          maxSteps: 6,
          seed: 9,
          checkQuiescence: false,
        );
        expect(observedVm.pairs, isNotEmpty);
        expect(observedVm.pairs.any((p) => p.$1 != p.$2), isTrue);

        // L1: legacy RecordedInputStep without actionName resolves via prefix.
        final replayGen = TemporalGenerator<_GuardDeadStepVM>(
          name: 'legacy_input',
          create: (_, _) => _GuardDeadStepVM(),
          actions: [
            PbtAction.withInput<_GuardDeadStepVM, int>(
              name: 'setLevel',
              input: Gen.constant(0),
              run: (vm, v, _) => vm.setLevel(v),
            ),
          ],
          dispose: (vm) => vm.dispose(),
        );
        final legacyRecord = TemporalCounterexampleRecord.fromJson({
          'generatorName': 'legacy_input',
          'propertyName': 'noFail',
          'propertyKind': 'Always',
          'monitorName': '_GuardDeadStepVM',
          'seed': 1,
          'createSeed': 1,
          'runIndex': 0,
          'originalStepCount': 1,
          'drainBeforeCheck': true,
          'checkQuiescence': true,
          'steps': [
            {
              'kind': 'inputAction',
              'actionIndex': 0,
              'stepSeed': 1,
              'inputSize': 32,
              'shrinkPath': const <int>[],
              'description': 'setLevel(0)',
            },
          ],
          'reason': 'failed',
        });
        final replayed = await replayCounterexample(replayGen, legacyRecord);
        expect(replayed, isNotNull);
        expect(replayed!.propertyName, 'noFail');
      },
    );
  });

  group('V-T-TP-GEN-006 TemporalGenerator.withInitialState', () {
    test(
      'shrinks zero-step initial state defects and replays JSON corpus',
      () async {
        final gen = TemporalGenerator.withInitialState<_InitZeroStepVM, int>(
          name: 'init_zero_step',
          initialState: Gen.integer(min: 0, max: 500),
          create: (initial, _, _) => _InitZeroStepVM(initial),
          actions: [PbtAction<_InitZeroStepVM>.sync('noop', (vm) => vm.noop())],
          dispose: (vm) => vm.dispose(),
          defaultRuns: 40,
          defaultMaxSteps: 5,
        );

        expect(gen.hasInitialState, isTrue);
        final res = await runTemporalGenerator(gen, seed: 2026);
        expect(res.passed, isFalse);
        final failure = res.failure!;
        expect(failure.violation.propertyName, 'belowFiftyAtInit');
        expect(failure.minimalSteps, isEmpty);
        expect(failure.initialShrinkPath, isNotEmpty);
        expect(failure.initialStateSize, 32);
        expect(failure.initialStateDescription, '50');
        expect(failure.toString(), contains('Initial State: 50'));

        final record = res.counterexample!;
        final roundTripped = TemporalCounterexampleRecord.fromJsonString(
          record.toJsonString(),
        );
        expect(roundTripped.initialShrinkPath, failure.initialShrinkPath);
        expect(roundTripped.initialStateSize, 32);
        expect(roundTripped.initialStateDescription, '50');

        final replayed = await replayCounterexample(gen, roundTripped);
        expect(replayed, isNotNull);
        expect(replayed!.propertyName, 'belowFiftyAtInit');
      },
    );

    test('jointly shrinks initialState, steps, and withInput payload across '
        'fixpoint passes', () async {
      final initGen = Gen.combine2(
        Gen.integer(min: 10, max: 200),
        Gen.identifier(minLength: 1, maxLength: 10),
      );
      final gen =
          TemporalGenerator.withInitialState<
            _CoupledInitAndActionVM,
            (int, String)
          >(
            name: 'coupled_init_and_input',
            initialState: initGen,
            create: (init, _, _) =>
                _CoupledInitAndActionVM(quota: init.$1, tag: init.$2),
            actions: [
              PbtAction<_CoupledInitAndActionVM>.sync(
                'noop',
                (vm) => vm.noop(),
              ),
              PbtAction<_CoupledInitAndActionVM>.sync('arm', (vm) => vm.arm()),
              PbtAction.withInput<_CoupledInitAndActionVM, int>(
                name: 'spend',
                input: Gen.integer(min: 10, max: 200),
                run: (vm, amount, _) => vm.spend(amount),
              ),
            ],
            dispose: (vm) => vm.dispose(),
            defaultRuns: 80,
            defaultMaxSteps: 10,
          );

      final res = await runTemporalGenerator(gen, seed: 77);
      expect(res.passed, isFalse);
      final failure = res.failure!;
      expect(failure.violation.propertyName, 'sumUnderHundred');
      expect(failure.minimalSteps.length, 2);
      expect(failure.minimalSteps.first.description, 'arm');
      final spendStep = failure.minimalSteps.last as RecordedInputStep;
      expect(spendStep.actionName, 'spend');
      expect(failure.initialShrinkPath, isNotEmpty);

      // Initial quota=10, minimal tag='a', and minimal spend >= 90 -> sum=100.
      expect(failure.initialStateDescription, '(10, a)');
      expect(spendStep.description, 'spend(90)');

      final roundTripped = TemporalCounterexampleRecord.fromJsonString(
        res.counterexample!.toJsonString(),
      );
      final replayed = await replayCounterexample(gen, roundTripped);
      expect(replayed, isNotNull);
      expect(replayed!.propertyName, 'sumUnderHundred');
    });

    test(
      'fixpoint loop prunes steps made redundant after initialState shrinks',
      () async {
        final gen =
            TemporalGenerator.withInitialState<_FixpointPruneByInitVM, int>(
              name: 'fixpoint_init_prunes_step',
              initialState: Gen.integer(min: 10, max: 50),
              initialStateSize: 64,
              create: (threshold, _, _) => _FixpointPruneByInitVM(threshold),
              actions: [
                PbtAction<_FixpointPruneByInitVM>.sync(
                  'raiseLevel',
                  (vm) => vm.raiseLevel(),
                  guard: (vm) => vm.threshold >= 20,
                ),
                PbtAction<_FixpointPruneByInitVM>.sync(
                  'triggerFail',
                  (vm) => vm.triggerFail(),
                ),
              ],
              dispose: (vm) => vm.dispose(),
              initialPrefixes: const [
                [0, 1],
              ],
              defaultRuns: 10,
              defaultMaxSteps: 2,
            );

        final res = await runTemporalGenerator(gen, seed: 5);
        expect(res.passed, isFalse);
        final failure = res.failure!;
        expect(failure.initialStateDescription, '10');
        expect(failure.minimalSteps.map((s) => s.description).toList(), [
          'triggerFail',
        ]);
      },
    );

    test(
      'temporalPropertyTestWithInitialState, copyWith, and legacy guard work',
      () async {
        TemporalPropertyFailure? caught;
        try {
          await temporalPropertyTestWithInitialState<_InitZeroStepVM, int>(
            initialState: Gen.integer(min: 0, max: 500),
            create: (initial, _, _) => _InitZeroStepVM(initial),
            actions: [
              PbtAction<_InitZeroStepVM>.sync('noop', (vm) => vm.noop()),
            ],
            dispose: (vm) => vm.dispose(),
            runs: 40,
            maxSteps: 3,
            seed: 2026,
          );
        } on TemporalPropertyFailure catch (e) {
          caught = e;
        }
        expect(caught, isNotNull);
        expect(caught!.initialStateDescription, '50');
        expect(caught.minimalSteps, isEmpty);

        final base = TemporalGenerator.withInitialState<_InitZeroStepVM, int>(
          name: 'base',
          initialState: Gen.integer(min: 0, max: 10),
          create: (v, _, _) => _InitZeroStepVM(v),
          actions: [PbtAction<_InitZeroStepVM>.sync('noop', (vm) => vm.noop())],
        );
        expect(base.hasInitialState, isTrue);
        expect(base.copyWith(defaultRuns: 20).hasInitialState, isTrue);

        final plainGen = base.copyWith(create: (_, _) => _InitZeroStepVM(0));
        expect(plainGen.hasInitialState, isFalse);

        await expectLater(
          replayCounterexample(plainGen, caught.toCounterexampleRecord()),
          throwsStateError,
        );
      },
    );

    test(
      'replayCounterexample awaits completeAt microtask flush on '
      'RecordedCompletePendingStep before the next synchronous action',
      () async {
        final gen = TemporalGenerator<_CompleteAwaitVM>(
          name: 'CompleteAwaitVM',
          create: (_, fuzz) => _CompleteAwaitVM(fuzz),
          actions: [
            PbtAction<_CompleteAwaitVM>.sync(
              'start',
              (vm) => vm.startPending(),
              guard: (vm) => !vm.started,
            ),
            PbtAction<_CompleteAwaitVM>.sync(
              'verifySettled',
              (vm) => vm.verifySettled(),
              guard: (vm) => vm.started,
            ),
          ],
          dispose: (vm) => vm.dispose(),
        );

        final record = TemporalCounterexampleRecord(
          generatorName: 'CompleteAwaitVM',
          propertyName: 'settledBeforeNextAction',
          propertyKind: 'Invariant',
          monitorName: 'CompleteAwaitVM',
          drainBeforeCheck: false,
          reason: 'verify continuation runs after completeAt',
          seed: 1,
          createSeed: 1,
          runIndex: 0,
          originalStepCount: 3,
          formattedTrace: const [],
          steps: const [
            RecordedActionStep(
              actionIndex: 0,
              actionName: 'start',
              stepSeed: 1,
              description: 'start',
            ),
            RecordedCompletePendingStep(
              pendingIndex: 0,
              asError: false,
              description: 'complete(#0)',
            ),
            RecordedActionStep(
              actionIndex: 1,
              actionName: 'verifySettled',
              stepSeed: 2,
              description: 'verifySettled',
            ),
          ],
        );

        final violation = await replayCounterexample(gen, record);
        expect(violation, isNull);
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
      TemporalSpec.invariant(
        'belowThresholdWhenArmed',
        holds: (s) => !s.hasState || s.state! < 7,
      );

  void noop() {}

  void arm() => _armed = true;

  void deposit(int amount) {
    if (_armed) {
      recordTemporal((m) => m.onStateChange(amount));
    }
  }

  void dispose() => disposeTemporalMonitor();
}

final class _GuardDeadStepVM
    with TemporalHostMixin<int, void, void, void, void> {
  int level = 0;

  _GuardDeadStepVM() {
    initTemporalMonitor(initialState: 1);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant('noFail', holds: (s) => (s.state ?? 1) > 0);

  void setLevel(int v) {
    level = v;
    if (v == 0) {
      recordTemporal((m) => m.onStateChange(0));
    }
  }

  void trigger(int x) {
    if (level >= 5 && x >= 1) {
      recordTemporal((m) => m.onStateChange(0));
    }
  }

  void dispose() => disposeTemporalMonitor();
}

final class _CoupledVM with TemporalHostMixin<int, void, void, void, void> {
  int deposit = 0;

  _CoupledVM() {
    initTemporalMonitor(initialState: 1);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant('noFail', holds: (s) => (s.state ?? 1) > 0);

  void setDeposit(int d) => deposit = d;

  void withdraw(int w) {
    if (w >= 10 && w <= deposit) {
      recordTemporal((m) => m.onStateChange(0));
    }
  }

  void dispose() => disposeTemporalMonitor();
}

final class _DrainMaskVM with TemporalHostMixin<int, void, void, void, void> {
  final AsyncFuzzController fuzz;
  var _rounds = 0;

  _DrainMaskVM(this.fuzz) {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'neverNegative',
        holds: (s) => !s.hasState || s.state! >= 0,
      );

  Future<void> kick() async {
    _scheduleRespawn();
  }

  void _scheduleRespawn() {
    unawaited(
      fuzz
          .schedule<void>('step_$_rounds', () {
            if (_rounds == 0) {
              recordTemporal((m) => m.onStateChange(-1));
            }
            _rounds++;
            if (_rounds < 80) {
              _scheduleRespawn();
            }
          })
          .catchError((Object _) {}),
    );
  }

  void dispose() => disposeTemporalMonitor();
}

final class _DecorrelateVM with TemporalHostMixin<int, void, void, void, void> {
  final List<(int input, int ctxDraw)> pairs = [];

  _DecorrelateVM() {
    initTemporalMonitor(initialState: 0);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant('alwaysOk', holds: (_) => true);

  void recordPair(int input, int ctxDraw) => pairs.add((input, ctxDraw));

  void dispose() => disposeTemporalMonitor();
}

final class _InitZeroStepVM
    with TemporalHostMixin<int, void, void, void, void> {
  final int initial;

  _InitZeroStepVM(this.initial) {
    initTemporalMonitor(initialState: initial);
  }

  @override
  TemporalSpec<int, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'belowFiftyAtInit',
        holds: (s) => !s.hasState || s.state! < 50,
      );

  void noop() => recordTemporal((m) => m.onStateChange(initial));

  void dispose() => disposeTemporalMonitor();
}

final class _CoupledInitAndActionVM
    with TemporalHostMixin<int, void, String, void, void> {
  final int quota;
  final String tag;
  bool _armed = false;

  _CoupledInitAndActionVM({required this.quota, required this.tag}) {
    initTemporalMonitor(initialState: quota);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'sumUnderHundred',
        holds: (s) => !s.hasState || s.state! < 100,
      );

  void noop() {}

  void arm() => _armed = true;

  void spend(int amount) {
    if (_armed) {
      recordTemporal((m) => m.onStateChange(quota + amount));
    }
  }

  void dispose() => disposeTemporalMonitor();
}

final class _FixpointPruneByInitVM
    with TemporalHostMixin<int, void, String, void, void> {
  final int threshold;
  int level = 0;

  _FixpointPruneByInitVM(this.threshold) {
    initTemporalMonitor(initialState: level);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'noFail',
        holds: (s) => !s.hasState || s.state! >= 0,
      );

  void raiseLevel() {
    level++;
  }

  void triggerFail() {
    recordTemporal((m) => m.onStateChange(-1));
  }

  void dispose() => disposeTemporalMonitor();
}

final class _CompleteAwaitVM
    with TemporalHostMixin<bool, void, void, void, void> {
  final AsyncFuzzController fuzz;
  bool started = false;
  bool settled = false;

  _CompleteAwaitVM(this.fuzz) {
    initTemporalMonitor(initialState: true);
  }

  @override
  TemporalSpec<bool, void, void, void, void> get temporalSpec =>
      TemporalSpec.invariant(
        'settledBeforeNextAction',
        holds: (s) => !s.hasState || s.state!,
      );

  void startPending() {
    started = true;
    unawaited(
      fuzz.schedule<int>('op', () => 42).then((_) {
        settled = true;
      }),
    );
  }

  void verifySettled() {
    recordTemporal((m) => m.onStateChange(settled));
  }

  void dispose() => disposeTemporalMonitor();
}
