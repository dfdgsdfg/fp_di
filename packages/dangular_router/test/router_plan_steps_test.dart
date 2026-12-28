import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';

final class _NavFlowEvent with CompletableEventMixin {
  _NavFlowEvent(this.tag);
  final String tag;
}

final class _NavFlowMachine extends CommandStateMachine<String, Object> {
  _NavFlowMachine({NavigationRouter? router}) : super(initialState: 'idle') {
    if (router != null) {
      registerCapability<NavigationRouter>(router);
    }
    on(_LogCommand(log));
  }

  final log = <String>[];
  final errors = <Object>[];

  @override
  void onError(Object error, StackTrace stackTrace) {
    errors.add(error);
  }
}

final class _LogCommand extends Command<String, _NavFlowEvent> {
  _LogCommand(this.log);
  final List<String> log;

  @override
  Type get eventType => _NavFlowEvent;

  @override
  void execute(CommandContext<String, _NavFlowEvent> context) {
    log.add(context.event.tag);
    context.emit(context.event.tag);
  }
}

final class _PlanRoute extends NavigationRoute {
  _PlanRoute(this.name);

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

final class _GatedPushEvent extends RouterEvent with CompletableEventMixin {
  _GatedPushEvent();
}

final class _GatedPushCommand extends Command<RouterState, _GatedPushEvent> {
  _GatedPushCommand(this.gate);
  final Completer<void> gate;

  @override
  Type get eventType => _GatedPushEvent;

  @override
  Future<void> execute(CommandContext<RouterState, _GatedPushEvent> ctx) async {
    await gate.future;
  }
}

void main() {
  group('RouterPlanSteps', () {
    test('supports push, replaceTop, popUntil, pop, setStack via capability '
        'or explicit router and fails cleanly when missing', () async {
      final missingVm = _NavFlowMachine();
      await missingVm.init();
      final missingOutcome = await missingVm.runPlan(
        RouterPlanSteps.push<String, Object>(
          buildRoute: (_) => _PlanRoute('missing'),
        ),
      );
      expect(missingOutcome, PlanOutcome.failed);
      expect(missingVm.errors.single, isA<StateError>());
      await missingVm.dispose();

      final home = _PlanRoute('home');
      final detail = _PlanRoute('detail');
      final checkout = _PlanRoute('checkout');
      final receipt = _PlanRoute('receipt');
      final router = RouterStateMachine(initialRoutes: [home]);
      await router.init();
      final vm = _NavFlowMachine(router: router);
      await vm.init();
      addTearDown(() async {
        await vm.dispose();
        await router.dispose();
      });

      final captured = await TemporalTestZone.capture(() async {
        final observer = CoordinationTemporalObserver.attach(vm);
        addTearDown(observer.dispose);

        final plan = CommandPlan<String, Object>.sequence([
          RouterPlanSteps.push<String, Object>(
            buildRoute: (_) => detail,
            next: (_) => CommandPlan.dispatch(_NavFlowEvent('pushed-detail')),
          ),
          RouterPlanSteps.push<String, Object>(
            router: router,
            buildRoute: (_) => checkout,
          ),
          RouterPlanSteps.replaceTop<String, Object>(
            buildRoute: (_) => receipt,
            next: (_) => CommandPlan.dispatch(_NavFlowEvent('receipt')),
          ),
          RouterPlanSteps.popUntil<String, Object>(
            predicate: (r) => r.key == home.key,
            next: (_) => CommandPlan.dispatch(_NavFlowEvent('back-home')),
          ),
          RouterPlanSteps.setStack<String, Object>(
            buildStack: (_) => [home, detail],
          ),
          RouterPlanSteps.pop<String, Object>(
            next: (_) => CommandPlan.dispatch(_NavFlowEvent('popped')),
          ),
        ]);

        expect(await vm.runPlan(plan), PlanOutcome.completed);
        expect(router.currentState.stack, [home]);
        expect(vm.log, ['pushed-detail', 'receipt', 'back-home', 'popped']);
      });
      expect(captured, isEmpty);
    });

    test('skips tail steps on cancellation while router queue is busy and is '
        'stateless across repeated runs', () async {
      final gate = Completer<void>();
      final home = _PlanRoute('home');
      final router = RouterStateMachine(
        initialRoutes: [home],
        extraCommands: [_GatedPushCommand(gate)],
      );
      await router.init();
      final vm = _NavFlowMachine(router: router);
      await vm.init();
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        await vm.dispose();
        await router.dispose();
      });

      // Block router queue so RouterPlanSteps.push awaits settlement.
      final blocker = router.addCompletable(_GatedPushEvent());
      final cancel = CancelSource();
      var seq = 0;
      final reusable = RouterPlanSteps.push<String, Object>(
        buildRoute: (_) => _PlanRoute('step-${++seq}'),
        next: (_) => CommandPlan.dispatch(_NavFlowEvent('tail-$seq')),
      );

      final cancelledRun = vm.runPlan(reusable, cancelToken: cancel.token);
      await Future<void>.value();
      cancel.cancel(const ExternalCancelReason('abort-nav'));
      expect(await cancelledRun, PlanOutcome.cancelled);
      expect(vm.log, isEmpty);

      gate.complete();
      await blocker;

      // Reusing the exact same plan instance runs cleanly.
      expect(await vm.runPlan(reusable), PlanOutcome.completed);
      expect(vm.log, ['tail-2']);
      expect(
        router.currentState.currentRoute.key,
        const ValueIdentityKey<String>('step-2'),
      );
    });
  });
}
