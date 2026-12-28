import 'dart:async';
import 'dart:collection';

import 'package:dangular_router/contract.dart';
import 'package:dangular_state_machine/contract.dart';

import '../navigator/contract.dart';
import '../page/contract.dart';
import '../route/overlay_routes.dart';
import '../scheduler/contract.dart';
import 'contract.dart';

/// Coordinates router transitions, overlay navigation, and scheduled queues.
class RouterOverlayMediator implements OverlayMediator {
  /// Creates a [RouterOverlayMediator] wiring [router], [overlayNavigator],
  /// and an optional [scheduler].
  RouterOverlayMediator({
    required this.router,
    required this.overlayNavigator,
    this.scheduler,
  });

  /// Router whose route stack and system-back callbacks are observed.
  final NavigationRouter router;

  /// App-level overlay navigator updated on route changes and back presses.
  final OverlayNavigator overlayNavigator;

  /// Optional queue coordinating sequential app and page overlay routes.
  final OverlayScheduler? scheduler;
  final _targets = HashSet<PageOverlayTarget>.identity();
  void Function()? _unlistenRouter;
  void Function()? _unlistenScheduler;
  bool _initialized = false;
  bool _disposed = false;
  OverlaySchedulerRoute? _dispatched;
  int _generation = 0;

  @override
  OverlayMediatorSnapshot get snapshot {
    final overlayState = overlayNavigator.state.value;
    final visible = overlayState.paintStack;
    final schedulerState = scheduler?.state.value;
    return OverlayMediatorSnapshot(
      isInitialized: _initialized,
      isDisposed: _disposed,
      currentPatternPath: overlayState.currentPatternPath,
      overlayStackLength: overlayState.stack.length,
      visibleOverlayCount: visible.length,
      topVisibleKey: visible.isEmpty ? null : visible.last.key,
      schedulerActiveKey: schedulerState?.active?.route.key,
      schedulerPendingCount: schedulerState?.pendingCount ?? 0,
      registeredPageTargetCount: _targets.length,
    );
  }

  @override
  void registerPageTarget(PageOverlayTarget target) {
    if (!_disposed) _targets.add(target);
  }

  @override
  void unregisterPageTarget(PageOverlayTarget target) {
    _targets.remove(target);
    target.popAllPageOverlays();
  }

  /// The overlay navigator must be initialized before this method runs.
  @override
  void initialize() {
    if (_initialized || _disposed) return;
    _initialized = true;
    var previous = router.state.value;
    overlayNavigator.add(RouteChangedOverlayEvent(previous.currentPatternPath));
    _unlistenRouter = router.state.listen((next) {
      final changed =
          previous.stack.length != next.stack.length ||
          List.generate(
            next.stack.length,
            (i) => i,
          ).any((i) => !identical(previous.stack[i], next.stack[i]));
      previous = next;
      overlayNavigator.add(RouteChangedOverlayEvent(next.currentPatternPath));
      if (changed) {
        for (final target in _targets.toList()) {
          target.popAllPageOverlays();
        }
      }
    });
    final backRouter = router;
    if (backRouter is SystemBackHandleable) {
      (backRouter as SystemBackHandleable).onSystemBack = handleSystemBack;
    }
    final queue = scheduler;
    if (queue != null) {
      _unlistenScheduler = queue.state.listen(
        (state) => _dispatch(state.active),
      );
      _dispatch(queue.state.value.active);
    }
  }

  void _dispatch(OverlaySchedulerRoute? entry) {
    if (_disposed || identical(entry, _dispatched)) return;
    final previous = _dispatched;
    _dispatched = entry;
    final generation = ++_generation;
    if (entry == null) {
      // clear() resets the slot synchronously, before a new enqueue can render.
      _withdraw(previous);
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
        overlayNavigator.add(PushOverlayEvent(route));
      case PageOverlaySchedulerRoute(:final target, :final route):
        if (_targets.contains(target) && target.isAlive) {
          target.pushPageOverlay(route);
        } else {
          route.onDismiss(null);
        }
    }
  }

  void _withdraw(OverlaySchedulerRoute? entry) {
    switch (entry) {
      case AppOverlaySchedulerRoute(:final route):
        if (overlayNavigator.state.value.stack.any(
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
    if (_disposed) return false;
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
    if (backRouter is SystemBackHandleable) {
      (backRouter as SystemBackHandleable).onSystemBack = null;
    }
    _unlistenRouter?.call();
    _unlistenScheduler?.call();
    _withdraw(_dispatched);
    scheduler?.clear();
    _targets.clear();
    _dispatched = null;
  }
}
