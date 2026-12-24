// Widget and temporal verification tests executing `packages/dangular/example/`
// while keeping TemporalSpec definitions in test code rather than production.
import 'package:dangular/dangular.dart';
import 'package:dangular/testing.dart';
import 'package:flutter/material.dart' hide OverlayRoute;
import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart' as workspace_example;
import '../example/session_scope.dart' as session_example;
import '../example/supervisor_session_router.dart' as supervisor_example;

TemporalSpec<int, String, workspace_example.WorkspaceEvent, dynamic, dynamic>
_workspaceSpec() => TemporalSpec.all(<
  TemporalSpec<int, String, workspace_example.WorkspaceEvent, dynamic, dynamic>
>[
  TemporalSpec.invariant(
    'non-negative-bounded',
    holds:
        (
          TemporalSnapshot<
            int,
            String,
            workspace_example.WorkspaceEvent,
            dynamic,
            dynamic
          >
          s,
        ) => s.hasState && s.state! >= 0 && s.state! <= 3,
  ),
  TemporalSpec.leadsTo(
    'event-settles-idle',
    trigger:
        (
          TemporalSnapshot<
            int,
            String,
            workspace_example.WorkspaceEvent,
            dynamic,
            dynamic
          >
          s,
        ) => s.event != null,
    target:
        (
          TemporalSnapshot<
            int,
            String,
            workspace_example.WorkspaceEvent,
            dynamic,
            dynamic
          >
          s,
        ) => s.status == TemporalTransitionStatus.idle,
  ),
]);

void main() {
  testWidgets('main.dart integrates DI, VM, router, and overlay cleanly', (
    WidgetTester tester,
  ) async {
    final scope = workspace_example.createWorkspaceScope();
    await scope.initialize();
    addTearDown(scope.dispose);

    await tester.pumpWidget(
      workspace_example.DangularWorkspaceApp(scope: scope),
    );
    await tester.pumpAndSettle();

    expect(find.text('Count: 0'), findsOneWidget);

    await tester.tap(find.text('Increment'));
    await tester.pump();
    expect(find.text('Count: 1'), findsOneWidget);

    await tester.tap(find.text('Open Overlay'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace Overlay Dialog'), findsOneWidget);

    await tester.tap(find.text('Dismiss Overlay'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace Overlay Dialog'), findsNothing);

    await tester.tap(find.text('Open Detail'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace Detail'), findsOneWidget);

    await tester.tap(find.text('Back Home'));
    await tester.pumpAndSettle();
    expect(find.text('Count: 1'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'main.dart supports TemporalViewModelScope with external spec in tests',
    (WidgetTester tester) async {
      TemporalRegistry.enabled = true;
      addTearDown(() => TemporalRegistry.enabled = false);

      final vm = workspace_example.WorkspaceViewModel();
      await vm.init();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        TemporalViewModelScope<
          workspace_example.WorkspaceViewModel,
          int,
          String,
          workspace_example.WorkspaceEvent,
          dynamic,
          dynamic
        >.value(
          viewModel: vm,
          spec: _workspaceSpec,
          paramKey: 'home',
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (BuildContext context) {
                final scopedVm = context
                    .vmOf<workspace_example.WorkspaceViewModel>();
                return ValueListenableBuilder<int?>(
                  valueListenable: scopedVm.state.listenable,
                  builder: (BuildContext _, int? count, Widget? _) =>
                      Text('Count: ${count ?? 0}'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await vm.addCompletable(const workspace_example.IncrementWorkspace());
      await tester.pump();
      expect(find.text('Count: 1'), findsOneWidget);

      final monitor =
          TemporalRegistry.monitorOf<
            int,
            String,
            workspace_example.WorkspaceEvent,
            dynamic,
            dynamic
          >(vm);
      expect(monitor, isNotNull);
      expect(
        monitor!.trace.any((s) => s.kind == TemporalStepKind.widgetLifecycle),
        isTrue,
      );
      expect(
        monitor.trace.any(
          (s) =>
              s.kind == TemporalStepKind.stateChange ||
              s.kind == TemporalStepKind.transition,
        ),
        isTrue,
      );
      expect(monitor.checkQuiescence, returnsNormally);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('main.dart WorkspaceViewModel passes StateMachineVerifier via external '
      'spec', () async {
    final verifier =
        StateMachineVerifier.direct<
          workspace_example.WorkspaceViewModel,
          int,
          String,
          workspace_example.WorkspaceEvent,
          dynamic,
          dynamic
        >(
          spec: _workspaceSpec,
          config: DirectFiniteModelConfig(
            create: workspace_example.WorkspaceViewModel.new,
            probes:
                <
                  EventProbe<
                    workspace_example.WorkspaceViewModel,
                    workspace_example.WorkspaceEvent
                  >
                >[
                  EventProbe.finite(
                    name: 'dispatch',
                    values: const <workspace_example.WorkspaceEvent>[
                      workspace_example.IncrementWorkspace(),
                      workspace_example.ResetWorkspace(),
                    ],
                  ),
                ],
          ),
          pbtConfig: const StateMachinePbtConfig(
            runs: 25,
            maxSteps: 12,
            seed: 7,
          ),
        );

    final report = await verifier.verifyAll();
    expect(report.passed, isTrue, reason: report.formatSummary());
  });

  testWidgets(
    'session_scope.dart swaps child session scope and disposes session VM',
    (WidgetTester tester) async {
      final scope = session_example.createSessionAppScope();
      await scope.initialize();
      addTearDown(scope.dispose);

      final controller = scope.get<FpDiSessionRouterController>();
      await tester.pumpWidget(session_example.SessionScopeApp(scope: scope));
      expect(find.text('Signed out'), findsOneWidget);

      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();
      expect(find.text('Signed in: Alice'), findsOneWidget);
      expect(controller.hasActiveSession, isTrue);

      final sessionVm = controller.activeSessionScope!
          .get<session_example.SessionProfileViewModel>();
      expect(sessionVm.didDispose, isFalse);

      await tester.tap(find.text('Sign Out'));
      await tester.pumpAndSettle();
      expect(find.text('Signed out'), findsOneWidget);
      expect(controller.hasActiveSession, isFalse);
      expect(sessionVm.didDispose, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('supervisor_session_router.dart orchestrates SwitchingRouter, '
      'ScopeBoundary, DiViewModelScope, and deep-link replay', (
    WidgetTester tester,
  ) async {
    final scope = supervisor_example.createSupervisorSessionScope();
    await scope.initialize();
    addTearDown(scope.dispose);

    final coordinator = scope
        .get<supervisor_example.SessionDeepLinkCoordinator>();
    final switchingRouter = scope.get<SwitchingRouter>();

    await tester.pumpWidget(
      supervisor_example.SupervisorSessionApp(scope: scope),
    );
    await tester.pumpAndSettle();
    expect(find.text('Welcome Guest'), findsOneWidget);

    // Deferred pre-login deep link replays automatically upon signIn.
    await coordinator.openOrDeferUri(Uri.parse('/inbox'));
    expect(coordinator.pendingUri?.path, '/inbox');

    final session = await coordinator.signIn('Alice');
    await tester.pumpAndSettle();
    expect(find.text('Inbox: Alice'), findsOneWidget);

    final sessionRouter = session
        .get<supervisor_example.SupervisorSessionRouter>();
    expect(sessionRouter.isDisposed, isFalse);

    // Pop inbox to reveal dashboard wrapped in ScopeBoundary.
    await switchingRouter.pop();
    await tester.pumpAndSettle();
    expect(find.text('Session: Alice'), findsOneWidget);
    expect(find.text('Dashboard: Alice'), findsOneWidget);

    await tester.tap(find.text('Open Member Alert'));
    await tester.pumpAndSettle();
    expect(find.text('Alert: Security Check'), findsOneWidget);

    final signingOut = coordinator.signOut();
    await tester.pumpAndSettle();
    await signingOut;
    expect(find.text('Welcome Guest'), findsOneWidget);
    expect(sessionRouter.isDisposed, isTrue);
    expect(session.isDisposed, isTrue);

    await coordinator.signIn('Bob');
    await tester.pumpAndSettle();
    expect(find.text('Dashboard: Bob'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
