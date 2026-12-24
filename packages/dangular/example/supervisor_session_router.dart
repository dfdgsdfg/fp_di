// Full-stack supervisor-switched session router example using fp_di Scope
// composition, FpDiSessionRouterController, SwitchingRouter, ScopeBoundary,
// stateMachineComponent, and DiViewModelScope.
import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:flutter/material.dart';

/// Authenticated member identity published inside an active session child
/// [Scope].
final class SupervisorUser {
  /// Creates a [SupervisorUser].
  const SupervisorUser(this.name);

  /// Signed-in display name.
  final String name;
}

/// Session-scoped view model bound via [DiViewModelScope] inside member routes.
final class MemberDashboardViewModel
    extends CommandViewModel<String, Never, String> {
  /// Creates a [MemberDashboardViewModel] for [user].
  MemberDashboardViewModel({required SupervisorUser user})
    : super(initialState: 'Dashboard: ${user.name}');
}

/// Custom member-only navigation event handled by [SupervisorSessionRouter].
final class OpenMemberAlertEvent extends RouterEvent
    with CompletableEventMixin {
  /// Creates an [OpenMemberAlertEvent] with [title].
  OpenMemberAlertEvent(this.title);

  /// Alert route title.
  final String title;
}

final class _OpenMemberAlertCommand
    extends Command<RouterState, OpenMemberAlertEvent> {
  const _OpenMemberAlertCommand();

  @override
  void execute(CommandContext<RouterState, OpenMemberAlertEvent> context) {
    final title = context.event.title;
    context.emit(
      RouterState(
        stack: [
          ...context.currentState.stack,
          _SimpleSupervisorRoute(
            keyName: 'alert:$title',
            routePath: (PatternPath.root / 'alerts').toCanonical(),
            childBuilder: (_) => Scaffold(
              appBar: AppBar(title: const Text('Member Alert')),
              body: Center(child: Text('Alert: $title')),
            ),
          ),
        ],
      ),
    );
  }
}

final class _ProceedResolver implements RouteResolver<String> {
  const _ProceedResolver();

  @override
  RouteResolveResult resolve(
    RouteParseResult parseResult, {
    required String entryType,
    required RouteStackMutationType mutationType,
  }) => switch (parseResult) {
    RouteParseSuccess(:final routes) => RouteResolveProceed(
      routes,
      mutationType,
    ),
    RouteParseFailure() => const RouteResolveRejected('unmatched'),
  };
}

/// Session-owned [RouterStateMachine] managed by `fp_di` via
/// `stateMachineComponent` and automatically disposed on sign-out.
final class SupervisorSessionRouter extends RouterStateMachine {
  /// Creates a [SupervisorSessionRouter] wired with [user] and session
  /// cancellation [parentCancelToken].
  SupervisorSessionRouter({
    required this.user,
    required super.parentCancelToken,
  }) : super(
         initialRoutes: [
           _SimpleSupervisorRoute(
             keyName: 'member-home',
             routePath: (PatternPath.root / 'dashboard').toCanonical(),
             childBuilder: (_) => const _MemberDashboardScreen(),
           ),
         ],
         parser: PatternRouteParser([
           RouteDefinition<()>(
             pattern: PatternPath.root / 'inbox',
             name: 'member.inbox',
             builder: (p) => [
               _SimpleSupervisorRoute(
                 keyName: 'member-inbox',
                 routePath: p,
                 childBuilder: (_) => Scaffold(
                   appBar: AppBar(title: const Text('Inbox')),
                   body: Center(child: Text('Inbox: ${user.name}')),
                 ),
               ),
             ],
           ),
         ]),
         resolver: const _ProceedResolver(),
         extraCommands: const [_OpenMemberAlertCommand()],
       );

  /// Owning authenticated user.
  final SupervisorUser user;
}

extension type const _SupervisorRouteKey._(IdentityKey _raw)
    implements IdentityKey {
  factory _SupervisorRouteKey(String name) =>
      _SupervisorRouteKey._(ValueIdentityKey<String>(name));
}

final class _SimpleSupervisorRoute extends NavigationRoute {
  _SimpleSupervisorRoute({
    required this.keyName,
    required this.routePath,
    required this.childBuilder,
  });

  final String keyName;
  final CanonicalPath<Object?> routePath;
  final WidgetBuilder childBuilder;

  @override
  _SupervisorRouteKey get key => _SupervisorRouteKey(keyName);

  @override
  CanonicalPath<Object?> get path => routePath;

  @override
  PatternPath<Object?> get patternPath => routePath.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: routePath,
    patternPath: patternPath,
    patternPathName: keyName,
    child: Builder(builder: childBuilder),
  );
}

/// Declares the authenticated member session [Module] binding
/// [SupervisorUser], [MemberDashboardViewModel], and
/// [SupervisorSessionRouter].
Module createMemberSessionModule(String name) => Module(
  components: [
    Component<SupervisorUser>(
      dependency: Dependency(create: () => SupervisorUser(name)),
    ),
    viewModelComponent<MemberDashboardViewModel>(
      dependency: Dependency.require<SupervisorUser>().map(
        (SupervisorUser user) => MemberDashboardViewModel(user: user),
      ),
    ),
    stateMachineComponent<SupervisorSessionRouter>(
      dependency:
          (
            Dependency.require<SupervisorUser>(),
            Dependency.cancellation(),
          ).zip.mapN(
            (SupervisorUser user, CancelToken cancelToken) =>
                SupervisorSessionRouter(
                  user: user,
                  parentCancelToken: cancelToken,
                ),
          ),
    ),
  ],
);

/// Coordinates auth transitions via [controller] and replays any deferred
/// pre-login deep link through [switchingRouter].
final class SessionDeepLinkCoordinator {
  /// Creates a [SessionDeepLinkCoordinator].
  SessionDeepLinkCoordinator({
    required this.controller,
    required this.switchingRouter,
  });

  /// Lifecycle coordinator managing the child session [Scope].
  final FpDiSessionRouterController controller;

  /// Stable [SwitchingRouter] targeted once a session activates.
  final SwitchingRouter switchingRouter;

  Uri? _pendingUri;

  /// Queued pre-login URI replayed after the next [signIn].
  Uri? get pendingUri => _pendingUri;

  /// Stores [uri] until a session activates, or resolves immediately if signed
  /// in.
  Future<void> openOrDeferUri(Uri uri) async {
    if (!controller.hasActiveSession) {
      _pendingUri = uri;
      return;
    }
    await switchingRouter.addCompletable(
      ResolveRawPathRouterEvent(
        uri,
        entryType: 'deepLink',
        mutationType: RouteStackMutationType.push,
      ),
    );
  }

  /// Opens an authenticated child [Scope] for [name] and replays any buffered
  /// [pendingUri].
  Future<Scope> signIn(String name) async {
    final session = await controller.openSession(
      createMemberSessionModule(name),
    );
    final pending = _pendingUri;
    _pendingUri = null;
    if (pending != null) {
      await switchingRouter.addCompletable(
        ResolveRawPathRouterEvent(
          pending,
          entryType: 'deepLink',
          mutationType: RouteStackMutationType.push,
        ),
      );
    }
    return session;
  }

  /// Switches back to the guest router and disposes the active session scope.
  Future<void> signOut() => controller.closeSession();
}

/// Creates an uninitialized root [Scope] owning the guest router,
/// [SwitchingRouter], [FpDiSessionRouterController],
/// [SessionDeepLinkCoordinator], and [NavigationRouterDelegate].
Scope createSupervisorSessionScope() {
  late final Scope appScope;
  appScope = Scope(
    module: Module(
      components: [
        Component<ValueNotifier<Scope>>(
          dependency: Dependency<ValueNotifier<Scope>>(
            create: () => ValueNotifier<Scope>(appScope),
            dispose: (ValueNotifier<Scope> notifier) => notifier.dispose(),
          ),
        ),
        stateMachineComponent<RouterStateMachine>(
          dependency: Dependency<RouterStateMachine>(
            create: () => RouterStateMachine(
              initialRoutes: [
                _SimpleSupervisorRoute(
                  keyName: 'guest-home',
                  routePath: (PatternPath.root / 'welcome').toCanonical(),
                  childBuilder: (_) => const _GuestWelcomeScreen(),
                ),
              ],
            ),
          ),
        ),
        Component<SwitchingRouter>(
          dependency: Dependency.require<RouterStateMachine>().map(
            (RouterStateMachine guestRouter) => SwitchingRouter(
              initialRouter: guestRouter,
              initialScopeId: 'guest',
            ),
            dispose: (SwitchingRouter router) => router.dispose(),
          ),
        ),
        Component<FpDiSessionRouterController>(
          dependency:
              (
                Dependency.require<ValueNotifier<Scope>>(),
                Dependency.require<SwitchingRouter>(),
              ).zip.mapN(
                (
                  ValueNotifier<Scope> scopeListenable,
                  SwitchingRouter switchingRouter,
                ) => FpDiSessionRouterController(
                  appScope: appScope,
                  scopeListenable: scopeListenable,
                  rootRouter: switchingRouter,
                  sessionRouterResolver: (Scope s) =>
                      s.get<SupervisorSessionRouter>(),
                  sessionPageDecoratorBuilder: (Scope sessionScope) =>
                      (route, page) {
                        if (page is RouterMaterialPage<dynamic>) {
                          return page.withChild(
                            ScopeBoundary(
                              scope: sessionScope,
                              builder: (_, _, child) => child!,
                              child: page.child,
                            ),
                          );
                        }
                        return page;
                      },
                ),
              ),
        ),
        Component<SessionDeepLinkCoordinator>(
          dependency:
              (
                Dependency.require<FpDiSessionRouterController>(),
                Dependency.require<SwitchingRouter>(),
              ).zip.mapN(
                (
                  FpDiSessionRouterController controller,
                  SwitchingRouter switchingRouter,
                ) => SessionDeepLinkCoordinator(
                  controller: controller,
                  switchingRouter: switchingRouter,
                ),
              ),
        ),
        Component<NavigationRouterDelegate>(
          dependency: Dependency.require<SwitchingRouter>().map(
            (SwitchingRouter switchingRouter) =>
                NavigationRouterDelegate(router: switchingRouter),
            dispose: (NavigationRouterDelegate delegate) => delegate.dispose(),
          ),
        ),
      ],
    ),
  );
  return appScope;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final scope = createSupervisorSessionScope();
  await scope.initialize();
  runApp(SupervisorSessionApp(scope: scope));
}

/// Root Flutter widget demonstrating supervisor-managed session routers.
final class SupervisorSessionApp extends StatelessWidget {
  /// Creates a [SupervisorSessionApp].
  const SupervisorSessionApp({super.key, required this.scope});

  /// Initialized root [Scope] driving session and navigation bindings.
  final Scope scope;

  @override
  Widget build(BuildContext context) {
    return ScopeProvider.listenable(
      scope: scope.get<ValueNotifier<Scope>>(),
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerDelegate: scope.get<NavigationRouterDelegate>(),
      ),
    );
  }
}

final class _GuestWelcomeScreen extends StatelessWidget {
  const _GuestWelcomeScreen();

  @override
  Widget build(BuildContext context) {
    final coordinator = context.di<SessionDeepLinkCoordinator>();
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome Guest')),
      body: Center(
        child: ElevatedButton(
          onPressed: () => unawaited(coordinator.signIn('Alice')),
          child: const Text('Sign In as Alice'),
        ),
      ),
    );
  }
}

final class _MemberDashboardScreen extends StatelessWidget {
  const _MemberDashboardScreen();

  @override
  Widget build(BuildContext context) {
    final user = context.di<SupervisorUser>();
    final switchingRouter = context.di<SwitchingRouter>();
    final coordinator = context.di<SessionDeepLinkCoordinator>();
    return DiViewModelScope<MemberDashboardViewModel>(
      child: Builder(
        builder: (BuildContext innerContext) {
          final vm = innerContext.vmOf<MemberDashboardViewModel>();
          return Scaffold(
            appBar: AppBar(title: Text('Session: ${user.name}')),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ValueListenableBuilder<String?>(
                    valueListenable: vm.state.listenable,
                    builder: (_, label, _) => Text(label ?? ''),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () => unawaited(
                      switchingRouter.addCompletable(
                        OpenMemberAlertEvent('Security Check'),
                      ),
                    ),
                    child: const Text('Open Member Alert'),
                  ),
                  ElevatedButton(
                    onPressed: () => unawaited(coordinator.signOut()),
                    child: const Text('Sign Out'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
