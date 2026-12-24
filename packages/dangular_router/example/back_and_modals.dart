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

  /// Initial boot route key.
  static const bootHome = ModalsRouteKey._(
    ValueIdentityKey<String>('boot-home'),
  );
}

/// Home route launching editor, declarative modal, PopupMenu, and stray tests.
final class ModalsHomeRoute extends NavigationRoute {
  /// Creates a [ModalsHomeRoute].
  ModalsHomeRoute(this.runtime);

  /// Owning runtime.
  final BackAndModalsRuntime runtime;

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
    child: _ModalsHomeView(runtime: runtime),
  );
}

/// Editor route guarded by [PopScope] when unsaved edits exist.
final class ProtectedEditorRoute extends NavigationRoute {
  /// Creates a [ProtectedEditorRoute].
  ProtectedEditorRoute(this.runtime);

  /// Owning runtime.
  final BackAndModalsRuntime runtime;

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
    child: _ProtectedEditorView(runtime: runtime),
  );
}

/// Declarative modal route extending [ModalNavigationRoute] so
/// [StrayModalRouteDetector] recognizes it as router-owned.
final class ConfirmModalRoute extends ModalNavigationRoute<void> {
  /// Creates a [ConfirmModalRoute].
  ConfirmModalRoute(this.runtime);

  /// Owning runtime.
  final BackAndModalsRuntime runtime;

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
                  onPressed: () => unawaited(runtime.router.pop()),
                  child: const Text('Close Modal'),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Holds [RouterStateMachine], [NavigationRouterDelegate], and
/// [StrayModalRouteDetector] for the 3-tier back & modal example.
final class BackAndModalsRuntime {
  BackAndModalsRuntime._({
    required this.router,
    required this.detector,
    required this.delegate,
    required this.bannerVisible,
    required this.blockedAttempts,
    required this.strayDetections,
  });

  /// Router state machine.
  final RouterStateMachine router;

  /// Observer detecting unauthorized `showDialog` calls on the page Navigator.
  final StrayModalRouteDetector detector;

  /// Delegate coordinating 3-tier system back and Navigator pages.
  final NavigationRouterDelegate delegate;

  /// Simulated Tier-1 in-app banner state cleared by `onSystemBack`.
  final ValueNotifier<bool> bannerVisible;

  /// Counter incremented whenever [PopScope] blocks a back attempt.
  final ValueNotifier<int> blockedAttempts;

  /// Routes flagged as unauthorized popups by [detector].
  final List<Route<dynamic>> strayDetections;

  /// Creates and initializes a [BackAndModalsRuntime].
  static Future<BackAndModalsRuntime> create() async {
    final stray = <Route<dynamic>>[];
    final banner = ValueNotifier<bool>(false);
    final blocked = ValueNotifier<int>(0);
    late final BackAndModalsRuntime runtime;

    final detector = StrayModalRouteDetector(
      assertInDebug: false,
      onStrayModalDetected: stray.add,
    );
    final router = RouterStateMachine(
      initialRoutes: [_DeferredModalsHome(() => runtime)],
    );
    router.onSystemBack = () async {
      if (banner.value) {
        banner.value = false;
        return true;
      }
      return false;
    };
    final delegate = NavigationRouterDelegate(
      router: router,
      observers: [detector],
    );
    runtime = BackAndModalsRuntime._(
      router: router,
      detector: detector,
      delegate: delegate,
      bannerVisible: banner,
      blockedAttempts: blocked,
      strayDetections: stray,
    );
    await router.init();
    await router.setStack([ModalsHomeRoute(runtime)]);
    return runtime;
  }

  /// Releases router, delegate, and notifiers.
  Future<void> dispose() async {
    delegate.dispose();
    await router.dispose();
    bannerVisible.dispose();
    blockedAttempts.dispose();
  }
}

final class _DeferredModalsHome extends NavigationRoute {
  _DeferredModalsHome(this.readRuntime);
  final BackAndModalsRuntime Function() readRuntime;

  @override
  ModalsRouteKey get key => ModalsRouteKey.bootHome;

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
    child: _ModalsHomeView(runtime: readRuntime()),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = await BackAndModalsRuntime.create();
  runApp(BackAndModalsApp(runtime: runtime));
}

/// Root Flutter widget demonstrating 3-tier back handling and modal safety.
final class BackAndModalsApp extends StatelessWidget {
  /// Creates a [BackAndModalsApp].
  const BackAndModalsApp({super.key, required this.runtime});

  /// Owning runtime.
  final BackAndModalsRuntime runtime;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      routerDelegate: runtime.delegate,
    );
  }
}

final class _ModalsHomeView extends StatelessWidget {
  const _ModalsHomeView({required this.runtime});
  final BackAndModalsRuntime runtime;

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
              valueListenable: runtime.bannerVisible,
              builder: (_, visible, _) =>
                  Text(visible ? 'Banner: ON' : 'Banner: OFF'),
            ),
            ElevatedButton(
              onPressed: () => runtime.bannerVisible.value = true,
              child: const Text('Show Tier-1 Banner'),
            ),
            ElevatedButton(
              onPressed: () => unawaited(
                runtime.router.pushRoute(ProtectedEditorRoute(runtime)),
              ),
              child: const Text('Open Guarded Editor'),
            ),
            ElevatedButton(
              onPressed: () => unawaited(
                runtime.router.pushRoute(ConfirmModalRoute(runtime)),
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
  const _ProtectedEditorView({required this.runtime});
  final BackAndModalsRuntime runtime;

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
          widget.runtime.blockedAttempts.value++;
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Guarded Editor')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<int>(
                valueListenable: widget.runtime.blockedAttempts,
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
