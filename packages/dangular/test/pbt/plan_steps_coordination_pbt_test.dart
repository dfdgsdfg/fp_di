import 'package:dangular/dangular.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart';

final class _FlowEvent with CompletableEventMixin {
  _FlowEvent(this.kind);
  final String kind;
}

final class _FlowRoute extends NavigationRoute {
  _FlowRoute(this.name);

  final String name;

  @override
  IdentityKey get key => ValueIdentityKey<String>(name);

  @override
  CanonicalPath<Object?> get path => (PatternPath.root / name).toCanonical();

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => _NoOpPage(key: pageKey);
}

final class _NoOpPage extends Page<void> {
  const _NoOpPage({required super.key});

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    pageBuilder: (_, _, _) => const SizedBox.shrink(),
  );
}

final class _FlowCommand extends ViewCommand<int, String, _FlowEvent> {
  _FlowCommand(this.onEvent);

  final void Function(String kind) onEvent;

  @override
  Type get eventType => _FlowEvent;

  @override
  void execute(ViewCommandContext<int, String, _FlowEvent> context) {
    onEvent(context.event.kind);
    context.emit(context.currentState + 1);
  }
}

final class _PlanCoordVm extends CommandViewModel<int, String, _FlowEvent> {
  _PlanCoordVm({
    required NavigationRouter router,
    required OverlayNavigator overlayNavigator,
    required this.onEvent,
  }) : super(initialState: 0) {
    registerCapability<NavigationRouter>(router);
    registerCapability<OverlayNavigator>(overlayNavigator);
    on(_FlowCommand(onEvent));
  }

  final void Function(String kind) onEvent;
}

final class _PlanCoordTelemetry {
  const _PlanCoordTelemetry({
    required this.settledInAnyStack,
    required this.uniqueStackKeys,
    required this.ensureCleanupsMatchAtRest,
    required this.atRest,
    required this.lastAction,
  });

  final bool settledInAnyStack;
  final bool uniqueStackKeys;
  final bool ensureCleanupsMatchAtRest;
  final bool atRest;
  final String lastAction;
}

final class _PlanCoordHarness
    with
        TemporalHostMixin<_PlanCoordTelemetry, String, String, String, String> {
  _PlanCoordHarness({required this.dropOnSwitch});

  final bool dropOnSwitch;
  final CommandLane flowLane = CommandLane('flow');
  final CancelGroup sessionGroup = CancelGroup('session');

  late final RouterStateMachine router;
  late final OverlayNavigatorStateMachine navA;
  late final OverlayNavigatorStateMachine navB;
  late final OverlayNavigatorProxy switching;
  late final PriorityOverlayScheduler scheduler;
  late final RouterOverlayMediator mediator;
  late final _PlanCoordVm vm;
  late final CoordinationTemporalObserver coordObserver;

  final List<OverlayRoute<dynamic>> allRoutes = <OverlayRoute<dynamic>>[];
  final List<OverlaySchedulerRoute> scheduledEntries =
      <OverlaySchedulerRoute>[];
  final Map<OverlayRoute<dynamic>, int> settleCounts =
      Map<OverlayRoute<dynamic>, int>.identity();
  final List<Future<PlanOutcome>> runningPlans = <Future<PlanOutcome>>[];
  final List<TemporalViolation> coordViolations = <TemporalViolation>[];

  int startedBodies = 0;
  int completedCleanups = 0;
  int seq = 0;
  bool initialized = false;
  bool vmDisposed = false;
  bool tornDown = false;

  @override
  String get temporalMonitorName => dropOnSwitch
      ? 'PlanStepsCoordinationPbt'
      : 'PlanStepsCoordinationRetainPbt';

  @override
  TemporalSpec<_PlanCoordTelemetry, String, String, String, String>
  get temporalSpec => TemporalSpec.all([
    TemporalSpec.invariant(
      'no-settled-route-in-any-stack',
      holds: (s) => !s.hasState || !s.state!.settledInAnyStack,
    ),
    TemporalSpec.invariant(
      'unique-stack-keys',
      holds: (s) => !s.hasState || s.state!.uniqueStackKeys,
    ),
    TemporalSpec.invariant(
      'ensure-cleanup-balanced-at-rest',
      when: (s) => s.hasState && s.state!.atRest,
      holds: (s) => s.state!.ensureCleanupsMatchAtRest,
    ),
  ]);

  Future<void> ensureInit() async {
    if (initialized) return;
    initialized = true;
    router = RouterStateMachine(initialRoutes: [_FlowRoute('home')]);
    navA = OverlayNavigatorStateMachine();
    navB = OverlayNavigatorStateMachine();
    await router.init();
    await navA.init();
    await navB.init();

    switching = OverlayNavigatorProxy(initialNavigator: navA);
    scheduler = PriorityOverlayScheduler();
    mediator = RouterOverlayMediator(
      router: router,
      overlayNavigator: switching,
      scheduler: scheduler,
      dropActiveSchedulerOverlayOnNavigatorSwitch: dropOnSwitch,
    )..initialize();

    vm = _PlanCoordVm(
      router: router,
      overlayNavigator: switching,
      onEvent: (kind) {
        if (kind == 'cleanup') completedCleanups++;
      },
    );
    await vm.init();
    coordObserver = CoordinationTemporalObserver.attach(
      vm,
      onTemporalViolation: (violation, _) => coordViolations.add(violation),
    );

    initTemporalMonitor(
      initialState: _buildTelemetry('init'),
      hasInitialState: true,
    );
  }

  DialogOverlayRoute<bool> createDialog(String keyName) {
    final route = DialogOverlayRoute<bool>(
      key: ValueIdentityKey<String>(keyName),
      builder: (_) => const SizedBox.shrink(),
      userDismissResult: false,
    );
    allRoutes.add(route);
    settleCounts[route] = 0;
    route.future.then((_) {
      settleCounts[route] = (settleCounts[route] ?? 0) + 1;
    });
    return route;
  }

  Future<void> flush() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.value();
    }
  }

  _PlanCoordTelemetry _buildTelemetry(String action, {bool atRest = false}) {
    final stacks = <List<OverlayRoute<dynamic>>>[
      if (!navA.isDisposed) navA.currentState.stack,
      if (!navB.isDisposed) navB.currentState.stack,
    ];
    final uniqueOk = stacks.every(
      (s) => s.map((r) => r.key).toSet().length == s.length,
    );
    final settledInAnyStack = stacks.any((s) => s.any((r) => r.isDismissed));
    return _PlanCoordTelemetry(
      settledInAnyStack: settledInAnyStack,
      uniqueStackKeys: uniqueOk,
      ensureCleanupsMatchAtRest: completedCleanups == startedBodies,
      atRest: atRest,
      lastAction: action,
    );
  }

  void record(String action, {bool atRest = false}) {
    recordTemporal(
      (m) => m.onStateChange(
        _buildTelemetry(action, atRest: atRest),
        label: action,
      ),
    );
  }

  Future<void> teardown() async {
    if (!initialized || tornDown) return;
    tornDown = true;
    vmDisposed = true;
    await vm.dispose();
    if (runningPlans.isNotEmpty) {
      await Future.wait(runningPlans);
    }
    coordObserver.dispose();
    mediator.dispose();
    scheduler.dispose();
    await switching.dispose();
    await navA.dispose();
    await navB.dispose();
    await router.dispose();
    await flush();

    expect(coordViolations, isEmpty);
    expect(completedCleanups, startedBodies);
    for (final route in allRoutes) {
      expect(settleCounts[route], 1, reason: 'linear settlement ${route.key}');
    }
    disposeTemporalMonitor();
  }
}

TemporalGenerator<_PlanCoordHarness> _buildPlanCoordGenerator({
  required bool dropOnSwitch,
}) => TemporalGenerator<_PlanCoordHarness>(
  name: dropOnSwitch
      ? 'PlanStepsCoordinationPbt'
      : 'PlanStepsCoordinationRetainPbt',
  create: (_, _) => _PlanCoordHarness(dropOnSwitch: dropOnSwitch),
  dispose: (h) => h.teardown(),
  actions: [
    PbtAction.guided(
      name: 'start_show_push_plan',
      weight: 3,
      guard: (h) => !h.vmDisposed,
      run: (h, ctx) async {
        await h.ensureInit();
        final id = ++h.seq;
        final keyName = 'show-${ctx.rng.nextInt(3)}';
        final plan = CommandPlan<int, _FlowEvent>.ensure(
          CommandPlan<int, _FlowEvent>.sequence([
            CommandPlan.awaitEffect<int, _FlowEvent, void>((_) {
              h.startedBodies++;
            }),
            OverlayPlanSteps.show<int, _FlowEvent, bool>(
              buildRoute: (_) => h.createDialog(keyName),
              next: (accepted, _) => accepted == true
                  ? RouterPlanSteps.push<int, _FlowEvent>(
                      buildRoute: (_) => _FlowRoute('step-$id'),
                      next: (_) =>
                          CommandPlan.dispatch(_FlowEvent('pushed-$id')),
                    )
                  : const CommandPlan.empty(),
            ),
          ]),
          CommandPlan.awaitEffect<int, _FlowEvent, void>((_) {
            h.completedCleanups++;
          }),
        );
        h.runningPlans.add(
          h.vm.runPlan(
            plan,
            dispatch:
                DispatchPolicy.cancelGroups([h.sessionGroup]) +
                DispatchPolicy.onLane(h.flowLane),
          ),
        );
        await h.flush();
        h.record('start_show_push_plan');
      },
    ),
    PbtAction.guided(
      name: 'start_schedule_pop_plan',
      weight: 3,
      guard: (h) => !h.vmDisposed,
      run: (h, ctx) async {
        await h.ensureInit();
        final keyName = 'sched-${ctx.rng.nextInt(3)}';
        final plan = CommandPlan<int, _FlowEvent>.ensure(
          CommandPlan<int, _FlowEvent>.sequence([
            CommandPlan.awaitEffect<int, _FlowEvent, void>((_) {
              h.startedBodies++;
            }),
            OverlayPlanSteps.schedule<int, _FlowEvent, bool>(
              scheduler: h.scheduler,
              buildEntry: (_) {
                final entry = AppOverlaySchedulerRoute(h.createDialog(keyName));
                h.scheduledEntries.add(entry);
                return entry;
              },
              extractRoute: (e) => e.route as OverlayRoute<bool>,
              next: (accepted, _) => accepted == true
                  ? RouterPlanSteps.pop<int, _FlowEvent>()
                  : const CommandPlan.empty(),
            ),
          ]),
          CommandPlan.awaitEffect<int, _FlowEvent, void>((_) {
            h.completedCleanups++;
          }),
        );
        h.runningPlans.add(
          h.vm.runPlan(
            plan,
            dispatch: DispatchPolicy.cancelGroups([h.sessionGroup]),
          ),
        );
        await h.flush();
        h.record('start_schedule_pop_plan');
      },
    ),
    PbtAction.guided(
      name: 'dismiss_top_overlay',
      weight: 3,
      run: (h, ctx) async {
        await h.ensureInit();
        final top = h.switching.currentState.topVisible;
        if (top != null) {
          await h.switching.pop(top.key, ctx.rng.nextBool());
        }
        await h.flush();
        h.record('dismiss_top_overlay');
      },
    ),
    PbtAction.guided(
      name: 'cancel_session_group',
      weight: 2,
      guard: (h) => !h.vmDisposed,
      run: (h, _) async {
        await h.ensureInit();
        h.vm.cancelGroup(h.sessionGroup);
        await h.flush();
        h.record('cancel_session_group');
      },
    ),
    PbtAction.guided(
      name: 'switch_overlay_navigator',
      weight: 2,
      run: (h, _) async {
        await h.ensureInit();
        final next = identical(h.switching.activeNavigator, h.navA)
            ? h.navB
            : h.navA;
        h.switching.switchNavigator(next);
        await h.flush();
        h.record('switch_overlay_navigator');
      },
    ),
    PbtAction.guided(
      name: 'cancel_or_remove_scheduler',
      weight: 2,
      run: (h, ctx) async {
        await h.ensureInit();
        final live = h.scheduledEntries
            .where((e) => !e.route.isDismissed)
            .toList();
        if (live.isNotEmpty) {
          final pick = live[ctx.rng.nextInt(live.length)];
          if (ctx.rng.nextBool()) {
            h.scheduler.cancel(pick);
          } else {
            h.scheduler.removeWhere(
              (e) => identical(e, pick),
              includeActive: true,
            );
          }
        }
        await h.flush();
        h.record('cancel_or_remove_scheduler');
      },
    ),
    PbtAction.guided(
      name: 'drain_and_verify_cleanups',
      weight: 1,
      guard: (h) => !h.vmDisposed && h.runningPlans.isNotEmpty,
      run: (h, _) async {
        await h.ensureInit();
        h.vm.cancelGroup(h.sessionGroup);
        await Future.wait(List<Future<PlanOutcome>>.of(h.runningPlans));
        h.runningPlans.clear();
        await h.flush();
        h.record('drain_and_verify_cleanups', atRest: true);
      },
    ),
    PbtAction.guided(
      name: 'dispose_vm_mid_run',
      weight: 1,
      guard: (h) => !h.vmDisposed,
      run: (h, _) async {
        await h.ensureInit();
        h.vmDisposed = true;
        await h.vm.dispose();
        await Future.wait(List<Future<PlanOutcome>>.of(h.runningPlans));
        h.runningPlans.clear();
        await h.flush();
        h.record('dispose_vm_mid_run', atRest: true);
      },
    ),
  ],
);

void main() {
  test('TemporalGenerator verifies OverlayPlanSteps + RouterPlanSteps + '
      'CoordinationTemporalObserver under OverlayNavigatorProxy '
      '(dropOnSwitch: true)', () async {
    final result = await runTemporalGenerator(
      _buildPlanCoordGenerator(dropOnSwitch: true),
      runs: 50,
      maxSteps: 16,
      seed: 20261229,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
  });

  test('TemporalGenerator verifies OverlayPlanSteps + RouterPlanSteps + '
      'CoordinationTemporalObserver under OverlayNavigatorProxy '
      '(dropOnSwitch: false)', () async {
    final result = await runTemporalGenerator(
      _buildPlanCoordGenerator(dropOnSwitch: false),
      runs: 50,
      maxSteps: 16,
      seed: 20261230,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue, reason: '${result.failure}');
    final report = result.report!;
    expect(report.vacuousProperties, isEmpty);
    for (final entry in report.actionStats.entries) {
      expect(entry.value.executed, greaterThan(0), reason: entry.key);
    }
  });

  test('CommandPlan.ensure cleanup resolves NavigationRouter capability '
      'during ViewModel dispose', () async {
    final router = RouterStateMachine(
      initialRoutes: [_FlowRoute('home'), _FlowRoute('checkout')],
    );
    final nav = OverlayNavigatorStateMachine();
    await router.init();
    await nav.init();
    final vm = _PlanCoordVm(
      router: router,
      overlayNavigator: nav,
      onEvent: (_) {},
    );
    await vm.init();
    addTearDown(() async {
      await nav.dispose();
      await router.dispose();
    });

    final route = DialogOverlayRoute<bool>(
      key: const ValueIdentityKey<String>('confirm-checkout'),
      builder: (_) => const SizedBox.shrink(),
    );
    final plan = CommandPlan<int, _FlowEvent>.ensure(
      OverlayPlanSteps.show<int, _FlowEvent, bool>(buildRoute: (_) => route),
      RouterPlanSteps.pop<int, _FlowEvent>(),
    );
    final outcomeFuture = vm.runPlan(plan);
    await Future<void>.value();
    expect(nav.currentState.stack, [route]);
    expect(router.currentState.length, 2);

    // Disposing the VM cancels OverlayPlanSteps.show and runs ensure cleanup
    // (RouterPlanSteps.pop) while closing capability lookup stays open.
    await vm.dispose();
    expect(await outcomeFuture, PlanOutcome.cancelled);
    expect(route.isDismissed, isTrue);
    expect(router.currentState.length, 1);
  });
}
