// Full-stack Flutter session scope example using FpDiSessionRouterController,
// ScopeProvider.listenable, and DiViewModelScope.
import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:flutter/material.dart' hide OverlayRoute;

/// Authenticated user bound inside an active session child [Scope].
final class SessionUser {
  /// Creates a [SessionUser].
  const SessionUser(this.name);

  /// Signed-in user display name.
  final String name;
}

/// Session-scoped view model created when a session initializes and disposed
/// when `signOut()` tears down the session scope.
final class SessionProfileViewModel
    extends CommandViewModel<String, Never, String> {
  /// Creates a [SessionProfileViewModel] for [user].
  SessionProfileViewModel({required SessionUser user})
    : super(initialState: 'Signed in: ${user.name}');

  /// Whether [onDispose] has executed.
  bool didDispose = false;

  @override
  void onDispose() {
    didDispose = true;
  }
}

extension type const _SessionRouteKey._(IdentityKey _raw)
    implements IdentityKey {
  static const root = _SessionRouteKey._(ValueIdentityKey<String>('root'));
}

final class _PlaceholderRoute extends NavigationRoute {
  const _PlaceholderRoute();

  @override
  _SessionRouteKey get key => _SessionRouteKey.root;

  @override
  PatternPath<()> get patternPath => PatternPath.root;

  @override
  CanonicalPath<()> get path => patternPath.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) =>
      const MaterialPage<void>(child: SizedBox.shrink());
}

/// Manages root `Scope`, `ValueNotifier<Scope>`, and
/// [FpDiSessionRouterController] for session login/logout flows.
final class SessionRuntime {
  SessionRuntime._({
    required this.appScope,
    required this.scopeListenable,
    required this.router,
    required this.controller,
  });

  /// Root application scope published when signed out.
  final Scope appScope;

  /// Reactive scope holder observed by `ScopeProvider.listenable`.
  final ValueNotifier<Scope> scopeListenable;

  /// Root router wrapped per active session.
  final RouterStateMachine router;

  /// Coordinates transactional child-scope opening and closing.
  final FpDiSessionRouterController controller;

  /// Creates and initializes a [SessionRuntime].
  static Future<SessionRuntime> create() async {
    final appScope = Scope();
    await appScope.initialize();
    final scopeListenable = ValueNotifier<Scope>(appScope);
    final router = RouterStateMachine(
      initialRoutes: const <NavigationRoute>[_PlaceholderRoute()],
    );
    await router.init();
    final controller = FpDiSessionRouterController(
      appScope: appScope,
      scopeListenable: scopeListenable,
      rootRouter: router,
    );
    return SessionRuntime._(
      appScope: appScope,
      scopeListenable: scopeListenable,
      router: router,
      controller: controller,
    );
  }

  /// Opens a child session scope containing [SessionUser] and
  /// [SessionProfileViewModel].
  Future<Scope> openUserSession(String name) => controller.openSession(
    Module(
      components: <Component<dynamic>>[
        Component<SessionUser>(
          dependency: Dependency<SessionUser>(create: () => SessionUser(name)),
        ),
        viewModelComponent<SessionProfileViewModel>(
          dependency: Dependency.require<SessionUser>().map(
            (SessionUser user) => SessionProfileViewModel(user: user),
          ),
        ),
      ],
    ),
  );

  /// Closes the active session scope and reverts [scopeListenable] to
  /// [appScope].
  Future<void> signOut() => controller.closeSession();

  /// Releases controller, router, root scope, and listenable resources.
  Future<void> dispose() async {
    await controller.closeSession();
    await router.dispose();
    await appScope.dispose();
    scopeListenable.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = await SessionRuntime.create();
  runApp(SessionScopeApp(runtime: runtime));
}

/// Flutter app demonstrating transactional session scope switching.
final class SessionScopeApp extends StatelessWidget {
  /// Creates a [SessionScopeApp].
  const SessionScopeApp({super.key, required this.runtime});

  /// Active [SessionRuntime] controlling session child scopes.
  final SessionRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return ScopeProvider.listenable(
      scope: runtime.scopeListenable,
      child: MaterialApp(home: _SessionGateView(runtime: runtime)),
    );
  }
}

final class _SessionGateView extends StatelessWidget {
  const _SessionGateView({required this.runtime});

  final SessionRuntime runtime;

  @override
  Widget build(BuildContext context) {
    // Subscribes only to active Scope reference swaps.
    ScopeProvider.of(context, listenToScope: true);
    if (!runtime.controller.hasActiveSession) {
      return Scaffold(
        appBar: AppBar(title: const Text('Session Scope')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text('Signed out'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => unawaited(runtime.openUserSession('Alice')),
                child: const Text('Sign In'),
              ),
            ],
          ),
        ),
      );
    }
    return DiViewModelScope<SessionProfileViewModel>(
      child: _SignedInProfileView(runtime: runtime),
    );
  }
}

final class _SignedInProfileView extends StatelessWidget {
  const _SignedInProfileView({required this.runtime});

  final SessionRuntime runtime;

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<SessionProfileViewModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('Active Session')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ValueListenableBuilder<String?>(
              valueListenable: vm.state.listenable,
              builder: (BuildContext _, String? banner, Widget? _) =>
                  Text(banner ?? ''),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => unawaited(runtime.signOut()),
              child: const Text('Sign Out'),
            ),
          ],
        ),
      ),
    );
  }
}
