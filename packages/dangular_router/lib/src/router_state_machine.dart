import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';

import 'route.dart';
import 'route_parser.dart';
import 'route_resolver.dart';

/// Capability interface for routers that delegate system-back handling.
abstract interface class SystemBackHandleable {
  /// Optional handler invoked before popping a route on system back.
  Future<bool> Function()? get onSystemBack;

  /// Sets the system-back handler; returning `true` consumes the back event.
  set onSystemBack(Future<bool> Function()? handler);
}

/// Public router interface for reading route state and dispatching navigation.
abstract interface class AppRouter implements EventSink<RouterEvent> {
  /// Reactive stream of [RouterState] snapshots.
  StateSource<RouterState> get state;

  /// Current synchronous snapshot of the router state.
  RouterState get currentState;

  /// Whether this router has been disposed or detached.
  bool get isDisposed;

  /// Pushes [route] onto the stack according to [policy].
  Future<void> pushRoute(
    AppRoute route, {
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });

  /// Pops the top route from the stack when more than one route is present.
  Future<void> pop({RouterQueuePolicy policy = RouterQueuePolicy.sequential});

  /// Pops routes from the top until [predicate] returns `true` or root remains.
  Future<void> popUntil(
    bool Function(AppRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });

  /// Replaces the top route in the stack with [route].
  Future<void> replaceTop(
    AppRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });

  /// Replaces the entire navigation stack with [routes].
  Future<void> setStack(
    List<AppRoute> routes, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });
}

/// Immutable snapshot of the active navigation stack.
final class RouterState {
  /// Creates a [RouterState] with a non-empty, unmodifiable [stack].
  RouterState({required List<AppRoute> stack})
    : stack = List.unmodifiable(stack) {
    if (stack.isEmpty) {
      throw ArgumentError.value(stack, 'stack', 'Cannot be empty');
    }
  }

  /// Active routes ordered from root (`first`) to top (`last`).
  final List<AppRoute> stack;

  /// Topmost route on [stack].
  AppRoute get currentRoute => stack.last;

  /// Canonical path of [currentRoute].
  CanonicalPath get currentPath => currentRoute.path;

  /// Pattern path of [currentRoute].
  PatternPath get currentPatternPath => currentRoute.patternPath;

  /// Whether popping is permitted (more than one route on [stack]).
  bool get canPop => stack.length > 1;

  /// Number of routes currently on [stack].
  int get length => stack.length;
}

/// Queuing behavior applied when multiple events of the same type are queued.
enum RouterQueuePolicy {
  /// Execute events strictly in FIFO arrival order.
  sequential,

  /// Drop queued pending events of the same runtime type before enqueuing.
  restartable,

  /// Ignore new events if one of the same runtime type is active or queued.
  droppable,
}

/// Base class for navigation events processed by [RouterStateMachine].
abstract class RouterEvent {
  /// Creates a [RouterEvent] with the given queue [policy].
  const RouterEvent({this.policy = RouterQueuePolicy.sequential});

  /// Queue policy controlling how concurrent events of this type are handled.
  final RouterQueuePolicy policy;
}

/// Event that pushes [route] onto the navigation stack.
class PushRouterEvent extends RouterEvent {
  /// Creates a [PushRouterEvent] for [route].
  const PushRouterEvent(
    this.route, {
    this.allowDuplicate = false,
    super.policy,
  });

  /// Route to push onto the stack.
  final AppRoute route;

  /// Whether to push even if [route.path] matches the current top path.
  final bool allowDuplicate;
}

/// Event that pops the top route or removes a specific cached page identity.
class PopRouterEvent extends RouterEvent {
  /// Creates a [PopRouterEvent] that pops the current top route.
  const PopRouterEvent({super.policy}) : pageIdentity = null;

  /// Synchronizes a Navigator removal against the stack at execution time.
  const PopRouterEvent.forPage(this.pageIdentity, {super.policy});

  /// Cached page identity removed by `Navigator`, or `null` for top pop.
  final String? pageIdentity;
}

/// Event that pops routes until [predicate] returns `true`.
class PopUntilRouterEvent extends RouterEvent {
  /// Creates a [PopUntilRouterEvent] with [predicate].
  const PopUntilRouterEvent(this.predicate, {super.policy});

  /// Stopping condition tested against routes from top down.
  final bool Function(AppRoute route) predicate;
}

/// Event that replaces the topmost route with [route].
class ReplaceTopRouterEvent extends RouterEvent {
  /// Creates a [ReplaceTopRouterEvent] for [route].
  const ReplaceTopRouterEvent(this.route, {super.policy});

  /// Replacement route placed at the top of the stack.
  final AppRoute route;
}

/// Event that replaces the entire route stack with [routes].
class SetStackRouterEvent extends RouterEvent {
  /// Creates a [SetStackRouterEvent] with an unmodifiable [routes] list.
  SetStackRouterEvent(List<AppRoute> routes, {super.policy})
    : routes = List.unmodifiable(routes);

  /// New route stack to apply.
  final List<AppRoute> routes;
}

/// Event that parses and resolves an inbound [uri] into a stack mutation.
class ResolveRawPathRouterEvent extends RouterEvent {
  /// Creates a [ResolveRawPathRouterEvent] for [uri].
  const ResolveRawPathRouterEvent(
    this.uri, {
    required this.entryType,
    this.mutationType = RouteStackMutationType.setStack,
    super.policy,
  });

  /// Inbound URI to parse and resolve.
  final Uri uri;

  /// Entry-point descriptor passed to [RouteResolver.resolve].
  final Object? entryType;

  /// Requested stack mutation type passed to [RouteResolver.resolve].
  final RouteStackMutationType mutationType;
}

/// One FIFO queue serializes commands across all router event types.
///
/// Initialize the machine before dispatch. Extra commands can replace defaults
/// or handle app-defined subtypes of the public router events.
class RouterStateMachine extends StateMachineBase<RouterState, RouterEvent>
    implements AppRouter, SystemBackHandleable {
  /// Creates a [RouterStateMachine] starting with [initialRoutes].
  RouterStateMachine({
    required List<AppRoute> initialRoutes,
    this.parser,
    this.resolver,
    List<Command<RouterState, dynamic>> extraCommands = const [],
    super.observers,
    super.parentCancelToken,
  }) : _extraCommands = List.unmodifiable(extraCommands),
       super(initialState: RouterState(stack: initialRoutes));

  /// Optional parser used by [ResolveRawPathRouterEvent].
  final RouteParser? parser;

  /// Optional resolver used by [ResolveRawPathRouterEvent].
  final RouteResolver<dynamic>? resolver;
  final List<Command<RouterState, dynamic>> _extraCommands;
  final _queue = Queue<_QueueEntry>();
  _QueueEntry? _active;

  @override
  Future<bool> Function()? onSystemBack;
  @override
  RouterState get currentState => state.value;

  @override
  List<Command<RouterState, dynamic>> get commands {
    final defaults = <Command<RouterState, dynamic>>[
      for (final type in [
        PushRouterEvent,
        PopRouterEvent,
        PopUntilRouterEvent,
        ReplaceTopRouterEvent,
        SetStackRouterEvent,
        ResolveRawPathRouterEvent,
      ])
        _RouterCommand(type, this),
    ];
    return [
      ...defaults.where(
        (d) => !_extraCommands.any((c) => c.eventType == d.eventType),
      ),
      ..._extraCommands,
    ];
  }

  @override
  Future<void> pushRoute(
    AppRoute route, {
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(
    PushRouterEvent(route, allowDuplicate: allowDuplicate, policy: policy),
  );
  @override
  Future<void> pop({RouterQueuePolicy policy = RouterQueuePolicy.sequential}) =>
      addCompletable(PopRouterEvent(policy: policy));
  @override
  Future<void> popUntil(
    bool Function(AppRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(PopUntilRouterEvent(predicate, policy: policy));
  @override
  Future<void> replaceTop(
    AppRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(ReplaceTopRouterEvent(route, policy: policy));
  @override
  Future<void> setStack(
    List<AppRoute> routes, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(SetStackRouterEvent(routes, policy: policy));

  @override
  FutureOr<void> scheduleEvent(
    RouterEvent event,
    FutureOr<void> Function(RouterEvent) run, {
    required bool shouldComplete,
  }) {
    if (isDisposed || isDisposing || cancelToken.isCancelled) return null;
    final type = event.runtimeType;
    if (event.policy == RouterQueuePolicy.droppable &&
        (_active?.event.runtimeType == type ||
            _queue.any((e) => e.event.runtimeType == type))) {
      return null;
    }
    if (event.policy == RouterQueuePolicy.restartable) {
      for (final pending
          in _queue.where((e) => e.event.runtimeType == type).toList()) {
        _queue.remove(pending);
        pending.settle();
      }
    }
    final entry = _QueueEntry(event, run);
    _queue.add(entry);
    _drain();
    return entry.done.future;
  }

  void _drain() {
    if (_active != null ||
        _queue.isEmpty ||
        isDisposed ||
        isDisposing ||
        cancelToken.isCancelled) {
      return;
    }
    final entry = _active = _queue.removeFirst();
    void finish() {
      entry.settle();
      _active = null;
      _drain();
    }

    try {
      final result = entry.run(entry.event);
      if (result is Future<void>) {
        unawaited(result.whenComplete(finish));
      } else {
        finish();
      }
    } catch (_) {
      finish();
      rethrow;
    }
  }

  @override
  FutureOr<void> dispose() {
    for (final entry in _queue) {
      entry.settle();
    }
    _queue.clear();
    _active?.settle();
    onSystemBack = null;
    return super.dispose();
  }

  void _apply(CommandContext<RouterState, RouterEvent> context) {
    final event = context.event;
    final stack = context.currentState.stack;
    switch (event) {
      case PushRouterEvent():
        if (event.allowDuplicate || stack.last.path != event.route.path) {
          context.emit(RouterState(stack: [...stack, event.route]));
        }
      case PopRouterEvent():
        if (stack.length > 1) {
          final identity = event.pageIdentity;
          if (identity == null) {
            context.emit(
              RouterState(stack: stack.sublist(0, stack.length - 1)),
            );
          } else {
            final next = [
              for (var i = 0; i < stack.length; i++)
                if ('${stack[i].key}#$i#${stack[i].path}' != identity) stack[i],
            ];
            if (next.length != stack.length) {
              context.emit(RouterState(stack: next));
            }
          }
        }
      case PopUntilRouterEvent():
        var end = stack.length;
        while (end > 1 && !event.predicate(stack[end - 1])) {
          end--;
        }
        if (end != stack.length) {
          context.emit(RouterState(stack: stack.sublist(0, end)));
        }
      case ReplaceTopRouterEvent():
        context.emit(
          RouterState(stack: [...stack.take(stack.length - 1), event.route]),
        );
      case SetStackRouterEvent():
        context.emit(RouterState(stack: event.routes));
      case ResolveRawPathRouterEvent():
        final routeParser = parser;
        final routeResolver = resolver;
        if (routeParser == null || routeResolver == null) {
          throw StateError(
            'Configure a RouteParser and RouteResolver to resolve URLs.',
          );
        }
        final result = routeResolver.resolve(
          routeParser.parseResult(event.uri),
          entryType: event.entryType,
          mutationType: event.mutationType,
        );
        switch (result) {
          case RouteResolveRejected():
            return;
          case RouteResolveProceed(:final routes, :final mutationType):
            _applyResolved(context, routes, mutationType);
          case RouteResolveRedirect(:final routes, :final mutationType):
            _applyResolved(context, routes, mutationType);
        }
      default:
        throw UnsupportedError(
          "Unsupported router event: ${event.runtimeType}",
        );
    }
  }

  void _applyResolved(
    CommandContext<RouterState, RouterEvent> context,
    List<AppRoute> routes,
    RouteStackMutationType mutation,
  ) {
    final stack = context.currentState.stack;
    switch (mutation) {
      case RouteStackMutationType.none:
        return;
      case RouteStackMutationType.setStack:
        context.emit(RouterState(stack: routes));
      case RouteStackMutationType.push:
        final next = [...stack];
        for (final route in routes) {
          if (next.last.path != route.path) next.add(route);
        }
        context.emit(RouterState(stack: next));
      case RouteStackMutationType.replaceTop:
        if (routes.isEmpty) {
          throw ArgumentError.value(routes, 'routes', 'Cannot be empty');
        }
        context.emit(
          RouterState(stack: [...stack.take(stack.length - 1), ...routes]),
        );
      case RouteStackMutationType.pop:
        if (stack.length > 1) {
          context.emit(RouterState(stack: stack.sublist(0, stack.length - 1)));
        }
      case RouteStackMutationType.popUntil:
        if (routes.isEmpty) {
          throw ArgumentError.value(
            routes,
            'routes',
            'A target route is required',
          );
        }
        var end = stack.length;
        while (end > 1 && stack[end - 1].path != routes.last.path) {
          end--;
        }
        context.emit(RouterState(stack: stack.sublist(0, end)));
    }
  }
}

final class _RouterCommand extends Command<RouterState, RouterEvent> {
  const _RouterCommand(this.eventType, this.router);
  @override
  final Type eventType;
  final RouterStateMachine router;
  @override
  void execute(CommandContext<RouterState, RouterEvent> context) =>
      router._apply(context);
}

final class _QueueEntry {
  _QueueEntry(this.event, this.run);
  final RouterEvent event;
  final FutureOr<void> Function(RouterEvent) run;
  final done = Completer<void>();
  void settle() {
    if (!done.isCompleted) done.complete();
  }
}
