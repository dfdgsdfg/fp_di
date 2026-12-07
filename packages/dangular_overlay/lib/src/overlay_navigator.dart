import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';

import 'overlay_route.dart';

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
  final PatternPath? currentPatternPath;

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

  /// Pushes [route] onto the overlay stack, replacing any matching id.
  Future<void> push(OverlayRoute<dynamic> route);

  /// Dismisses the overlay with [id], completing its future with [result].
  Future<void> pop(String id, [Object? result]);

  /// Removes non-preserved overlays, optionally keeping pinned or persistent
  /// routes.
  Future<void> popAll({
    bool includePinned = false,
    bool includePersistent = false,
  });

  /// Updates the active route pattern path for route-filtered overlays.
  Future<void> setCurrentPatternPath(PatternPath? patternPath);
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

/// Event that pops the overlay matching [id] with an optional [result].
final class PopOverlayEvent extends OverlayNavigatorEvent {
  /// Creates a [PopOverlayEvent] for [id].
  const PopOverlayEvent({required this.id, this.result});

  /// Identifier of the overlay route to dismiss.
  final String id;

  /// Result passed to the dismissed route's completion future.
  final Object? result;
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

/// Event notifying the navigator of the active [patternPath].
final class RouteChangedOverlayEvent extends OverlayNavigatorEvent {
  /// Creates a [RouteChangedOverlayEvent] for [patternPath].
  const RouteChangedOverlayEvent(this.patternPath);

  /// Active router pattern path, or `null` if unknown.
  final PatternPath? patternPath;
}

/// Call [init] before dispatching events. Dispose after all hosts unmount.
class OverlayNavigatorStateMachine
    extends StateMachineBase<OverlayNavigatorState, OverlayNavigatorEvent>
    implements OverlayNavigator {
  /// Creates an [OverlayNavigatorStateMachine].
  OverlayNavigatorStateMachine({
    bool? debugModeOverride,
    List<Command<OverlayNavigatorState, dynamic>> extraCommands = const [],
  }) : _extraCommands = List.unmodifiable(extraCommands),
       debugMode = _debugEnabled(debugModeOverride),
       super(initialState: OverlayNavigatorState());

  /// Whether debug-only overlay routes are accepted when pushed.
  final bool debugMode;
  final List<Command<OverlayNavigatorState, dynamic>> _extraCommands;

  @override
  OverlayNavigatorState get currentState => state.value;
  @override
  Future<void> push(OverlayRoute<dynamic> route) =>
      addCompletable(PushOverlayEvent(route));
  @override
  Future<void> pop(String id, [Object? result]) =>
      addCompletable(PopOverlayEvent(id: id, result: result));
  @override
  Future<void> popAll({
    bool includePinned = false,
    bool includePersistent = false,
  }) => addCompletable(
    PopAllOverlayEvent(
      includePinned: includePinned,
      includePersistent: includePersistent,
    ),
  );
  @override
  Future<void> setCurrentPatternPath(PatternPath? patternPath) =>
      addCompletable(RouteChangedOverlayEvent(patternPath));

  // Overrides are confined to assertion-enabled builds, including tests.
  static bool _debugEnabled(bool? override) {
    var enabled = false;
    assert(() {
      enabled = override ?? true;
      return true;
    }());
    return enabled;
  }

  @override
  List<Command<OverlayNavigatorState, dynamic>> get commands => [
    for (final type in [
      PushOverlayEvent,
      PopOverlayEvent,
      PopAllOverlayEvent,
      RouteChangedOverlayEvent,
    ])
      if (!_extraCommands.any((command) => command.eventType == type))
        _OverlayCommand(type, this),
    ..._extraCommands,
  ];

  void _apply(CommandContext<OverlayNavigatorState, OverlayNavigatorEvent> c) {
    final old = c.currentState;
    var stack = old.stack;
    var path = old.currentPatternPath;
    final removed = <OverlayRoute<dynamic>>[];
    switch (c.event) {
      case PushOverlayEvent(:final route):
        if (route is DebugOverlayRoute && !debugMode) {
          route.onDismiss(null);
          return;
        }
        removed.addAll(stack.where((r) => r.id == route.id));
        stack = [...stack.where((r) => r.id != route.id), route];
      case PopOverlayEvent(:final id, :final result):
        final matches = stack.where((r) => r.id == id).toList();
        // Validate the result before removing the route.
        for (final route in matches) {
          route.dismissDynamic(result);
        }
        stack = stack.where((r) => r.id != id).toList();
      case PopAllOverlayEvent(:final includePinned, :final includePersistent):
        bool preserve(OverlayRoute<dynamic> r) =>
            r.layer == OverlayLayer.persistent
            ? !includePersistent
            : r.isPinned && !includePinned;
        removed.addAll(stack.where((r) => !preserve(r)));
        stack = stack.where(preserve).toList();
      case RouteChangedOverlayEvent(:final patternPath):
        path = patternPath;
      default:
        throw UnsupportedError(
          "Unsupported overlay event: ${c.event.runtimeType}",
        );
    }
    c.emit(OverlayNavigatorState(stack: stack, currentPatternPath: path));
    for (final route in removed) {
      route.onDismiss(null);
    }
  }

  @override
  void onDispose() {
    for (final route in state.value.stack) {
      route.onDismiss(null);
    }
  }
}

final class _OverlayCommand
    extends Command<OverlayNavigatorState, OverlayNavigatorEvent> {
  const _OverlayCommand(this.eventType, this.machine);
  @override
  final Type eventType;
  final OverlayNavigatorStateMachine machine;
  @override
  void execute(
    CommandContext<OverlayNavigatorState, OverlayNavigatorEvent> c,
  ) => machine._apply(c);
}
