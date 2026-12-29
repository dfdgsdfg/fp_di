import 'dart:async';
import 'dart:math';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart'
    show StateMachineTemporalObserver, StateMachineTemporalSpecs;
import 'package:dangular_state_machine/verification.dart'
    show FuzzPbtActions, StateMachinePbtActions, SupervisorPbtActions;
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

    test('TemporalGenerator verifies fromSignal batch coalesce/resync, failed '
        'create/onInit rollback, reboot recovery, and wrapped CompletableEvent '
        'settlement', () async {
      final result = await runTemporalGenerator(
        _buildSupervisorEdgeGenerator(),
        runs: 50,
        maxSteps: 16,
        seed: 20261228,
        throwOnFailure: true,
        shrink: true,
      );
      expect(result.passed, isTrue, reason: '${result.failure}');
      final report = result.report!;
      expect(report.vacuousProperties, isEmpty);
      for (final entry in report.actionStats.entries) {
        expect(entry.value.executed, greaterThan(0), reason: entry.key);
      }
    });

    test('SupervisorAsyncFromSignalPbt checks async init races, failed-init '
        'silence, convergence after recovery, and parent cancel', () async {
      final result = await runTemporalGenerator(
        _buildSupervisorAsyncFromSignalGenerator(),
        runs: 50,
        maxSteps: 16,
        seed: 20261229,
        throwOnFailure: true,
        shrink: true,
      );
      expect(result.passed, isTrue, reason: '${result.failure}');
      final report = result.report!;
      expect(report.vacuousProperties, isEmpty);
      for (final entry in report.actionStats.entries) {
        expect(entry.value.executed, greaterThan(0), reason: entry.key);
      }
    });

    test(
      'StateMachineSupervisor propagates TemporalViolation from direct '
      'observer onChange and StateMachineTemporalObserver (L6/F-16)',
      () async {
        final plan = SupervisorPlan<_AuthKey>(
          initial: _AuthKey.guest,
          transitions: {
            _AuthKey.guest: {_AuthKey.onboarding},
            _AuthKey.onboarding: {_AuthKey.guest},
          },
        );
        final surfaced = <Object>[];
        await runZonedGuarded(() async {
          final directSup = StateMachineSupervisor<_AuthKey, int, int>(
            plan: plan,
            create: (key, token) =>
                _NoopMachine(key.index + 1, parentCancelToken: token),
          );
          await directSup.init();
          directSup.registerObserver(_OnChangeTemporalViolationObserver());
          await directSup.transitionTo(_AuthKey.onboarding);
          await directSup.dispose();
        }, (error, _) => surfaced.add(error));
        expect(
          surfaced.whereType<TemporalViolation>().map((v) => v.propertyName),
          contains('direct-on-change'),
        );

        final violations = await TemporalTestZone.capture(() async {
          final sup = StateMachineSupervisor<_AuthKey, int, int>(
            plan: plan,
            create: (key, token) =>
                _NoopMachine(key.index + 10, parentCancelToken: token),
          );
          final observer = StateMachineTemporalObserver.attach(
            sup,
            spec: StateMachineTemporalSpecs.invariant<int, int>(
              'state-below-eleven',
              holds: (s) => !s.hasState || s.state! < 11,
            ),
          );
          await sup.init();
          await sup.transitionTo(_AuthKey.onboarding);
          observer.dispose();
          await sup.dispose();
        });
        expect(
          violations.map((v) => v.propertyName),
          contains('state-below-eleven'),
        );
      },
    );
  });
}

final class _InnerCompletable with CompletableEventMixin {
  _InnerCompletable(this.id);
  final int id;
}

final class _WrappedCompletable implements DelegatableEvent<_InnerCompletable> {
  _WrappedCompletable(this.inner);
  final _InnerCompletable inner;
  @override
  _InnerCompletable get event => inner;
}

final class _EdgeChildMachine extends CommandStateMachine<int, Object> {
  _EdgeChildMachine(
    this.genId, {
    required this.failOnInit,
    super.parentCancelToken,
  }) : super(initialState: genId) {
    on(_EdgeInnerCmd());
  }

  final int genId;
  final bool failOnInit;

  @override
  FutureOr<void> onInit() {
    if (failOnInit) throw StateError('edge-init-fail-$genId');
  }
}

final class _EdgeInnerCmd extends Command<int, _InnerCompletable> {
  @override
  Type get eventType => _InnerCompletable;
  @override
  void execute(CommandContext<int, _InnerCompletable> context) {
    context.emit(context.event.id);
  }
}

final class _EdgeSnapshot {
  const _EdgeSnapshot({
    required this.keyInPlan,
    required this.genMonotone,
    required this.noStaleActive,
    required this.allWrappedSettled,
  });

  final bool keyInPlan;
  final bool genMonotone;
  final bool noStaleActive;
  final bool allWrappedSettled;
}

final class _SupervisorEdgePbtHarness
    with TemporalHostMixin<_EdgeSnapshot, String, String, String, String> {
  _SupervisorEdgePbtHarness({required this.disposeBeforeCreate}) {
    plan = SupervisorPlan<_AuthKey>(
      initial: _AuthKey.guest,
      transitions: {
        _AuthKey.guest: {_AuthKey.onboarding},
        _AuthKey.onboarding: {_AuthKey.session, _AuthKey.guest},
        _AuthKey.session: {_AuthKey.guest},
      },
    );
    keySource = StateMachinePlanKeySource<_AuthKey>(plan: plan);
    supervisor = StateMachineSupervisor<_AuthKey, int, Object>.fromSignal(
      keySignal: keySource.keySignal,
      plan: plan,
      disposeBeforeCreate: disposeBeforeCreate,
      parentCancelToken: parentCancel.token,
      create: (key, token) {
        final id = ++nextChildId;
        if (failNextCreate) {
          failNextCreate = false;
          throw StateError('edge-create-fail-$id');
        }
        final shouldFailInit = failNextInit;
        failNextInit = false;
        final child = _EdgeChildMachine(
          id,
          failOnInit: shouldFailInit,
          parentCancelToken: token,
        );
        children.add(child);
        return child;
      },
    );
    initTemporalMonitor(initialState: _buildSnapshot(), hasInitialState: true);
  }

  final bool disposeBeforeCreate;
  final parentCancel = CancelSource();
  late final SupervisorPlan<_AuthKey> plan;
  late final StateMachinePlanKeySource<_AuthKey> keySource;
  late final StateMachineSupervisor<_AuthKey, int, Object> supervisor;
  final children = <_EdgeChildMachine>[];
  final wrappedInners = <_InnerCompletable>[];
  int nextChildId = 0;
  int lastGeneration = 0;
  bool failNextCreate = false;
  bool failNextInit = false;
  bool disposed = false;

  @override
  TemporalSpec<_EdgeSnapshot, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'edge-key-in-plan',
      holds: (s) => !s.hasState || s.state!.keyInPlan,
    ),
    TemporalSpec.invariant(
      'edge-gen-monotone',
      holds: (s) => !s.hasState || s.state!.genMonotone,
    ),
    TemporalSpec.invariant(
      'edge-no-stale-active',
      holds: (s) => !s.hasState || s.state!.noStaleActive,
    ),
    TemporalSpec.invariant(
      'edge-all-wrapped-settled',
      holds: (s) => !s.hasState || s.state!.allWrappedSettled,
    ),
  ]);

  _EdgeSnapshot _buildSnapshot() {
    final currentGen = supervisor.generation;
    final monotone = currentGen >= lastGeneration;
    lastGeneration = currentGen;
    final stale = children.any(
      (c) => !identical(c, supervisor.activeMachine) && !c.isDisposed,
    );
    return _EdgeSnapshot(
      keyInPlan: plan.nodes.contains(supervisor.currentKey),
      genMonotone: monotone,
      noStaleActive: !stale,
      allWrappedSettled: wrappedInners.every((e) => e.completer.isCompleted),
    );
  }

  void record(String label) {
    if (disposed) return;
    recordTemporal((m) => m.onStateChange(_buildSnapshot(), label: label));
  }

  Future<void> ensureInit() async {
    if (!supervisor.isInitialized && !supervisor.isDisposed) {
      try {
        await supervisor.init();
      } on StateError {
        /* Expected boot failure under fault injection. */
      }
    }
  }

  Future<void> sendWrapped(int id) async {
    final inner = _InnerCompletable(id);
    wrappedInners.add(inner);
    await supervisor.addCompletable(_WrappedCompletable(inner));
    await inner.completer.future.timeout(const Duration(seconds: 2));
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await supervisor.dispose();
    keySource.dispose();
    parentCancel.dispose();
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_SupervisorEdgePbtHarness> _buildSupervisorEdgeGenerator() =>
    TemporalGenerator<_SupervisorEdgePbtHarness>(
      name: 'SupervisorEdgePbt',
      create: (rng, _) =>
          _SupervisorEdgePbtHarness(disposeBeforeCreate: rng.nextBool()),
      dispose: (h) => h.dispose(),
      actions: [
        PbtAction.guided(
          name: 'signal_legal_transition',
          weight: 3,
          guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
          run: (h, ctx) async {
            await h.ensureInit();
            final choices = h.plan.targetsOf(h.keySource.currentKey).toList();
            h.keySource.transitionTo(choices[ctx.rng.nextInt(choices.length)]);
            await h.supervisor.settled;
            h.record('signal_legal_transition');
          },
        ),
        PbtAction.guided(
          name: 'batch_coalesce_and_resync',
          weight: 2,
          guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
          run: (h, _) async {
            await h.ensureInit();
            if (h.keySource.currentKey == _AuthKey.guest) {
              SignalBatch.run(() {
                h.keySource.transitionTo(_AuthKey.onboarding);
                h.keySource.transitionTo(_AuthKey.session);
              });
              await h.supervisor.settled;
              await h.supervisor.resync();
            }
            h.record('batch_coalesce_and_resync');
          },
        ),
        PbtAction.guided(
          name: 'fail_create_or_init_and_reboot',
          weight: 2,
          guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
          run: (h, ctx) async {
            if (ctx.rng.nextBool()) {
              h.failNextCreate = true;
            } else {
              h.failNextInit = true;
            }
            try {
              if (!h.supervisor.isInitialized) {
                await h.supervisor.init();
              } else {
                await h.supervisor.reboot();
              }
            } on StateError {
              /* Expected rollback. */
            }
            await h.supervisor.reboot();
            h.record('fail_create_or_init_and_reboot');
          },
        ),
        PbtAction.guided(
          name: 'send_wrapped_completable',
          weight: 3,
          guard: (h) => !h.disposed,
          run: (h, ctx) async {
            await h.sendWrapped(ctx.rng.nextInt(1000));
            h.record('send_wrapped_completable');
          },
        ),
        PbtAction.guided(
          name: 'cancel_parent_mid_run',
          weight: 1,
          guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
          run: (h, _) async {
            h.parentCancel.cancel(const ExternalCancelReason('edge-parent'));
            await h.sendWrapped(999);
            h.record('cancel_parent_mid_run');
          },
        ),
      ],
    );

final class _OnChangeTemporalViolationObserver with StateMachineObserver {
  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previous,
    Object? next,
  ) {
    throw TemporalViolation(
      monitorName: 'sup-direct',
      propertyName: 'direct-on-change',
      propertyKind: 'Always',
      formulaDescription: 'false',
      reason: 'injected-violation',
      stepIndex: 1,
      formattedTrace: const [],
    );
  }
}

final class _RecordingSupervisorObserver with StateMachineObserver {
  int changeCount = 0;
  int errorCount = 0;

  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previous,
    Object? next,
  ) {
    changeCount++;
  }

  @override
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {
    errorCount++;
  }
}

final class _AsyncInitChildMachine extends CommandStateMachine<int, Object> {
  _AsyncInitChildMachine(
    this.genId, {
    required this.fuzz,
    required this.failOnInit,
    required this.onInitDone,
    required this.onInitSucceeded,
    required this.onInitFailed,
    super.parentCancelToken,
  }) : super(initialState: genId);

  final int genId;
  final AsyncFuzzController fuzz;
  final bool failOnInit;
  final void Function(_AsyncInitChildMachine child) onInitDone;
  final VoidCallback onInitSucceeded;
  final VoidCallback onInitFailed;

  @override
  Future<void> onInit() async {
    try {
      await fuzz.schedule<void>('async-init:$genId', () {
        if (failOnInit) {
          onInitFailed();
          throw StateError('async-init-fail-$genId');
        }
      });
      onInitSucceeded();
    } finally {
      onInitDone(this);
    }
  }
}

final class _AsyncSupSnapshot {
  const _AsyncSupSnapshot({
    required this.silentBootAfterFailedInit,
    required this.converged,
    required this.noStaleActive,
    required this.genMonotone,
  });

  final bool silentBootAfterFailedInit;
  final bool converged;
  final bool noStaleActive;
  final bool genMonotone;
}

final class _AsyncFromSignalHarness
    with TemporalHostMixin<_AsyncSupSnapshot, String, String, String, String> {
  _AsyncFromSignalHarness(this.fuzz, {required this.disposeBeforeCreate}) {
    plan = SupervisorPlan<_AuthKey>(
      initial: _AuthKey.guest,
      transitions: {
        _AuthKey.guest: {_AuthKey.onboarding},
        _AuthKey.onboarding: {_AuthKey.session, _AuthKey.guest},
        _AuthKey.session: {_AuthKey.guest},
      },
    );
    keySource = StateMachinePlanKeySource<_AuthKey>(plan: plan);
    supervisor = StateMachineSupervisor<_AuthKey, int, Object>.fromSignal(
      keySignal: keySource.keySignal,
      plan: plan,
      disposeBeforeCreate: disposeBeforeCreate,
      parentCancelToken: parentCancel.token,
      create: (key, token) {
        final shouldFail = failNextInit;
        failNextInit = false;
        late final _AsyncInitChildMachine child;
        child = _AsyncInitChildMachine(
          ++nextChildId,
          fuzz: fuzz,
          failOnInit: shouldFail,
          onInitDone: (done) => initializing.remove(done),
          onInitSucceeded: () => lastOpFailed = false,
          onInitFailed: () {
            lastOpFailed = true;
            if (supervisor.isInitialized) divergedAfterRollback = true;
          },
          parentCancelToken: token,
        );
        initializing.add(child);
        children.add(child);
        return child;
      },
    );
    supervisor.registerObserver(observer);
    initTemporalMonitor(initialState: _snap(), hasInitialState: true);
  }

  final AsyncFuzzController fuzz;
  final bool disposeBeforeCreate;
  final parentCancel = CancelSource();
  final observer = _RecordingSupervisorObserver();
  late final SupervisorPlan<_AuthKey> plan;
  late final StateMachinePlanKeySource<_AuthKey> keySource;
  late final StateMachineSupervisor<_AuthKey, int, Object> supervisor;
  final children = <_AsyncInitChildMachine>[];
  final initializing = <_AsyncInitChildMachine>{};
  final pending = <Future<void>>[];
  int nextChildId = 0;
  int lastGeneration = 0;
  bool failNextInit = false;
  bool initialBootFailed = false;
  bool recoveryRequested = false;
  bool lastOpFailed = false;
  bool divergedAfterRollback = false;
  bool disposed = false;

  @override
  TemporalSpec<_AsyncSupSnapshot, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'no-silent-boot-after-failed-init',
      holds: (s) => !s.hasState || !s.state!.silentBootAfterFailedInit,
    ),
    TemporalSpec.invariant(
      'key-converged-after-recovery',
      holds: (s) => !s.hasState || s.state!.converged,
    ),
    TemporalSpec.invariant(
      'no-stale-active-child',
      holds: (s) => !s.hasState || s.state!.noStaleActive,
    ),
    TemporalSpec.invariant(
      'gen-monotone',
      holds: (s) => !s.hasState || s.state!.genMonotone,
    ),
  ]);

  _AsyncSupSnapshot _snap({bool verifySettled = false}) {
    final currentGen = supervisor.generation;
    final monotone = currentGen >= lastGeneration;
    lastGeneration = currentGen;
    final stale = children.any(
      (c) =>
          !identical(c, supervisor.activeMachine) &&
          !c.isDisposed &&
          !initializing.contains(c),
    );
    final silentBoot =
        initialBootFailed &&
        !recoveryRequested &&
        (supervisor.isInitialized || supervisor.activeMachine != null);
    if (supervisor.isInitialized &&
        supervisor.currentKey == keySource.currentKey) {
      divergedAfterRollback = false;
    }
    final expectConverged =
        verifySettled &&
        supervisor.isInitialized &&
        !supervisor.isDisposed &&
        !parentCancel.token.isCancelled &&
        !lastOpFailed &&
        !divergedAfterRollback &&
        _isLegalFromCurrentOrSource();
    final converged =
        !expectConverged || supervisor.currentKey == keySource.currentKey;
    return _AsyncSupSnapshot(
      silentBootAfterFailedInit: silentBoot,
      converged: converged,
      noStaleActive: !stale,
      genMonotone: monotone,
    );
  }

  bool _isLegalFromCurrentOrSource() {
    if (supervisor.currentKey == keySource.currentKey) return true;
    return plan.targetsOf(supervisor.currentKey).contains(keySource.currentKey);
  }

  void _drainFuzz() {
    final rng = Random(0);
    var guard = 0;
    while (fuzz.hasPending && guard < 200) {
      fuzz.completeRandom(rng);
      guard++;
    }
  }

  void record(String label, {bool verifySettled = false}) {
    if (disposed) return;
    recordTemporal(
      (m) => m.onStateChange(_snap(verifySettled: verifySettled), label: label),
    );
  }

  void startBoot({required bool injectFail}) {
    if (supervisor.isDisposed || parentCancel.token.isCancelled) return;
    if (supervisor.isInitialized) {
      recoveryRequested = true;
    } else if (initialBootFailed) {
      recoveryRequested = true;
    }
    failNextInit = injectFail;
    final isInitialAttempt = !supervisor.isInitialized && !initialBootFailed;
    final fut =
        (supervisor.isInitialized ? supervisor.reboot() : supervisor.init())
            .then(
              (_) {
                lastOpFailed = false;
              },
              onError: (Object error, StackTrace _) {
                if (error is StateError) {
                  lastOpFailed = true;
                  if (isInitialAttempt) initialBootFailed = true;
                }
              },
            );
    pending.add(fut);
  }

  Future<void> drainAndSettle() async {
    for (var round = 0; round < 6; round++) {
      var settled = false;
      final currentSettled = supervisor.settled;
      unawaited(currentSettled.whenComplete(() => settled = true));
      for (var i = 0; i < 40 && (!settled || fuzz.hasPending); i++) {
        _drainFuzz();
        await Future<void>.delayed(Duration.zero);
      }
      await currentSettled.timeout(const Duration(seconds: 2));
      if (!fuzz.hasPending && identical(supervisor.settled, currentSettled)) {
        break;
      }
    }
    await Future.wait(pending).timeout(const Duration(seconds: 2));
    pending.clear();
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await drainAndSettle();
    await Future<void>.sync(
      supervisor.dispose,
    ).timeout(const Duration(seconds: 2));
    keySource.dispose();
    parentCancel.dispose();
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_AsyncFromSignalHarness>
_buildSupervisorAsyncFromSignalGenerator() {
  final actions = <PbtAction<_AsyncFromSignalHarness>>[
    FuzzPbtActions.armToggle<_AsyncFromSignalHarness, bool>(
      name: 'arm_fail_next_init',
      weight: 2,
      modeOf: (_, _) => true,
      apply: (h, value) => h.failNextInit = value,
      guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
      onAfter: (h, _) => h.record('arm_fail_next_init'),
    ),
    SupervisorPbtActions.init<_AsyncFromSignalHarness, _AuthKey, int, Object>(
      name: 'supervisor_init',
      weight: 3,
      supervisorOf: (h) => h.supervisor,
      guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
      onPending: (h, future) {
        if (h.initialBootFailed) h.recoveryRequested = true;
        h.pending.add(future);
      },
      onError: (h, error, _) {
        if (error is StateError) {
          h.lastOpFailed = true;
          if (!h.recoveryRequested && !h.supervisor.isInitialized) {
            h.initialBootFailed = true;
          }
        }
      },
      onAfter: (h) => h.record('supervisor_init'),
    ),
    SupervisorPbtActions.reboot<_AsyncFromSignalHarness, _AuthKey, int, Object>(
      name: 'supervisor_reboot',
      weight: 2,
      supervisorOf: (h) => h.supervisor,
      guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
      onPending: (h, future) {
        if (h.initialBootFailed || h.supervisor.isInitialized) {
          h.recoveryRequested = true;
        }
        h.pending.add(
          future.whenComplete(() {
            if (!h.lastOpFailed) h.lastOpFailed = false;
          }),
        );
      },
      onError: (h, error, _) {
        if (error is StateError) h.lastOpFailed = true;
      },
      onAfter: (h) => h.record('supervisor_reboot'),
    ),
    SupervisorPbtActions.mutateKeySource<_AsyncFromSignalHarness, _AuthKey>(
      name: 'mutate_key_signal',
      weight: 3,
      sourceOf: (h) => h.keySource,
      guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
      onAfter: (h, _) => h.record('mutate_key_signal'),
    ),
    FuzzPbtActions.completeOne<_AsyncFromSignalHarness>(
      name: 'complete_init_fuzz',
      weight: 4,
      fuzzOf: (h) => h.fuzz,
      onAfter: (h) => h.record('complete_init_fuzz'),
    ),
    FuzzPbtActions.completeAllPending<_AsyncFromSignalHarness>(
      name: 'drain_and_verify_convergence',
      weight: 2,
      fuzzOf: (h) => h.fuzz,
      guard: (h) => !h.disposed,
      onAfterDrain: (h) async {
        await h.drainAndSettle();
        h.record('drain_and_verify_convergence', verifySettled: true);
      },
    ),
    StateMachinePbtActions.cancelToken<_AsyncFromSignalHarness>(
      name: 'cancel_parent',
      weight: 1,
      guard: (h) => !h.disposed && !h.parentCancel.token.isCancelled,
      selectSource: (h, _) => h.parentCancel,
      reasonOf: (_, _) => const ExternalCancelReason('async-sup-parent-cancel'),
      onAfter: (h, _) => h.record('cancel_parent'),
    ),
  ];
  List<int> prefix(List<String> names) => [
    for (final name in names) actions.indexWhere((a) => a.name == name),
  ];
  return TemporalGenerator<_AsyncFromSignalHarness>(
    name: 'SupervisorAsyncFromSignalPbt',
    create: (rng, fuzz) =>
        _AsyncFromSignalHarness(fuzz, disposeBeforeCreate: rng.nextBool()),
    dispose: (h) => h.dispose(),
    actions: actions,
    initialPrefixes: [
      prefix([
        'arm_fail_next_init',
        'supervisor_init',
        'complete_init_fuzz',
        'drain_and_verify_convergence',
      ]),
      prefix([
        'supervisor_init',
        'mutate_key_signal',
        'complete_init_fuzz',
        'drain_and_verify_convergence',
      ]),
      prefix([
        'supervisor_init',
        'cancel_parent',
        'drain_and_verify_convergence',
      ]),
    ],
  );
}
