import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import '../route/overlay_routes.dart';
import 'contract.dart';

/// Call [init] before dispatching events. Dispose after all hosts unmount.
class OverlayNavigatorStateMachine
    extends CommandStateMachine<OverlayNavigatorState, OverlayNavigatorEvent>
    implements OverlayNavigator {
  /// Creates an [OverlayNavigatorStateMachine].
  OverlayNavigatorStateMachine({
    bool? debugModeOverride,
    List<Command<OverlayNavigatorState, dynamic>> extraCommands = const [],
  }) : debugMode = _debugEnabled(debugModeOverride),
       super(initialState: OverlayNavigatorState()) {
    for (final type in const [
      PushOverlayEvent,
      PopOverlayEvent,
      PopOverlayByPrefixEvent,
      PopAllOverlayEvent,
      RouteChangedOverlayEvent,
    ]) {
      if (!extraCommands.any((command) => command.eventType == type)) {
        on(_OverlayCommand(type, this));
      }
    }
    extraCommands.forEach(onDelegated);
  }

  /// Whether debug-only overlay routes are accepted when pushed.
  final bool debugMode;

  @override
  OverlayNavigatorState get currentState => state.value;
  @override
  Future<void> push(OverlayRoute<dynamic> route) =>
      addCompletable(PushOverlayEvent(route));
  @override
  Future<void> pop(IdentityKey key, [Object? result]) =>
      addCompletable(PopOverlayEvent(key: key, result: result));
  @override
  Future<void> popByPrefix(
    IdentityKey prefix, {
    bool includePinned = false,
    bool includePersistent = false,
  }) => addCompletable(
    PopOverlayByPrefixEvent(
      prefix: prefix,
      includePinned: includePinned,
      includePersistent: includePersistent,
    ),
  );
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
  Future<void> setCurrentPatternPath(PatternPath<Object?>? patternPath) =>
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
        removed.addAll(stack.where((r) => r.key == route.key));
        stack = [...stack.where((r) => r.key != route.key), route];
      case PopOverlayEvent(:final key, :final result):
        final matches = stack.where((r) => r.key == key).toList();
        // Validate the result before removing the route.
        for (final route in matches) {
          route.dismissDynamic(result);
        }
        stack = stack.where((r) => r.key != key).toList();
      case PopOverlayByPrefixEvent(
        :final prefix,
        :final includePinned,
        :final includePersistent,
      ):
        bool preserve(OverlayRoute<dynamic> r) =>
            !r.key.hasPrefix(prefix) ||
            _preserveByLayer(
              r,
              includePinned: includePinned,
              includePersistent: includePersistent,
            );
        removed.addAll(stack.where((r) => !preserve(r)));
        stack = stack.where(preserve).toList();
      case PopAllOverlayEvent(:final includePinned, :final includePersistent):
        bool preserve(OverlayRoute<dynamic> r) => _preserveByLayer(
          r,
          includePinned: includePinned,
          includePersistent: includePersistent,
        );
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

  static bool _preserveByLayer(
    OverlayRoute<dynamic> route, {
    required bool includePinned,
    required bool includePersistent,
  }) => route.layer == OverlayLayer.persistent
      ? !includePersistent
      : route.isPinned && !includePinned;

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
