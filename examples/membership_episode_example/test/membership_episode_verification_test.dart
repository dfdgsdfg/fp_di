import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:membership_episode_example/membership_episode_composed_model.dart';
import 'package:membership_episode_example/membership_episode_generator.dart';
import 'package:membership_episode_example/membership_episode_vm.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

List<PbtAction<MembershipEpisodeVM>> _buildPbtActions() => [
  PbtAction<MembershipEpisodeVM>(
    name: 'init',
    weight: 3,
    guard: (vm) => !vm.isDisposed && !vm.state.isInitialized,
    run: (vm, rng, _) {
      unawaited(
        vm.init(
          canAccess: rng.nextBool(),
          isPreview: rng.nextBool(),
          hasScript: rng.nextBool(),
        ),
      );
    },
  ),
  PbtAction<MembershipEpisodeVM>(
    name: 'retarget(in-place hop)',
    weight: 2,
    guard: (vm) => !vm.isDisposed,
    run: (vm, rng, _) {
      final nextId = vm.state.contentId == 1 ? 2 : 1;
      unawaited(
        vm.retarget(
          nextId,
          canAccess: rng.nextBool(),
          isPreview: rng.nextBool(),
          hasScript: rng.nextBool(),
        ),
      );
    },
  ),
  PbtAction<MembershipEpisodeVM>(
    name: 'purchase',
    weight: 3,
    guard: (vm) =>
        !vm.isDisposed &&
        !vm.isBusy &&
        vm.state.isInitialized &&
        !vm.state.canAccess,
    run: (vm, _, _) {
      unawaited(vm.purchase());
    },
  ),
  PbtAction<MembershipEpisodeVM>(
    name: 'toggleScriptSheet',
    weight: 2,
    guard: (vm) => !vm.isDisposed && vm.state.hasScript,
    run: (vm, _, _) => vm.toggleScriptSheet(),
  ),
  PbtAction<MembershipEpisodeVM>(
    name: 'ext:MediaActivated',
    weight: 2,
    guard: (vm) => !vm.isDisposed,
    run: (vm, rng, _) {
      final id = rng.nextBool() ? vm.state.contentId : 999;
      vm.onExternalEvent(MediaActivatedExtEvent(id));
    },
  ),
  PbtAction<MembershipEpisodeVM>(
    name: 'ext:MediaDeactivated',
    weight: 2,
    guard: (vm) => !vm.isDisposed,
    run: (vm, _, _) => vm.onExternalEvent(const MediaDeactivatedExtEvent()),
  ),
  PbtAction<MembershipEpisodeVM>(
    name: 'ext:AuthRequired',
    weight: 1,
    guard: (vm) => !vm.isDisposed,
    run: (vm, _, _) => vm.onExternalEvent(const AuthRequiredExtEvent()),
  ),
];

// ---------------------------------------------------------------------------
// Spec-to-model bridge pilot (V-T-VR-BR-005): abstract episode model refined
// by MembershipEpisodeVM.
// ---------------------------------------------------------------------------

final class EpisodeAbstract {
  final bool initialized;
  final bool busy;
  final bool canAccess;
  final bool hasScript;
  final bool scriptOpen;
  final bool readyPlayer;

  const EpisodeAbstract({
    this.initialized = false,
    this.busy = false,
    this.canAccess = false,
    this.hasScript = false,
    this.scriptOpen = false,
    this.readyPlayer = false,
  });

  factory EpisodeAbstract.of(MembershipEpisodeVM vm) => EpisodeAbstract(
    initialized: vm.state.isInitialized,
    busy: vm.isBusy,
    canAccess: vm.state.canAccess,
    hasScript: vm.state.hasScript,
    scriptOpen: vm.state.isScriptSheetOpen,
    readyPlayer: vm.state.isReadyPlayer,
  );

  EpisodeAbstract copyWith({
    bool? initialized,
    bool? busy,
    bool? canAccess,
    bool? hasScript,
    bool? scriptOpen,
    bool? readyPlayer,
  }) => EpisodeAbstract(
    initialized: initialized ?? this.initialized,
    busy: busy ?? this.busy,
    canAccess: canAccess ?? this.canAccess,
    hasScript: hasScript ?? this.hasScript,
    scriptOpen: scriptOpen ?? this.scriptOpen,
    readyPlayer: readyPlayer ?? this.readyPlayer,
  );

  @override
  bool operator ==(Object other) =>
      other is EpisodeAbstract &&
      other.initialized == initialized &&
      other.busy == busy &&
      other.canAccess == canAccess &&
      other.hasScript == hasScript &&
      other.scriptOpen == scriptOpen &&
      other.readyPlayer == readyPlayer;

  @override
  int get hashCode => Object.hash(
    initialized,
    busy,
    canAccess,
    hasScript,
    scriptOpen,
    readyPlayer,
  );

  @override
  String toString() =>
      'EpisodeAbstract(init=$initialized, busy=$busy, access=$canAccess, '
      'script=$hasScript, sheet=$scriptOpen, ready=$readyPlayer)';
}

TemporalModel<EpisodeAbstract> _episodeAbstractModel({
  bool bugReadyOnLoad = false,
}) => TemporalModel<EpisodeAbstract>(
  name: 'EpisodeAbstract',
  initialStates: const [EpisodeAbstract()],
  actions: [
    ModelAction<EpisodeAbstract>.deterministic(
      name: 'init',
      guard: (s) => !s.initialized && !s.busy,
      step: (s) => s.copyWith(busy: true),
    ),
    ModelAction<EpisodeAbstract>(
      name: 'complete',
      guard: (s) => s.busy,
      step: (s) => s.initialized
          ? [s.copyWith(busy: false, canAccess: true)]
          : [
              for (final access in const [false, true])
                for (final script in const [false, true])
                  EpisodeAbstract(
                    initialized: true,
                    canAccess: access,
                    hasScript: script,
                    readyPlayer: bugReadyOnLoad,
                  ),
            ],
    ),
    ModelAction<EpisodeAbstract>.deterministic(
      name: 'fail',
      guard: (s) => s.busy,
      step: (s) => s.copyWith(busy: false),
    ),
    ModelAction<EpisodeAbstract>.deterministic(
      name: 'purchase',
      guard: (s) => s.initialized && !s.busy && !s.canAccess,
      step: (s) => s.copyWith(busy: true),
    ),
    ModelAction<EpisodeAbstract>.deterministic(
      name: 'toggleScriptSheet',
      guard: (s) => s.hasScript,
      step: (s) => s.copyWith(scriptOpen: !s.scriptOpen),
    ),
    ModelAction<EpisodeAbstract>.deterministic(
      name: 'ext:MediaActivated',
      step: (s) => s.copyWith(readyPlayer: true),
    ),
    ModelAction<EpisodeAbstract>.deterministic(
      name: 'ext:MediaDeactivated',
      step: (s) => s.copyWith(readyPlayer: false),
    ),
  ],
  fairness: [FairnessConstraint.weakFair('complete')],
);

EpisodeState _toEpisodeState(EpisodeAbstract a) => EpisodeState(
  contentId: 1,
  canAccess: a.canAccess,
  isInitialized: a.initialized,
  isReadyPlayer: a.readyPlayer,
  isSavedReadingLoaded: a.initialized,
  hasScript: a.hasScript,
  isScriptSheetOpen: a.scriptOpen,
);

TemporalSnapshot<
  EpisodeState,
  EpisodeNotification,
  EpisodeEvent,
  MediaExtEvent,
  MediaExtNotification
>
_projectEpisode(
  EpisodeAbstract a, {
  EpisodeAbstract? prevState,
  String? actionName,
}) => TemporalSnapshot(
  stepIndex: 0,
  kind: prevState == null
      ? TemporalStepKind.create
      : TemporalStepKind.stateChange,
  prevState: prevState == null ? null : _toEpisodeState(prevState),
  state: _toEpisodeState(a),
  hasState: true,
  status: a.busy
      ? TemporalTransitionStatus.busy
      : TemporalTransitionStatus.idle,
  externalEvent: switch (actionName) {
    'ext:MediaActivated' => const MediaActivatedExtEvent(1),
    'ext:MediaDeactivated' => const MediaDeactivatedExtEvent(),
    _ => null,
  },
  externalNotification:
      actionName == 'complete' &&
          prevState != null &&
          !prevState.initialized &&
          a.canAccess
      ? const PlayMediaExtNotif(1, MediaAccessPolicy.authenticated)
      : null,
);

TemporalRefinement<MembershipEpisodeVM, EpisodeAbstract> _episodeRefinement({
  bool bugMissingTryFinallyOnPurchase = false,
}) => TemporalRefinement<MembershipEpisodeVM, EpisodeAbstract>(
  model: _episodeAbstractModel(),
  create: (_, fuzz) => MembershipEpisodeVM(
    initialContentId: 1,
    fuzz: fuzz,
    bugMissingTryFinallyOnPurchase: bugMissingTryFinallyOnPurchase,
  ),
  abstractOf: EpisodeAbstract.of,
  actions: {
    'init': PbtAction<MembershipEpisodeVM>(
      name: 'init',
      guard: (vm) => !vm.state.isInitialized && !vm.isBusy,
      run: (vm, rng, _) {
        unawaited(
          vm.init(
            canAccess: rng.nextBool(),
            isPreview: rng.nextBool(),
            hasScript: rng.nextBool(),
          ),
        );
      },
    ),
    'complete': PbtAction<MembershipEpisodeVM>(
      name: 'complete',
      guard: (vm) => vm.isBusy,
      run: (_, _, fuzz) async {
        await fuzz.completeAt(0);
      },
    ),
    'fail': PbtAction<MembershipEpisodeVM>(
      name: 'fail',
      guard: (vm) => vm.isBusy,
      run: (_, _, fuzz) async {
        await fuzz.completeAt(0, asError: true);
      },
    ),
    'purchase': PbtAction<MembershipEpisodeVM>(
      name: 'purchase',
      weight: 2,
      guard: (vm) =>
          vm.state.isInitialized && !vm.isBusy && !vm.state.canAccess,
      run: (vm, _, _) {
        unawaited(vm.purchase());
      },
    ),
    'toggleScriptSheet': PbtAction<MembershipEpisodeVM>.sync(
      'toggleScriptSheet',
      (vm) => vm.toggleScriptSheet(),
      guard: (vm) => vm.state.hasScript,
    ),
    'ext:MediaActivated': PbtAction<MembershipEpisodeVM>.sync(
      'ext:MediaActivated',
      (vm) => vm.onExternalEvent(MediaActivatedExtEvent(vm.state.contentId)),
    ),
    'ext:MediaDeactivated': PbtAction<MembershipEpisodeVM>.sync(
      'ext:MediaDeactivated',
      (vm) => vm.onExternalEvent(const MediaDeactivatedExtEvent()),
    ),
  },
  dispose: (vm) => vm.dispose(),
);

void main() {
  group('1. Runtime assert monitor (zero-cost in release)', () {
    test(
      'catches PlayMediaExtNotif emitted for inaccessible content',
      () async {
        final fuzz = AsyncFuzzController();
        final violations = await TemporalTestZone.capture(() async {
          final vm = MembershipEpisodeVM(
            initialContentId: 1,
            fuzz: fuzz,
            bugPlayWithoutAccess: true,
          );
          unawaited(
            vm.init(canAccess: false, isPreview: false, hasScript: false),
          );
          await fuzz.drainAll();
          vm.dispose();
        });

        expect(violations, isNotEmpty);
        expect(violations.first.propertyName, 'playRequiresAccessAndPlayable');
      },
    );
  });

  group('2. Stateful PBT + Async Fuzzing + DDMin Shrinking', () {
    test(
      'fixed MembershipEpisodeVM passes 150 randomized runs with vacuity check',
      () async {
        final report = await temporalPropertyTest<MembershipEpisodeVM>(
          runs: 150,
          maxSteps: 20,
          seed: 20261129,
          create: (_, fuzz) =>
              MembershipEpisodeVM(initialContentId: 1, fuzz: fuzz),
          actions: _buildPbtActions(),
          dispose: (vm) => vm.dispose(),
          interleaving: AsyncInterleavingMode.mixed,
          requireTriggered: [
            'busyResolves',
            'playRequiresAccessAndPlayable',
            'playMatchesCurrentEpisode',
            'readyPlayerRequiresActivation',
          ],
        );

        expect(report.runsCompleted, 150);
        expect(report.coverage['busyResolves']!.resolutions, greaterThan(0));
      },
    );

    test(
      'negative control: catches & shrinks missing try/finally busy-stuck purchase bug',
      () async {
        TemporalPropertyFailure? caught;
        try {
          await temporalPropertyTest<MembershipEpisodeVM>(
            runs: 100,
            maxSteps: 20,
            seed: 42,
            create: (_, fuzz) => MembershipEpisodeVM(
              initialContentId: 1,
              fuzz: fuzz,
              bugMissingTryFinallyOnPurchase: true,
            ),
            actions: _buildPbtActions(),
            dispose: (vm) => vm.dispose(),
            interleaving: AsyncInterleavingMode.mixed,
            asyncErrorProbability: 0.4,
            shrink: true,
          );
        } on TemporalPropertyFailure catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(caught!.violation.propertyName, 'busyResolves');
        // Should shrink to a tiny trace (init -> complete -> purchase -> err)
        expect(caught.minimalSteps.length, lessThanOrEqualTo(5));
      },
    );

    test(
      'negative control: catches & shrinks stale Play across in-place hop',
      () async {
        TemporalPropertyFailure? caught;
        try {
          await temporalPropertyTest<MembershipEpisodeVM>(
            runs: 100,
            maxSteps: 20,
            seed: 77,
            create: (_, fuzz) => MembershipEpisodeVM(
              initialContentId: 1,
              fuzz: fuzz,
              bugSkipGenerationGuardOnHop: true,
            ),
            actions: _buildPbtActions(),
            dispose: (vm) => vm.dispose(),
            interleaving: AsyncInterleavingMode.concurrent,
            shrink: true,
          );
        } on TemporalPropertyFailure catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(
          caught!.violation.propertyName,
          anyOf('playMatchesCurrentEpisode', 'playRequiresAccessAndPlayable'),
        );
        expect(caught.minimalSteps.length, lessThanOrEqualTo(4));
      },
    );
  });

  group(
    '3. Compositional Model Checking (Widget x DartAsync x Mediation x VM)',
    () {
      test(
        'fixed composed system passes exhaustive BFS + Tarjan SCC liveness',
        () {
          final system = buildComposedMembershipEpisodeSystem();
          final result = const ModelChecker(maxStates: 20000).verify(system);

          expect(result.passed, isTrue, reason: result.formatReport());
          expect(result.truncated, isFalse);
          expect(result.statesExplored, greaterThan(10));
        },
      );

      test('negative control: missing generation guard fails '
          'noStalePlayAcrossHopOrDispose', () {
        final system = buildComposedMembershipEpisodeSystem(
          bugSkipGenerationGuard: true,
        );
        final result = const ModelChecker(maxStates: 20000).verify(system);

        expect(result.passed, isFalse);
        expect(
          result.violatedProperty,
          anyOf('noStalePlayAcrossHopOrDispose', 'widget.noUpdateAfterDispose'),
        );
        expect(result.counterexample, isNotEmpty);
      });

      test('negative control: missing try/finally fails '
          'busyEventuallyResolvesOrDisposes liveness', () {
        final system = buildComposedMembershipEpisodeSystem(
          bugStuckBusyOnError: true,
        );
        final result = const ModelChecker(maxStates: 20000).verify(system);

        expect(result.passed, isFalse);
        expect(result.violatedProperty, 'busyEventuallyResolvesOrDisposes');
        expect(result.lassoLoopStartIndex, isNotNull);
      });
    },
  );

  group(
    '4. Ephyra-style paired TemporalGenerator hill-climbing & pure-Dart CLI',
    () {
      test('shallow vs. guided generator diff shows vacuity resolution and '
          'corpus replay', () async {
        final shallow = buildShallowEpisodeGenerator();
        final guided = buildGuidedEpisodeGenerator();

        final shallowRes = await runTemporalGenerator(shallow, seed: 2026);
        expect(shallowRes.passed, isTrue);
        // Shallow generator starves purchase and misses MediaActivated ID.
        expect(shallowRes.report!.actionStats['purchase']!.executed, 0);
        expect(
          shallowRes.report!.vacuousProperties,
          contains('readyPlayerRequiresActivation'),
        );

        final guidedRes = await runTemporalGenerator(guided, seed: 2026);
        expect(guidedRes.passed, isTrue);
        expect(
          guidedRes.report!.actionStats['purchase']!.executed,
          greaterThan(0),
        );
        expect(
          guidedRes.report!.vacuousProperties,
          isNot(contains('readyPlayerRequiresActivation')),
        );

        final diff = TemporalPbtDiff.compare(
          shallowRes.toJson(),
          guidedRes.toJson(),
        );
        expect(diff.improved, isTrue);
        expect(
          diff.resolvedVacuousProperties,
          contains('readyPlayerRequiresActivation'),
        );
        expect(diff.newClassifications, contains('purchase_attempted'));

        // Guided generator catches buggy purchase and builds replayable JSON.
        final buggyGuided = buildGuidedEpisodeGenerator(
          bugMissingTryFinallyOnPurchase: true,
        );
        final failRes = await runTemporalGenerator(buggyGuided, seed: 42);
        expect(failRes.passed, isFalse);
        expect(failRes.counterexample, isNotNull);

        final reloaded = TemporalCounterexampleRecord.fromJsonString(
          failRes.counterexample!.toJsonString(),
        );
        final repro = await replayCounterexample(buggyGuided, reloaded);
        expect(repro, isNotNull);
        expect(repro!.propertyName, 'busyResolves');
      });

      test('temporal_hunt.dart CLI collects Dart VM line coverage and computes '
          'hill-climbing diff', () async {
        final root = _findWorkspaceRoot();
        final tempDir = await Directory.systemTemp.createTemp('temporal_hunt_');
        try {
          final shallowOut = '${tempDir.path}/shallow.json';
          final guidedOut = '${tempDir.path}/guided.json';

          final r1 = await Process.run(Platform.resolvedExecutable, [
            'run',
            'agents/scripts/temporal_hunt.dart',
            'run',
            '--target',
            'examples/membership_episode_example/bin/hunt_episode.dart',
            '--scope',
            'membership_episode_vm.dart',
            '--coverage',
            '--out',
            shallowOut,
            '--json',
            '--',
            '--profile',
            'shallow',
            '--seed',
            '42',
            '--runs',
            '20',
          ], workingDirectory: root.path);
          expect(r1.exitCode, 0, reason: 'shallow hunt failed:\n${r1.stderr}');
          final shallowJson =
              (jsonDecode(await File(shallowOut).readAsString())
                      as Map<String, dynamic>)
                  .cast<String, Object?>();
          final shallowCov =
              (shallowJson['codeCoverage'] as Map<String, dynamic>);
          expect(shallowCov['totalExecutableLines'] as int, greaterThan(50));
          expect(
            (shallowCov['uncoveredHotspots'] as List<dynamic>),
            isNotEmpty,
          );

          final r2 = await Process.run(Platform.resolvedExecutable, [
            'run',
            'agents/scripts/temporal_hunt.dart',
            'run',
            '--target',
            'examples/membership_episode_example/bin/hunt_episode.dart',
            '--scope',
            'membership_episode_vm.dart',
            '--coverage',
            '--out',
            guidedOut,
            '--json',
            '--',
            '--profile',
            'guided',
            '--seed',
            '42',
            '--runs',
            '40',
          ], workingDirectory: root.path);
          expect(r2.exitCode, 0, reason: 'guided hunt failed:\n${r2.stderr}');

          final rDiff = await Process.run(Platform.resolvedExecutable, [
            'run',
            'agents/scripts/temporal_hunt.dart',
            'diff',
            shallowOut,
            guidedOut,
            '--json',
          ], workingDirectory: root.path);
          expect(rDiff.exitCode, 0, reason: 'diff failed:\n${rDiff.stderr}');
          final diffJson =
              jsonDecode(rDiff.stdout as String) as Map<String, dynamic>;
          expect(diffJson['improved'], isTrue);
          expect(diffJson['lineHitRateDelta'] as num, greaterThan(0));
          expect(
            diffJson['resolvedVacuousProperties'] as List<dynamic>,
            contains('readyPlayerRequiresActivation'),
          );
        } finally {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        }
      });
    },
  );

  group('5. Spec-to-model bridge pilot (TemporalRefinement)', () {
    test('membershipEpisodeSpec lifts onto the abstract model, including the '
        'past-time readyPlayerRequiresActivation invariant', () {
      final lifted = _episodeAbstractModel().withSpec(
        membershipEpisodeSpec,
        project: _projectEpisode,
      );
      expect(
        lifted.pathInvariants.map((p) => p.name),
        contains('readyPlayerRequiresActivation'),
      );
      final result = const ModelChecker().verify(lifted);
      expect(result.passed, isTrue, reason: result.formatReport());
      expect(result.truncated, isFalse);

      final buggy = const ModelChecker().verify(
        _episodeAbstractModel(
          bugReadyOnLoad: true,
        ).withSpec(membershipEpisodeSpec, project: _projectEpisode),
      );
      expect(buggy.passed, isFalse);
      expect(buggy.violatedProperty, 'readyPlayerRequiresActivation');
      expect(buggy.counterexample.map((s) => s.actionName), [
        null,
        'init',
        'complete',
      ]);
    });

    test('MembershipEpisodeVM refines the abstract model; the missing '
        'try/finally bug is a shrunk refinement mismatch', () async {
      final ok = await runRefinementCheck(
        _episodeRefinement(),
        runs: 40,
        maxSteps: 12,
        seed: 2026,
        checkGuards: true,
      );
      expect(ok.passed, isTrue, reason: ok.formatReport());

      final bad = await runRefinementCheck(
        _episodeRefinement(bugMissingTryFinallyOnPurchase: true),
        runs: 80,
        maxSteps: 12,
        seed: 2026,
      );
      expect(bad.passed, isFalse);
      final f = bad.failure!;
      expect(f.kind, RefinementFailureKind.illegalTransition);
      expect(f.actionName, 'fail');
      expect(f.prevState!.busy, isTrue);
      expect(f.actualNextState.busy, isTrue);
      expect(f.allowedNextStates.single.busy, isFalse);
      expect(f.minimalActionNames, ['init', 'complete', 'purchase', 'fail']);
    });

    test('model-guided generator with BFS prefixes finds the busy-stuck '
        'purchase bug', () async {
      bool purchasable(EpisodeAbstract s) =>
          s.initialized && !s.busy && !s.canAccess;

      final fixed = _episodeRefinement().toGenerator(
        name: 'episode-bridge',
        useBfsPrefixes: true,
        prefixTarget: purchasable,
        defaultRuns: 40,
        defaultMaxSteps: 10,
        requireTriggered: const ['busyResolves'],
      );
      expect(fixed.initialPrefixes, isNotEmpty);
      for (final prefix in fixed.initialPrefixes) {
        expect([for (final i in prefix) fixed.actions[i].name].take(2), [
          'init',
          'complete',
        ]);
      }
      final fixedRes = await runTemporalGenerator(fixed, seed: 42);
      expect(fixedRes.passed, isTrue, reason: fixedRes.toJsonString());
      expect(
        fixedRes.report!.actionStats['purchase']!.executed,
        greaterThan(0),
      );

      final buggy = _episodeRefinement(bugMissingTryFinallyOnPurchase: true)
          .toGenerator(
            useBfsPrefixes: true,
            prefixTarget: purchasable,
            defaultRuns: 60,
            defaultMaxSteps: 10,
            asyncErrorProbability: 0.5,
          );
      final buggyRes = await runTemporalGenerator(buggy, seed: 42);
      expect(buggyRes.passed, isFalse);
      expect(buggyRes.failure!.violation.propertyName, 'busyResolves');
      expect(buggyRes.failure!.minimalSteps.length, lessThanOrEqualTo(5));
    });
  });
}

Directory _findWorkspaceRoot() {
  var dir = Directory.current;
  while (true) {
    if (Directory('${dir.path}/agents').existsSync() &&
        Directory('${dir.path}/specs').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('Could not locate workspace root');
    }
    dir = parent;
  }
}
