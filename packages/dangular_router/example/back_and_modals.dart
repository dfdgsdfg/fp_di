// Three-tier Android/system back (onSystemBack -> PopScope -> router pop),
// declarative ModalNavigationRoute dialogs, and StrayModalRouteDetector checks.
import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/material.dart';
import 'package:fp_path/fp_path.dart';

/// Zero-cost domain route key over [IdentityKey] for the back/modals example.
extension type const ModalsRouteKey._(IdentityKey _raw) implements IdentityKey {
  /// Home route key.
  static const home = ModalsRouteKey._(ValueIdentityKey<String>('home'));

  /// Guarded editor route key.
  static const editor = ModalsRouteKey._(ValueIdentityKey<String>('editor'));

  /// Confirm modal route key.
  static const confirmModal = ModalsRouteKey._(
    ValueIdentityKey<String>('confirm-modal'),
  );
}

NavigationRouter _routerOf(BuildContext context) =>
    (Router.of(context).routerDelegate as NavigationRouterDelegate).router;

/// Home route launching editor, declarative modal, PopupMenu, and stray tests.
final class ModalsHomeRoute extends NavigationRoute {
  /// Creates a [ModalsHomeRoute].
  const ModalsHomeRoute({
    required this.bannerVisible,
    required this.blockedAttempts,
  });

  /// Simulated Tier-1 in-app banner state cleared by `onSystemBack`.
  final ValueNotifier<bool> bannerVisible;

  /// Counter incremented whenever [PopScope] blocks a back attempt.
  final ValueNotifier<int> blockedAttempts;

  @override
  ModalsRouteKey get key => ModalsRouteKey.home;

  @override
  PatternPath<Object?> get patternPath => PatternPath.root;

  @override
  CanonicalPath<Object?> get path => (PatternPath.root / 'home').toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: 'modals.home',
    child: _ModalsHomeView(
      bannerVisible: bannerVisible,
      blockedAttempts: blockedAttempts,
    ),
  );
}

/// Editor route guarded by [PopScope] when unsaved edits exist.
final class ProtectedEditorRoute extends NavigationRoute {
  /// Creates a [ProtectedEditorRoute].
  const ProtectedEditorRoute({required this.blockedAttempts});

  /// Counter incremented whenever [PopScope] blocks a back attempt.
  final ValueNotifier<int> blockedAttempts;

  @override
  ModalsRouteKey get key => ModalsRouteKey.editor;

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / 'editor';

  @override
  CanonicalPath<Object?> get path =>
      (PatternPath.root / 'editor').toCanonical();

  @override
  Page<dynamic> buildPage(LocalKey pageKey) => RouterMaterialPage<void>(
    key: pageKey,
    path: path,
    patternPath: patternPath,
    patternPathName: 'modals.editor',
    child: _ProtectedEditorView(blockedAttempts: blockedAttempts),
  );
}

/// Declarative modal route extending [ModalNavigationRoute] so
/// [StrayModalRouteDetector] recognizes it as router-owned.
final class ConfirmModalRoute extends ModalNavigationRoute<void> {
  /// Creates a [ConfirmModalRoute].
  const ConfirmModalRoute();

  @override
  ModalsRouteKey get key => ModalsRouteKey.confirmModal;

  @override
  PatternPath<Object?> get patternPath => PatternPath.root / 'confirm';

  @override
  CanonicalPath<Object?> get path =>
      (PatternPath.root / 'confirm').toCanonical();

  @override
  WidgetBuilder get builder =>
      (BuildContext context) => Center(
        child: Material(
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Router-Owned Confirm Dialog'),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () => unawaited(_routerOf(context).pop()),
                  child: const Text('Close Modal'),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Creates a [RouterStateMachine] wired with a Tier-1 `onSystemBack` banner
/// dismissal handler.
RouterStateMachine createBackAndModalsRouter({
  required ValueNotifier<bool> bannerVisible,
  required ValueNotifier<int> blockedAttempts,
}) {
  final router = RouterStateMachine(
    initialRoutes: [
      ModalsHomeRoute(
        bannerVisible: bannerVisible,
        blockedAttempts: blockedAttempts,
      ),
    ],
  );
  router.onSystemBack = () async {
    if (bannerVisible.value) {
      bannerVisible.value = false;
      return true;
    }
    return false;
  };
  return router;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bannerVisible = ValueNotifier<bool>(false);
  final blockedAttempts = ValueNotifier<int>(0);
  final detector = StrayModalRouteDetector(onStrayModalDetected: (_) {});
  final router = createBackAndModalsRouter(
    bannerVisible: bannerVisible,
    blockedAttempts: blockedAttempts,
  );
  await router.init();
  final delegate = NavigationRouterDelegate(
    router: router,
    observers: [detector],
  );
  runApp(BackAndModalsApp(routerDelegate: delegate));
}

/// Root Flutter widget demonstrating 3-tier back handling and modal safety.
final class BackAndModalsApp extends StatelessWidget {
  /// Creates a [BackAndModalsApp].
  const BackAndModalsApp({super.key, required this.routerDelegate});

  /// Delegate coordinating 3-tier system back and Navigator pages.
  final NavigationRouterDelegate routerDelegate;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerDelegate: routerDelegate,
    );
  }
}

final class _ModalsHomeView extends StatelessWidget {
  const _ModalsHomeView({
    required this.bannerVisible,
    required this.blockedAttempts,
  });

  final ValueNotifier<bool> bannerVisible;
  final ValueNotifier<int> blockedAttempts;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Back & Modals'),
        actions: [
          PopupMenuButton<String>(
            itemBuilder: (_) => const [
              PopupMenuItem<String>(value: 'ok', child: Text('Menu Option')),
            ],
          ),
        ],
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: bannerVisible,
              builder: (_, visible, _) =>
                  Text(visible ? 'Banner: ON' : 'Banner: OFF'),
            ),
            ElevatedButton(
              onPressed: () => bannerVisible.value = true,
              child: const Text('Show Tier-1 Banner'),
            ),
            ElevatedButton(
              onPressed: () => unawaited(
                _routerOf(context).pushRoute(
                  ProtectedEditorRoute(blockedAttempts: blockedAttempts),
                ),
              ),
              child: const Text('Open Guarded Editor'),
            ),
            ElevatedButton(
              onPressed: () => unawaited(
                _routerOf(context).pushRoute(const ConfirmModalRoute()),
              ),
              child: const Text('Open Router Modal'),
            ),
            ElevatedButton(
              onPressed: () {
                unawaited(
                  showDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(title: Text('Stray Raw')),
                  ),
                );
              },
              child: const Text('Trigger Stray Dialog'),
            ),
          ],
        ),
      ),
    );
  }
}

final class _ProtectedEditorView extends StatefulWidget {
  const _ProtectedEditorView({required this.blockedAttempts});

  final ValueNotifier<int> blockedAttempts;

  @override
  State<_ProtectedEditorView> createState() => _ProtectedEditorViewState();
}

class _ProtectedEditorViewState extends State<_ProtectedEditorView> {
  bool _dirty = true;

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          widget.blockedAttempts.value++;
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Guarded Editor')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<int>(
                valueListenable: widget.blockedAttempts,
                builder: (_, count, _) => Text('Blocked: $count'),
              ),
              ElevatedButton(
                onPressed: () => setState(() => _dirty = false),
                child: const Text('Save Changes'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
