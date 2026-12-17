import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

enum _AuthKey { guest, onboarding, session }

enum _NetKey { online, offline }

final class _NoopMachine extends CommandStateMachine<int, int> {
  _NoopMachine(this.genId, {super.parentCancelToken})
    : super(initialState: genId);

  final int genId;
}

final class _SupSnapshot {
  const _SupSnapshot({
    required this.key,
    required this.prevGeneration,
    required this.generation,
    required this.hasActiveMachine,
    required this.staleLeaks,
    required this.disposed,
  });

  final _AuthKey key;
  final int prevGeneration;
  final int generation;
  final bool hasActiveMachine;
  final int staleLeaks;
  final bool disposed;
}

final class _SupervisorPbtHarness
    with TemporalHostMixin<_SupSnapshot, String, String, String, String> {
  _SupervisorPbtHarness() {
    plan = SupervisorPlan<_AuthKey>(
      initial: _AuthKey.guest,
      transitions: {
        _AuthKey.guest: {_AuthKey.onboarding},
        _AuthKey.onboarding: {_AuthKey.session, _AuthKey.guest},
        _AuthKey.session: {_AuthKey.guest},
      },
    );
    supervisor = StateMachineSupervisor<_AuthKey, int, int>(
      plan: plan,
      create: (key, token) {
        final machine = _NoopMachine(++nextMachineId, parentCancelToken: token);
        createdMachines.add(machine);
        return machine;
      },
    );
    _unlisten = supervisor.state.listen((_) => emissions++);
    initTemporalMonitor(initialState: _buildSnapshot(), hasInitialState: true);
  }

  late final SupervisorPlan<_AuthKey> plan;
  late final StateMachineSupervisor<_AuthKey, int, int> supervisor;
  late final void Function() _unlisten;

  final List<_NoopMachine> createdMachines = <_NoopMachine>[];
  int nextMachineId = 0;
  int emissions = 0;
  int prevGeneration = 0;
  int currentGeneration = 0;
  int staleLeaks = 0;
  bool disposed = false;

  @override
  TemporalSpec<_SupSnapshot, String, String, String, String> get temporalSpec =>
      TemporalSpec.all([
        TemporalSpec.invariant(
          'supervisor-key-in-plan-nodes',
          holds: (s) => !s.hasState || plan.nodes.contains(s.state!.key),
        ),
        TemporalSpec.invariant(
          'supervisor-generation-monotone',
          holds: (s) =>
              !s.hasState || s.state!.generation >= s.state!.prevGeneration,
        ),
        TemporalSpec.invariant(
          'supervisor-zero-stale-leaks',
          holds: (s) => !s.hasState || s.state!.staleLeaks == 0,
        ),
        TemporalSpec.invariant(
          'supervisor-single-active-when-initialized',
          holds: (s) =>
              !s.hasState ||
              s.state!.disposed ||
              s.state!.generation == 0 ||
              s.state!.hasActiveMachine,
        ),
      ]);

  _SupSnapshot _buildSnapshot() => _SupSnapshot(
    key: supervisor.currentKey,
    prevGeneration: prevGeneration,
    generation: currentGeneration,
    hasActiveMachine: supervisor.activeMachine != null,
    staleLeaks: staleLeaks,
    disposed: disposed,
  );

  Future<void> ensureInit() async {
    if (!supervisor.isInitialized && !supervisor.isDisposed) {
      await supervisor.init();
      prevGeneration = currentGeneration;
      currentGeneration = supervisor.generation;
    }
  }

  void recordStep(String label) {
    if (disposed) return;
    prevGeneration = currentGeneration;
    currentGeneration = supervisor.generation;
    recordTemporal((m) => m.onStateChange(_buildSnapshot(), label: label));
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    _unlisten();
    await supervisor.dispose();
    disposeTemporalMonitor();
  }
}

TemporalModel<(_AuthKey, _NetKey)> _buildSupervisorProductModel() {
  final authPlan = SupervisorPlan<_AuthKey>(
    initial: _AuthKey.guest,
    transitions: {
      _AuthKey.guest: {_AuthKey.onboarding},
      _AuthKey.onboarding: {_AuthKey.session, _AuthKey.guest},
      _AuthKey.session: {_AuthKey.guest},
    },
  );
  final netPlan = SupervisorPlan<_NetKey>(
    initial: _NetKey.online,
    transitions: {
      _NetKey.online: {_NetKey.offline},
      _NetKey.offline: {_NetKey.online},
    },
  );
  final product = authPlan.product(netPlan);

  return TemporalModel<(_AuthKey, _NetKey)>(
    name: 'SupervisorPlanProductBfsModel',
    initialStates: [product.initial],
    actions: [
      ModelAction.nondet<(_AuthKey, _NetKey), (_AuthKey, _NetKey)>(
        name: 'step',
        guard: (s) => product.targetsOf(s).isNotEmpty,
        choices: (s) => product.targetsOf(s),
        step: (_, target) => target,
      ),
    ],
    invariants: [
      TemporalProperty.always(
        'always-declared-product-node',
        prop((s) => product.nodes.contains(s), label: 'declared product node'),
      ),
      TemporalProperty.always(
        'non-terminal-progress',
        prop(
          (s) => product.targetsOf(s).isNotEmpty,
          label: 'product has legal outgoing step',
        ),
      ),
    ],
    transitions: [
      TemporalProperty.transition(
        'every-step-valid-product-edge',
        prop<ModelStepContext<(_AuthKey, _NetKey)>>(
          (ctx) => product.canTransition(ctx.prevState, ctx.state),
          label: 'valid product transition',
        ),
      ),
    ],
  );
}

TemporalGenerator<_SupervisorPbtHarness> _buildSupervisorGenerator() =>
    TemporalGenerator<_SupervisorPbtHarness>(
      name: 'StateMachineSupervisorPbt',
      create: (_, _) => _SupervisorPbtHarness(),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'legal_transition',
          weight: 3,
          guard: (h) =>
              !h.disposed &&
              h.plan.targetsOf(h.supervisor.currentKey).isNotEmpty,
          run: (h, ctx) async {
            await h.ensureInit();
            final choices = h.plan.targetsOf(h.supervisor.currentKey).toList();
            final target = choices[ctx.rng.nextInt(choices.length)];
            await h.supervisor.transitionTo(target);
            h.recordStep('legal_transition');
          },
        ),
        PbtAction.guided(
          name: 'illegal_transition_rejected',
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            for (final candidate in _AuthKey.values) {
              if (candidate != h.supervisor.currentKey &&
                  !h.plan.canTransition(h.supervisor.currentKey, candidate)) {
                final ok = await h.supervisor.tryTransitionTo(candidate);
                expect(ok, isFalse);
                break;
              }
            }
            h.recordStep('illegal_transition_rejected');
          },
        ),
        PbtAction.guided(
          name: 'reboot_active_machine',
          weight: 2,
          guard: (h) => !h.disposed,
          run: (h, _) async {
            await h.ensureInit();
            final beforeGen = h.supervisor.generation;
            await h.supervisor.reboot();
            expect(h.supervisor.generation, greaterThan(beforeGen));
            h.recordStep('reboot_active_machine');
          },
        ),
        PbtAction.guided(
          name: 'verify_disposed_children_isolated',
          guard: (h) => !h.disposed && h.createdMachines.length > 1,
          run: (h, _) async {
            await h.ensureInit();
            final staleCount = h.createdMachines
                .where((m) => !identical(m, h.supervisor.activeMachine))
                .where((m) => !m.isDisposed)
                .length;
            h.staleLeaks += staleCount;
            h.recordStep('verify_disposed_children_isolated');
          },
        ),
      ],
    );

void main() {
  group('V-T-SM-SUP-005 SupervisorPlan BFS ModelChecker & Supervisor PBT', () {
    test('ModelChecker verifies SupervisorPlan.product reachability and '
        'invariants', () {
      final result = const ModelChecker().verify(
        _buildSupervisorProductModel(),
      );
      expect(result.passed, isTrue, reason: result.formatReport());
      expect(result.statesExplored, 6);
    });

    test(
      'TemporalGenerator verifies StateMachineSupervisor lifecycle invariants',
      () async {
        final result = await runTemporalGenerator(
          _buildSupervisorGenerator(),
          runs: 60,
          maxSteps: 16,
          seed: 20261215,
          throwOnFailure: true,
        );
        expect(result.passed, isTrue, reason: '${result.failure}');
        final report = result.report!;
        expect(report.vacuousProperties, isEmpty);
        for (final entry in report.actionStats.entries) {
          expect(entry.value.executed, greaterThan(0), reason: entry.key);
        }
      },
    );
  });
}
