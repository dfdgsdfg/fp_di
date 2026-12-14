import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:temporal_prop/temporal_prop.dart';

import 'temporal_navigator_observer.dart';

/// Bridges Flutter's widget rendering phase, `AppLifecycleState`, route
/// visibility, active modal count, and post-frame callbacks into a host
/// ViewModel's [TemporalMonitor] inside `assert(...)` blocks.
final class TemporalWidgetObserver<S, N, E, ExtE, ExtN>
    with WidgetsBindingObserver {
  /// Target host object registered in [TemporalRegistry].
  final Object host;
  WidgetLifecycleSnapshot _snapshot;
  bool _attached = false;
  bool _postFrameScheduled = false;

  /// Creates a [TemporalWidgetObserver] bound to [host].
  TemporalWidgetObserver({required this.host, Object? initialParamKey})
    : _snapshot = WidgetLifecycleSnapshot(
        renderPhase: WidgetRenderPhase.unmounted,
        appLifecycle: _currentAppLifecycle(),
        routePhase: RouteLifecyclePhase.top,
        paramKey: initialParamKey,
      );

  /// Most recently recorded widget lifecycle snapshot.
  WidgetLifecycleSnapshot get snapshot => _snapshot;

  static AppLifecyclePhase _currentAppLifecycle() {
    var phase = AppLifecyclePhase.resumed;
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      final state = WidgetsBinding.instance.lifecycleState;
      phase = mapAppLifecycleState(state ?? AppLifecycleState.resumed);
      return true;
    }());
    return phase;
  }

  /// Maps Flutter's [AppLifecycleState] to [AppLifecyclePhase].
  static AppLifecyclePhase mapAppLifecycleState(AppLifecycleState state) {
    return switch (state) {
      AppLifecycleState.resumed => AppLifecyclePhase.resumed,
      AppLifecycleState.inactive => AppLifecyclePhase.inactive,
      AppLifecycleState.hidden => AppLifecyclePhase.hidden,
      AppLifecycleState.paused => AppLifecyclePhase.paused,
      AppLifecycleState.detached => AppLifecyclePhase.detached,
    };
  }

  /// Registers this observer with [WidgetsBinding] in debug/test mode only.
  void attach() {
    assert(() {
      if (!TemporalRegistry.enabled || _attached || _snapshot.isDisposed) {
        return true;
      }
      _attached = true;
      WidgetsBinding.instance.addObserver(this);
      try {
        _update(
          _snapshot.copyWith(renderPhase: WidgetRenderPhase.initState),
          label: 'widget.initState',
        );
      } catch (_) {
        _attached = false;
        WidgetsBinding.instance.removeObserver(this);
        rethrow;
      }
      return true;
    }());
  }

  /// Marks the start of a Flutter `build()` call.
  void onBuildStart() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(renderPhase: WidgetRenderPhase.building),
        label: 'widget.buildStart',
      );
      if (!_postFrameScheduled) {
        _postFrameScheduled = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _postFrameScheduled = false;
          if (!_attached || _snapshot.isDisposed) return;
          _update(
            _snapshot.copyWith(renderPhase: WidgetRenderPhase.postFrame),
            label: 'widget.postFrame',
          );
          if (!_attached || _snapshot.isDisposed) return;
          _update(
            _snapshot.copyWith(renderPhase: WidgetRenderPhase.idle),
            label: 'widget.idle',
          );
        });
      }
      return true;
    }());
  }

  /// Marks the synchronous exit of a Flutter `build()` call.
  void onBuildEnd() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      final phase =
          SchedulerBinding.instance.schedulerPhase ==
              SchedulerPhase.persistentCallbacks
          ? WidgetRenderPhase.building
          : WidgetRenderPhase.idle;
      _update(_snapshot.copyWith(renderPhase: phase), label: 'widget.buildEnd');
      return true;
    }());
  }

  /// Records a `didUpdateWidget` parameter/target change (e.g. in-place hop).
  void onDidUpdateWidget(Object? paramKey) {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(paramKey: paramKey),
        label: 'widget.didUpdateWidget($paramKey)',
      );
      return true;
    }());
  }

  /// Marks the observed widget's route as covered by another route.
  void onRouteCovered() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(routePhase: RouteLifecyclePhase.covered),
        label: 'route.covered',
      );
      return true;
    }());
  }

  /// Marks the observed widget's route as revealed on top again.
  void onRouteRevealed() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(routePhase: RouteLifecyclePhase.top),
        label: 'route.revealed',
      );
      return true;
    }());
  }

  /// Marks that the enclosing route has started popping (`didPop`) while exit
  /// animation or disposal is still pending.
  void onRoutePopping() {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(routePhase: RouteLifecyclePhase.popping),
        label: 'route.popping',
      );
      return true;
    }());
  }

  /// Updates the active overlay/modal route count observed in the navigator.
  void onModalCountChanged(int count) {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      _update(
        _snapshot.copyWith(activeModalCount: count),
        label: 'route.modals($count)',
      );
      return true;
    }());
  }

  /// Schedules [callback] via `SchedulerBinding.instance.addPostFrameCallback`
  /// and tracks in debug/test mode whether it resolves after route exit or
  /// widget disposal.
  void schedulePostFrame(VoidCallback callback) {
    var tracked = false;
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      tracked = true;
      if (_attached && !_snapshot.isDisposed) {
        _update(
          _snapshot.copyWith(
            pendingPostFrameCallbacks: _snapshot.pendingPostFrameCallbacks + 1,
          ),
          label: 'postFrame.schedule',
        );
      }
      return true;
    }());
    SchedulerBinding.instance.addPostFrameCallback((_) {
      assert(() {
        if (tracked) {
          final remaining = _snapshot.pendingPostFrameCallbacks > 0
              ? _snapshot.pendingPostFrameCallbacks - 1
              : 0;
          final firedAfterExit =
              !_attached ||
              _snapshot.isDisposed ||
              _snapshot.routePhase.isExiting;
          _update(
            _snapshot.copyWith(
              pendingPostFrameCallbacks: remaining,
              postFrameFiredAfterDispose:
                  _snapshot.postFrameFiredAfterDispose || firedAfterExit,
            ),
            label: firedAfterExit
                ? 'postFrame.firedAfterDispose'
                : 'postFrame.fire',
          );
        }
        return true;
      }());
      callback();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    assert(() {
      if (!_attached || _snapshot.isDisposed) return true;
      final mapped = mapAppLifecycleState(state);
      _update(
        _snapshot.copyWith(appLifecycle: mapped),
        label: 'appLifecycle.${mapped.name}',
      );
      return true;
    }());
  }

  /// Records widget disposal and unregisters from [WidgetsBinding].
  void detach() {
    assert(() {
      if (!_attached) return true;
      _attached = false;
      _postFrameScheduled = false;
      WidgetsBinding.instance.removeObserver(this);
      _update(
        _snapshot.copyWith(
          renderPhase: WidgetRenderPhase.disposed,
          routePhase: RouteLifecyclePhase.popped,
        ),
        label: 'widget.dispose',
      );
      return true;
    }());
  }

  void _update(WidgetLifecycleSnapshot next, {required String label}) {
    _snapshot = next;
    TemporalRegistry.record<S, N, E, ExtE, ExtN>(
      host,
      (m) => m.onWidgetLifecycle(next, label: label),
    );
  }
}

abstract interface class _PostFrameTarget {
  void schedulePostFrame(VoidCallback callback);
}

final class _ScopeRouteAwareBridge implements RouteAware {
  TemporalWidgetObserver<dynamic, dynamic, dynamic, dynamic, dynamic>? observer;

  @override
  void didPush() => observer?.onRouteRevealed();

  @override
  void didPushNext() => observer?.onRouteCovered();

  @override
  void didPopNext() => observer?.onRouteRevealed();

  @override
  void didPop() => observer?.onRoutePopping();
}

/// Convenience widget that automatically binds a [TemporalWidgetObserver] to
/// [host] across `initState`, `build`, `didUpdateWidget`, `AppLifecycleState`,
/// optional [navigatorObserver] routes/modals, and `dispose`.
///
/// In release builds, all observer hooks are compiled out via `assert(...)` and
/// [TemporalWidgetScope] becomes a zero-overhead pass-through builder.
class TemporalWidgetScope<S, N, E, ExtE, ExtN> extends StatefulWidget {
  /// Target host object registered in [TemporalRegistry].
  final Object host;

  /// Optional parameter key tracked across `didUpdateWidget` updates.
  final Object? paramKey;

  /// Optional [TemporalNavigatorObserver] connecting route visibility, pop
  /// transitions, and modal stack count into this host's temporal snapshots.
  final TemporalNavigatorObserver? navigatorObserver;

  /// Builder invoked to produce the child widget subtree.
  final WidgetBuilder builder;

  /// Whether disposing this widget also calls `onDispose` on [host]'s monitor.
  final bool disposeHostMonitorOnUnmount;

  /// Creates a [TemporalWidgetScope] bound to [host].
  const TemporalWidgetScope({
    super.key,
    required this.host,
    required this.builder,
    this.paramKey,
    this.navigatorObserver,
    this.disposeHostMonitorOnUnmount = false,
  });

  /// Schedules [callback] on [SchedulerBinding.instance.addPostFrameCallback]
  /// while tracking in debug/test mode whether an enclosing
  /// [TemporalWidgetScope] has exited or disposed before the callback fires.
  ///
  /// In release builds, forwards directly to
  /// `SchedulerBinding.instance.addPostFrameCallback`.
  static void schedulePostFrame(BuildContext context, VoidCallback callback) {
    var handled = false;
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      if (context is StatefulElement && context.state is _PostFrameTarget) {
        (context.state as _PostFrameTarget).schedulePostFrame(callback);
        handled = true;
      } else {
        context.visitAncestorElements((element) {
          if (element is StatefulElement && element.state is _PostFrameTarget) {
            (element.state as _PostFrameTarget).schedulePostFrame(callback);
            handled = true;
            return false;
          }
          return true;
        });
      }
      return true;
    }());
    if (!handled) {
      SchedulerBinding.instance.addPostFrameCallback((_) => callback());
    }
  }

  @override
  State<TemporalWidgetScope<S, N, E, ExtE, ExtN>> createState() =>
      _TemporalWidgetScopeState<S, N, E, ExtE, ExtN>();
}

class _TemporalWidgetScopeState<S, N, E, ExtE, ExtN>
    extends State<TemporalWidgetScope<S, N, E, ExtE, ExtN>>
    implements _PostFrameTarget {
  TemporalWidgetObserver<S, N, E, ExtE, ExtN>? _observer;
  final _ScopeRouteAwareBridge _routeBridge = _ScopeRouteAwareBridge();
  TemporalNavigatorObserver? _subscribedNavigator;
  ModalRoute<void>? _subscribedRoute;
  void Function(int count)? _modalListener;

  @override
  void initState() {
    super.initState();
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      _attachNewObserver();
      return true;
    }());
  }

  void _attachNewObserver() {
    final observer = TemporalWidgetObserver<S, N, E, ExtE, ExtN>(
      host: widget.host,
      initialParamKey: widget.paramKey,
    );
    _observer = observer;
    _routeBridge.observer = observer;
    observer.attach();
  }

  void _syncRouteSubscription() {
    final nav = widget.navigatorObserver;
    final route = mounted ? ModalRoute.of(context) : null;
    if (!identical(_subscribedNavigator, nav) ||
        !identical(_subscribedRoute, route)) {
      _unsubscribeRoute();
      if (nav != null) {
        _subscribedNavigator = nav;
        if (route != null) {
          _subscribedRoute = route;
          nav.subscribe(_routeBridge, route);
        }
        final listener = _modalListener ??= (int count) =>
            _observer?.onModalCountChanged(count);
        nav.addModalListener(listener);
        _observer?.onModalCountChanged(nav.activeModalCount);
      }
    }
  }

  void _unsubscribeRoute() {
    final nav = _subscribedNavigator;
    if (nav == null) return;
    if (_subscribedRoute != null) {
      nav.unsubscribe(_routeBridge);
    }
    if (_modalListener != null) {
      nav.removeModalListener(_modalListener!);
    }
    _subscribedNavigator = null;
    _subscribedRoute = null;
  }

  @override
  void schedulePostFrame(VoidCallback callback) {
    final observer = _observer;
    if (observer != null) {
      observer.schedulePostFrame(callback);
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) => callback());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      _syncRouteSubscription();
      return true;
    }());
  }

  @override
  void didUpdateWidget(
    covariant TemporalWidgetScope<S, N, E, ExtE, ExtN> oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    assert(() {
      if (!TemporalRegistry.enabled) {
        _unsubscribeRoute();
        final oldObserver = _observer;
        _observer = null;
        _routeBridge.observer = null;
        oldObserver?.detach();
        return true;
      }
      if (!identical(oldWidget.host, widget.host)) {
        _unsubscribeRoute();
        final oldObserver = _observer;
        _observer = null;
        _routeBridge.observer = null;
        try {
          try {
            oldObserver?.detach();
          } finally {
            if (oldWidget.disposeHostMonitorOnUnmount) {
              TemporalRegistry.record<S, N, E, ExtE, ExtN>(
                oldWidget.host,
                (m) => m.onDispose(),
              );
            }
          }
        } finally {
          _attachNewObserver();
          _syncRouteSubscription();
        }
      } else {
        if (oldWidget.paramKey != widget.paramKey) {
          _observer?.onDidUpdateWidget(widget.paramKey);
        }
        if (!identical(oldWidget.navigatorObserver, widget.navigatorObserver)) {
          _syncRouteSubscription();
        }
      }
      return true;
    }());
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      _observer?.onBuildStart();
      return true;
    }());
    try {
      return widget.builder(context);
    } finally {
      assert(() {
        _observer?.onBuildEnd();
        return true;
      }());
    }
  }

  @override
  void dispose() {
    assert(() {
      _unsubscribeRoute();
      final observer = _observer;
      _observer = null;
      _routeBridge.observer = null;
      try {
        observer?.detach();
      } finally {
        if (widget.disposeHostMonitorOnUnmount) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            widget.host,
            (m) => m.onDispose(),
          );
        }
      }
      return true;
    }());
    super.dispose();
  }
}
