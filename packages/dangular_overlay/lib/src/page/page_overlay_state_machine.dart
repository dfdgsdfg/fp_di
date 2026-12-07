import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';

/// Initialize before dispatch or host mounting. The host disposes this machine
/// when its page lifecycle ends. Unhosted machines require explicit disposal.
class PageOverlayStateMachine
    extends CommandStateMachine<PageOverlayState, PageOverlayEvent>
    implements PageOverlayTarget {
  /// Creates a [PageOverlayStateMachine].
  PageOverlayStateMachine({
    List<Command<PageOverlayState, dynamic>> extraCommands = const [],
  }) : _extraCommands = List.unmodifiable(extraCommands),
       super(initialState: PageOverlayState());
  final List<Command<PageOverlayState, dynamic>> _extraCommands;
  @override
  bool get isAlive => isInitialized && !isDisposing && !isDisposed;
  @override
  void pushPageOverlay(PageOverlayRoute<dynamic> route) {
    if (!isAlive) {
      route.onDismiss(null);
      return;
    }
    add(PushPageOverlayEvent(route));
  }

  @override
  void popPageOverlay(String id, [Object? result]) =>
      add(PopPageOverlayEvent(id, result));
  @override
  void popAllPageOverlays() => add(const PopAllPageOverlaysEvent());
  @override
  List<Command<PageOverlayState, dynamic>> get commands => [
    for (final type in [
      PushPageOverlayEvent,
      PopPageOverlayEvent,
      PopAllPageOverlaysEvent,
    ])
      if (!_extraCommands.any((command) => command.eventType == type))
        _PageCommand(type, this),
    ..._extraCommands,
  ];
  void _apply(CommandContext<PageOverlayState, PageOverlayEvent> c) {
    final old = c.currentState.stack;
    final removed = <PageOverlayRoute<dynamic>>[];
    final List<PageOverlayRoute<dynamic>> next;
    switch (c.event) {
      case PushPageOverlayEvent(:final route):
        removed.addAll(old.where((r) => r.id == route.id));
        next = [...old.where((r) => r.id != route.id), route];
      case PopPageOverlayEvent(:final id, :final result):
        for (final route in old.where((r) => r.id == id)) {
          route.dismissDynamic(result);
        }
        next = old.where((r) => r.id != id).toList();
      case PopAllPageOverlaysEvent():
        removed.addAll(old);
        next = [];
      default:
        throw UnsupportedError(
          "Unsupported page overlay event: ${c.event.runtimeType}",
        );
    }
    c.emit(PageOverlayState(stack: next));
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

final class _PageCommand extends Command<PageOverlayState, PageOverlayEvent> {
  const _PageCommand(this.eventType, this.machine);
  @override
  final Type eventType;
  final PageOverlayStateMachine machine;
  @override
  void execute(CommandContext<PageOverlayState, PageOverlayEvent> c) =>
      machine._apply(c);
}
