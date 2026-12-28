import 'dart:async';
import 'dart:collection';

import 'package:dangular_router/contract.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';

import '../navigator/contract.dart';
import '../navigator/switching_overlay_navigator.dart';
import '../page/contract.dart';
import '../route/contract.dart';
import '../route/overlay_routes.dart';
import '../scheduler/contract.dart';
import 'contract.dart';

/// Coordinates router transitions, overlay navigation, and scheduled queues.
class RouterOverlayMediator implements OverlayMediator {
  /// Creates a [RouterOverlayMediator] wiring [router], [overlayNavigator],
  /// and an optional [scheduler].
  ///
  /// Lifecycle policy options default to automatic dismissal at ownership
  /// boundaries and may be disabled for explicit-clear retention:
  /// - [dropActiveSchedulerOverlayOnNavigatorSwitch]: when `true` (default),
  ///   switching a `SwitchingOverlayNavigator` withdraws and settles any active
  ///   `AppOverlaySchedulerRoute` from its origin navigator and promotes the
  ///   next pending entry onto the new navigator.
  /// - [dropHiddenSchedulerOverlayOnRouteChange]: when `true` (default), a
  ///   route change withdraws an active `AppOverlaySchedulerRoute` hidden by a
  ///   non-null `allowedRoutes` filter on the new route. Routes with
  ///   `allowedRoutes == null` (session/app-scoped notices) remain active across
  ///   in-scope navigation.
  /// - [dropPendingPageOverlaysOnRouteChange]: when `true` (default), a route
  ///   change drops pending `PageOverlaySchedulerRoute` entries targeting
  ///   registered pages before popping active page overlays. When `false`,
  ///   pending page entries survive route changes until `unregisterPageTarget`
  ///   or target disposal.
  RouterOverlayMediator({
    required this.router,
    required this.overlayNavigator,
    this.scheduler,
    this.dropActiveSchedulerOverlayOnNavigatorSwitch = true,
    this.dropHiddenSchedulerOverlayOnRouteChange = true,
    this.dropPendingPageOverlaysOnRouteChange = true,
  }) {
    _snapshotEmitter = SeededStateEmitter<OverlayMediatorSnapshot>(
      initialState: _buildSnapshot(),
    );
  }

  /// Router whose route stack and system-back callbacks are observed.
  final NavigationRouter router;

  /// App-level overlay navigator updated on route changes and back presses.
  final OverlayNavigator overlayNavigator;

  /// Optional queue coordinating sequential app and page overlay routes.
  final OverlayScheduler? scheduler;

  /// Whether switching the underlying concrete navigator automatically
  /// withdraws and settles an active `AppOverlaySchedulerRoute`.
  final bool dropActiveSchedulerOverlayOnNavigatorSwitch;

  /// Whether a route change automatically withdraws an active
  /// `AppOverlaySchedulerRoute` hidden by its `allowedRoutes` filter.
  final bool dropHiddenSchedulerOverlayOnRouteChange;

  /// Whether a route change drops pending `PageOverlaySchedulerRoute` entries
  /// for registered targets in addition to popping active page overlays.
  final bool dropPendingPageOverlaysOnRouteChange;

  final _targets = HashSet<PageOverlayTarget>.identity();
  late final SeededStateEmitter<OverlayMediatorSnapshot> _snapshotEmitter;
  void Function()? _unlistenRouter;
  void Function()? _unlistenOverlay;
  void Function()? _unlistenScheduler;
  Future<bool> Function()? _registeredBackHandler;
  bool _initialized = false;
  bool _disposed = false;
  bool _snapshotClosed = false;
  OverlaySchedulerRoute? _dispatched;
  OverlayNavigator? _dispatchedAppNavigator;
  int _generation = 0;

  OverlayMediatorSnapshot _buildSnapshot() {
    final navDisposed = overlayNavigator.isDisposed;
    final overlayState = overlayNavigator.state.value;
    final visible = navDisposed
        ? const <OverlayRoute<dynamic>>[]
        : overlayState.paintStack;
    final schedulerState = scheduler?.state.value;
    return OverlayMediatorSnapshot(
      isInitialized: _initialized,
      isDisposed: _disposed,
      currentPatternPath: overlayState.currentPatternPath,
      overlayStackLength: navDisposed ? 0 : overlayState.stack.length,
      visibleOverlayCount: visible.length,
      topVisibleKey: visible.isEmpty ? null : visible.last.key,
      schedulerActiveKey: schedulerState?.active?.route.key,
      schedulerPendingCount: schedulerState?.pendingCount ?? 0,
      registeredPageTargetCount: _targets.length,
    );
  }

  void _emitSnapshot() {
    if (_snapshotClosed) return;
    final next = _buildSnapshot();
    if (next != _snapshotEmitter.value) {
      _snapshotEmitter.emit(next);
    }
  }

  @override
  OverlayMediatorSnapshot get snapshot => _buildSnapshot();

  @override
  StateSource<OverlayMediatorSnapshot> get snapshots => _snapshotEmitter;

  @override
  void registerPageTarget(PageOverlayTarget target) {
    if (_disposed) return;
    if (_targets.add(target)) {
      _emitSnapshot();
    }
  }

  @override
  void unregisterPageTarget(PageOverlayTarget target) {
    final removed = _targets.remove(target);
    scheduler?.removeWhere(
      (entry) =>
          entry is PageOverlaySchedulerRoute && identical(entry.target, target),
      includeActive: true,
    );
    if (target.isAlive) {
      target.popAllPageOverlays();
    }
    if (removed) {
      _emitSnapshot();
    }
  }

  /// The overlay navigator must be initialized before this method runs.
  @override
  void initialize() {
    if (_initialized || _disposed) return;
    _initialized = true;
    var previous = router.state.value;
    overlayNavigator.add(RouteChangedOverlayEvent(previous.currentPatternPath));
    _unlistenOverlay = overlayNavigator.state.listen((_) {
      _handleOverlayNavigatorStateChanged();
      _emitSnapshot();
    });
    _unlistenRouter = router.state.listen((next) {
      final changed =
          previous.scopeGeneration != next.scopeGeneration ||
          previous.pageIdentityPrefix != next.pageIdentityPrefix ||
          previous.stack.length != next.stack.length ||
          List.generate(
            next.stack.length,
            (i) => i,
          ).any((i) => !identical(previous.stack[i], next.stack[i]));
      previous = next;
      overlayNavigator.add(RouteChangedOverlayEvent(next.currentPatternPath));
      if (changed) {
        if (dropHiddenSchedulerOverlayOnRouteChange) {
          final active = _dispatched;
          if (active is AppOverlaySchedulerRoute) {
            final allowed = active.route.allowedRoutes;
            final nextPath = next.currentPatternPath;
            if (allowed != null && !allowed.contains(nextPath)) {
              scheduler?.removeWhere(
                (entry) => identical(entry, active),
                includeActive: true,
              );
            }
          }
        }
        final targetsToClear = _targets.toList();
        if (dropPendingPageOverlaysOnRouteChange && targetsToClear.isNotEmpty) {
          final targetSet = HashSet<PageOverlayTarget>.identity()
            ..addAll(targetsToClear);
          scheduler?.removeWhere(
            (entry) =>
                entry is PageOverlaySchedulerRoute &&
                targetSet.contains(entry.target),
            includeActive: true,
          );
        }
        for (final target in targetsToClear) {
          if (target.isAlive) {
            target.popAllPageOverlays();
          }
        }
      }
      _emitSnapshot();
    });
    final backRouter = router;
    if (backRouter is SystemBackHandleable) {
      final handler = handleSystemBack;
      _registeredBackHandler = handler;
      (backRouter as SystemBackHandleable).onSystemBack = handler;
    }
    final queue = scheduler;
    if (queue != null) {
      _unlistenScheduler = queue.state.listen((state) {
        _dispatch(state.active);
        _emitSnapshot();
      });
      _dispatch(queue.state.value.active);
    }
    _emitSnapshot();
  }

  void _handleOverlayNavigatorStateChanged() {
    if (_disposed || !dropActiveSchedulerOverlayOnNavigatorSwitch) return;
    final active = _dispatched;
    final origin = _dispatchedAppNavigator;
    if (active is! AppOverlaySchedulerRoute || origin == null) return;
    if (overlayNavigator.isDisposed) return;
    final currentConcrete = _resolveConcreteNavigator(overlayNavigator);
    if (!identical(currentConcrete, origin)) {
      scheduler?.removeWhere(
        (entry) => identical(entry, active),
        includeActive: true,
      );
    }
  }

  OverlayNavigator _resolveConcreteNavigator(OverlayNavigator navigator) {
    var current = navigator;
    while (current is SwitchingOverlayNavigator) {
      final active = current.activeNavigator;
      if (active == null) break;
      current = active;
    }
    return current;
  }

  void _dispatch(OverlaySchedulerRoute? entry) {
    if (_disposed || identical(entry, _dispatched)) return;
    final previous = _dispatched;
    final previousNavigator = _dispatchedAppNavigator;
    _dispatched = entry;
    _dispatchedAppNavigator = null;
    final generation = ++_generation;
    if (previous != null) {
      // Withdraw any superseded active route (including direct active-to-next
      // promotion during removeWhere(includeActive: true) or clear()).
      _withdraw(previous, dispatchedAppNavigator: previousNavigator);
    }
    if (entry == null) {
      return;
    }
    // Listen before pushing; replacement or debug rejection can dismiss inline.
    unawaited(
      entry.route.future.then((_) {
        if (!_disposed &&
            generation == _generation &&
            identical(scheduler?.state.value.active, entry)) {
          scheduler?.notifyActiveDismissed();
        }
      }),
    );
    switch (entry) {
      case AppOverlaySchedulerRoute(:final route):
        _dispatchedAppNavigator = _resolveConcreteNavigator(overlayNavigator);
        overlayNavigator.add(PushOverlayEvent(route));
      case PageOverlaySchedulerRoute(:final target, :final route):
        if (_targets.contains(target) && target.isAlive) {
          target.pushPageOverlay(route);
        } else {
          route.onDismiss(null);
        }
    }
  }

  void _withdraw(
    OverlaySchedulerRoute? entry, {
    OverlayNavigator? dispatchedAppNavigator,
  }) {
    switch (entry) {
      case AppOverlaySchedulerRoute(:final route):
        final target = dispatchedAppNavigator ?? overlayNavigator;
        if (!target.isDisposed &&
            target.state.value.stack.any((r) => identical(r, route))) {
          target.add(PopOverlayEvent(key: route.key));
        }
        if (!identical(target, overlayNavigator) &&
            !overlayNavigator.isDisposed &&
            overlayNavigator.state.value.stack.any(
              (r) => identical(r, route),
            )) {
          overlayNavigator.add(PopOverlayEvent(key: route.key));
        }
      case PageOverlaySchedulerRoute(:final target, :final route):
        // Avoid removing a newer page route that reused this candidate's key.
        final Object candidate = target;
        if (candidate is StateMachine<PageOverlayState, dynamic> &&
            !candidate.state.value.stack.any((r) => identical(r, route))) {
          return;
        }
        if (target.isAlive) target.popPageOverlay(route.key);
      case null:
        return;
    }
  }

  @override
  Future<bool> handleSystemBack() async {
    if (_disposed || overlayNavigator.isDisposed) return false;
    final route = overlayNavigator.state.value.topVisible;
    switch (route) {
      case DialogOverlayRoute<dynamic>():
        if (route.barrierDismissible) {
          overlayNavigator.add(
            PopOverlayEvent(key: route.key, result: route.userDismissResult),
          );
        }
        return true;
      case BottomSheetOverlayRoute<dynamic>():
        if (route.isDismissible) {
          overlayNavigator.add(
            PopOverlayEvent(key: route.key, result: route.userDismissResult),
          );
        }
        return true;
      default:
        return false;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    final backRouter = router;
    if (backRouter is SystemBackHandleable &&
        identical(
          (backRouter as SystemBackHandleable).onSystemBack,
          _registeredBackHandler,
        )) {
      (backRouter as SystemBackHandleable).onSystemBack = null;
    }
    _registeredBackHandler = null;
    _unlistenRouter?.call();
    _unlistenOverlay?.call();
    _unlistenScheduler?.call();
    _withdraw(_dispatched, dispatchedAppNavigator: _dispatchedAppNavigator);
    scheduler?.clear();
    _targets.clear();
    _dispatched = null;
    _dispatchedAppNavigator = null;
    _emitSnapshot();
    _snapshotClosed = true;
    _snapshotEmitter.close();
  }
}
