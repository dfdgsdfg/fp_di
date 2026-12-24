// Full-stack Flutter session scope example using fp_di Scope composition,
// FpDiSessionRouterController, ScopeProvider.listenable, and DiViewModelScope.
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
/// when `signOut` tears down the session scope.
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

/// Declares the child session [Module] binding [SessionUser] and
/// [SessionProfileViewModel].
Module createUserSessionModule(String name) => Module(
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
);

/// Creates an uninitialized root [Scope] owning the active-scope listenable,
/// root [RouterStateMachine], and [FpDiSessionRouterController].
Scope createSessionAppScope() {
  late final Scope appScope;
  appScope = Scope(
    module: Module(
      components: <Component<dynamic>>[
        Component<ValueNotifier<Scope>>(
          dependency: Dependency<ValueNotifier<Scope>>(
            create: () => ValueNotifier<Scope>(appScope),
            dispose: (ValueNotifier<Scope> notifier) => notifier.dispose(),
          ),
        ),
        stateMachineComponent<RouterStateMachine>(
          dependency: Dependency<RouterStateMachine>(
            create: () => RouterStateMachine(
              initialRoutes: const <NavigationRoute>[_PlaceholderRoute()],
            ),
          ),
        ),
        Component<FpDiSessionRouterController>(
          dependency:
              (
                Dependency.require<ValueNotifier<Scope>>(),
                Dependency.require<RouterStateMachine>(),
              ).zip.mapN(
                (
                  ValueNotifier<Scope> scopeListenable,
                  RouterStateMachine router,
                ) => FpDiSessionRouterController(
                  appScope: appScope,
                  scopeListenable: scopeListenable,
                  rootRouter: router,
                ),
              ),
        ),
      ],
    ),
  );
  return appScope;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final scope = createSessionAppScope();
  await scope.initialize();
  runApp(SessionScopeApp(scope: scope));
}

/// Flutter app demonstrating transactional session scope switching.
final class SessionScopeApp extends StatelessWidget {
  /// Creates a [SessionScopeApp].
  const SessionScopeApp({super.key, required this.scope});

  /// Initialized root [Scope] supplying `ValueNotifier<Scope>`.
  final Scope scope;

  @override
  Widget build(BuildContext context) {
    return ScopeProvider.listenable(
      scope: scope.get<ValueNotifier<Scope>>(),
      child: const MaterialApp(home: _SessionGateView()),
    );
  }
}

final class _SessionGateView extends StatelessWidget {
  const _SessionGateView();

  @override
  Widget build(BuildContext context) {
    // Subscribes only to active Scope reference swaps.
    ScopeProvider.of(context, listenToScope: true);
    final controller = context.di<FpDiSessionRouterController>();
    if (!controller.hasActiveSession) {
      return Scaffold(
        appBar: AppBar(title: const Text('Session Scope')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text('Signed out'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => unawaited(
                  controller.openSession(createUserSessionModule('Alice')),
                ),
                child: const Text('Sign In'),
              ),
            ],
          ),
        ),
      );
    }
    return const DiViewModelScope<SessionProfileViewModel>(
      child: _SignedInProfileView(),
    );
  }
}

final class _SignedInProfileView extends StatelessWidget {
  const _SignedInProfileView();

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<SessionProfileViewModel>();
    final controller = context.di<FpDiSessionRouterController>();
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
              onPressed: () => unawaited(controller.closeSession()),
              child: const Text('Sign Out'),
            ),
          ],
        ),
      ),
    );
  }
}
