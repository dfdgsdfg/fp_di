// Full-stack Flutter example imported from `package:dangular/dangular.dart`:
// fp_di Scope composition root + DiViewModelScope + CommandViewModel +
// dangular_router + dangular_overlay.
import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:flutter/material.dart' hide OverlayRoute;

/// Application configuration resolved from `fp_di`.
final class WorkspaceConfig {
  /// Creates a [WorkspaceConfig].
  const WorkspaceConfig({this.step = 1});

  /// Increment step applied by [WorkspaceViewModel].
  final int step;
}

/// Base event dispatched to [WorkspaceViewModel].
sealed class WorkspaceEvent {
  const WorkspaceEvent();

  @override
  String toString();
}

/// Increments the workspace counter up to 3.
final class IncrementWorkspace extends WorkspaceEvent {
  /// Creates an [IncrementWorkspace] event.
  const IncrementWorkspace();

  @override
  String toString() => 'increment';
}

/// Resets the workspace counter to 0.
final class ResetWorkspace extends WorkspaceEvent {
  /// Creates a [ResetWorkspace] event.
  const ResetWorkspace();

  @override
  String toString() => 'reset';
}

final class _IncrementCommand
    extends ViewCommand<int, String, IncrementWorkspace> {
  _IncrementCommand(this.step);

  final int step;

  @override
  void execute(ViewCommandContext<int, String, IncrementWorkspace> context) {
    final next = context.currentState + step;
    if (next > 3) {
      context.emitTransition(TransitionStatus.idle);
      return;
    }
    context.emitTransition(TransitionStatus.busy);
    context.emit(next);
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _ResetCommand extends ViewCommand<int, String, ResetWorkspace> {
  @override
  void execute(ViewCommandContext<int, String, ResetWorkspace> context) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(0);
    context.emitTransition(TransitionStatus.idle);
    context.emitNotification('reset');
  }
}

/// DI-managed view model managing a bounded counter (0..3).
final class WorkspaceViewModel
    extends CommandViewModel<int, String, WorkspaceEvent> {
  /// Creates a [WorkspaceViewModel] configured with [config].
  WorkspaceViewModel({this.config = const WorkspaceConfig()})
    : super(initialState: 0) {
    on(_IncrementCommand(config.step));
    on(_ResetCommand());
  }

  /// DI-injected step configuration.
  final WorkspaceConfig config;
}

/// Zero-cost domain route key over [IdentityKey] for the workspace router.
extension type const WorkspaceRouteKey._(IdentityKey _raw)
    implements IdentityKey {
  /// Home route key.
  static const home = WorkspaceRouteKey._(ValueIdentityKey<String>('home'));

  /// Detail route key.
  static const detail = WorkspaceRouteKey._(ValueIdentityKey<String>('detail'));
}

/// Zero-cost domain overlay key over [IdentityKey] for workspace dialogs.
extension type const WorkspaceOverlayKey._(IdentityKey _raw)
    implements IdentityKey {
  /// Help dialog overlay key.
  static const help = WorkspaceOverlayKey._(
    ValueIdentityKey<String>('workspace-help'),
  );
}

/// Home route hosting the DI-resolved [WorkspaceViewModel].
final class HomeRoute extends NavigationRoute {
  /// Creates a [HomeRoute].
  const HomeRoute();

  @override
  WorkspaceRouteKey get key => WorkspaceRouteKey.home;

  @override
  PatternPath<()> get patternPath => PatternPath.root / 'home';

  @override
  CanonicalPath<()> get path => patternPath.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      MaterialPage<void>(key: pageKey, child: const _HomeRouteView());
}

/// Detail route pushed above [HomeRoute].
final class DetailRoute extends NavigationRoute {
  /// Creates a [DetailRoute].
  const DetailRoute();

  @override
  WorkspaceRouteKey get key => WorkspaceRouteKey.detail;

  @override
  PatternPath<()> get patternPath => PatternPath.root / 'detail';

  @override
  CanonicalPath<()> get path => patternPath.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      MaterialPage<void>(key: pageKey, child: const _DetailRouteView());
}

/// Creates an uninitialized root [Scope] composing `WorkspaceConfig`,
/// [WorkspaceViewModel], [OverlayNavigatorStateMachine], [RouterStateMachine],
/// [RouterOverlayMediator], and [NavigationRouterDelegate].
Scope createWorkspaceScope() => Scope(
  module: Module(
    components: <Component<dynamic>>[
      Component<WorkspaceConfig>(
        dependency: Dependency<WorkspaceConfig>(
          create: () => const WorkspaceConfig(),
        ),
      ),
      viewModelComponent<WorkspaceViewModel>(
        dependency: Dependency.require<WorkspaceConfig>().map(
          (WorkspaceConfig config) => WorkspaceViewModel(config: config),
        ),
      ),
      stateMachineComponent<OverlayNavigatorStateMachine>(
        dependency: Dependency<OverlayNavigatorStateMachine>(
          create: OverlayNavigatorStateMachine.new,
        ),
      ),
      stateMachineComponent<RouterStateMachine>(
        dependency: Dependency<RouterStateMachine>(
          create: () => RouterStateMachine(
            initialRoutes: const <NavigationRoute>[HomeRoute()],
          ),
        ),
      ),
      Component<RouterOverlayMediator>(
        dependency:
            (
              Dependency.require<RouterStateMachine>(),
              Dependency.require<OverlayNavigatorStateMachine>(),
            ).zip.mapN(
              (
                RouterStateMachine router,
                OverlayNavigatorStateMachine overlayNavigator,
              ) => RouterOverlayMediator(
                router: router,
                overlayNavigator: overlayNavigator,
              )..initialize(),
              dispose: (RouterOverlayMediator mediator) => mediator.dispose(),
            ),
      ),
      Component<NavigationRouterDelegate>(
        dependency:
            (
              Dependency.require<RouterStateMachine>(),
              Dependency.require<RouterOverlayMediator>(),
            ).zip.mapN(
              (RouterStateMachine router, RouterOverlayMediator _) =>
                  NavigationRouterDelegate(router: router),
              dispose: (NavigationRouterDelegate delegate) =>
                  delegate.dispose(),
            ),
      ),
    ],
  ),
);

/// Pushes a confirmation overlay dialog above the workspace router.
Future<void> showWorkspaceHelpOverlay(OverlayNavigator overlayNavigator) =>
    overlayNavigator.push(
      DialogOverlayRoute<void>(
        key: WorkspaceOverlayKey.help,
        builder: (BuildContext dialogContext) => Center(
          child: Material(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('Workspace Overlay Dialog'),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () =>
                        OverlayRouteNavigator.of<void>(dialogContext).pop(),
                    child: const Text('Dismiss Overlay'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final scope = createWorkspaceScope();
  await scope.initialize();
  runApp(DangularWorkspaceApp(scope: scope));
}

/// Root Flutter widget composing `ScopeProvider`, `OverlayHostView`, and
/// `NavigationRouterDelegate` from an initialized [Scope].
final class DangularWorkspaceApp extends StatelessWidget {
  /// Creates a [DangularWorkspaceApp].
  const DangularWorkspaceApp({super.key, required this.scope});

  /// Initialized root [Scope] owning all workspace subsystems.
  final Scope scope;

  @override
  Widget build(BuildContext context) {
    return ScopeProvider.fixed(
      scope: scope,
      child: MaterialApp(
        home: OverlayHostView(
          overlayNavigator: scope.get<OverlayNavigatorStateMachine>(),
          child: Router<String>(
            routerDelegate: scope.get<NavigationRouterDelegate>(),
          ),
        ),
      ),
    );
  }
}

final class _HomeRouteView extends StatelessWidget {
  const _HomeRouteView();

  @override
  Widget build(BuildContext context) {
    return const DiViewModelScope<WorkspaceViewModel>(child: _HomeBody());
  }
}

final class _HomeBody extends StatelessWidget {
  const _HomeBody();

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<WorkspaceViewModel>();
    final router = context.di<RouterStateMachine>();
    final overlayNavigator = context.di<OverlayNavigatorStateMachine>();
    return Scaffold(
      appBar: AppBar(title: const Text('dangular Full-Stack Home')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ValueListenableBuilder<int?>(
              valueListenable: vm.state.listenable,
              builder: (BuildContext _, int? count, Widget? _) =>
                  Text('Count: ${count ?? 0}'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: <Widget>[
                ElevatedButton(
                  onPressed: () => vm.add(const IncrementWorkspace()),
                  child: const Text('Increment'),
                ),
                ElevatedButton(
                  onPressed: () =>
                      unawaited(showWorkspaceHelpOverlay(overlayNavigator)),
                  child: const Text('Open Overlay'),
                ),
                ElevatedButton(
                  onPressed: () =>
                      unawaited(router.pushRoute(const DetailRoute())),
                  child: const Text('Open Detail'),
                ),
                TextButton(
                  onPressed: () => vm.add(const ResetWorkspace()),
                  child: const Text('Reset'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

final class _DetailRouteView extends StatelessWidget {
  const _DetailRouteView();

  @override
  Widget build(BuildContext context) {
    final router = context.di<RouterStateMachine>();
    return Scaffold(
      appBar: AppBar(title: const Text('Workspace Detail')),
      body: Center(
        child: ElevatedButton(
          onPressed: () => unawaited(router.pop()),
          child: const Text('Back Home'),
        ),
      ),
    );
  }
}
