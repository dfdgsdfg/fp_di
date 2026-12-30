import 'package:dangular_state_machine/contract.dart';
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';

/// Immutable snapshot of active overlay routes and the current path.
final class OverlayNavigatorState {
  /// Creates an [OverlayNavigatorState] with an unmodifiable [stack].
  OverlayNavigatorState({
    List<OverlayRoute<dynamic>> stack = const [],
    this.currentPatternPath,
  }) : stack = List.unmodifiable(stack);

  /// All pushed overlay routes before route-filter and sort application.
  final List<OverlayRoute<dynamic>> stack;

  /// Active router pattern path used to filter [OverlayRoute.allowedRoutes].
  final PatternPath<Object?>? currentPatternPath;

  /// Lane order, ascending priority, then original insertion order.
  List<OverlayRoute<dynamic>> get visibleStack => _sorted(false);

  /// Flutter paints later children on top. Lower priorities paint last.
  /// Equal priorities retain insertion order, so the newest entry is on top.
  List<OverlayRoute<dynamic>> get paintStack => _sorted(true);

  /// Topmost visible overlay route in paint order, or `null` when empty.
  OverlayRoute<dynamic>? get topVisible {
    final visible = paintStack;
    return visible.isEmpty ? null : visible.last;
  }

  List<OverlayRoute<dynamic>> _sorted(bool paint) {
    final entries = stack.asMap().entries.where((e) {
      final allowed = e.value.allowedRoutes;
      return allowed == null || allowed.contains(currentPatternPath);
    }).toList();
    entries.sort((a, b) {
      final lane = a.value.layer.index.compareTo(b.value.layer.index);
      if (lane != 0) return lane;
      final priority = a.value.priority.compareTo(b.value.priority);
      if (priority != 0) return paint ? -priority : priority;
      return a.key.compareTo(b.key);
    });
    return List.unmodifiable(entries.map((e) => e.value));
  }
}

/// Interface for managing app-level overlay routes and reactive state.
abstract interface class OverlayNavigator
    implements EventSink<OverlayNavigatorEvent> {
  /// Reactive stream of overlay navigator state snapshots.
  StateSource<OverlayNavigatorState> get state;

  /// Current synchronous snapshot of the overlay navigator state.
  OverlayNavigatorState get currentState;

  /// Whether this navigator has been disposed.
  bool get isDisposed;

  /// Pushes [route] onto the overlay stack, replacing any matching [key].
  Future<void> push(OverlayRoute<dynamic> route);

  /// Dismisses the overlay with [key], completing its future with [result].
  Future<void> pop(IdentityKey key, [Object? result]);

  /// Dismisses all non-preserved overlays whose [OverlayRoute.key] starts with
  /// [prefix].
  Future<void> popByPrefix(
    IdentityKey prefix, {
    bool includePinned = false,
    bool includePersistent = false,
  });

  /// Removes non-preserved overlays, optionally keeping pinned or persistent
  /// routes.
  Future<void> popAll({
    bool includePinned = false,
    bool includePersistent = false,
  });

  /// Atomically replaces non-preserved overlays with [routes].
  Future<void> setStack(
    List<OverlayRoute<dynamic>> routes, {
    bool preservePinned = true,
    bool preservePersistent = true,
  });

  /// Updates the active route pattern path for route-filtered overlays.
  Future<void> setCurrentPatternPath(PatternPath<Object?>? patternPath);
}

/// Capability interface for [OverlayNavigator] facades that delegate to an
/// active child [OverlayNavigator] across scope switches.
abstract interface class OverlayNavigatorHost implements OverlayNavigator {
  /// Currently attached child navigator, or `null` once disposed.
  OverlayNavigator? get activeNavigator;

  /// Monotonic counter incremented each time the active child changes.
  int get scopeGeneration;
}

/// Capability interface exposed by [OverlayNavigatorStateMachine] so
/// overriding or custom commands can emit [OverlayNavigatorObserver] callbacks
/// safely through `context.capability<OverlayObserverNotifier>()`.
abstract interface class OverlayObserverNotifier {
  /// Notifies observers that [route] was pushed onto the overlay stack.
  void notifyDidPush(OverlayRoute<dynamic> route);

  /// Notifies observers that [previousRoute] was replaced by [newRoute].
  void notifyDidReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  });

  /// Notifies observers that [route] was removed from the overlay stack with
  /// [result].
  void notifyDidPop(OverlayRoute<dynamic> route, [Object? result]);
}

/// Observer notified when overlay routes are pushed, replaced, or dismissed.
///
/// Use `extends OverlayNavigatorObserver` or `with OverlayNavigatorObserver`
/// to inherit no-op defaults, or `implements OverlayNavigatorObserver` to
/// define every callback explicitly.
abstract mixin class OverlayNavigatorObserver {
  /// Called after [route] is pushed onto the overlay stack.
  void didPush(OverlayRoute<dynamic> route) {}

  /// Called after [previousRoute] is replaced by [newRoute] under the same key.
  void didReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  }) {}

  /// Called after [route] is removed from the overlay stack with [result].
  void didPop(OverlayRoute<dynamic> route, Object? result) {}
}

/// Base class for events dispatched to an [OverlayNavigator].
abstract class OverlayNavigatorEvent {
  /// Creates an [OverlayNavigatorEvent].
  const OverlayNavigatorEvent();
}

/// Event that pushes [route] onto the overlay stack.
final class PushOverlayEvent extends OverlayNavigatorEvent {
  /// Creates a [PushOverlayEvent] for [route].
  const PushOverlayEvent(this.route);

  /// Overlay route to push.
  final OverlayRoute<dynamic> route;
}

/// Event that pops the overlay matching [key] with an optional [result].
final class PopOverlayEvent extends OverlayNavigatorEvent {
  /// Creates a [PopOverlayEvent] for [key].
  const PopOverlayEvent({required this.key, this.result});

  /// [IdentityKey] of the overlay route to dismiss.
  final IdentityKey key;

  /// Result passed to the dismissed route's completion future.
  final Object? result;
}

/// Event that pops all non-preserved overlay routes matching [prefix].
final class PopOverlayByPrefixEvent extends OverlayNavigatorEvent {
  /// Creates a [PopOverlayByPrefixEvent] for [prefix].
  const PopOverlayByPrefixEvent({
    required this.prefix,
    this.includePinned = false,
    this.includePersistent = false,
  });

  /// Hierarchical [IdentityKey] prefix matched via [IdentityKey.hasPrefix].
  ///
  /// Matches outer `/` segments (compose scoped overlay keys as `prefix / key`,
  /// not via `TypedIdentityKey.under(prefix)`).
  final IdentityKey prefix;

  /// Whether pinned overlays matching [prefix] are also removed.
  final bool includePinned;

  /// Whether persistent overlays matching [prefix] are also removed.
  final bool includePersistent;
}

/// Event that pops all non-preserved overlay routes.
final class PopAllOverlayEvent extends OverlayNavigatorEvent {
  /// Creates a [PopAllOverlayEvent].
  const PopAllOverlayEvent({
    this.includePinned = false,
    this.includePersistent = false,
  });

  /// Whether pinned overlays are also removed.
  final bool includePinned;

  /// Whether persistent overlays are also removed.
  final bool includePersistent;
}

/// Event that atomically replaces non-preserved overlays with [routes].
final class SetStackOverlayEvent extends OverlayNavigatorEvent {
  /// Creates a [SetStackOverlayEvent] with an unmodifiable [routes] list.
  SetStackOverlayEvent(
    List<OverlayRoute<dynamic>> routes, {
    this.preservePinned = true,
    this.preservePersistent = true,
  }) : routes = List.unmodifiable(routes);

  /// Replacement overlay routes applied atomically.
  final List<OverlayRoute<dynamic>> routes;

  /// Whether existing pinned (non-persistent) routes are preserved unless
  /// replaced by key.
  final bool preservePinned;

  /// Whether existing persistent routes are preserved unless replaced by key.
  final bool preservePersistent;
}

/// Event notifying the navigator of the active [patternPath].
final class RouteChangedOverlayEvent extends OverlayNavigatorEvent {
  /// Creates a [RouteChangedOverlayEvent] for [patternPath].
  const RouteChangedOverlayEvent(this.patternPath);

  /// Active router pattern path, or `null` if unknown.
  final PatternPath<Object?>? patternPath;
}

/// Wraps an [OverlayNavigatorEvent] with a [CancelToken] verified before
/// admission, while queued on `commandLane`, and during execution.
final class CancelGuardedOverlayEvent extends OverlayNavigatorEvent
    implements DelegatableEvent<OverlayNavigatorEvent> {
  /// Creates a [CancelGuardedOverlayEvent] guarding [event] with
  /// [cancelToken].
  const CancelGuardedOverlayEvent(this.event, {required this.cancelToken});

  @override
  final OverlayNavigatorEvent event;

  /// Token verified prior to and during execution of [event].
  final CancelToken cancelToken;
}
