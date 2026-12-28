import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';

/// Navigator lifecycle event emitted by [RouterNavigatorObserver].
enum NavigatorRouteEvent {
  /// A route was pushed onto the [Navigator].
  didPush,

  /// A route was popped from the [Navigator].
  didPop,

  /// A route was removed from the [Navigator].
  didRemove,

  /// An existing route was replaced by another route.
  didReplace,
}

/// Typed transition tuple emitted by [RouterNavigatorObserver.transitions].
typedef NavigatorTransitionRecord = ({
  NavigatorRouteEvent event,
  CanonicalPath<Object?>? path,
  CanonicalPath<Object?>? previousPath,
});

/// [NavigatorObserver] exposing typed route transition records from
/// [RouterPageable] settings without exposing construction-time route state.
class RouterNavigatorObserver extends NavigatorObserver {
  StreamController<NavigatorTransitionRecord>? _controller;
  NavigatorTransitionRecord? _latest;
  bool _disposed = false;

  /// Whether [dispose] has been called.
  bool get isDisposed => _disposed;

  /// Most recent recorded transition, cleared upon [dispose].
  NavigatorTransitionRecord? get latest => _latest;

  /// Lazy broadcast stream of typed route transitions.
  Stream<NavigatorTransitionRecord> get transitions {
    if (_disposed) {
      return const Stream<NavigatorTransitionRecord>.empty();
    }
    return (_controller ??=
            StreamController<NavigatorTransitionRecord>.broadcast(sync: false))
        .stream;
  }

  /// Extracts [RouterPageable] metadata from [route] when present.
  @protected
  RouterPageable? pageableOf(Route<dynamic>? route) {
    final settings = route?.settings;
    if (settings is RouterPageable) return settings as RouterPageable;
    return null;
  }

  void _record(
    NavigatorRouteEvent event,
    Route<dynamic>? target,
    Route<dynamic>? adjacent,
  ) {
    if (_disposed || target == null) return;
    final pageable = pageableOf(target);
    if (target.settings.name == null && pageable == null) return;
    final record = (
      event: event,
      path: pageable?.path,
      previousPath: pageableOf(adjacent)?.path,
    );
    _latest = record;
    final controller = _controller;
    if (controller != null && !controller.isClosed) {
      controller.add(record);
    }
  }

  /// Releases stream resources and clears [latest] idempotently.
  ///
  /// Subclasses overriding this method MUST invoke `super.dispose`.
  @mustCallSuper
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _latest = null;
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _record(NavigatorRouteEvent.didPush, route, previousRoute);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _record(NavigatorRouteEvent.didPop, route, previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _record(NavigatorRouteEvent.didRemove, route, previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _record(NavigatorRouteEvent.didReplace, newRoute, oldRoute);
}
