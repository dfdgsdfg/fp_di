import 'package:flutter/widgets.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// [RouteObserver] tracking both individual [RouteAware] route visibility
/// (`didPushNext`, `didPopNext`, `didPop`) and active overlay/modal [PopupRoute]
/// count in debug/test mode.
///
/// Attach one instance to `MaterialApp.navigatorObservers` (or `Navigator`) and
/// pass it to `TemporalWidgetScope(navigatorObserver: ...)` so route exit
/// transitions (`RouteLifecyclePhase.popping`) and double-modal openings run
/// automatically inside `assert(...)` blocks.
final class TemporalNavigatorObserver extends RouteObserver<ModalRoute<void>> {
  final Set<PopupRoute<dynamic>> _activeModals =
      Set<PopupRoute<dynamic>>.identity();
  final Set<void Function(int count)> _modalListeners =
      Set<void Function(int count)>.identity();

  /// Number of currently active [PopupRoute] overlays (for example dialogs and
  /// modal bottom sheets) in debug/test builds; always `0` in release builds.
  int get activeModalCount => _activeModals.length;

  /// Registers [listener] for active modal count changes in debug/test builds.
  void addModalListener(void Function(int count) listener) {
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      _modalListeners.add(listener);
      return true;
    }());
  }

  /// Unregisters [listener] in debug/test builds.
  void removeModalListener(void Function(int count) listener) {
    assert(() {
      _modalListeners.remove(listener);
      return true;
    }());
  }

  /// Clears tracked modal state (useful between independent widget trials).
  void reset() {
    assert(() {
      _activeModals.clear();
      return true;
    }());
  }

  void _notifyModals() {
    final count = _activeModals.length;
    for (final listener in List<void Function(int count)>.of(_modalListeners)) {
      listener(count);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    assert(() {
      if (!TemporalRegistry.enabled) return true;
      if (route is PopupRoute<dynamic> && _activeModals.add(route)) {
        _notifyModals();
      }
      return true;
    }());
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    assert(() {
      if (!TemporalRegistry.enabled && _activeModals.isEmpty) return true;
      if (route is PopupRoute<dynamic> &&
          _activeModals.remove(route) &&
          TemporalRegistry.enabled) {
        _notifyModals();
      }
      return true;
    }());
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    assert(() {
      if (!TemporalRegistry.enabled && _activeModals.isEmpty) return true;
      if (route is PopupRoute<dynamic> &&
          _activeModals.remove(route) &&
          TemporalRegistry.enabled) {
        _notifyModals();
      }
      return true;
    }());
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    assert(() {
      if (!TemporalRegistry.enabled && _activeModals.isEmpty) return true;
      var changed = false;
      if (oldRoute is PopupRoute<dynamic>) {
        changed = _activeModals.remove(oldRoute) || changed;
      }
      if (TemporalRegistry.enabled && newRoute is PopupRoute<dynamic>) {
        changed = _activeModals.add(newRoute) || changed;
      }
      if (changed && TemporalRegistry.enabled) {
        _notifyModals();
      }
      return true;
    }());
  }
}
