import 'dart:async';
import 'dart:collection';

import 'package:dangular_router/contract.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';

import '../navigator/contract.dart';
import '../navigator/overlay_navigator_proxy.dart';
import '../page/contract.dart';
import '../route/contract.dart';
import '../scheduler/contract.dart';
import '../scheduler/priority_overlay_scheduler.dart';
import 'contract.dart';

/// Coordinates router transitions, overlay navigation, and scheduled queues.
final class RouterOverlayMediator implements OverlayMediator {
  /// Creates a [RouterOverlayMediator] wiring [router], [overlayNavigator],
  /// and an optional [scheduler].
  ///
  /// Lifecycle policy options default to automatic dismissal at ownership
  /// boundaries and may be disabled for explicit-clear retention:
  /// - [dropActiveSchedulerOverlayOnNavigatorSwitch]: when `true` (default),
  ///   switching an `OverlayNavigatorProxy` withdraws and settles any active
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
  final _targetVisibility = Map<PageOverlayTarget, bool Function()>.identity();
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

  bool get _isOverlayNavigatorInactive {
    if (overlayNavigator.isDisposed) return true;
    final concrete = _resolveConcreteNavigator(overlayNavigator);
    if (concrete.isDisposed) return true;
    return concrete is LifecycleManageable &&
        (concrete as LifecycleManageable).isDisposing;
  }

  PatternPath<Object?>? get _currentPatternPath =>
      router.state.value.currentPatternPath;

  bool _isEntryEligible(OverlaySchedulerRoute entry) {
    if (_disposed) return false;
    switch (entry) {
      case AppOverlaySchedulerRoute(:final route):
        if (_isOverlayNavigatorInactive) {
          // Let _dispatch settle routes immediately on a disposed navigator
          // rather than stranding them in pending.
          return true;
        }
        final allowed = route.allowedRoutes;
        if (allowed == null) return true;
        final currentPath = _currentPatternPath;
        return currentPath != null && allowed.contains(currentPath);
      case PageOverlaySchedulerRoute(:final target):
        if (!_targets.contains(target) || !target.isAlive) {
          // Let _dispatch immediately settle routes for unregistered/dead
          // targets rather than stranding them in pending forever.
          return true;
        }
        final check = _targetVisibility[target];
        return check == null || check();
    }
  }

  OverlayMediatorSnapshot _buildSnapshot() {
    final navInactive = _isOverlayNavigatorInactive;
    final overlayState = overlayNavigator.currentState;
    final visible = navInactive
        ? const <OverlayRoute<dynamic>>[]
        : overlayState.paintStack.where((r) => !r.isDismissed).toList();
    final schedulerState = scheduler?.state.value;
    return OverlayMediatorSnapshot(
      isInitialized: _initialized,
      isDisposed: _disposed,
      currentPatternPath: overlayState.currentPatternPath,
      overlayStackLength: navInactive
          ? 0
          : overlayState.stack.where((r) => !r.isDismissed).length,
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
  void registerPageTarget(
    PageOverlayTarget target, {
    bool Function()? isVisible,
  }) {
    if (_disposed) return;
    final added = _targets.add(target);
    if (isVisible != null) {
      _targetVisibility[target] = isVisible;
    } else {
      _targetVisibility.remove(target);
    }
    if (added) {
      _emitSnapshot();
    }
    final queue = scheduler;
    if (_initialized && queue is PriorityOverlayScheduler) {
      queue.evaluate();
    }
  }

  @override
  void unregisterPageTarget(PageOverlayTarget target) {
    final removed = _targets.remove(target);
    _targetVisibility.remove(target);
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
    try {
      var previous = router.state.value;
      overlayNavigator.add(
        RouteChangedOverlayEvent(previous.currentPatternPath),
      );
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
          _pruneDeadTargets();
          final targetsToClear = _targets.toList();
          final targetSet = HashSet<PageOverlayTarget>.identity()
            ..addAll(targetsToClear);
          final nextPath = next.currentPatternPath;
          final queue = scheduler;
          if (queue != null &&
              (dropHiddenSchedulerOverlayOnRouteChange ||
                  (dropPendingPageOverlaysOnRouteChange &&
                      targetsToClear.isNotEmpty))) {
            queue.removeWhere((entry) {
              if (dropHiddenSchedulerOverlayOnRouteChange &&
                  entry is AppOverlaySchedulerRoute) {
                final allowed = entry.route.allowedRoutes;
                if (allowed != null && !allowed.contains(nextPath)) {
                  return true;
                }
              }
              if (dropPendingPageOverlaysOnRouteChange &&
                  entry is PageOverlaySchedulerRoute &&
                  targetSet.contains(entry.target)) {
                return true;
              }
              return false;
            }, includeActive: true);
          }
          for (final target in targetsToClear) {
            if (target.isAlive) {
              target.popAllPageOverlays();
            }
          }
          if (queue is PriorityOverlayScheduler) {
            queue.evaluate();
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
        if (queue is PriorityOverlayScheduler) {
          queue.setDispatchFilter(_isEntryEligible);
        }
        _dispatch(queue.state.value.active);
      }
      _initialized = true;
      _emitSnapshot();
    } catch (_) {
      _unlistenScheduler?.call();
      _unlistenScheduler = null;
      _unlistenRouter?.call();
      _unlistenRouter = null;
      _unlistenOverlay?.call();
      _unlistenOverlay = null;
      final queue = scheduler;
      if (queue is PriorityOverlayScheduler) {
        queue.setDispatchFilter(null);
      }
      _clearRegisteredBackHandler();
      rethrow;
    }
  }

  void _pruneDeadTargets() {
    final dead = <PageOverlayTarget>[];
    for (final target in _targets) {
      if (!target.isAlive) {
        dead.add(target);
      }
    }
    for (final target in dead) {
      _targets.remove(target);
      _targetVisibility.remove(target);
    }
  }

  void _clearRegisteredBackHandler() {
    final registered = _registeredBackHandler;
    _registeredBackHandler = null;
    if (registered == null) return;
    final backRouter = router;
    if (backRouter is OwnedSystemBackHandleable) {
      (backRouter as OwnedSystemBackHandleable).clearOnSystemBack(registered);
    } else if (backRouter is SystemBackHandleable &&
        identical(
          (backRouter as SystemBackHandleable).onSystemBack,
          registered,
        )) {
      (backRouter as SystemBackHandleable).onSystemBack = null;
    }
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
    while (current is OverlayNavigatorProxy) {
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
        final allowed = route.allowedRoutes;
        final currentPath = _currentPatternPath;
        if (dropHiddenSchedulerOverlayOnRouteChange &&
            allowed != null &&
            (currentPath == null || !allowed.contains(currentPath))) {
          route.onDismiss(null);
          return;
        }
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
    if (_disposed || _isOverlayNavigatorInactive) return false;
    final paintStack = overlayNavigator.currentState.paintStack;
    OverlayRoute<dynamic>? topBarrier;
    for (var i = paintStack.length - 1; i >= 0; i--) {
      final candidate = paintStack[i];
      if (!candidate.isDismissed && candidate.hasBarrier) {
        topBarrier = candidate;
        break;
      }
    }
    if (topBarrier == null) return false;
    if (topBarrier.isUserDismissible) {
      overlayNavigator.add(
        PopOverlayEvent(
          key: topBarrier.key,
          result: topBarrier.userDismissResult,
        ),
      );
    }
    return true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _clearRegisteredBackHandler();
    _unlistenRouter?.call();
    _unlistenOverlay?.call();
    _unlistenScheduler?.call();
    final queue = scheduler;
    if (queue is PriorityOverlayScheduler) {
      queue.setDispatchFilter(null);
    }
    _withdraw(_dispatched, dispatchedAppNavigator: _dispatchedAppNavigator);
    scheduler?.clear();
    _targets.clear();
    _targetVisibility.clear();
    _dispatched = null;
    _dispatchedAppNavigator = null;
    _emitSnapshot();
    _snapshotClosed = true;
    _snapshotEmitter.close();
  }
}
