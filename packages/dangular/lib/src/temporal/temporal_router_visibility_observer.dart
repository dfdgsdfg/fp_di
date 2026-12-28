import 'package:dangular_router/contract.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

/// Forwards [NavigationRouter] route visibility transitions to a widget observer.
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
      void update() {
        final stack = router.currentState.stack;
        final present = stack.any(matchesRoute);
        if (!present) {
          top = null;
          return;
        }
        final next = stack.isNotEmpty && matchesRoute(stack.last);
        if (top != null && next != top) {
          if (next) {
            widgetObserver.onRouteRevealed();
          } else {
            widgetObserver.onRouteCovered();
          }
        }
        top = next;
      }

      update();
      _detach = router.state.listen((_) => update());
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
