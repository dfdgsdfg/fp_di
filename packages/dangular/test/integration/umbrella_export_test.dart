import 'package:dangular/dangular.dart' as dangular;
import 'package:dangular/temporal.dart' as dangular_temporal;
import 'package:dangular/testing.dart' as dangular_testing;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/integration_verification.dart' as integration_verification;

final class _CounterEvent {
  const _CounterEvent();
}

final class _IncCmd extends dangular.ViewCommand<int, String, _CounterEvent> {
  @override
  Type get eventType => _CounterEvent;

  @override
  void execute(
    dangular.ViewCommandContext<int, String, _CounterEvent> context,
  ) {
    context.emit(context.currentState + 1);
  }
}

final class _UmbrellaVm
    extends dangular.CommandViewModel<int, String, _CounterEvent>
    implements
        dangular_temporal.ViewModelTemporalSpecifiable<
          int,
          String,
          _CounterEvent,
          dynamic,
          dynamic
        > {
  _UmbrellaVm() : super(initialState: 0) {
    on(_IncCmd());
  }

  @override
  dangular_temporal.TemporalSpec<int, String, _CounterEvent, dynamic, dynamic>
  get temporalSpec => dangular_temporal.TemporalSpec.invariant(
    'non-negative',
    holds: (s) => !s.hasState || s.state! >= 0,
  );
}

void main() {
  testWidgets(
    'runtime barrel exports full-stack runtime APIs and testing barrel '
    'exports verifiers and matchers',
    (tester) async {
      final path = dangular.PatternPath.root / 'items';
      expect(path.toCanonical().segments, ['items']);

      final vmKey = dangular.TypedIdentityKey<_UmbrellaVm>.named('vm');
      final scope = dangular.Scope(
        module: dangular.Module(
          components: [
            dangular.viewModelComponent<_UmbrellaVm>(
              key: vmKey,
              dependency: dangular.Dependency(create: _UmbrellaVm.new),
            ),
          ],
        ),
      );
      await scope.initialize();

      final verifier =
          integration_verification.StateMachineVerifier.direct<
            _UmbrellaVm,
            int,
            String,
            _CounterEvent,
            dynamic,
            dynamic
          >(
            config: integration_verification.DirectFiniteModelConfig(
              create: _UmbrellaVm.new,
              probes: [
                integration_verification.EventProbe.finite(
                  name: 'inc',
                  values: const [_CounterEvent()],
                  guard: (vm) => vm.state.value < 2,
                ),
              ],
            ),
          );
      expect(verifier.checkModel().passed, isTrue);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: dangular.ScopeProvider.fixed(
            scope: scope,
            child: dangular.DiViewModelScope<_UmbrellaVm>(
              key: vmKey,
              child: Builder(
                builder: (context) =>
                    Text('${context.vmOf<_UmbrellaVm>().state.value}'),
              ),
            ),
          ),
        ),
      );
      expect(find.text('0'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await scope.dispose();
    },
  );

  test(
    'umbrella re-exports coordination, CommandPlan, ViewCommandContextAlgebra, '
    'OverlayPlanSteps, RouterPlanSteps, and CoordinationTemporalObserver',
    () async {
      final lane = dangular.CommandLane('flow');
      final coord = dangular.DispatchPolicy.onLane(lane);
      expect(coord.lane, same(lane));
      expect(dangular.LaneQueueBehavior.values, hasLength(3));
      expect(
        dangular.PageRetention.onPath | dangular.PageRetention.acrossScope,
        dangular.PageRetention.always,
      );
      expect(
        dangular.CancelGuardedOverlayEvent(
          const dangular.PopAllOverlayEvent(),
          cancelToken: dangular.CancelToken.never,
        ).cancelToken,
        dangular.CancelToken.never,
      );
      expect(
        dangular.CancelGuardedPageOverlayEvent(
          const dangular.PopAllPageOverlaysEvent(),
          cancelToken: dangular.CancelToken.never,
        ).cancelToken,
        dangular.CancelToken.never,
      );

      final router = dangular.RouterStateMachine(
        initialRoutes: [_UmbrellaRoute('home')],
      );
      final overlays = dangular.OverlayNavigatorStateMachine();
      await router.init();
      await overlays.init();

      final vm = _UmbrellaVm()
        ..registerCapability<dangular.NavigationRouter>(router)
        ..registerCapability<dangular.OverlayNavigator>(overlays);
      await vm.init();
      addTearDown(() async {
        await vm.dispose();
        await overlays.dispose();
        await router.dispose();
      });

      // Verify temporal + testing umbrella exports alongside full CommandPlan
      // chaining OverlayPlanSteps.show -> RouterPlanSteps.push.
      final spec = dangular_temporal.buildCoordinationTemporalSpec(vm);
      expect(spec, isNotNull);

      final captured = await dangular_testing.TemporalTestZone.capture(
        () async {
          final observer = dangular_testing.CoordinationTemporalObserver.attach(
            vm,
          );
          addTearDown(observer.dispose);

          late dangular.OverlayRoute<bool> confirmRoute;
          final plan = dangular.OverlayPlanSteps.show<int, _CounterEvent, bool>(
            buildRoute: (_) => confirmRoute = dangular.DialogOverlayRoute<bool>(
              key: const dangular.ValueIdentityKey<String>('confirm'),
              builder: (_) => const SizedBox.shrink(),
            ),
            next: (accepted, _) => accepted == true
                ? dangular.RouterPlanSteps.push<int, _CounterEvent>(
                    buildRoute: (_) => _UmbrellaRoute('done'),
                    next: (_) =>
                        const dangular.CommandPlan.dispatch(_CounterEvent()),
                  )
                : const dangular.CommandPlan.empty(),
          );

          final outcomeFuture = vm.runPlan(plan, dispatch: coord);
          await Future<void>.value();
          await overlays.pop(confirmRoute.key, true);
          expect(await outcomeFuture, dangular.PlanOutcome.completed);
          expect(
            router.currentState.currentRoute.key,
            const dangular.ValueIdentityKey<String>('done'),
          );
          expect(vm.state.value, 1);
        },
      );
      expect(captured, isEmpty);
    },
  );
}

final class _UmbrellaRoute extends dangular.NavigationRoute {
  _UmbrellaRoute(this.name);
  final String name;

  @override
  dangular.IdentityKey get key => dangular.ValueIdentityKey<String>(name);

  @override
  dangular.CanonicalPath<Object?> get path =>
      (dangular.PatternPath.root / name).toCanonical();

  @override
  dangular.PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => _UmbrellaPage(key: pageKey);
}

final class _UmbrellaPage extends Page<void> {
  const _UmbrellaPage({required super.key});

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    pageBuilder: (_, _, _) => const SizedBox.shrink(),
  );
}
