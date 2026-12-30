import 'package:dangular_state_machine/contract.dart';
import 'package:flutter/widgets.dart' show Page, Route;
import 'package:fp_path/fp_path.dart';

import '../resolver/contract.dart';
import '../route/contract.dart';

/// Signature for per-route [Page] wrappers owned by the active route scope.
typedef RoutePageDecorator =
    Page<dynamic> Function(NavigationRoute route, Page<dynamic> page);

/// Capability interface implemented by routers providing an active
/// [RoutePageDecorator] to `NavigationRouterDelegate`.
abstract interface class RoutePageDecoratorHost {
  /// Optional [Page] decorator applied to pages built for the current scope.
  RoutePageDecorator? get activePageDecorator;
}

/// Capability interface for awaiting outgoing Flutter [Route] exits.
abstract interface class RouteExitObserver {
  /// Waits until no mounted route satisfies [predicate], or [timeout] elapses.
  Future<bool> waitForExit(
    bool Function(Route<dynamic> route) predicate, {
    Duration timeout = const Duration(milliseconds: 1500),
  });
}

/// Capability interface for supervised routers that report active scope
/// attachment and lifecycle cancellation to `NavigationRouterDelegate`.
abstract interface class SupervisedRouterHost {
  /// Whether an active child router is currently attached.
  bool get hasActiveRouter;

  /// Whether this supervised router's lifecycle has been cancelled.
  bool get isCancelled;
}

/// Capability interface for routers that delegate system-back handling.
abstract interface class SystemBackHandleable {
  /// Optional handler invoked before popping a route on system back.
  Future<bool> Function()? get onSystemBack;

  /// Sets the system-back handler; returning `true` consumes the back event.
  set onSystemBack(Future<bool> Function()? handler);
}

/// Optional capability for [SystemBackHandleable] facades that compose an
/// outer handler ahead of an active child router's handler.
abstract interface class OwnedSystemBackHandleable
    implements SystemBackHandleable {
  /// Clears this facade's own [onSystemBack] handler only when it is
  /// identical to [handler].
  bool clearOnSystemBack(Future<bool> Function() handler);
}

/// Public router interface for reading route state and dispatching navigation.
abstract interface class NavigationRouter implements EventSink<RouterEvent> {
  /// Reactive stream of [RouterState] snapshots.
  StateSource<RouterState> get state;

  /// Current synchronous snapshot of the router state.
  RouterState get currentState;

  /// Whether disposal is currently in progress.
  bool get isDisposing;

  /// Whether this router has been disposed or detached.
  bool get isDisposed;

  /// Pushes [route] onto the stack according to [policy].
  Future<void> pushRoute(
    NavigationRoute route, {
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });

  /// Pops the top route from the stack when more than one route is present.
  Future<void> pop({RouterQueuePolicy policy = RouterQueuePolicy.sequential});

  /// Pops routes from the top until [predicate] returns `true` or root remains.
  Future<void> popUntil(
    bool Function(NavigationRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });

  /// Replaces the top route in the stack with [route].
  Future<void> replaceTop(
    NavigationRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });

  /// Replaces the entire navigation stack with [routes].
  Future<void> setStack(
    List<NavigationRoute> routes, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  });
}

final class _RouterScopeGeneration {
  const _RouterScopeGeneration._();
}

/// Immutable snapshot of the active navigation stack.
final class RouterState {
  /// Creates a [RouterState] with a non-empty, unmodifiable [stack].
  RouterState({
    required List<NavigationRoute> stack,
    this.scopeId,
    this.scopeGeneration = 0,
    IdentityKey? pageIdentityPrefix,
  }) : stack = List.unmodifiable(stack),
       pageIdentityPrefix =
           pageIdentityPrefix ??
           (scopeGeneration == 0
               ? IdentityKey.root
               : scopePrefix(scopeGeneration)) {
    if (stack.isEmpty) {
      throw ArgumentError.value(stack, 'stack', 'Cannot be empty');
    }
    if (scopeGeneration < 0) {
      throw ArgumentError.value(
        scopeGeneration,
        'scopeGeneration',
        'Must be non-negative',
      );
    }
  }

  /// Active routes ordered from root (`first`) to top (`last`).
  final List<NavigationRoute> stack;

  /// Optional identifier of the active route scope that owns this snapshot.
  final String? scopeId;

  /// Monotonic route scope generation isolating cached pages across switches.
  final int scopeGeneration;

  /// Hierarchical [IdentityKey] prefix composed across nested switching layers.
  ///
  /// For a single switching layer this equals `scopePrefix(scopeGeneration)`.
  /// Outer switching routers or supervisors compose their prefix in front of
  /// inner prefixes via `/` so each layer strips its own prefix cleanly during
  /// [PopRouterEvent.forPage].
  final IdentityKey pageIdentityPrefix;

  /// Topmost route on [stack].
  NavigationRoute get currentRoute => stack.last;

  /// Canonical path of [currentRoute].
  CanonicalPath<Object?> get currentPath => currentRoute.path;

  /// Pattern path of [currentRoute].
  PatternPath<Object?> get currentPatternPath => currentRoute.patternPath;

  /// Whether popping is permitted (more than one route on [stack]).
  bool get canPop => stack.length > 1;

  /// Number of routes currently on [stack].
  int get length => stack.length;

  /// Canonical [IdentityKey] prefix scoping page identities for [generation].
  ///
  /// Always returns a non-root [TypedIdentityKey] segment (including when
  /// [generation] is `0`) so nested proxy layers compose uniquely without
  /// colliding across `(outerGen, innerGen)` pairs.
  static IdentityKey scopePrefix(int generation) =>
      TypedIdentityKey<_RouterScopeGeneration>(
        ValueIdentityKey<int>(generation),
      );

  /// Deterministic page [IdentityKey] for the route at [index].
  IdentityKey pageIdentityAt(int index) {
    final route = stack[index];
    return IdentityKey.fromSegments(<IdentityKey>[
      pageIdentityPrefix,
      route.key,
      ValueIdentityKey<int>(index),
      route.path.identityKey,
    ]);
  }

  /// Deterministic Flutter widget reconciliation [IdentityKey] for the route
  /// at [index], honoring [NavigationRoute.pageRetention].
  ///
  /// Omits [pageIdentityPrefix] when `pageRetention.acrossScopes` is `true`
  /// and omits `route.path.identityKey` when `pageRetention.onPathChange` is
  /// `true`, while [pageIdentityAt] continues to enforce cache invalidation
  /// and scope-isolated `PopRouterEvent.forPage` delivery.
  IdentityKey pageKeyIdentityAt(int index) {
    final route = stack[index];
    final retention = route.pageRetention;
    if (!retention.onPathChange && !retention.acrossScopes) {
      return pageIdentityAt(index);
    }
    return IdentityKey.fromSegments(<IdentityKey>[
      if (!retention.acrossScopes) pageIdentityPrefix,
      route.key,
      ValueIdentityKey<int>(index),
      if (!retention.onPathChange) route.path.identityKey,
    ]);
  }

  /// Returns a snapshot preserving [stack] under [scopeId] and
  /// [scopeGeneration], composing [scopeGeneration]'s prefix (and optional
  /// [scopeToken]) ahead of any existing inner [pageIdentityPrefix].
  RouterState withScope({
    required String? scopeId,
    required int scopeGeneration,
    IdentityKey? scopeToken,
  }) {
    final layerPrefix = scopeToken == null
        ? scopePrefix(scopeGeneration)
        : scopePrefix(scopeGeneration) / scopeToken;
    final composedPrefix = layerPrefix / pageIdentityPrefix;
    if (this.scopeId == scopeId &&
        this.scopeGeneration == scopeGeneration &&
        pageIdentityPrefix == composedPrefix) {
      return this;
    }
    return RouterState(
      stack: stack,
      scopeId: scopeId,
      scopeGeneration: scopeGeneration,
      pageIdentityPrefix: composedPrefix,
    );
  }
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

/// Base class for navigation events processed by a [NavigationRouter].
abstract class RouterEvent {
  /// Creates a [RouterEvent] with the given queue [policy].
  const RouterEvent({this.policy = RouterQueuePolicy.sequential});

  /// Queue policy controlling how concurrent events of this type are handled.
  final RouterQueuePolicy policy;
}

/// Event that pushes [route] onto the navigation stack.
final class PushRouterEvent extends RouterEvent {
  /// Creates a [PushRouterEvent] for [route].
  const PushRouterEvent(
    this.route, {
    this.allowDuplicate = false,
    super.policy,
  });

  /// Route to push onto the stack.
  final NavigationRoute route;

  /// Whether to push even if [route.path] matches the current top path.
  final bool allowDuplicate;
}

/// Event that pops the top route or removes a specific cached page identity.
final class PopRouterEvent extends RouterEvent {
  /// Creates a [PopRouterEvent] that pops the current top route.
  const PopRouterEvent({super.policy}) : pageIdentity = null;

  /// Synchronizes a Navigator removal against the stack at execution time.
  const PopRouterEvent.forPage(this.pageIdentity, {super.policy});

  /// Cached page identity removed by `Navigator`, or `null` for top pop.
  final IdentityKey? pageIdentity;
}

/// Event that pops routes until [predicate] returns `true`.
final class PopUntilRouterEvent extends RouterEvent {
  /// Creates a [PopUntilRouterEvent] with [predicate].
  const PopUntilRouterEvent(this.predicate, {super.policy});

  /// Stopping condition tested against routes from top down.
  final bool Function(NavigationRoute route) predicate;
}

/// Event that replaces the topmost route with [route].
final class ReplaceTopRouterEvent extends RouterEvent {
  /// Creates a [ReplaceTopRouterEvent] for [route].
  const ReplaceTopRouterEvent(this.route, {super.policy});

  /// Replacement route placed at the top of the stack.
  final NavigationRoute route;
}

/// Event that replaces the entire route stack with [routes].
final class SetStackRouterEvent extends RouterEvent {
  /// Creates a [SetStackRouterEvent] with an unmodifiable [routes] list.
  SetStackRouterEvent(List<NavigationRoute> routes, {super.policy})
    : routes = List.unmodifiable(routes);

  /// Complete replacement stack ordered from root to top.
  final List<NavigationRoute> routes;
}

/// Event that parses and resolves an inbound [uri] before mutating the stack.
final class ResolveRawPathRouterEvent extends RouterEvent {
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

/// Wraps a [RouterEvent] with a [CancelToken] verified right before execution.
///
/// If [cancelToken] is already cancelled when the router FIFO queue dequeues
/// this event, the router settles the event without mutating the stack.
final class CancelGuardedRouterEvent extends RouterEvent
    implements DelegatableEvent<RouterEvent> {
  /// Creates a [CancelGuardedRouterEvent] guarding [event] with [cancelToken].
  CancelGuardedRouterEvent(this.event, {required this.cancelToken})
    : super(policy: event.policy);

  @override
  final RouterEvent event;

  /// Token verified prior to executing [event] on the router queue.
  final CancelToken cancelToken;
}
