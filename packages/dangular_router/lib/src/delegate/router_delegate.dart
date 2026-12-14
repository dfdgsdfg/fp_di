import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../resolver/contract.dart';
import '../route/contract.dart';
import '../router/contract.dart';

/// Flutter [RouterDelegate] synchronizing an [AppRouter] with [Navigator].
class AppRouterDelegate extends RouterDelegate<String> with ChangeNotifier {
  /// Creates an [AppRouterDelegate] attached to [router].
  AppRouterDelegate({
    required this.router,
    this.entryType,
    this.enableWebUrlSync = false,
    GlobalKey<NavigatorState>? navigatorKey,
    List<NavigatorObserver> observers = const [],
  }) : navigatorKey = navigatorKey ?? GlobalKey<NavigatorState>(),
       observers = List.unmodifiable(observers) {
    _unlisten = router.state.listen((_) => _stateChanged());
  }

  /// Router contract whose route stack drives the [Navigator].
  final AppRouter router;

  /// Optional entry-point metadata forwarded to raw path resolution events.
  final Object? entryType;

  /// Whether [currentConfiguration] reports the active route path for URL sync.
  final bool enableWebUrlSync;

  /// Key attached to the managed [Navigator].
  final GlobalKey<NavigatorState> navigatorKey;

  /// Observers attached to the managed [Navigator].
  final List<NavigatorObserver> observers;
  final _pages = <String, Page<dynamic>>{};
  void Function()? _unlisten;
  List<AppRoute>? _cachedStack;
  List<Page<dynamic>>? _cachedPages;
  bool _acceptedInitialPath = false;
  bool _notificationPending = false;
  bool _disposed = false;

  String _cacheKey(List<AppRoute> stack, int index) {
    final route = stack[index];
    return '${route.key}#$index#${route.path}';
  }

  void _stateChanged() {
    if (_disposed) return;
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
    final stack = router.currentState.stack;
    final List<Page<dynamic>> pages;
    if (identical(stack, _cachedStack) && _cachedPages != null) {
      pages = _cachedPages!;
    } else {
      final activeKeys = <String>{};
      pages = List<Page<dynamic>>.generate(stack.length, (index) {
        final key = _cacheKey(stack, index);
        activeKeys.add(key);
        return _pages.putIfAbsent(
          key,
          () => stack[index].buildPage(ValueKey<String>(key)),
        );
      }, growable: false);
      _pages.removeWhere((key, _) => !activeKeys.contains(key));
      _cachedStack = stack;
      _cachedPages = pages;
    }
    return Navigator(
      key: navigatorKey,
      pages: pages,
      observers: observers,
      onDidRemovePage: _didRemovePage,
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

  @override
  Future<void> setInitialRoutePath(String configuration) async {
    if (_disposed || router.isDisposed || router.isDisposing) return;
    if (_acceptedInitialPath || Uri.parse(configuration).path == '/') return;
    if (Uri.parse(configuration).path.isEmpty) return;
    _acceptedInitialPath = true;
    await setNewRoutePath(configuration);
  }

  @override
  Future<void> setNewRoutePath(String configuration) {
    if (_disposed || router.isDisposed || router.isDisposing) {
      return Future<void>.value();
    }
    return router.addCompletable(
      ResolveRawPathRouterEvent(
        Uri.parse(configuration),
        entryType: entryType,
        mutationType: RouteStackMutationType.setStack,
      ),
    );
  }

  @override
  Future<bool> popRoute() async {
    if (_disposed || router.isDisposed || router.isDisposing) return false;
    final backTarget = router;
    final handler = backTarget is SystemBackHandleable
        ? (backTarget as SystemBackHandleable).onSystemBack
        : null;
    if (handler != null && await handler()) return true;
    if (_disposed || router.isDisposed || router.isDisposing) return false;
    if (!router.currentState.canPop) return false;
    await router.pop();
    return true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _unlisten?.call();
    _unlisten = null;
    _pages.clear();
    _cachedStack = null;
    _cachedPages = null;
    super.dispose();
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
