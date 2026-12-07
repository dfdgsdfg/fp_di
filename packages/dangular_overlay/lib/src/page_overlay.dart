import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart'
    hide VoidCallback;
import 'package:flutter/widgets.dart' hide OverlayRoute;

import 'overlay_host_view.dart';
import 'overlay_route.dart';

/// Declarative overlay route scoped to a single page lifecycle.
class PageOverlayRoute<T> extends OverlayRoute<T> {
  /// Creates a [PageOverlayRoute].
  PageOverlayRoute({
    required this.id,
    required this.builder,
    this.priority = 0,
  });
  @override
  final String id;
  @override
  final WidgetBuilder builder;
  @override
  final int priority;
  @override
  OverlayLayer get layer => OverlayLayer.dialog;
}

/// Target interface for pushing and dismissing page-scoped overlays.
abstract interface class PageOverlayTarget {
  /// Whether this target is initialized and not yet disposing or disposed.
  bool get isAlive;

  /// Pushes [route] onto the page overlay stack.
  void pushPageOverlay(PageOverlayRoute<dynamic> route);

  /// Dismisses the page overlay matching [id] with an optional [result].
  void popPageOverlay(String id, [Object? result]);

  /// Dismisses all overlays currently on this page target.
  void popAllPageOverlays();
}

/// Immutable snapshot of a page's active [PageOverlayRoute] stack.
final class PageOverlayState {
  /// Creates a [PageOverlayState] with an unmodifiable [stack].
  PageOverlayState({List<PageOverlayRoute<dynamic>> stack = const []})
    : stack = List.unmodifiable(stack);

  /// Active page-scoped overlay routes in insertion order.
  final List<PageOverlayRoute<dynamic>> stack;
}

/// Base class for events handled by [PageOverlayStateMachine].
abstract class PageOverlayEvent {
  /// Creates a [PageOverlayEvent].
  const PageOverlayEvent();
}

/// Event that pushes [route] onto the page overlay stack.
final class PushPageOverlayEvent extends PageOverlayEvent {
  /// Creates a [PushPageOverlayEvent] for [route].
  const PushPageOverlayEvent(this.route);

  /// Page overlay route to push.
  final PageOverlayRoute<dynamic> route;
}

/// Event that dismisses the page overlay matching [id] with [result].
final class PopPageOverlayEvent extends PageOverlayEvent {
  /// Creates a [PopPageOverlayEvent] for [id].
  const PopPageOverlayEvent(this.id, [this.result]);

  /// Identifier of the page overlay route to dismiss.
  final String id;

  /// Optional result passed to the route's completion future.
  final Object? result;
}

/// Event that clears all overlays from the page overlay stack.
final class PopAllPageOverlaysEvent extends PageOverlayEvent {
  /// Creates a [PopAllPageOverlaysEvent].
  const PopAllPageOverlaysEvent();
}

/// Initialize before dispatch or host mounting. The host disposes this machine
/// when its page lifecycle ends. Unhosted machines require explicit disposal.
class PageOverlayStateMachine
    extends StateMachineBase<PageOverlayState, PageOverlayEvent>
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

/// Place inside [OverlayHostView.child] to keep local overlays below app lanes.
class PageOverlayHost extends StatefulWidget {
  /// Creates a [PageOverlayHost] backed by [pageOverlay].
  const PageOverlayHost({
    super.key,
    required this.pageOverlay,
    required this.child,
  });

  /// State machine managing local overlays for this page subtree.
  final PageOverlayStateMachine pageOverlay;

  /// Page content rendered beneath local overlays.
  final Widget child;
  @override
  State<PageOverlayHost> createState() => _PageOverlayHostState();
}

class _PageOverlayHostState extends State<PageOverlayHost>
    with HostRebuild<PageOverlayHost> {
  VoidCallback? _unsubscribe;
  void _subscribe() {
    _unsubscribe = widget.pageOverlay.state.listen((_) => requestHostRebuild());
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(PageOverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageOverlay != widget.pageOverlay) {
      _unsubscribe?.call();
      final result = oldWidget.pageOverlay.dispose();
      if (result is Future<void>) unawaited(result);
      _subscribe();
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    final result = widget.pageOverlay.dispose();
    if (result is Future<void>) unawaited(result);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries =
        widget.pageOverlay.state.value.stack.asMap().entries.toList()
          ..sort((a, b) {
            final priority = b.value.priority.compareTo(a.value.priority);
            return priority == 0 ? a.key.compareTo(b.key) : priority;
          });
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        for (final entry in entries)
          OverlayRouteNavigator.scope(
            key: ObjectKey(entry.value),
            onPop: (result) =>
                widget.pageOverlay.popPageOverlay(entry.value.id, result),
            builder: entry.value.builder,
          ),
      ],
    );
  }
}
