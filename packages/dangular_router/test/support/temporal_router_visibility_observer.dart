import 'package:dangular_router/contract.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

/// Forwards [NavigationRouter] route visibility transitions to a widget
/// observer.
final class TemporalRouterVisibilityObserver {
  /// Subscribes to [router] and reports visibility changes for [matchesRoute].
  TemporalRouterVisibilityObserver({
    required NavigationRouter router,
    required TemporalWidgetObserver<dynamic, dynamic, dynamic, dynamic, dynamic>
    widgetObserver,
    required bool Function(NavigationRoute route) matchesRoute,
  }) {
    assert(() {
      bool? top;
      NavigationRoute? tracked;
      void update(RouterState state) {
        final stack = state.stack;
        if (tracked == null || !stack.any((r) => identical(r, tracked))) {
          tracked = null;
          for (var i = stack.length - 1; i >= 0; i--) {
            if (matchesRoute(stack[i])) {
              tracked = stack[i];
              break;
            }
          }
          if (tracked == null) {
            top = null;
            return;
          }
          top = identical(stack.last, tracked);
          return;
        }
        final next = stack.isNotEmpty && identical(stack.last, tracked);
        if (top != null && next != top) {
          if (next) {
            widgetObserver.onRouteRevealed();
          } else {
            widgetObserver.onRouteCovered();
          }
        }
        top = next;
      }

      update(router.currentState);
      _detach = router.state.listen(update);
      return true;
    }());
  }

  /// Subscribes to [router] and matches routes whose pattern equals
  /// [patternPath].
  factory TemporalRouterVisibilityObserver.forPattern({
    required NavigationRouter router,
    required TemporalWidgetObserver<dynamic, dynamic, dynamic, dynamic, dynamic>
    widgetObserver,
    required PatternPath<Object?> patternPath,
  }) => TemporalRouterVisibilityObserver(
    router: router,
    widgetObserver: widgetObserver,
    matchesRoute: (route) => route.patternPath == patternPath,
  );

  void Function()? _detach;

  /// Detaches the router visibility listener in debug builds.
  void dispose() {
    assert(() {
      _detach?.call();
      _detach = null;
      return true;
    }());
  }
}
