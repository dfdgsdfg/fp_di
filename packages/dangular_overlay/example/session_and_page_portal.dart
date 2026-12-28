// Session-scoped SwitchingOverlayNavigator with atomic SetStackOverlayEvent
// (preserving isPinned routes), caller-owned PageOverlayHost using
// OverlayPortal above AppBar, and RouterOverlayMediator.snapshot diagnostics.
import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/material.dart' hide OverlayRoute;
import 'package:fp_path/fp_path.dart';

/// Zero-cost domain keys for the session + page portal example.
extension type const SessionOverlayKey._(IdentityKey _raw)
    implements IdentityKey {
  /// Pinned user banner preserved across atomic `setStack` updates.
  static const pinnedAlert = SessionOverlayKey._(
    ValueIdentityKey<String>('pinned-alert'),
  );

  /// Declarative session banner replaced atomically on `setStack`.
  static const sessionBanner = SessionOverlayKey._(
    ValueIdentityKey<String>('session-banner'),
  );

  /// Page coachmark teleported above `AppBar` via `OverlayPortal`.
  static const coachmark = SessionOverlayKey._(
    ValueIdentityKey<String>('page-coachmark'),
  );
}

extension type const _PortalRouteKey._(IdentityKey _raw)
    implements IdentityKey {
  static const home = _PortalRouteKey._(ValueIdentityKey<String>('home'));
}

/// Home route hosting a caller-owned [PageOverlayHost] with `useOverlayPortal`.
final class PortalHomeRoute extends NavigationRoute {
  /// Creates a [PortalHomeRoute] bound to [pageOverlay].
  const PortalHomeRoute({required this.pageOverlay});

  /// Caller-owned page overlay state machine.
  final PageOverlayStateMachine pageOverlay;

  @override
  IdentityKey get key => _PortalRouteKey.home;

  @override
  PatternPath<()> get patternPath => PatternPath.root;

  @override
  CanonicalPath<()> get path => patternPath.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    child: Scaffold(
      appBar: AppBar(title: const Text('Portal Page')),
      body: ClipRect(
        child: PageOverlayHost(
          pageOverlay: pageOverlay,
          useOverlayPortal: true,
          child: const Center(child: Text('Portal Body')),
        ),
      ),
    ),
  );
}

/// Builds a pinned modal banner preserved by default `setStack`.
DialogOverlayRoute<void> createPinnedAlertRoute() => DialogOverlayRoute<void>(
  key: SessionOverlayKey.pinnedAlert,
  isPinned: true,
  barrierDismissible: false,
  builder: (_) => const Material(
    child: Padding(padding: EdgeInsets.all(12), child: Text('Pinned Alert')),
  ),
);

/// Builds a declarative session modal displaying [label].
DialogOverlayRoute<void> createSessionBannerRoute(String label) =>
    DialogOverlayRoute<void>(
      key: SessionOverlayKey.sessionBanner,
      builder: (_) => Material(
        child: Padding(padding: const EdgeInsets.all(12), child: Text(label)),
      ),
    );

/// Builds a page-scoped coachmark teleported above the `AppBar` via
/// `OverlayPortal`.
PageOverlayRoute<String> createCoachmarkRoute() => PageOverlayRoute<String>(
  key: SessionOverlayKey.coachmark,
  userDismissResult: 'skipped',
  builder: (BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Material(
      color: const Color(0xFF1565C0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: GestureDetector(
          onTap: () => OverlayRouteNavigator.of<String>(context).pop('got-it'),
          child: const Text(
            'Coachmark Over AppBar',
            style: TextStyle(color: Color(0xFFFFFFFF)),
          ),
        ),
      ),
    ),
  ),
);

/// Root widget pairing [OverlayHostView] (observing
/// [SwitchingOverlayNavigator]) with `MaterialApp.router`.
final class SessionPortalApp extends StatelessWidget {
  /// Creates a [SessionPortalApp].
  const SessionPortalApp({
    super.key,
    required this.switchingOverlays,
    required this.routerDelegate,
  });

  /// Stable switching proxy observed by [OverlayHostView] and mediator.
  final SwitchingOverlayNavigator switchingOverlays;

  /// Router delegate driving the inner `Navigator` and its `Overlay`.
  final NavigationRouterDelegate routerDelegate;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: OverlayHostView(
        overlayNavigator: switchingOverlays,
        child: Router<String>(routerDelegate: routerDelegate),
      ),
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final guestOverlays = OverlayNavigatorStateMachine();
  await guestOverlays.init();
  final switchingOverlays = SwitchingOverlayNavigator(
    initialNavigator: guestOverlays,
  );
  final pageOverlay = PageOverlayStateMachine();
  await pageOverlay.init();
  final router = RouterStateMachine(
    initialRoutes: <NavigationRoute>[PortalHomeRoute(pageOverlay: pageOverlay)],
  );
  await router.init();
  final mediator =
      RouterOverlayMediator(router: router, overlayNavigator: switchingOverlays)
        ..registerPageTarget(pageOverlay)
        ..initialize();
  final delegate = NavigationRouterDelegate(router: router);

  mediator.snapshot;
  runApp(
    SessionPortalApp(
      switchingOverlays: switchingOverlays,
      routerDelegate: delegate,
    ),
  );
}
