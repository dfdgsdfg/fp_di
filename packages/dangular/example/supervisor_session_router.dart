// Full-stack supervisor-switched session router example using fp_di,
// FpDiSessionRouterController, SwitchingRouter, ScopeBoundary,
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
    required SupervisorSessionRuntime runtime,
    required super.parentCancelToken,
  }) : super(
         initialRoutes: [
           _SimpleSupervisorRoute(
             keyName: 'member-home',
             routePath: (PatternPath.root / 'dashboard').toCanonical(),
             childBuilder: (_) => _MemberDashboardScreen(runtime: runtime),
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

/// Full-stack supervisor managing root [Scope], reusable `guestRouter`,
/// [SwitchingRouter], [FpDiSessionRouterController], and pre-login deep-link
/// replay.
final class SupervisorSessionRuntime {
  SupervisorSessionRuntime._({
    required this.appScope,
    required this.scopeListenable,
    required this.guestRouter,
    required this.switchingRouter,
    required this.controller,
    required this.delegate,
  });

  /// Root application DI scope.
  final Scope appScope;

  /// Reactive scope notifier powering `ScopeProvider.listenable`.
  final ValueNotifier<Scope> scopeListenable;

  /// Unauthenticated router restored synchronously on sign-out.
  final RouterStateMachine guestRouter;

  /// Stable [SwitchingRouter] hosting guest and session routers in sequence.
  final SwitchingRouter switchingRouter;

  /// Lifecycle coordinator bridging `fp_di` [Scope] and [SwitchingRouter].
  final FpDiSessionRouterController controller;

  /// Single Flutter [NavigationRouterDelegate] observed by `MaterialApp.router`.
  final NavigationRouterDelegate delegate;

  Uri? _pendingUri;

  /// Queued pre-login URI replayed after the next [signIn].
  Uri? get pendingUri => _pendingUri;

  /// Creates and initializes a [SupervisorSessionRuntime].
  static Future<SupervisorSessionRuntime> create() async {
    final appScope = Scope();
    await appScope.initialize();
    final scopeListenable = ValueNotifier<Scope>(appScope);
    late final SupervisorSessionRuntime runtime;

    final guestRouter = RouterStateMachine(
      initialRoutes: [
        _SimpleSupervisorRoute(
          keyName: 'guest-home',
          routePath: (PatternPath.root / 'welcome').toCanonical(),
          childBuilder: (_) => _GuestWelcomeScreen(runtime: runtime),
        ),
      ],
    );
    await guestRouter.init();

    final switchingRouter = SwitchingRouter(
      initialRouter: guestRouter,
      initialScopeId: 'guest',
    );
    final controller = FpDiSessionRouterController(
      appScope: appScope,
      scopeListenable: scopeListenable,
      rootRouter: switchingRouter,
      sessionRouterResolver: (Scope s) => s.get<SupervisorSessionRouter>(),
      sessionPageDecoratorBuilder: (Scope sessionScope) => (route, page) {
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
    );
    final delegate = NavigationRouterDelegate(router: switchingRouter);

    runtime = SupervisorSessionRuntime._(
      appScope: appScope,
      scopeListenable: scopeListenable,
      guestRouter: guestRouter,
      switchingRouter: switchingRouter,
      controller: controller,
      delegate: delegate,
    );
    return runtime;
  }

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

  /// Opens an authenticated child [Scope] containing [SupervisorUser],
  /// [MemberDashboardViewModel], and [SupervisorSessionRouter], switching
  /// [switchingRouter] and replaying any pending URI.
  Future<Scope> signIn(String name) async {
    final session = await controller.openSession(
      Module(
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
                        runtime: this,
                        parentCancelToken: cancelToken,
                      ),
                ),
          ),
        ],
      ),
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

  /// Switches back to [guestRouter] and disposes the session scope and router.
  Future<void> signOut() => controller.closeSession();

  /// Releases delegate, controller, routers, and root scope resources.
  Future<void> dispose() async {
    await controller.closeSession();
    delegate.dispose();
    await switchingRouter.dispose();
    await guestRouter.dispose();
    await appScope.dispose();
    scopeListenable.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = await SupervisorSessionRuntime.create();
  runApp(SupervisorSessionApp(runtime: runtime));
}

/// Root Flutter widget demonstrating supervisor-managed session routers.
final class SupervisorSessionApp extends StatelessWidget {
  /// Creates a [SupervisorSessionApp].
  const SupervisorSessionApp({super.key, required this.runtime});

  /// Owning supervisor runtime.
  final SupervisorSessionRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return ScopeProvider.listenable(
      scope: runtime.scopeListenable,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerDelegate: runtime.delegate,
      ),
    );
  }
}

final class _GuestWelcomeScreen extends StatelessWidget {
  const _GuestWelcomeScreen({required this.runtime});
  final SupervisorSessionRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome Guest')),
      body: Center(
        child: ElevatedButton(
          onPressed: () => unawaited(runtime.signIn('Alice')),
          child: const Text('Sign In as Alice'),
        ),
      ),
    );
  }
}

final class _MemberDashboardScreen extends StatelessWidget {
  const _MemberDashboardScreen({required this.runtime});
  final SupervisorSessionRuntime runtime;

  @override
  Widget build(BuildContext context) {
    final user = context.di<SupervisorUser>();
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
                      runtime.switchingRouter.addCompletable(
                        OpenMemberAlertEvent('Security Check'),
                      ),
                    ),
                    child: const Text('Open Member Alert'),
                  ),
                  ElevatedButton(
                    onPressed: () => unawaited(runtime.signOut()),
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
