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

/// Coordinates a multi-phase [RouterSupervisor] driven by a
/// [StateMachinePlanKeySource] behind one stable [NavigationRouterDelegate].
final class RouterSupervisorExampleRuntime {
  RouterSupervisorExampleRuntime._({
    required this.plan,
    required this.keySource,
    required this.exitTracker,
    required this.supervisor,
    required this.delegate,
  });

  /// Creates and initializes a [RouterSupervisorExampleRuntime] starting in
  /// [AppPhase.splash].
  static Future<RouterSupervisorExampleRuntime> create() async {
    final plan = SupervisorPlan<AppPhase>(
      initial: AppPhase.splash,
      transitions: const {
        AppPhase.splash: {AppPhase.guest, AppPhase.member},
        AppPhase.guest: {AppPhase.member},
        AppPhase.member: {AppPhase.guest},
      },
    );
    final keySource = StateMachinePlanKeySource<AppPhase>(plan: plan);
    final exitTracker = RouteExitTracker();
    late final RouterSupervisorExampleRuntime runtime;

    final supervisor = RouterSupervisor<AppPhase>.fromSignal(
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
        onDispose: ({required exitTimedOut}) {
          runtime.disposedScopes.add('${phase.name}:$exitTimedOut');
        },
      ),
    );

    final delegate = NavigationRouterDelegate(
      router: supervisor,
      observers: [exitTracker],
      bufferPlatformRoutePaths: true,
      onRootBack: () async {
        runtime.rootBackCount++;
        return runtime.confirmRootExit;
      },
    );

    runtime = RouterSupervisorExampleRuntime._(
      plan: plan,
      keySource: keySource,
      exitTracker: exitTracker,
      supervisor: supervisor,
      delegate: delegate,
    );
    await supervisor.init();
    return runtime;
  }

  static RouterStateMachine _buildPhaseRouter(AppPhase phase) =>
      switch (phase) {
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

  /// Valid phase transition graph.
  final SupervisorPlan<AppPhase> plan;

  /// Guarded key source driving [supervisor].
  final StateMachinePlanKeySource<AppPhase> keySource;

  /// Exit tracker coordinating outgoing scope cleanup.
  final RouteExitTracker exitTracker;

  /// Supervisor managing the active phase's [NavigationRouter].
  final RouterSupervisor<AppPhase> supervisor;

  /// Delegate wired to `MaterialApp.router`.
  final NavigationRouterDelegate delegate;

  /// Recorded outgoing scope teardowns (`"<phase>:<exitTimedOut>"`).
  final List<String> disposedScopes = <String>[];

  /// Deep link buffered during guest/splash to apply upon member login.
  String? pendingMemberDeepLink;

  /// Count of Tier-4 `onRootBack` invocations.
  int rootBackCount = 0;

  /// Value returned by Tier-4 `onRootBack`.
  bool confirmRootExit = true;

  /// Transitions from [AppPhase.splash] to [target] and installs
  /// `onNewRoutePath` to replay any buffered cold-start deep links.
  Future<void> completeBootstrap(AppPhase target) async {
    await _transitionAndWait(target);
    delegate.onNewRoutePath = _handlePlatformRoute;
  }

  /// Transitions from guest to authenticated member session and replays any
  /// buffered [pendingMemberDeepLink].
  Future<void> signIn() async {
    await _transitionAndWait(AppPhase.member);
    final pending = pendingMemberDeepLink;
    if (pending != null) {
      pendingMemberDeepLink = null;
      await _handlePlatformRoute(pending);
    }
  }

  /// Signs out from member back to guest.
  Future<void> signOut() => _transitionAndWait(AppPhase.guest);

  Future<void> _handlePlatformRoute(String configuration) async {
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
    await pumpPhaseSwitch();
  }

  /// Waits briefly for microtasks queued by `fromSignal` transitions.
  Future<void> pumpPhaseSwitch() => Future<void>.delayed(Duration.zero);

  /// Disposes runtime resources cleanly.
  Future<void> dispose() async {
    delegate.dispose();
    exitTracker.dispose();
    await supervisor.dispose();
    keySource.dispose();
  }
}

/// Widget hosting [RouterSupervisorExampleRuntime].
final class RouterSupervisorExampleApp extends StatelessWidget {
  /// Creates a [RouterSupervisorExampleApp].
  const RouterSupervisorExampleApp({required this.runtime, super.key});

  /// Running supervisor example controller.
  final RouterSupervisorExampleRuntime runtime;

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    debugShowCheckedModeBanner: false,
    routerDelegate: runtime.delegate,
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = await RouterSupervisorExampleRuntime.create();
  runApp(RouterSupervisorExampleApp(runtime: runtime));
}
