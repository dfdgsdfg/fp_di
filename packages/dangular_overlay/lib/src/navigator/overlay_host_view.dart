import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;
import 'package:fp_key_flutter/fp_key_flutter.dart';

import '../route/contract.dart';
import 'contract.dart';
import 'overlay_navigator_proxy.dart';

/// Route-local dismissal. Lookup with the result type of the current route.
final class OverlayRouteNavigator<T> extends InheritedWidget {
  /// Creates an inherited route-pop navigator with the given [onPop] callback.
  const OverlayRouteNavigator({
    super.key,
    required this.onPop,
    required super.child,
  });

  /// Callback invoked when the route requests dismissal with a result.
  final void Function(Object? result) onPop;

  // Hosts erase route generics. A private inherited scope makes typed lookups
  // independent of the runtime type of the generic navigator widget.
  /// Returns the nearest [OverlayRouteNavigator] typed to [R], or throws.
  static OverlayRouteNavigator<R> of<R>(BuildContext context) {
    final result = maybeOf<R>(context);
    if (result == null) {
      throw FlutterError('No OverlayRouteNavigator found in this context.');
    }
    return result;
  }

  /// Returns the nearest [OverlayRouteNavigator] typed to [R], if any.
  static OverlayRouteNavigator<R>? maybeOf<R>(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_RoutePopScope>();
    if (scope == null) return null;
    return OverlayRouteNavigator<R>(onPop: scope.onPop, child: scope.child);
  }

  /// Dismisses the current overlay route with an optional [result].
  void pop([T? result]) => onPop(result);

  @override
  bool updateShouldNotify(OverlayRouteNavigator<T> oldWidget) =>
      onPop != oldWidget.onPop;

  /// Installs the nongeneric inherited lookup scope around a route builder.
  ///
  /// Supplying a stable [identity] avoids notifying dependents on unrelated
  /// parent rebuilds when [onPop] is recreated as a fresh closure.
  static Widget scope({
    required Key key,
    required void Function(Object?) onPop,
    required WidgetBuilder builder,
    Object? identity,
    bool isExiting = false,
  }) => OverlayRouteNavigator<dynamic>(
    key: key,
    onPop: onPop,
    child: _RoutePopScope(
      onPop: onPop,
      identity: identity,
      isExiting: isExiting,
      child: Builder(builder: builder),
    ),
  );
}

class _RoutePopScope extends InheritedWidget {
  const _RoutePopScope({
    required this.onPop,
    this.identity,
    this.isExiting = false,
    required super.child,
  });

  final void Function(Object?) onPop;
  final Object? identity;
  final bool isExiting;

  @override
  bool updateShouldNotify(_RoutePopScope oldWidget) {
    if (identity != null || oldWidget.identity != null) {
      return !identical(identity, oldWidget.identity) ||
          isExiting != oldWidget.isExiting;
    }
    return onPop != oldWidget.onPop;
  }
}

/// Context passed to a custom [OverlayRouteViewBuilder] for rendering and
/// animating an [OverlayRoute].
final class OverlayRouteViewContext {
  /// Creates an [OverlayRouteViewContext].
  const OverlayRouteViewContext({
    required this.route,
    required this.child,
    required this.isExiting,
    required this.onUserDismiss,
    required this.onExitComplete,
  });

  /// Overlay route being rendered.
  final OverlayRoute<dynamic> route;

  /// Route widget wrapped with [OverlayRouteNavigator].
  final Widget child;

  /// Whether [route] has left the visible stack and is playing an exit
  /// transition.
  final bool isExiting;

  /// Dismisses [route] with [OverlayRoute.userDismissResult].
  final VoidCallback onUserDismiss;

  /// Marks the exit transition complete and unmounts [route] from the host.
  final VoidCallback onExitComplete;
}

/// Custom builder for rendering modal barriers, transitions, sheet drag
/// gestures, or chrome around an [OverlayRoute].
typedef OverlayRouteViewBuilder =
    Widget Function(BuildContext context, OverlayRouteViewContext viewContext);

/// Predicate selecting which removed routes remain mounted for exit animations
/// when [OverlayHostView.retainExitingRoutes] is `true`.
typedef OverlayExitRetainPredicate = bool Function(OverlayRoute<dynamic> route);

/// Rebuilds safely when synchronous state listeners fire during a build.
/// Shared by both hosts; callbacks are invalidated when the host unmounts.
mixin HostRebuild<W extends StatefulWidget> on State<W> {
  bool _rebuildPending = false;

  /// Requests a rebuild, deferring until post-frame if currently in build.
  void requestHostRebuild() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_rebuildPending) return;
      _rebuildPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _rebuildPending = false;
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }
}

/// Renders app-level overlay routes from an [OverlayNavigator] above [child].
final class OverlayHostView extends StatefulWidget {
  /// Creates an [OverlayHostView] listening to [overlayNavigator].
  ///
  /// Setting [retainExitingRoutes] to `true` requires a custom
  /// [routeViewBuilder] that invokes [OverlayRouteViewContext.onExitComplete].
  const OverlayHostView({
    super.key,
    required this.overlayNavigator,
    required this.child,
    this.routeViewBuilder,
    this.retainExitingRoutes = false,
    this.retainExitFilter,
  }) : assert(
         !retainExitingRoutes || routeViewBuilder != null,
         'retainExitingRoutes requires a routeViewBuilder that calls '
         'onExitComplete.',
       );

  /// Navigator whose visible stack is rendered above [child].
  final OverlayNavigator overlayNavigator;

  /// Underlying widget tree rendered beneath all overlays.
  final Widget child;

  /// Optional custom renderer wrapping each visible (and exiting) route.
  final OverlayRouteViewBuilder? routeViewBuilder;

  /// Whether removed routes remain mounted with
  /// [OverlayRouteViewContext.isExiting] set to `true` until
  /// [OverlayRouteViewContext.onExitComplete] is called.
  final bool retainExitingRoutes;

  /// Optional filter deciding which removed routes are retained when
  /// [retainExitingRoutes] is `true`.
  ///
  /// Defaults to modal layers ([OverlayLayer.dialog] and
  /// [OverlayLayer.bottomSheet]).
  final OverlayExitRetainPredicate? retainExitFilter;

  @override
  State<OverlayHostView> createState() => _OverlayHostViewState();
}

class _OverlayHostViewState extends State<OverlayHostView>
    with HostRebuild<OverlayHostView> {
  VoidCallback? _unsubscribe;
  List<OverlayRoute<dynamic>> _lastVisible = const [];
  final List<OverlayRoute<dynamic>> _exitingRoutes = <OverlayRoute<dynamic>>[];
  (OverlayNavigator?, String) _lastScopeSignature = (null, '');

  static bool _isModalRoute(OverlayRoute<dynamic> route) => route.hasBarrier;

  (OverlayNavigator?, String) _currentScopeSignature() {
    var current = widget.overlayNavigator;
    final generations = StringBuffer();
    var hasProxy = false;
    while (current is OverlayNavigatorProxy) {
      if (hasProxy) generations.write('/');
      hasProxy = true;
      generations.write(current.scopeGeneration);
      final active = current.activeNavigator;
      if (active == null) return (null, generations.toString());
      current = active;
    }
    return (hasProxy ? current : null, generations.toString());
  }

  static bool _scopeChanged(
    (OverlayNavigator?, String) previous,
    (OverlayNavigator?, String) next,
  ) => !identical(previous.$1, next.$1) || previous.$2 != next.$2;

  bool _isNavigatorInactive() {
    var current = widget.overlayNavigator;
    if (current.isDisposed) return true;
    while (current is OverlayNavigatorProxy) {
      final active = current.activeNavigator;
      if (active == null || active.isDisposed) return true;
      current = active;
    }
    return false;
  }

  List<OverlayRoute<dynamic>> _liveVisibleRoutes() => widget
      .overlayNavigator
      .currentState
      .paintStack
      .where((r) => !r.isDismissed)
      .toList();

  void _subscribe() {
    _exitingRoutes.clear();
    _lastScopeSignature = _currentScopeSignature();
    _lastVisible = _liveVisibleRoutes();
    _unsubscribe = widget.overlayNavigator.state.listen((_) {
      _syncExitingRoutes();
      requestHostRebuild();
    });
  }

  void _syncExitingRoutes() {
    final nextVisible = _liveVisibleRoutes();
    final nextSignature = _currentScopeSignature();
    final scopeSwitched = _scopeChanged(_lastScopeSignature, nextSignature);
    _lastScopeSignature = nextSignature;

    final canRetain =
        widget.retainExitingRoutes && widget.routeViewBuilder != null;
    if (!canRetain || scopeSwitched || _isNavigatorInactive()) {
      _exitingRoutes.clear();
      _lastVisible = List<OverlayRoute<dynamic>>.of(nextVisible);
      return;
    }

    final filter = widget.retainExitFilter ?? _isModalRoute;
    for (final previous in _lastVisible) {
      final stillVisible = nextVisible.any((r) => identical(r, previous));
      if (!stillVisible &&
          filter(previous) &&
          !_exitingRoutes.any((r) => identical(r, previous))) {
        _exitingRoutes.add(previous);
      }
    }
    _exitingRoutes.removeWhere(
      (exiting) => nextVisible.any((r) => identical(r, exiting)),
    );
    _lastVisible = List<OverlayRoute<dynamic>>.of(nextVisible);
  }

  void _completeExit(OverlayRoute<dynamic> route) {
    final removed = _exitingRoutes.any((r) => identical(r, route));
    if (!removed) return;
    _exitingRoutes.removeWhere((r) => identical(r, route));
    requestHostRebuild();
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(OverlayHostView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.overlayNavigator != widget.overlayNavigator) {
      _unsubscribe?.call();
      _subscribe();
    } else if (!widget.retainExitingRoutes || widget.routeViewBuilder == null) {
      _exitingRoutes.clear();
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    _exitingRoutes.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isNavigatorInactive() && _exitingRoutes.isNotEmpty) {
      _exitingRoutes.clear();
      _lastVisible = const [];
    }
    final active = _liveVisibleRoutes();
    // Place exiting routes before active routes so incoming modals of the same
    // lane and priority paint above exiting transitions.
    final entries =
        <({OverlayRoute<dynamic> route, bool isExiting, int order})>[
          for (var i = 0; i < _exitingRoutes.length; i++)
            (route: _exitingRoutes[i], isExiting: true, order: i),
          for (var i = 0; i < active.length; i++)
            (
              route: active[i],
              isExiting: false,
              order: _exitingRoutes.length + i,
            ),
        ];
    if (_exitingRoutes.isNotEmpty) {
      entries.sort((a, b) {
        final lane = a.route.layer.index.compareTo(b.route.layer.index);
        if (lane != 0) return lane;
        final priority = b.route.priority.compareTo(a.route.priority);
        if (priority != 0) return priority;
        return a.order.compareTo(b.order);
      });
    }
    var topBlockingIndex = -1;
    for (var i = entries.length - 1; i >= 0; i--) {
      if (!entries[i].isExiting && entries[i].route.hasBarrier) {
        topBlockingIndex = i;
        break;
      }
    }
    final hasBlockingModal = topBlockingIndex != -1;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: hasBlockingModal, child: widget.child),
        for (var i = 0; i < entries.length; i++)
          _render(
            context,
            entries[i].route,
            isExiting: entries[i].isExiting,
            excludeFocus: hasBlockingModal && i < topBlockingIndex,
            trapFocus: i == topBlockingIndex,
          ),
      ],
    );
  }

  LocalKey _widgetKeyFor(OverlayRoute<dynamic> route) =>
      (route.key / ObjectIdentityKey(route)).toLocalKey();

  Widget _render(
    BuildContext context,
    OverlayRoute<dynamic> route, {
    required bool isExiting,
    required bool excludeFocus,
    required bool trapFocus,
  }) {
    final widgetKey = _widgetKeyFor(route);
    void pop(Object? result) {
      if (isExiting || route.isDismissed) return;
      if (!widget.overlayNavigator.currentState.stack.any(
        (r) => identical(r, route),
      )) {
        return;
      }
      widget.overlayNavigator.add(
        PopOverlayEvent(key: route.key, result: result),
      );
    }

    void onUserDismiss() => pop(route.userDismissResult);
    void onExitComplete() => _completeExit(route);

    final content = OverlayRouteNavigator.scope(
      key: widgetKey,
      onPop: pop,
      identity: route,
      isExiting: isExiting,
      builder: route.builder,
    );

    Widget wrapFocus(Widget child) {
      if (route.hasBarrier) {
        return ExcludeFocus(
          excluding: excludeFocus || isExiting,
          child: FocusScope(
            autofocus: trapFocus,
            canRequestFocus: !excludeFocus && !isExiting,
            child: child,
          ),
        );
      }
      return ExcludeFocus(excluding: excludeFocus, child: child);
    }

    final customBuilder = widget.routeViewBuilder;
    if (customBuilder != null) {
      final rendered = customBuilder(
        context,
        OverlayRouteViewContext(
          route: route,
          child: content,
          isExiting: isExiting,
          onUserDismiss: onUserDismiss,
          onExitComplete: onExitComplete,
        ),
      );
      return Positioned.fill(
        key: widgetKey,
        child: wrapFocus(IgnorePointer(ignoring: isExiting, child: rendered)),
      );
    }

    if (!route.hasBarrier) {
      // A Stack does not hit-test its uncovered area. Avoid an opaque box.
      return Positioned.fill(
        key: widgetKey,
        child: wrapFocus(Stack(children: [content])),
      );
    }
    final dismissible = !isExiting && route.isUserDismissible;
    return Positioned.fill(
      key: widgetKey,
      child: wrapFocus(
        Stack(
          children: [
            Positioned.fill(
              child: ModalBarrier(
                color: route.barrierColor ?? const Color(0x80000000),
                dismissible: dismissible,
                onDismiss: dismissible ? onUserDismiss : null,
              ),
            ),
            Align(alignment: route.defaultAlignment, child: content),
          ],
        ),
      ),
    );
  }
}
