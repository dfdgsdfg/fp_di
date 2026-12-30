import 'dart:async';

import 'package:flutter/widgets.dart';

import '../router/contract.dart';

/// Tracks routes through their exit transitions and widget unmount.
final class RouteExitTracker extends NavigatorObserver
    implements RouteExitObserver {
  final _mounted = <Route<dynamic>>{};
  final _exiting = <Route<dynamic>>{};
  final _attachedToNavigator = <Route<dynamic>>{};
  final _waiters = <_ExitWaiter>{};
  Completer<void>? _settled;
  Timer? _poll;
  bool _disposed = false;

  bool _isDetachedFromNavigator(Route<dynamic> route) =>
      _attachedToNavigator.contains(route) && route.navigator == null;

  /// Whether at least one exiting [TransitionRoute] is still mounted.
  bool get hasExitingRoute {
    _pruneDetachedExiting();
    return _exiting.isNotEmpty;
  }

  /// Completes when no exiting [TransitionRoute] remains mounted, or on
  /// [dispose].
  Future<void> get settled {
    if (_disposed) return Future<void>.value();
    _pruneDetachedExiting();
    if (_exiting.isEmpty) return Future<void>.value();
    return (_settled ??= Completer<void>()).future;
  }

  void _track(Route<dynamic> route) {
    if (_disposed) return;
    _mounted.removeWhere(_isDetachedFromNavigator);
    if (route.navigator != null) {
      _attachedToNavigator.add(route);
    }
    if (!_mounted.add(route)) return;
    if (route is TransitionRoute<dynamic>) {
      unawaited(
        route.completed.then<void>(
          (_) => _unmounted(route),
          onError: (Object _, StackTrace _) => _unmounted(route),
        ),
      );
    }
  }

  void _unmounted(Route<dynamic> route) {
    if (_disposed) return;
    _mounted.remove(route);
    _attachedToNavigator.remove(route);
    _finishExiting(route);
    _checkWaiters();
  }

  void _finishExiting(Route<dynamic> route) {
    if (_disposed) return;
    _exiting.remove(route);
    if (_exiting.isNotEmpty) return;
    final settled = _settled;
    _settled = null;
    if (settled != null && !settled.isCompleted) {
      settled.complete();
    }
  }

  void _pruneDetachedExiting() {
    if (_exiting.isEmpty) return;
    _exiting.removeWhere((route) {
      final detached = _isDetachedFromNavigator(route);
      if (detached) _attachedToNavigator.remove(route);
      return detached;
    });
    if (_exiting.isNotEmpty) return;
    final settled = _settled;
    _settled = null;
    if (settled != null && !settled.isCompleted) {
      settled.complete();
    }
  }

  void _checkWaiters() {
    if (_disposed) return;
    // Plain routes and whole-Navigator disposal have no completion callback.
    _mounted.removeWhere((route) {
      final detached = _isDetachedFromNavigator(route);
      if (detached) _attachedToNavigator.remove(route);
      return detached;
    });
    _pruneDetachedExiting();
    if (_waiters.isEmpty) return;
    for (final waiter in _waiters.toList()) {
      try {
        if (!_mounted.any(waiter.matcher)) _finish(waiter, true);
      } catch (error, stackTrace) {
        _finish(waiter, false);
        Zone.current.handleUncaughtError(error, stackTrace);
      }
    }
  }

  void _finish(_ExitWaiter waiter, bool exited) {
    _waiters.remove(waiter);
    waiter.finish(exited);
    if (_waiters.isEmpty) {
      _poll?.cancel();
      _poll = null;
    }
  }

  void _exitingRoute(Route<dynamic> route) {
    if (_disposed) return;
    if (route.navigator != null) {
      _attachedToNavigator.add(route);
    }
    // TransitionRoute.completed resolves after its overlay entries unmount.
    if (route is! TransitionRoute<dynamic>) {
      scheduleMicrotask(_checkWaiters);
      return;
    }
    if (!_exiting.add(route)) return;
    // Attach completion listener even if the route exited without a prior
    // didPush on this observer (e.g. observer attached mid-session).
    if (!_mounted.contains(route)) {
      unawaited(
        route.completed.then<void>(
          (_) => _unmounted(route),
          onError: (Object _, StackTrace _) => _unmounted(route),
        ),
      );
    }
  }

  /// Waits until no mounted route satisfies [predicate], or [timeout] elapses.
  ///
  /// Returns `true` if matching routes unmounted before [timeout], or `false`
  /// on timeout or after [dispose].
  @override
  Future<bool> waitForExit(
    bool Function(Route<dynamic>) predicate, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) {
    if (_disposed) return Future<bool>.value(false);
    _checkWaiters();
    if (!_mounted.any(predicate)) return Future<bool>.value(true);
    final waiter = _ExitWaiter(predicate);
    _waiters.add(waiter);
    waiter.timer = Timer(timeout, () {
      if (_disposed) return;
      _checkWaiters();
      _finish(waiter, false);
    });
    // Bound polling to active waits. Timers work without background frames.
    _poll ??= Timer.periodic(
      const Duration(milliseconds: 10),
      (_) => _checkWaiters(),
    );
    return waiter.done.future;
  }

  /// Cancels active exit timers, settles pending waiters with `false`, and
  /// releases tracked route references.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _poll?.cancel();
    _poll = null;
    for (final waiter in _waiters.toList()) {
      waiter.finish(false);
    }
    _waiters.clear();
    _mounted.clear();
    _exiting.clear();
    _attachedToNavigator.clear();
    final settled = _settled;
    _settled = null;
    if (settled != null && !settled.isCompleted) {
      settled.complete();
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _track(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _exitingRoute(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _exitingRoute(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _track(newRoute);
    if (oldRoute != null) _exitingRoute(oldRoute);
  }
}

final class _ExitWaiter {
  _ExitWaiter(this.matcher);
  final bool Function(Route<dynamic>) matcher;
  final done = Completer<bool>();
  Timer? timer;
  void finish(bool exited) {
    if (done.isCompleted) return;
    timer?.cancel();
    timer = null;
    done.complete(exited);
  }
}
