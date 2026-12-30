import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

import '../resolver/contract.dart';
import '../route/contract.dart';
import '../router/contract.dart';
import 'route_transition.dart';

/// Flutter [RouterDelegate] synchronizing a [NavigationRouter] with
/// [Navigator].
final class NavigationRouterDelegate extends RouterDelegate<String>
    with ChangeNotifier {
  /// Creates a [NavigationRouterDelegate] attached to [router].
  NavigationRouterDelegate({
    required this.router,
    this.entryType,
    this.enableWebUrlSync = false,
    GlobalKey<NavigatorState>? navigatorKey,
    List<NavigatorObserver> observers = const [],
    this.pageDecorator,
    this.onTransition,
    this.onRootBack,
    FutureOr<void> Function(String configuration)? onNewRoutePath,
    this.bufferPlatformRoutePaths = false,
  }) : navigatorKey = navigatorKey ?? GlobalKey<NavigatorState>(),
       _onNewRoutePath = onNewRoutePath,
       observers = List.unmodifiable(observers) {
    _resolvedObservers = onTransition == null
        ? this.observers
        : List<NavigatorObserver>.unmodifiable([
            _TransitionNavigatorObserver(this),
            ...this.observers,
          ]);
    _unlisten = router.state.listen((_) => _stateChanged());
  }

  /// Router contract whose route stack drives the [Navigator].
  final NavigationRouter router;

  /// Optional entry-point metadata forwarded to raw path resolution events.
  final Object? entryType;

  /// Whether [currentConfiguration] reports the active route path for URL sync.
  final bool enableWebUrlSync;

  /// Key attached to the managed [Navigator].
  final GlobalKey<NavigatorState> navigatorKey;

  /// Observers attached to the managed [Navigator].
  final List<NavigatorObserver> observers;

  /// Optional wrapper decorating newly constructed [Page] objects.
  final Page<dynamic> Function(NavigationRoute route, Page<dynamic> page)?
  pageDecorator;

  /// Optional callback notified on Navigator push, pop, remove, and replace.
  final void Function(RouteTransition transition)? onTransition;

  late final List<NavigatorObserver> _resolvedObservers;
  final _pages = <IdentityKey, Page<dynamic>>{};
  final _routeByPage = Map<Page<dynamic>, NavigationRoute>.identity();
  final _mountedPages = Set<Page<dynamic>>.identity();
  final List<String> _pendingRoutePaths = <String>[];
  final List<String> _pendingInitRoutePaths = <String>[];
  bool _replayingInitRoutePaths = false;
  void Function()? _unlisten;
  List<NavigationRoute>? _cachedStack;
  int _cachedScopeGeneration = -1;
  IdentityKey? _cachedPageIdentityPrefix;
  List<Page<dynamic>>? _cachedPages;
  bool _navigatorCanHandleSystemBack = false;
  bool _acceptedInitialPath = false;
  bool _notificationPending = false;
  bool _disposed = false;
  FutureOr<void> Function(String configuration)? _onNewRoutePath;

  /// Number of [Page] instances currently retained for transition attribution.
  @visibleForTesting
  int get debugTransitionRouteCount => _routeByPage.length;

  /// Optional tier-4 fallback invoked when [popRoute] reaches the root of the
  /// active navigation stack without [onSystemBack], [PopScope], or
  /// [RouterState.canPop] consuming the back press.
  final Future<bool> Function()? onRootBack;

  /// Whether [setNewRoutePath] buffers incoming route configurations while
  /// [onNewRoutePath] is `null`, instead of dispatching
  /// [ResolveRawPathRouterEvent] immediately.
  final bool bufferPlatformRoutePaths;

  /// Buffered route configurations collected while
  /// [bufferPlatformRoutePaths] is `true` and [onNewRoutePath] was unset.
  List<String> get pendingRouteInformationPaths =>
      List<String>.unmodifiable(_pendingRoutePaths);

  /// Optional custom handler for incoming platform route configurations.
  ///
  /// Setting a non-null handler immediately replays and clears any
  /// [pendingRouteInformationPaths] in arrival order.
  FutureOr<void> Function(String configuration)? get onNewRoutePath =>
      _onNewRoutePath;
  set onNewRoutePath(FutureOr<void> Function(String configuration)? handler) {
    _onNewRoutePath = handler;
    if (handler != null && !_disposed) {
      final pending = <String>[
        ..._pendingRoutePaths,
        ..._pendingInitRoutePaths,
      ];
      _pendingRoutePaths.clear();
      _pendingInitRoutePaths.clear();
      if (pending.isNotEmpty) {
        _replayPendingPaths(pending, handler);
      }
    }
  }

  void _replayPendingPaths(
    List<String> pending,
    FutureOr<void> Function(String configuration) handler, [
    int startIndex = 0,
  ]) {
    for (var i = startIndex; i < pending.length; i++) {
      if (_disposed || !identical(_onNewRoutePath, handler)) return;
      try {
        final result = handler(pending[i]);
        if (result is Future<void>) {
          unawaited(
            result.then(
              (_) => _replayPendingPaths(pending, handler, i + 1),
              onError: (Object error, StackTrace stackTrace) {
                Zone.current.handleUncaughtError(error, stackTrace);
                _replayPendingPaths(pending, handler, i + 1);
              },
            ),
          );
          return;
        }
      } catch (error, stackTrace) {
        Zone.current.handleUncaughtError(error, stackTrace);
      }
    }
  }

  bool get _isAwaitingSupervisorInit {
    final Object candidate = router;
    return candidate is SupervisedRouterHost && !candidate.hasActiveRouter;
  }

  void _drainPendingInitRoutePaths() {
    if (_disposed ||
        _replayingInitRoutePaths ||
        _pendingInitRoutePaths.isEmpty ||
        _isAwaitingSupervisorInit ||
        _isRouterInactive) {
      return;
    }
    _replayingInitRoutePaths = true;
    final pending = List<String>.of(_pendingInitRoutePaths);
    _pendingInitRoutePaths.clear();
    unawaited(
      Future<void>(() async {
        try {
          for (final path in pending) {
            if (_disposed || _isRouterInactive) return;
            await setNewRoutePath(path);
          }
        } catch (error, stackTrace) {
          Zone.current.handleUncaughtError(error, stackTrace);
        } finally {
          _replayingInitRoutePaths = false;
        }
      }),
    );
  }

  void _stateChanged() {
    if (_disposed) return;
    _drainPendingInitRoutePaths();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_notificationPending) return;
      _notificationPending = true;
      scheduleMicrotask(() {
        _notificationPending = false;
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }

  @override
  String? get currentConfiguration =>
      enableWebUrlSync ? router.currentState.currentPath.toString() : null;

  @override
  Widget build(BuildContext context) {
    final state = router.currentState;
    final stack = state.stack;
    final scopeGeneration = state.scopeGeneration;
    final pageIdentityPrefix = state.pageIdentityPrefix;
    final List<Page<dynamic>> pages;
    if (identical(stack, _cachedStack) &&
        scopeGeneration == _cachedScopeGeneration &&
        pageIdentityPrefix == _cachedPageIdentityPrefix &&
        _cachedPages != null) {
      pages = _cachedPages!;
    } else {
      if (scopeGeneration != _cachedScopeGeneration ||
          pageIdentityPrefix != _cachedPageIdentityPrefix) {
        _pages.clear();
      }
      final host = router;
      final scopeDecorator = host is RoutePageDecoratorHost
          ? (host as RoutePageDecoratorHost).activePageDecorator
          : null;
      final activeKeys = <IdentityKey>{};
      final activePages = Set<Page<dynamic>>.identity();
      pages = List<Page<dynamic>>.generate(stack.length, (index) {
        final key = state.pageIdentityAt(index);
        activeKeys.add(key);
        final route = stack[index];
        final page = _pages.putIfAbsent(key, () {
          final pageKey = state.pageKeyIdentityAt(index).toLocalKey();
          final built = route.buildPage(pageKey);
          final scoped = scopeDecorator == null
              ? built
              : scopeDecorator(route, built);
          return pageDecorator?.call(route, scoped) ?? scoped;
        });
        activePages.add(page);
        if (onTransition != null) {
          _routeByPage[page] = route;
        }
        return page;
      }, growable: false);
      _pages.removeWhere((key, _) => !activeKeys.contains(key));
      if (onTransition != null) {
        // When a route updates its Page in place via Page.canUpdate (e.g. a
        // shell route changing tabs with a path-free Page.key), Flutter swaps
        // Route.settings without firing didPop/didPush. Swap the tracked
        // mounted page so the superseded Page is evicted immediately.
        if (_mountedPages.isNotEmpty) {
          final replaced = <Page<dynamic>>[];
          final replacements = <Page<dynamic>>[];
          for (final mountedPage in _mountedPages) {
            if (activePages.contains(mountedPage)) continue;
            for (final activePage in activePages) {
              if (mountedPage.canUpdate(activePage)) {
                replaced.add(mountedPage);
                replacements.add(activePage);
                break;
              }
            }
          }
          for (final oldPage in replaced) {
            _mountedPages.remove(oldPage);
          }
          _mountedPages.addAll(replacements);
        }
        if (_routeByPage.length > activePages.length) {
          _routeByPage.removeWhere(
            (page, _) =>
                !activePages.contains(page) && !_mountedPages.contains(page),
          );
        }
      }
      _cachedStack = stack;
      _cachedScopeGeneration = scopeGeneration;
      _cachedPageIdentityPrefix = pageIdentityPrefix;
      _cachedPages = pages;
    }
    return NotificationListener<NavigationNotification>(
      onNotification: (notification) {
        _navigatorCanHandleSystemBack = notification.canHandlePop;
        return false;
      },
      child: Navigator(
        key: navigatorKey,
        pages: pages,
        observers: _resolvedObservers,
        onDidRemovePage: _didRemovePage,
      ),
    );
  }

  void _didRemovePage(Page<Object?> page) {
    if (_disposed || router.isDisposed || router.isDisposing) return;
    // Declarative removals have already been evicted from the cache.
    for (final entry in _pages.entries) {
      if (identical(entry.value, page)) {
        unawaited(router.addCompletable(PopRouterEvent.forPage(entry.key)));
        return;
      }
    }
  }

  bool _isPlainRootUri(Uri? uri) =>
      uri != null && (uri.path.isEmpty || uri.path == '/') && !uri.hasQuery;

  @override
  Future<void> setInitialRoutePath(String configuration) async {
    if (_disposed || router.isDisposed || router.isDisposing) return;
    if (_acceptedInitialPath) return;
    final uri = Uri.tryParse(configuration);
    if (_isPlainRootUri(uri)) return;
    _acceptedInitialPath = true;
    await setNewRoutePath(configuration);
  }

  @override
  Future<void> setRestoredRoutePath(String configuration) async {
    if (_disposed || router.isDisposed || router.isDisposing) return;
    final uri = Uri.tryParse(configuration);
    if (_isPlainRootUri(uri)) return;
    await setNewRoutePath(configuration);
  }

  @override
  Future<void> setNewRoutePath(String configuration) async {
    if (_disposed || router.isDisposed || router.isDisposing) {
      return;
    }
    final customHandler = _onNewRoutePath;
    if (customHandler != null) {
      await customHandler(configuration);
      return;
    }
    if (bufferPlatformRoutePaths) {
      _pendingRoutePaths.add(configuration);
      return;
    }
    if (_isAwaitingSupervisorInit) {
      _pendingInitRoutePaths.add(configuration);
      return;
    }
    final uri = Uri.tryParse(configuration);
    if (uri == null) return;
    await router.addCompletable(
      ResolveRawPathRouterEvent(
        uri,
        entryType: entryType,
        mutationType: RouteStackMutationType.setStack,
      ),
    );
  }

  bool get _isRouterInactive {
    if (_disposed || router.isDisposed || router.isDisposing) return true;
    final Object candidate = router;
    if (candidate is CommandStateMachine && candidate.cancelToken.isCancelled) {
      return true;
    }
    if (candidate is SupervisedRouterHost && candidate.isCancelled) return true;
    return false;
  }

  @override
  Future<bool> popRoute() async {
    if (_isRouterInactive) return false;
    final backTarget = router;
    final handler = backTarget is SystemBackHandleable
        ? (backTarget as SystemBackHandleable).onSystemBack
        : null;
    if (handler != null && await handler()) return true;
    if (_isRouterInactive) return false;
    if (_navigatorCanHandleSystemBack &&
        await (navigatorKey.currentState?.maybePop() ??
            Future<bool>.value(false))) {
      return true;
    }
    if (_isRouterInactive) return false;
    if (router.currentState.canPop) {
      final before = router.currentState;
      await router.pop();
      if (_isRouterInactive) return false;
      final after = router.currentState;
      if (!identical(after, before) || after.length < before.length) {
        return true;
      }
    }
    final rootBackHandler = onRootBack;
    if (rootBackHandler != null && await rootBackHandler()) return true;
    return false;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _unlisten?.call();
    _unlisten = null;
    _pendingRoutePaths.clear();
    _pendingInitRoutePaths.clear();
    _onNewRoutePath = null;
    _pages.clear();
    _routeByPage.clear();
    _mountedPages.clear();
    _cachedStack = null;
    _cachedScopeGeneration = -1;
    _cachedPageIdentityPrefix = null;
    _cachedPages = null;
    _navigatorCanHandleSystemBack = false;
    super.dispose();
  }
}

final class _TransitionNavigatorObserver extends NavigatorObserver {
  _TransitionNavigatorObserver(this._delegate);

  final NavigationRouterDelegate _delegate;

  void _emit(
    RouteStackMutationType type,
    Route<dynamic>? involved,
    String reason, {
    bool evictInvolved = false,
  }) {
    final callback = _delegate.onTransition;
    final state = _delegate.router.currentState;
    final departing = _findRoute(involved, state.stack);
    if (evictInvolved) {
      final settings = involved?.settings;
      if (settings is Page<dynamic>) {
        _delegate._mountedPages.remove(settings);
        if (!_delegate._pages.values.any((p) => identical(p, settings))) {
          _delegate._routeByPage.remove(settings);
        }
      }
    }
    if (callback == null || _delegate._disposed) return;
    try {
      callback(
        RouteTransition(
          type: type,
          arriving: state.currentRoute,
          departing: departing,
          stack: state.stack,
          reason: reason,
        ),
      );
    } catch (error, stackTrace) {
      Zone.current.handleUncaughtError(error, stackTrace);
    }
  }

  NavigationRoute? _findRoute(
    Route<dynamic>? route,
    List<NavigationRoute> stack,
  ) {
    final settings = route?.settings;
    if (settings is Page<dynamic>) {
      final tracked = _delegate._routeByPage[settings];
      if (tracked != null) return tracked;
      final pageKey = settings.key?.tryToIdentityKey();
      if (pageKey != null) {
        final state = _delegate.router.currentState;
        for (var i = stack.length - 1; i >= 0; i--) {
          if (state.pageIdentityAt(i) == pageKey) {
            return stack[i];
          }
        }
      }
    }
    final name = settings?.name;
    if (name == null) return null;
    for (var i = stack.length - 1; i >= 0; i--) {
      if (stack[i].path.toString() == name ||
          stack[i].key == ValueIdentityKey<String>(name)) {
        return stack[i];
      }
    }
    return null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final settings = route.settings;
    if (settings is Page<dynamic>) {
      _delegate._mountedPages.add(settings);
    }
    _emit(
      RouteStackMutationType.push,
      previousRoute,
      'didPush: ${route.settings.name}',
    );
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _emit(
    RouteStackMutationType.pop,
    route,
    'didPop: ${route.settings.name}',
    evictInvolved: true,
  );

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _emit(
    RouteStackMutationType.pop,
    route,
    'didRemove: ${route.settings.name}',
    evictInvolved: true,
  );

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final newSettings = newRoute?.settings;
    if (newSettings is Page<dynamic>) {
      _delegate._mountedPages.add(newSettings);
    }
    _emit(
      RouteStackMutationType.replaceTop,
      oldRoute,
      'didReplace: ${newRoute?.settings.name}',
      evictInvolved: true,
    );
  }
}

/// Minimal [RouteInformationParser] forwarding [RouteInformation.uri] strings.
class PassThroughRouteInformationParser extends RouteInformationParser<String> {
  /// Creates a [PassThroughRouteInformationParser].
  const PassThroughRouteInformationParser();

  @override
  Future<String> parseRouteInformation(
    RouteInformation routeInformation,
  ) async => routeInformation.uri.toString();

  @override
  RouteInformation restoreRouteInformation(String configuration) =>
      RouteInformation(uri: Uri.parse(configuration));
}
