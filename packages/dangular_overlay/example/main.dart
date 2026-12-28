// Declarative app overlays with typed userDismissResult, animated
// routeViewBuilder with retainExitingRoutes, OverlayNavigatorObserver,
// persistent chrome fall-through, and PriorityOverlayScheduler dedup.
import 'package:dangular_overlay/dangular_overlay.dart';
import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/material.dart' hide OverlayRoute;
import 'package:fp_path/fp_path.dart';

/// Typed result produced by the consent prompt dialog.
enum ConsentChoice {
  /// User explicitly accepted the updated policy.
  accepted,

  /// User dismissed via barrier tap or Android system back.
  later,
}

/// Zero-cost domain overlay keys over [IdentityKey].
extension type const DemoOverlayKey._(IdentityKey _raw) implements IdentityKey {
  /// Persistent mini-player bar key.
  static const miniPlayer = DemoOverlayKey._(
    ValueIdentityKey<String>('mini-player'),
  );

  /// Consent dialog key.
  static const consent = DemoOverlayKey._(ValueIdentityKey<String>('consent'));

  /// Promo bottom sheet key.
  static const promoSheet = DemoOverlayKey._(
    ValueIdentityKey<String>('promo-sheet'),
  );
}

extension type const _DemoRouteKey._(IdentityKey _raw) implements IdentityKey {
  static const home = _DemoRouteKey._(ValueIdentityKey<String>('home'));
  static const details = _DemoRouteKey._(ValueIdentityKey<String>('details'));
}

/// Home page route rendered beneath app-level overlays.
final class DemoHomeRoute extends NavigationRoute {
  /// Creates a [DemoHomeRoute].
  const DemoHomeRoute();

  @override
  IdentityKey get key => _DemoRouteKey.home;

  @override
  PatternPath<()> get patternPath => PatternPath.root;

  @override
  CanonicalPath<()> get path => patternPath.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    child: const Scaffold(body: Center(child: Text('Overlay Home'))),
  );
}

/// Secondary route demonstrating system-back fall-through over persistent bars.
final class DemoDetailsRoute extends NavigationRoute {
  /// Creates a [DemoDetailsRoute].
  const DemoDetailsRoute();

  @override
  IdentityKey get key => _DemoRouteKey.details;

  @override
  PatternPath<()> get patternPath => PatternPath.root / 'details';

  @override
  CanonicalPath<()> get path => patternPath.toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    child: const Scaffold(body: Center(child: Text('Overlay Details'))),
  );
}

/// Records lifecycle transitions emitted by [OverlayNavigatorStateMachine].
final class RecordingOverlayObserver implements OverlayNavigatorObserver {
  /// Ordered event log (`push`, `replace`, `pop` transitions).
  final List<String> events = <String>[];

  @override
  void didPush(OverlayRoute<dynamic> route) {
    events.add('push:${route.key}');
  }

  @override
  void didReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  }) {
    events.add('replace:${previousRoute.key}->${newRoute.key}');
  }

  @override
  void didPop(OverlayRoute<dynamic> route, Object? result) {
    events.add('pop:${route.key}:$result');
  }
}

/// Builds a [DialogOverlayRoute] whose barrier tap / system back resolves with
/// [ConsentChoice.later] while explicit acceptance resolves with
/// [ConsentChoice.accepted].
DialogOverlayRoute<ConsentChoice> createConsentDialogRoute({int priority = 0}) {
  return DialogOverlayRoute<ConsentChoice>(
    key: DemoOverlayKey.consent,
    priority: priority,
    userDismissResult: ConsentChoice.later,
    builder: (BuildContext context) => Material(
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('Consent Prompt'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => OverlayRouteNavigator.of<ConsentChoice>(
                context,
              ).pop(ConsentChoice.accepted),
              child: const Text('Accept Consent'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Builds a [BottomSheetOverlayRoute] with a distinct [userDismissResult].
BottomSheetOverlayRoute<String> createPromoSheetRoute({int priority = 1}) {
  return BottomSheetOverlayRoute<String>(
    key: DemoOverlayKey.promoSheet,
    priority: priority,
    userDismissResult: 'sheet-dismissed',
    builder: (BuildContext context) => Material(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('Promo Sheet'),
            ElevatedButton(
              onPressed: () =>
                  OverlayRouteNavigator.of<String>(context).pop('claimed'),
              child: const Text('Claim Offer'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Builds a non-blocking persistent mini-player bar.
PersistentOverlayRoute createMiniPlayerRoute() => PersistentOverlayRoute(
  key: DemoOverlayKey.miniPlayer,
  builder: (_) => const Align(
    alignment: Alignment.bottomCenter,
    child: ColoredBox(
      color: Color(0xFF222222),
      child: Padding(
        padding: EdgeInsets.all(8),
        child: Text(
          'MiniPlayer Bar',
          style: TextStyle(color: Color(0xFFFFFFFF)),
        ),
      ),
    ),
  ),
);

/// Custom [OverlayRouteViewBuilder] playing fade/scale entry and reverse exit
/// animations before invoking [OverlayRouteViewContext.onExitComplete].
Widget buildAnimatedOverlayRoute(
  BuildContext context,
  OverlayRouteViewContext viewContext,
) {
  final route = viewContext.route;
  if (route is PersistentOverlayRoute || route is DebugOverlayRoute) {
    if (viewContext.isExiting) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => viewContext.onExitComplete(),
      );
    }
    return Stack(children: <Widget>[viewContext.child]);
  }
  final dismissible = switch (route) {
    DialogOverlayRoute<dynamic>(:final barrierDismissible) =>
      barrierDismissible,
    BottomSheetOverlayRoute<dynamic>(:final isDismissible) => isDismissible,
    _ => false,
  };
  final alignment = route is BottomSheetOverlayRoute<dynamic>
      ? Alignment.bottomCenter
      : Alignment.center;
  return _AnimatedModalShell(
    isExiting: viewContext.isExiting,
    dismissible: dismissible,
    alignment: alignment,
    onUserDismiss: viewContext.onUserDismiss,
    onExitComplete: viewContext.onExitComplete,
    child: viewContext.child,
  );
}

final class _AnimatedModalShell extends StatefulWidget {
  const _AnimatedModalShell({
    required this.isExiting,
    required this.dismissible,
    required this.alignment,
    required this.onUserDismiss,
    required this.onExitComplete,
    required this.child,
  });

  final bool isExiting;
  final bool dismissible;
  final Alignment alignment;
  final VoidCallback onUserDismiss;
  final VoidCallback onExitComplete;
  final Widget child;

  @override
  State<_AnimatedModalShell> createState() => _AnimatedModalShellState();
}

class _AnimatedModalShellState extends State<_AnimatedModalShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
  );

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_handleStatus);
    if (widget.isExiting) {
      _controller.value = 1;
      _controller.reverse();
    } else {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(_AnimatedModalShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isExiting && widget.isExiting) {
      _controller.reverse();
    } else if (oldWidget.isExiting && !widget.isExiting) {
      _controller.forward();
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && widget.isExiting) {
      widget.onExitComplete();
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _controller,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: ModalBarrier(
              color: const Color(0x80000000),
              dismissible: widget.dismissible && !widget.isExiting,
              onDismiss: widget.dismissible && !widget.isExiting
                  ? widget.onUserDismiss
                  : null,
            ),
          ),
          Align(alignment: widget.alignment, child: widget.child),
        ],
      ),
    );
  }
}

/// Root widget composing [OverlayHostView] (with custom animated renderer) over
/// [Router].
final class OverlayShowcaseApp extends StatelessWidget {
  /// Creates an [OverlayShowcaseApp].
  const OverlayShowcaseApp({
    super.key,
    required this.overlayNavigator,
    required this.routerDelegate,
  });

  /// App-level overlay navigator observed by [OverlayHostView].
  final OverlayNavigator overlayNavigator;

  /// Flutter router delegate rendered beneath app overlays.
  final NavigationRouterDelegate routerDelegate;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: OverlayHostView(
        overlayNavigator: overlayNavigator,
        routeViewBuilder: buildAnimatedOverlayRoute,
        retainExitingRoutes: true,
        child: Router<String>(routerDelegate: routerDelegate),
      ),
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final observer = RecordingOverlayObserver();
  final overlays = OverlayNavigatorStateMachine(observers: [observer]);
  await overlays.init();
  final router = RouterStateMachine(
    initialRoutes: const <NavigationRoute>[DemoHomeRoute()],
  );
  await router.init();
  final scheduler = PriorityOverlayScheduler();
  final mediator = RouterOverlayMediator(
    router: router,
    overlayNavigator: overlays,
    scheduler: scheduler,
  )..initialize();
  final delegate = NavigationRouterDelegate(router: router);

  await overlays.push(createMiniPlayerRoute());
  scheduler.enqueue(AppOverlaySchedulerRoute(createConsentDialogRoute()));
  // Keep mediator wired for app lifetime.
  mediator.snapshot;
  runApp(
    OverlayShowcaseApp(overlayNavigator: overlays, routerDelegate: delegate),
  );
}
