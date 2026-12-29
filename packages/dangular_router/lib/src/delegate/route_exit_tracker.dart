import 'dart:async';

import 'package:flutter/widgets.dart';

import '../router/contract.dart';

/// Tracks routes through their exit transitions and widget unmount.
final class RouteExitTracker extends NavigatorObserver
    implements RouteExitObserver {
  final _mounted = <Route<dynamic>>{};
  final _waiters = <_ExitWaiter>{};
  Timer? _poll;
  bool _disposed = false;

  void _track(Route<dynamic> route) {
    if (_disposed) return;
    _mounted.removeWhere((candidate) => candidate.navigator == null);
    _mounted.add(route);
    if (route is TransitionRoute<dynamic>) {
      unawaited(route.completed.then((_) => _unmounted(route)));
    }
  }

  void _unmounted(Route<dynamic> route) {
    if (_disposed) return;
    _mounted.remove(route);
    _checkWaiters();
  }

  void _checkWaiters() {
    if (_disposed) return;
    // Plain routes and whole-Navigator disposal have no completion callback.
    _mounted.removeWhere((route) => route.navigator == null);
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

  void _exiting(Route<dynamic> route) {
    if (_disposed) return;
    // TransitionRoute.completed resolves after its overlay entries unmount.
    if (route is TransitionRoute<dynamic>) return;
    scheduleMicrotask(_checkWaiters);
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
    timer = null;
    done.complete(exited);
  }
}
