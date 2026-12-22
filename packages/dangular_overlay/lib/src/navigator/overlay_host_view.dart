import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' hide OverlayRoute;

import '../route/contract.dart';
import '../route/overlay_routes.dart';
import 'contract.dart';

/// Route-local dismissal. Lookup with the result type of the current route.
class OverlayRouteNavigator<T> extends InheritedWidget {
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
  static Widget scope({
    required Key key,
    required void Function(Object?) onPop,
    required WidgetBuilder builder,
  }) => OverlayRouteNavigator<dynamic>(
    key: key,
    onPop: onPop,
    child: _RoutePopScope(
      onPop: onPop,
      child: Builder(builder: builder),
    ),
  );
}

class _RoutePopScope extends InheritedWidget {
  const _RoutePopScope({required this.onPop, required super.child});
  final void Function(Object?) onPop;
  @override
  bool updateShouldNotify(_RoutePopScope oldWidget) => onPop != oldWidget.onPop;
}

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
class OverlayHostView extends StatefulWidget {
  /// Creates an [OverlayHostView] listening to [overlayNavigator].
  const OverlayHostView({
    super.key,
    required this.overlayNavigator,
    required this.child,
  });

  /// Navigator whose visible stack is rendered above [child].
  final OverlayNavigator overlayNavigator;

  /// Underlying widget tree rendered beneath all overlays.
  final Widget child;
  @override
  State<OverlayHostView> createState() => _OverlayHostViewState();
}

class _OverlayHostViewState extends State<OverlayHostView>
    with HostRebuild<OverlayHostView> {
  VoidCallback? _unsubscribe;
  void _subscribe() {
    _unsubscribe = widget.overlayNavigator.state.listen(
      (_) => requestHostRebuild(),
    );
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
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      for (final route in widget.overlayNavigator.state.value.paintStack)
        _render(route),
    ],
  );

  Widget _render(OverlayRoute<dynamic> route) {
    void pop(Object? result) => widget.overlayNavigator.add(
      PopOverlayEvent(key: route.key, result: result),
    );
    final content = OverlayRouteNavigator.scope(
      key: ObjectKey(route),
      onPop: pop,
      builder: route.builder,
    );
    final bool dismissible;
    final Color? color;
    final Alignment alignment;
    switch (route) {
      case DialogOverlayRoute<dynamic>():
        dismissible = route.barrierDismissible;
        color = route.barrierColor;
        alignment = Alignment.center;
      case BottomSheetOverlayRoute<dynamic>():
        dismissible = route.isDismissible;
        color = route.barrierColor;
        alignment = Alignment.bottomCenter;
      default:
        // A Stack does not hit-test its uncovered area. Avoid an opaque box.
        return Positioned.fill(
          key: ObjectKey(route),
          child: Stack(children: [content]),
        );
    }
    return Positioned.fill(
      key: ObjectKey(route),
      child: Stack(
        children: [
          Positioned.fill(
            child: ModalBarrier(
              color: color ?? const Color(0x80000000),
              dismissible: dismissible,
              onDismiss: dismissible ? () => pop(null) : null,
            ),
          ),
          Align(alignment: alignment, child: content),
        ],
      ),
    );
  }
}
