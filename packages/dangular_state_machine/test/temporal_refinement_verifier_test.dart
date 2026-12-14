import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/verification.dart';
import 'package:test/test.dart';

enum _Phase { idle, loading, ready, failed }

final class _FetchVm extends CommandStateMachine<_Phase, String>
    implements
        StateMachineTemporalSpecifiable<
          _Phase,
          dynamic,
          String,
          dynamic,
          dynamic
        > {
  _FetchVm(
    this.fuzz, {
    required this.specFactory,
    this.buggyExtraIncrement = false,
    this.divergeOnLoad = false,
  }) : super(initialState: _Phase.idle) {
    on(_LoadCmd(fuzz));
  }

  final AsyncFuzzController fuzz;
  final TemporalSpec<_Phase, dynamic, String, dynamic, dynamic> Function()
  specFactory;
  final bool buggyExtraIncrement;
  final bool divergeOnLoad;
  int loadCount = 0;

  @override
  TemporalSpec<_Phase, dynamic, String, dynamic, dynamic>? get temporalSpec =>
      specFactory();
}

final class _LoadCmd extends Command<_Phase, String> {
  _LoadCmd(this.fuzz);

  final AsyncFuzzController fuzz;

  @override
  Type get eventType => String;

  @override
  EventPolicy get policy => const EventPolicy.droppable();

  @override
  Future<void> execute(CommandContext<_Phase, String> context) async {
    final vm = context.capability<_FetchVm>()!;
    if (vm.divergeOnLoad) {
      context.emit(_Phase.ready);
      return;
    }
    vm.notifyMachineTransition('busy');
    context.emit(_Phase.loading);
    try {
      await fuzz.schedule<void>(
        'load',
        () {},
        onError: () => StateError('net'),
      );
      if (context.cancelToken.isCancelled) return;
      vm.loadCount++;
      if (vm.buggyExtraIncrement) {
        context.emit(_Phase.failed);
        return;
      }
      context.emit(_Phase.ready);
      vm.notifyMachineTransition('idle');
    } catch (_) {
      if (context.cancelToken.isCancelled) return;
      context.emit(_Phase.failed);
      vm.notifyMachineTransition('failure');
    }
  }
}

final class _TestableFetchVm extends _FetchVm {
  _TestableFetchVm(
    super.fuzz, {
    required super.specFactory,
    super.buggyExtraIncrement,
    super.divergeOnLoad,
  }) {
    registerCapability<_FetchVm>(this);
  }
}

TemporalModel<_Phase> _abstractFetchModel() => TemporalModel<_Phase>(
  name: 'FetchModel',
  initialStates: const [_Phase.idle],
  actions: [
    ModelAction.deterministic(
      name: 'startLoad',
      guard: (s) => s == _Phase.idle || s == _Phase.ready || s == _Phase.failed,
      step: (_) => _Phase.loading,
    ),
    ModelAction(
      name: 'completeLoad',
      guard: (s) => s == _Phase.loading,
      step: (_) => const [_Phase.ready, _Phase.failed],
    ),
  ],
  fairness: [FairnessConstraint.weakFair('completeLoad')],
);

TemporalSnapshot<_Phase, dynamic, String, dynamic, dynamic> _projectPhase(
  _Phase state, {
  _Phase? prevState,
  String? actionName,
}) => TemporalSnapshot<_Phase, dynamic, String, dynamic, dynamic>(
  stepIndex: actionName == null ? 0 : 1,
  kind: actionName == null
      ? TemporalStepKind.create
      : TemporalStepKind.stateChange,
  label: actionName,
  prevState: prevState,
  state: state,
  hasState: true,
  status: switch (state) {
    _Phase.idle => TemporalTransitionStatus.init,
    _Phase.loading => TemporalTransitionStatus.busy,
    _Phase.ready => TemporalTransitionStatus.idle,
    _Phase.failed => TemporalTransitionStatus.failure,
  },
);

TemporalModelBinding<
  _TestableFetchVm,
  _Phase,
  dynamic,
  String,
  dynamic,
  dynamic,
  _Phase
>
_binding() => TemporalModelBinding.fromProbes(
  model: _abstractFetchModel(),
  abstractOf: (vm) => vm.state.value,
  project: _projectPhase,
  eventProbes: [
    EventProbe.finite(
      name: 'startLoad',
      values: const ['load'],
      guard: (vm) => vm.state.value != _Phase.loading,
    ),
  ],
  extraActions: {
    'completeLoad': PbtAction<_TestableFetchVm>(
      name: 'completeLoad',
      guard: (vm) => vm.fuzz.hasPending,
      run: (_, rng, fuzz) => fuzz.completeRandom(rng),
    ),
  },
);

void main() {
  test(
    'V-T-SM-TMP-004: Track B checkModel and checkRefinement pass on conforming '
    'async ViewModel',
    () async {
      final verifier = StateMachineVerifier.withModel(
        create: (_, fuzz) => _TestableFetchVm(
          fuzz,
          specFactory: () => TemporalSpec.all([
            TemporalSpec.invariant(
              'loading-is-busy',
              when: (s) => s.state == _Phase.loading,
              holds: (s) => s.status == TemporalTransitionStatus.busy,
            ),
            TemporalSpec.leadsTo(
              'loading-settles',
              trigger: (s) => s.state == _Phase.loading,
              target: (s) =>
                  s.state == _Phase.ready || s.state == _Phase.failed,
              allowDispose: true,
            ),
          ]),
        ),
        binding: _binding(),
        pbtConfig: const StateMachinePbtConfig(runs: 25, maxSteps: 12, seed: 7),
      );

      final modelResult = verifier.checkModel();
      expect(modelResult.passed, isTrue, reason: modelResult.formatReport());

      final refinementResult = await verifier.checkRefinement();
      expect(
        refinementResult.passed,
        isTrue,
        reason: refinementResult.formatReport(),
      );
    },
  );

  test('V-T-SM-TMP-004: failing lifted spec replays counterexample into '
      'confirmed and diverged outcomes', () async {
    TemporalSpec<_Phase, dynamic, String, dynamic, dynamic>
    forbidFailedSpec() =>
        TemporalSpec.never('never-failed', (s) => s.state == _Phase.failed);

    // Defective concrete VM reaches _Phase.failed -> ReplayOutcome.confirmed.
    final failingVerifier = StateMachineVerifier.withModel(
      create: (_, fuzz) => _TestableFetchVm(
        fuzz,
        specFactory: forbidFailedSpec,
        buggyExtraIncrement: true,
      ),
      binding: _binding(),
    );
    final modelResult = failingVerifier.checkModel();
    expect(modelResult.passed, isFalse);
    expect(modelResult.violatedProperty, 'never-failed');

    final confirmedReplay = await failingVerifier.replayCounterexample(
      modelResult,
    );
    expect(confirmedReplay.isConfirmed, isTrue);
    expect(confirmedReplay.violation?.propertyName, 'never-failed');

    // Concrete VM diverges from abstract model -> ReplayOutcome.diverged.
    final divergedVerifier = StateMachineVerifier.withModel(
      create: (_, fuzz) => _TestableFetchVm(
        fuzz,
        specFactory: forbidFailedSpec,
        divergeOnLoad: true,
      ),
      binding: _binding(),
    );
    final divergedReplay = await divergedVerifier.replayCounterexample(
      modelResult,
    );
    expect(divergedReplay.isDiverged, isTrue);
  });

  test(
    'V-T-SM-TMP-004: checkRefinement detects illegal transitions and shrinks '
    'via DDMin',
    () async {
      final verifier = StateMachineVerifier.withModel(
        create: (_, fuzz) => _TestableFetchVm(
          fuzz,
          specFactory: () => const TemporalSpec.empty(),
          divergeOnLoad: true,
        ),
        binding: _binding(),
        pbtConfig: const StateMachinePbtConfig(
          runs: 20,
          maxSteps: 10,
          seed: 11,
        ),
      );
      final result = await verifier.checkRefinement();
      expect(result.passed, isFalse);
      expect(result.failure?.kind, RefinementFailureKind.illegalTransition);
      expect(result.failure?.minimalActionNames, ['startLoad']);
    },
  );
}
