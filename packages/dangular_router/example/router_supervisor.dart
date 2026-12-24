// Multi-phase supervised navigation with RouterSupervisor,
// StateMachinePlanKeySource, cold-start deep-link buffering, and 4-tier
// onRootBack fallback.
import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/material.dart';
import 'package:fp_path/fp_path.dart';

/// Application navigation lifecycle phases.
enum AppPhase {
  /// Cold-start bootstrap screen.
  splash,

  /// Unauthenticated visitor phase.
  guest,

  /// Authenticated member session phase.
  member,
}

/// Zero-cost domain route key over [IdentityKey] for supervisor phase routes.
extension type const PhaseRouteKey._(IdentityKey _raw) implements IdentityKey {
  /// Creates a [PhaseRouteKey] for [name].
  factory PhaseRouteKey(String name) =>
      PhaseRouteKey._(ValueIdentityKey<String>(name));
}

/// Simple route rendering a centered label and key.
final class PhaseLabelRoute extends NavigationRoute {
  /// Creates a [PhaseLabelRoute].
  PhaseLabelRoute({
    required String key,
    required this.label,
    required this.path,
  }) : _name = key,
       key = PhaseRouteKey(key);

  final String _name;

  @override
  final PhaseRouteKey key;

  /// Human-readable label shown inside the page.
  final String label;

  @override
  final CanonicalPath<Object?> path;

  @override
  PatternPath<Object?> get patternPath => path.toPattern();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: _name,
    child: Scaffold(body: Center(child: Text(label))),
  );
}

final class _SimpleResolver implements RouteResolver<String> {
  const _SimpleResolver();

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

/// Builds the legal phase transition graph starting at [AppPhase.splash].
SupervisorPlan<AppPhase> createAppPhasePlan() => SupervisorPlan<AppPhase>(
  initial: AppPhase.splash,
  transitions: const {
    AppPhase.splash: {AppPhase.guest, AppPhase.member},
    AppPhase.guest: {AppPhase.member},
    AppPhase.member: {AppPhase.guest},
  },
);

/// Creates an uninitialized [RouterSupervisor] driven by [keySource] and
/// [exitTracker].
RouterSupervisor<AppPhase> createPhaseRouterSupervisor({
  required StateMachinePlanKeySource<AppPhase> keySource,
  required RouteExitTracker exitTracker,
  void Function(AppPhase phase, bool exitTimedOut)? onScopeDisposed,
}) => RouterSupervisor<AppPhase>.fromSignal(
  plan: keySource.plan,
  keySignal: keySource.keySignal,
  initialRoutes: [
    PhaseLabelRoute(
      key: 'boot-placeholder',
      label: 'Booting...',
      path: PatternPath.root.literal('boot').toCanonical(),
    ),
  ],
  exitTracker: exitTracker,
  exitTimeout: const Duration(milliseconds: 500),
  factory: (phase, _) => SupervisedRouteScope(
    router: _buildPhaseRouter(phase),
    scopeId: 'phase:${phase.name}',
    pageDecorator: (_, page) {
      if (phase == AppPhase.member && page is RouterMaterialPage<dynamic>) {
        return page.withChild(
          Banner(
            message: 'MEMBER',
            location: BannerLocation.topEnd,
            child: page.child,
          ),
        );
      }
      return page;
    },
    onDispose: onScopeDisposed == null
        ? null
        : ({required exitTimedOut}) => onScopeDisposed(phase, exitTimedOut),
  ),
);

RouterStateMachine _buildPhaseRouter(AppPhase phase) => switch (phase) {
  AppPhase.splash => RouterStateMachine(
    initialRoutes: [
      PhaseLabelRoute(
        key: 'splash',
        label: 'Splash Loading',
        path: PatternPath.root.literal('splash').toCanonical(),
      ),
    ],
  ),
  AppPhase.guest => RouterStateMachine(
    initialRoutes: [
      PhaseLabelRoute(
        key: 'guest-home',
        label: 'Guest Welcome',
        path: PatternPath.root.literal('guest').toCanonical(),
      ),
    ],
  ),
  AppPhase.member => RouterStateMachine(
    initialRoutes: [
      PhaseLabelRoute(
        key: 'member-home',
        label: 'Member Home',
        path: PatternPath.root.literal('member').toCanonical(),
      ),
    ],
    parser: PatternRouteParser([
      RouteDefinition<()>(
        pattern: PatternPath.root / 'inbox',
        name: 'inbox',
        builder: (p) => [
          PhaseLabelRoute(key: 'inbox', label: 'Member Inbox', path: p),
        ],
      ),
    ]),
    resolver: const _SimpleResolver(),
  ),
};

/// Coordinates phase transitions via [keySource] and replays pre-login platform
/// deep links once [AppPhase.member] becomes active.
final class PhaseDeepLinkCoordinator {
  /// Creates a [PhaseDeepLinkCoordinator].
  PhaseDeepLinkCoordinator({required this.keySource, required this.supervisor});

  /// Guarded key source driving [supervisor].
  final StateMachinePlanKeySource<AppPhase> keySource;

  /// Supervisor hosting the active phase's [NavigationRouter].
  final RouterSupervisor<AppPhase> supervisor;

  /// Deep link buffered during guest/splash to apply upon member login.
  String? pendingMemberDeepLink;

  /// Transitions from [AppPhase.splash] to [target] and installs
  /// [handlePlatformRoute] on [delegate] to replay buffered cold-start links.
  Future<void> completeBootstrap(
    AppPhase target,
    NavigationRouterDelegate delegate,
  ) async {
    await _transitionAndWait(target);
    delegate.onNewRoutePath = handlePlatformRoute;
  }

  /// Transitions from guest to authenticated member session and replays any
  /// buffered [pendingMemberDeepLink].
  Future<void> signIn() async {
    await _transitionAndWait(AppPhase.member);
    final pending = pendingMemberDeepLink;
    if (pending != null) {
      pendingMemberDeepLink = null;
      await handlePlatformRoute(pending);
    }
  }

  /// Signs out from member back to guest.
  Future<void> signOut() => _transitionAndWait(AppPhase.guest);

  /// Dispatches [configuration] immediately during [AppPhase.member] or buffers
  /// it until [signIn].
  Future<void> handlePlatformRoute(String configuration) async {
    if (keySource.currentKey == AppPhase.member) {
      await supervisor.addCompletable(
        ResolveRawPathRouterEvent(
          Uri.parse(configuration),
          entryType: 'platform',
          mutationType: RouteStackMutationType.push,
        ),
      );
      return;
    }
    pendingMemberDeepLink = configuration;
  }

  Future<void> _transitionAndWait(AppPhase target) async {
    keySource.transitionTo(target);
    await Future<void>.delayed(Duration.zero);
  }
}

/// Widget hosting [NavigationRouterDelegate] for the supervised phase example.
final class RouterSupervisorExampleApp extends StatelessWidget {
  /// Creates a [RouterSupervisorExampleApp].
  const RouterSupervisorExampleApp({required this.routerDelegate, super.key});

  /// Delegate bound to `MaterialApp.router`.
  final NavigationRouterDelegate routerDelegate;

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    debugShowCheckedModeBanner: false,
    routerDelegate: routerDelegate,
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final keySource = StateMachinePlanKeySource<AppPhase>(
    plan: createAppPhasePlan(),
  );
  final exitTracker = RouteExitTracker();
  final supervisor = createPhaseRouterSupervisor(
    keySource: keySource,
    exitTracker: exitTracker,
  );
  await supervisor.init();

  final delegate = NavigationRouterDelegate(
    router: supervisor,
    observers: [exitTracker],
    bufferPlatformRoutePaths: true,
    onRootBack: () async => true,
  );
  runApp(RouterSupervisorExampleApp(routerDelegate: delegate));
}
