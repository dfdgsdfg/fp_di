import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';
import 'package:temporal_prop/temporal_prop.dart';

import 'temporal_router_visibility_observer.dart';

bool _isRouterOpen(NavigationRouter router) =>
    !router.isDisposing && !router.isDisposed;

bool _isSupervisorOpen(RouterSupervisor<dynamic> supervisor) =>
    !supervisor.isDisposing &&
    !supervisor.isDisposed &&
    !supervisor.isCancelled;

void _handleAsyncFailure<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  unawaited(
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        if (error is TemporalViolation) {
          Error.throwWithStackTrace(error, stack);
        }
        if (onError != null) {
          onError(host, error, stack);
          return;
        }
        Error.throwWithStackTrace(error, stack);
      },
    ),
  );
}

Future<void> _guardVoidFuture<H>(
  H host,
  Future<void> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  if (onError == null) return future;
  return future.then<void>(
    (_) {},
    onError: (Object error, StackTrace stack) {
      if (error is TemporalViolation) {
        Error.throwWithStackTrace(error, stack);
      }
      onError(host, error, stack);
    },
  );
}

Future<Object?> _guardObjectFuture<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  if (onError == null) return future;
  return future.then<Object?>(
    (value) => value,
    onError: (Object error, StackTrace stack) {
      if (error is TemporalViolation) {
        Error.throwWithStackTrace(error, stack);
      }
      onError(host, error, stack);
      return null;
    },
  );
}

bool _runSyncWithOptionalError<H>(
  H host,
  void Function() action,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  try {
    action();
    return true;
  } catch (error, stack) {
    if (error is TemporalViolation || onError == null) rethrow;
    onError(host, error, stack);
    return false;
  }
}

/// Reusable one-operation [PbtAction] builders for [NavigationRouter],
/// [RouterProxy], and [RouterSupervisor] harnesses under [TemporalGenerator].
abstract final class RouterPbtActions {
  /// Builds an atomic action starting `router.init()` without blocking.
  static PbtAction<H> initRouter<H>({
    String name = 'router_init',
    int weight = 1,
    required RouterStateMachine Function(H host) routerOf,
    bool allowInitialized = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final router = routerOf(host);
      return (allowInitialized || !router.isInitialized) &&
          (allowClosed || _isRouterOpen(router));
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final result = routerOf(host).init();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardVoidFuture(host, result, onError));
        } else {
          _handleAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action dispatching an arbitrary [RouterEvent] via `add`
  /// or `addCompletable`.
  static PbtAction<H> dispatch<H>({
    String name = 'router_dispatch',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required RouterEvent Function(H host, PbtContext ctx) eventOf,
    bool useCompletable = true,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, RouterEvent event, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, RouterEvent event)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final event = eventOf(host, ctx);
      final router = routerOf(host);
      if (useCompletable) {
        final future = router.addCompletable(event);
        if (onPending != null) {
          onPending(host, event, _guardVoidFuture(host, future, onError));
        } else {
          _handleAsyncFailure(host, future, onError);
        }
      } else {
        final ok = _runSyncWithOptionalError(
          host,
          () => router.add(event),
          onError,
        );
        if (!ok) return;
      }
      onAfter?.call(host, event);
    },
  );

  /// Builds an atomic action pushing a single [NavigationRoute] without
  /// blocking on queued router commands.
  static PbtAction<H> push<H>({
    String name = 'router_push',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required NavigationRoute Function(H host, PbtContext ctx) routeOf,
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    RouterQueuePolicy Function(H host, PbtContext ctx)? policyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, NavigationRoute route, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, NavigationRoute route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      final resolvedPolicy = policyOf?.call(host, ctx) ?? policy;
      final future = routerOf(host).pushRoute(
        route,
        allowDuplicate: allowDuplicate,
        policy: resolvedPolicy,
      );
      if (onPending != null) {
        onPending(host, route, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action popping the top route without blocking.
  static PbtAction<H> pop<H>({
    String name = 'router_pop',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    RouterQueuePolicy Function(H host, PbtContext ctx)? policyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final resolvedPolicy = policyOf?.call(host, ctx) ?? policy;
      final future = routerOf(host).pop(policy: resolvedPolicy);
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action dispatching [PopRouterEvent.forPage] for a live
  /// or stale page [IdentityKey] without blocking.
  static PbtAction<H> popForPage<H>({
    String name = 'router_pop_for_page',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required IdentityKey Function(H host, PbtContext ctx) pageIdentityOf,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    RouterQueuePolicy Function(H host, PbtContext ctx)? policyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, IdentityKey identity, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, IdentityKey identity)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final identity = pageIdentityOf(host, ctx);
      final resolvedPolicy = policyOf?.call(host, ctx) ?? policy;
      final future = routerOf(host).addCompletable(
        PopRouterEvent.forPage(identity, policy: resolvedPolicy),
      );
      if (onPending != null) {
        onPending(host, identity, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, identity);
    },
  );

  /// Builds an atomic action popping routes until [predicateOf] matches.
  static PbtAction<H> popUntil<H>({
    String name = 'router_pop_until',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required bool Function(NavigationRoute route) Function(
      H host,
      PbtContext ctx,
    )
    predicateOf,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    RouterQueuePolicy Function(H host, PbtContext ctx)? policyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final resolvedPolicy = policyOf?.call(host, ctx) ?? policy;
      final future = routerOf(
        host,
      ).popUntil(predicateOf(host, ctx), policy: resolvedPolicy);
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action replacing the top route without blocking.
  static PbtAction<H> replaceTop<H>({
    String name = 'router_replace_top',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required NavigationRoute Function(H host, PbtContext ctx) routeOf,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    RouterQueuePolicy Function(H host, PbtContext ctx)? policyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, NavigationRoute route, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, NavigationRoute route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      final resolvedPolicy = policyOf?.call(host, ctx) ?? policy;
      final future = routerOf(host).replaceTop(route, policy: resolvedPolicy);
      if (onPending != null) {
        onPending(host, route, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action replacing the full stack without blocking.
  static PbtAction<H> setStack<H>({
    String name = 'router_set_stack',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required List<NavigationRoute> Function(H host, PbtContext ctx) routesOf,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    RouterQueuePolicy Function(H host, PbtContext ctx)? policyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, List<NavigationRoute> routes, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, List<NavigationRoute> routes)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final routes = routesOf(host, ctx);
      final resolvedPolicy = policyOf?.call(host, ctx) ?? policy;
      final future = routerOf(host).setStack(routes, policy: resolvedPolicy);
      if (onPending != null) {
        onPending(host, routes, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, routes);
    },
  );

  /// Builds an atomic action dispatching a [CancelGuardedRouterEvent].
  static PbtAction<H> dispatchGuarded<H>({
    String name = 'router_dispatch_guarded',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required RouterEvent Function(H host, PbtContext ctx) eventOf,
    CancelToken Function(H host, PbtContext ctx)? cancelTokenOf,
    CancelSource? Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host, PbtContext ctx)? preCancel,
    CancelReason Function(H host, PbtContext ctx)? preCancelReasonOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, RouterEvent event, Future<void> future)? onPending,
    void Function(
      H host,
      RouterEvent event,
      Future<void> future,
      CancelSource? source,
    )?
    onPendingWithSource,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, RouterEvent event)? onAfter,
  }) {
    assert(
      cancelTokenOf != null || createCancelSource != null,
      'Provide cancelTokenOf or createCancelSource.',
    );
    return PbtAction<H>.guided(
      name: name,
      weight: weight,
      guard: (host) =>
          (guard?.call(host) ?? true) &&
          (allowClosed || _isRouterOpen(routerOf(host))),
      run: (host, ctx) {
        if (label != null) ctx.classify(label);
        final source = createCancelSource?.call(host, ctx);
        if (source != null && (preCancel?.call(host, ctx) ?? false)) {
          source.cancel(
            preCancelReasonOf?.call(host, ctx) ??
                ExternalCancelReason('pbt_pre_cancel:$name'),
          );
        }
        final token = cancelTokenOf?.call(host, ctx) ?? source!.token;
        final inner = eventOf(host, ctx);
        final wrapped = CancelGuardedRouterEvent(inner, cancelToken: token);
        final future = routerOf(host).addCompletable(wrapped);
        if (onPendingWithSource != null || onPending != null) {
          final guarded = _guardVoidFuture(host, future, onError);
          onPending?.call(host, wrapped, guarded);
          onPendingWithSource?.call(host, wrapped, guarded, source);
        } else {
          _handleAsyncFailure(host, future, onError);
        }
        onAfter?.call(host, wrapped);
      },
    );
  }

  /// Builds an atomic action starting a [CommandPlan] on a
  /// [RouterStateMachine] (defaulting to its shared `commandLane`).
  static PbtAction<H> runPlan<H>({
    String name = 'router_run_plan',
    int weight = 1,
    required RouterStateMachine Function(H host) routerOf,
    required CommandPlan<RouterState, RouterEvent> Function(
      H host,
      PbtContext ctx,
    )
    buildPlan,
    DispatchPolicy Function(H host, PbtContext ctx)? dispatchOf,
    bool useRouterCommandLane = true,
    CancelSource? Function(H host, PbtContext ctx)? createCancelSource,
    bool Function(H host, PbtContext ctx)? preCancel,
    CancelReason Function(H host, PbtContext ctx)? preCancelReasonOf,
    bool allowUninitialized = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<PlanOutcome> future, CancelSource? source)?
    onStarted,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, CancelSource? source)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final router = routerOf(host);
      return (allowUninitialized || router.isInitialized) &&
          (allowClosed || _isRouterOpen(router));
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final router = routerOf(host);
      final source = createCancelSource?.call(host, ctx);
      if (source != null && (preCancel?.call(host, ctx) ?? false)) {
        source.cancel(
          preCancelReasonOf?.call(host, ctx) ??
              ExternalCancelReason('pbt_pre_cancel:$name'),
        );
      }
      final dispatch =
          dispatchOf?.call(host, ctx) ??
          (useRouterCommandLane
              ? DispatchPolicy.onLane(router.commandLane)
              : const DispatchPolicy.none());
      Future<PlanOutcome> future;
      try {
        future = router.runPlan(
          buildPlan(host, ctx),
          dispatch: dispatch,
          cancelToken: source?.token,
        );
      } catch (error, stack) {
        if (error is TemporalViolation || onError == null) rethrow;
        onError(host, error, stack);
        return;
      }
      if (onStarted != null) {
        if (onError != null) {
          unawaited(
            future.then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {
                if (error is TemporalViolation) {
                  Error.throwWithStackTrace(error, stack);
                }
                onError(host, error, stack);
              },
            ),
          );
        }
        onStarted(host, future, source);
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, source);
    },
  );

  /// Builds an atomic action cancelling a single active [CancelSource].
  static PbtAction<H> cancelToken<H>({
    String name = 'router_cancel_token',
    int weight = 1,
    required CancelSource? Function(H host, PbtContext ctx) selectSource,
    CancelReason Function(H host, PbtContext ctx)? reasonOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, CancelSource source)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) => guard?.call(host) ?? true,
    run: (host, ctx) {
      final source = selectSource(host, ctx);
      if (source == null || source.token.isCancelled) return;
      if (label != null) ctx.classify(label);
      source.cancel(
        reasonOf?.call(host, ctx) ?? ExternalCancelReason('pbt_cancel:$name'),
      );
      onAfter?.call(host, source);
    },
  );

  /// Builds an atomic action dispatching [ResolveRawPathRouterEvent].
  static PbtAction<H> resolveUri<H>({
    String name = 'router_resolve_uri',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required Uri Function(H host, PbtContext ctx) uriOf,
    Object? Function(H host, PbtContext ctx)? entryTypeOf,
    RouteStackMutationType mutationType = RouteStackMutationType.setStack,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    RouterQueuePolicy Function(H host, PbtContext ctx)? policyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Uri uri, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, Uri uri)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final uri = uriOf(host, ctx);
      final resolvedPolicy = policyOf?.call(host, ctx) ?? policy;
      final future = routerOf(host).addCompletable(
        ResolveRawPathRouterEvent(
          uri,
          entryType: entryTypeOf?.call(host, ctx),
          mutationType: mutationType,
          policy: resolvedPolicy,
        ),
      );
      if (onPending != null) {
        onPending(host, uri, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, uri);
    },
  );

  /// Builds an atomic action switching a [RouterProxy] to a target router.
  static PbtAction<H> switchRouter<H>({
    String name = 'router_proxy_switch',
    int weight = 1,
    required RouterProxy Function(H host) proxyOf,
    required NavigationRouter Function(H host, PbtContext ctx) nextRouterOf,
    String? Function(H host, PbtContext ctx)? scopeIdOf,
    RoutePageDecorator? Function(H host, PbtContext ctx)? pageDecoratorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, NavigationRouter nextRouter)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(proxyOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final next = nextRouterOf(host, ctx);
      final ok = _runSyncWithOptionalError(
        host,
        () => proxyOf(host).switchRouter(
          next,
          scopeId: scopeIdOf?.call(host, ctx),
          pageDecorator: pageDecoratorOf?.call(host, ctx),
        ),
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, next);
    },
  );

  /// Builds an atomic action disposing a [RouterProxy] without blocking.
  static PbtAction<H> disposeProxy<H>({
    String name = 'router_proxy_dispose',
    int weight = 1,
    required RouterProxy Function(H host) proxyOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(proxyOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final result = proxyOf(host).dispose();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardVoidFuture(host, result, onError));
        } else {
          _handleAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action starting `supervisor.init()` without blocking.
  static PbtAction<H> supervisorInit<H, K>({
    String name = 'router_supervisor_init',
    int weight = 1,
    required RouterSupervisor<K> Function(H host) supervisorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final sup = supervisorOf(host);
      return !sup.isInitialized && (allowClosed || _isSupervisorOpen(sup));
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = supervisorOf(host).init();
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `transitionTo` or `tryTransitionTo` on a
  /// [RouterSupervisor] without blocking.
  static PbtAction<H> supervisorTransitionTo<H, K>({
    String name = 'router_supervisor_transition',
    int weight = 1,
    required RouterSupervisor<K> Function(H host) supervisorOf,
    required K Function(H host, PbtContext ctx) targetOf,
    bool useTry = false,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, K target, Future<Object?> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, K target)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final sup = supervisorOf(host);
      return allowClosed || _isSupervisorOpen(sup);
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final sup = supervisorOf(host);
      final target = targetOf(host, ctx);
      Future<Object?>? future;
      final ok = _runSyncWithOptionalError(host, () {
        future = useTry
            ? sup.tryTransitionTo(target)
            : sup.transitionTo(target);
      }, onError);
      if (!ok || future == null) return;
      if (onPending != null) {
        onPending(host, target, _guardObjectFuture(host, future!, onError));
      } else {
        _handleAsyncFailure(host, future!, onError);
      }
      onAfter?.call(host, target);
    },
  );

  /// Builds an atomic action calling `supervisor.reboot()` without blocking.
  static PbtAction<H> supervisorReboot<H, K>({
    String name = 'router_supervisor_reboot',
    int weight = 1,
    required RouterSupervisor<K> Function(H host) supervisorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isSupervisorOpen(supervisorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      Future<void>? future;
      final ok = _runSyncWithOptionalError(
        host,
        () => future = supervisorOf(host).reboot(),
        onError,
      );
      if (!ok || future == null) return;
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future!, onError));
      } else {
        _handleAsyncFailure(host, future!, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `supervisor.resync()` without blocking.
  static PbtAction<H> supervisorResync<H, K>({
    String name = 'router_supervisor_resync',
    int weight = 1,
    required RouterSupervisor<K> Function(H host) supervisorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isSupervisorOpen(supervisorOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = supervisorOf(host).resync();
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action updating a [MutableSignal] driving a
  /// `RouterSupervisor.fromSignal` or `RouterProxy.fromSignal`.
  static PbtAction<H> updateKeySignal<H, K>({
    String name = 'router_update_key_signal',
    int weight = 1,
    required MutableSignal<K> Function(H host) signalOf,
    required K Function(H host, PbtContext ctx) nextValueOf,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, K nextValue)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final next = nextValueOf(host, ctx);
      final ok = _runSyncWithOptionalError(
        host,
        () => signalOf(host).value = next,
        onError,
      );
      if (!ok) return;
      onAfter?.call(host, next);
    },
  );

  /// Builds an atomic action writing a sequence of keys inside [SignalBatch]
  /// (for multi-hop `A -> B -> C` or oscillation `A -> B -> A` stress tests).
  static PbtAction<H> batchKeySignal<H, K>({
    String name = 'router_batch_key_signal',
    int weight = 1,
    required MutableSignal<K> Function(H host) signalOf,
    required List<K> Function(H host, PbtContext ctx) batchValuesOf,
    bool useSignalBatch = false,
    bool Function(H host)? guard,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, List<K> values)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final values = batchValuesOf(host, ctx);
      final signal = signalOf(host);
      final ok = _runSyncWithOptionalError(host, () {
        if (useSignalBatch) {
          SignalBatch.run(() {
            for (final value in values) {
              signal.value = value;
            }
          });
        } else {
          for (final value in values) {
            signal.value = value;
          }
        }
      }, onError);
      if (!ok) return;
      onAfter?.call(host, values);
    },
  );

  /// Builds an atomic action cancelling a supervisor's parent [CancelSource].
  static PbtAction<H> cancelSupervisorParent<H>({
    String name = 'router_supervisor_cancel_parent',
    int weight = 1,
    required CancelSource Function(H host) cancelSourceOf,
    CancelReason reason = const ExternalCancelReason('pbt_parent_cancel'),
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) && !cancelSourceOf(host).isCancelled,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      cancelSourceOf(host).cancel(reason);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing a [RouterSupervisor] without blocking.
  static PbtAction<H> disposeSupervisor<H, K>({
    String name = 'router_supervisor_dispose',
    int weight = 1,
    required RouterSupervisor<K> Function(H host) supervisorOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final sup = supervisorOf(host);
      return allowClosed || (!sup.isDisposing && !sup.isDisposed);
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = supervisorOf(host).dispose();
      if (onPending != null) {
        onPending(host, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing a [RouterStateMachine] without blocking.
  static PbtAction<H> disposeRouter<H>({
    String name = 'router_dispose',
    int weight = 1,
    required RouterStateMachine Function(H host) routerOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final result = routerOf(host).dispose();
      if (result is Future<void>) {
        if (onPending != null) {
          onPending(host, _guardVoidFuture(host, result, onError));
        } else {
          _handleAsyncFailure(host, result, onError);
        }
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action setting `onSystemBack` on a
  /// [SystemBackHandleable] target.
  static PbtAction<H> setSystemBack<H>({
    String name = 'router_set_system_back',
    int weight = 1,
    required SystemBackHandleable Function(H host) targetOf,
    required Future<bool> Function()? Function(H host, PbtContext ctx)
    handlerOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, Future<bool> Function()? handler)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final handler = handlerOf(host, ctx);
      targetOf(host).onSystemBack = handler;
      onAfter?.call(host, handler);
    },
  );

  /// Builds an atomic action calling `clearOnSystemBack(handler)` on an
  /// [OwnedSystemBackHandleable] facade.
  static PbtAction<H> clearSystemBack<H>({
    String name = 'router_clear_system_back',
    int weight = 1,
    required OwnedSystemBackHandleable Function(H host) targetOf,
    required Future<bool> Function() Function(H host, PbtContext ctx) handlerOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, bool cleared)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final cleared = targetOf(host).clearOnSystemBack(handlerOf(host, ctx));
      onAfter?.call(host, cleared);
    },
  );

  /// Builds an atomic action calling `delegate.setInitialRoutePath(path)`.
  static PbtAction<H> setInitialRoutePath<H>({
    String name = 'router_delegate_initial_path',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required String Function(H host, PbtContext ctx) pathOf,
    bool Function(H host)? guard,
    void Function(H host, String path, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, String path)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final path = pathOf(host, ctx);
      final future = delegateOf(host).setInitialRoutePath(path);
      if (onPending != null) {
        onPending(host, path, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, path);
    },
  );

  /// Builds an atomic action calling `delegate.setRestoredRoutePath(path)`.
  static PbtAction<H> restoreRoutePath<H>({
    String name = 'router_delegate_restore_path',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required String Function(H host, PbtContext ctx) pathOf,
    bool Function(H host)? guard,
    void Function(H host, String path, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, String path)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final path = pathOf(host, ctx);
      final future = delegateOf(host).setRestoredRoutePath(path);
      if (onPending != null) {
        onPending(host, path, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, path);
    },
  );

  /// Builds an atomic action calling `delegate.setNewRoutePath(path)`.
  static PbtAction<H> setNewRoutePath<H>({
    String name = 'router_delegate_new_path',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required String Function(H host, PbtContext ctx) pathOf,
    bool Function(H host)? guard,
    void Function(H host, String path, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, String path)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final path = pathOf(host, ctx);
      final future = delegateOf(host).setNewRoutePath(path);
      if (onPending != null) {
        onPending(host, path, _guardVoidFuture(host, future, onError));
      } else {
        _handleAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, path);
    },
  );

  /// Builds an atomic action setting `delegate.onNewRoutePath`.
  static PbtAction<H> setOnNewRoutePath<H>({
    String name = 'router_delegate_set_handler',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    required FutureOr<void> Function(String path)? Function(
      H host,
      PbtContext ctx,
    )
    handlerOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      delegateOf(host).onNewRoutePath = handlerOf(host, ctx);
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing a [NavigationRouterDelegate].
  static PbtAction<H> disposeDelegate<H>({
    String name = 'router_delegate_dispose',
    int weight = 1,
    required NavigationRouterDelegate Function(H host) delegateOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      delegateOf(host).dispose();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action starting `exitTracker.waitForExit(...)`.
  static PbtAction<H> waitForExit<H>({
    String name = 'router_wait_for_exit',
    int weight = 1,
    required RouteExitTracker Function(H host) trackerOf,
    required bool Function(Route<dynamic> route) Function(
      H host,
      PbtContext ctx,
    )
    predicateOf,
    Duration timeout = const Duration(milliseconds: 200),
    bool Function(H host)? guard,
    void Function(H host, Future<bool> future)? onPending,
    void Function(H host, bool exited)? onResult,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = trackerOf(
        host,
      ).waitForExit(predicateOf(host, ctx), timeout: timeout);
      if (onPending != null) {
        onPending(host, future);
      } else {
        unawaited(
          future.then<void>(
            (exited) => onResult?.call(host, exited),
            onError: (Object error, StackTrace stack) {
              if (onError != null) {
                onError(host, error, stack);
                return;
              }
              Error.throwWithStackTrace(error, stack);
            },
          ),
        );
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action invoking `exitTracker.didPush(route, previous)`.
  static PbtAction<H> exitTrackerPush<H>({
    String name = 'router_exit_tracker_push',
    int weight = 1,
    required RouteExitTracker Function(H host) trackerOf,
    required Route<dynamic> Function(H host, PbtContext ctx) routeOf,
    Route<dynamic>? Function(H host, PbtContext ctx)? previousRouteOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, Route<dynamic> route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      trackerOf(host).didPush(route, previousRouteOf?.call(host, ctx));
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action invoking `exitTracker.didPop(route, previous)`.
  static PbtAction<H> exitTrackerPop<H>({
    String name = 'router_exit_tracker_pop',
    int weight = 1,
    required RouteExitTracker Function(H host) trackerOf,
    required Route<dynamic> Function(H host, PbtContext ctx) routeOf,
    Route<dynamic>? Function(H host, PbtContext ctx)? previousRouteOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, Route<dynamic> route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      trackerOf(host).didPop(route, previousRouteOf?.call(host, ctx));
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action invoking `exitTracker.didRemove(route, previous)`.
  static PbtAction<H> exitTrackerRemove<H>({
    String name = 'router_exit_tracker_remove',
    int weight = 1,
    required RouteExitTracker Function(H host) trackerOf,
    required Route<dynamic> Function(H host, PbtContext ctx) routeOf,
    Route<dynamic>? Function(H host, PbtContext ctx)? previousRouteOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, Route<dynamic> route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final route = routeOf(host, ctx);
      trackerOf(host).didRemove(route, previousRouteOf?.call(host, ctx));
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action invoking `exitTracker.didReplace(...)`.
  static PbtAction<H> exitTrackerReplace<H>({
    String name = 'router_exit_tracker_replace',
    int weight = 1,
    required RouteExitTracker Function(H host) trackerOf,
    Route<dynamic>? Function(H host, PbtContext ctx)? newRouteOf,
    Route<dynamic>? Function(H host, PbtContext ctx)? oldRouteOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, Route<dynamic>? newRoute, Route<dynamic>? oldRoute)?
    onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final newRoute = newRouteOf?.call(host, ctx);
      final oldRoute = oldRouteOf?.call(host, ctx);
      trackerOf(host).didReplace(newRoute: newRoute, oldRoute: oldRoute);
      onAfter?.call(host, newRoute, oldRoute);
    },
  );

  /// Builds an atomic fault-injection action completing a tracked
  /// [TransitionRoute.completed] [Completer] normally or with
  /// [Completer.completeError].
  static PbtAction<H> exitTrackerCompleteRoute<H>({
    String name = 'router_exit_tracker_complete_route',
    int weight = 1,
    required Completer<void> Function(H host, PbtContext ctx) completerOf,
    bool Function(H host, PbtContext ctx)? withErrorOf,
    Object Function(H host, PbtContext ctx)? errorOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host, bool withError)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final completer = completerOf(host, ctx);
      final withError = withErrorOf?.call(host, ctx) ?? false;
      if (!completer.isCompleted) {
        if (withError) {
          final error =
              errorOf?.call(host, ctx) ??
              StateError('injected transition route error');
          completer.completeError(error, StackTrace.current);
        } else {
          completer.complete();
        }
      }
      onAfter?.call(host, withError);
    },
  );

  /// Builds an atomic action observing `exitTracker.settled`.
  static PbtAction<H> awaitExitTrackerSettled<H>({
    String name = 'router_exit_tracker_settled',
    int weight = 1,
    required RouteExitTracker Function(H host) trackerOf,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host)? onSettled,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = trackerOf(host).settled;
      if (onPending != null) {
        onPending(host, future);
      } else {
        unawaited(future.then<void>((_) => onSettled?.call(host)));
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing a [RouteExitTracker].
  static PbtAction<H> disposeExitTracker<H>({
    String name = 'router_exit_tracker_dispose',
    int weight = 1,
    required RouteExitTracker Function(H host) trackerOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      trackerOf(host).dispose();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action clearing a [RouterHistoryStore].
  static PbtAction<H> clearHistory<H>({
    String name = 'router_history_clear',
    int weight = 1,
    required RouterHistoryStore Function(H host) storeOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !storeOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      storeOf(host).clear();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing a [RouterHistoryStore].
  static PbtAction<H> disposeHistory<H>({
    String name = 'router_history_dispose',
    int weight = 1,
    required RouterHistoryStore Function(H host) storeOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !storeOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      storeOf(host).dispose();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing a [RouterNavigatorObserver].
  static PbtAction<H> disposeNavigatorObserver<H>({
    String name = 'router_navigator_observer_dispose',
    int weight = 1,
    required RouterNavigatorObserver Function(H host) observerOf,
    bool allowClosed = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || !observerOf(host).isDisposed),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      observerOf(host).dispose();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action disposing a [TemporalRouterVisibilityObserver].
  static PbtAction<H> disposeVisibilityObserver<H>({
    String name = 'router_visibility_observer_dispose',
    int weight = 1,
    required TemporalRouterVisibilityObserver Function(H host) observerOf,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      observerOf(host).dispose();
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action attaching a state listener to `router.state`
  /// (useful for re-entrant push/switch/dispose testing).
  static PbtAction<H> attachStateListener<H>({
    String name = 'router_attach_state_listener',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    required void Function(H host, RouterState state) listener,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, void Function() detach)? onAttach,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final detach = routerOf(
        host,
      ).state.listen((next) => listener(host, next));
      onAttach?.call(host, detach);
      onAfter?.call(host);
    },
  );

  /// Builds a fault-injection action attaching a throwing state listener to
  /// `router.state`.
  static PbtAction<H> attachThrowStateListener<H>({
    String name = 'router_attach_throw_state_listener',
    int weight = 1,
    required NavigationRouter Function(H host) routerOf,
    bool single = true,
    Object Function(H host, PbtContext ctx)? buildError,
    bool allowClosed = false,
    bool Function(H host)? guard,
    void Function(H host, void Function() detach)? onAttach,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) =>
        (guard?.call(host) ?? true) &&
        (allowClosed || _isRouterOpen(routerOf(host))),
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final error =
          buildError?.call(host, ctx) ??
          StateError('pbt_throw_router_state_listener:$name');
      var fired = false;
      final detach = routerOf(host).state.listen((_) {
        if (single && fired) return;
        fired = true;
        Error.throwWithStackTrace(error, StackTrace.current);
      });
      onAttach?.call(host, detach);
      onAfter?.call(host);
    },
  );
}
