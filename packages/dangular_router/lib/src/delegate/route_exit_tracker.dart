import 'dart:async';

import 'package:flutter/widgets.dart';

/// Tracks routes through their exit transitions and widget unmount.
final class RouteExitTracker extends NavigatorObserver {
  final _mounted = <Route<dynamic>>{};
  final _waiters = <_ExitWaiter>{};
  Timer? _poll;

  void _track(Route<dynamic> route) {
    _mounted.add(route);
    if (route is TransitionRoute<dynamic>) {
      unawaited(route.completed.then((_) => _unmounted(route)));
    }
  }

  void _unmounted(Route<dynamic> route) {
    _mounted.remove(route);
    _checkWaiters();
  }

  void _checkWaiters() {
    // Plain routes and whole-Navigator disposal have no completion callback.
    _mounted.removeWhere((route) => route.navigator == null);
    for (final waiter in _waiters.toList()) {
      if (!_mounted.any(waiter.matcher)) _finish(waiter, true);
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

  void _exiting(Route<dynamic> route) {
    // TransitionRoute.completed resolves after its overlay entries unmount.
    if (route is TransitionRoute<dynamic>) return;
    scheduleMicrotask(_checkWaiters);
  }

  /// Waits until no mounted route satisfies [matcher], or [timeout] elapses.
  ///
  /// Returns `true` if matching routes unmounted before [timeout], or `false`
  /// on timeout.
  Future<bool> waitForExit(
    bool Function(Route<dynamic>) matcher, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) {
    _checkWaiters();
    if (!_mounted.any(matcher)) return Future<bool>.value(true);
    final waiter = _ExitWaiter(matcher);
    _waiters.add(waiter);
    waiter.timer = Timer(timeout, () {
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

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _track(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _exiting(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _exiting(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _track(newRoute);
    if (oldRoute != null) _exiting(oldRoute);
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
    done.complete(exited);
  }
}
