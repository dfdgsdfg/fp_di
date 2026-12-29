import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:fp_di/fp_di.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../session/contract.dart';
import '../session/session_router_proxy.dart';

void _handleSessionAsyncFailure<H>(
  H host,
  Future<Object?> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  unawaited(
    future.then<void>(
      (_) {},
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

Future<Scope?> _guardScopeFuture<H>(
  H host,
  Future<Scope> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  if (onError == null) return future;
  return future.then<Scope?>(
    (scope) => scope,
    onError: (Object error, StackTrace stack) {
      onError(host, error, stack);
      return null;
    },
  );
}

Future<void> _guardSessionVoidFuture<H>(
  H host,
  Future<void> future,
  void Function(H host, Object error, StackTrace stack)? onError,
) {
  if (onError == null) return future;
  return future.then<void>(
    (_) {},
    onError: (Object error, StackTrace stack) {
      onError(host, error, stack);
    },
  );
}

/// Reusable one-operation [PbtAction] builders for [SessionRouterController]
/// and [SessionRouterProxy] harnesses under [TemporalGenerator].
abstract final class SessionRouterPbtActions {
  /// Builds an atomic action starting `controller.openSession(module)` without
  /// blocking so concurrent opens, closes, and re-entrant listeners interleave.
  static PbtAction<H> openSession<H>({
    String name = 'session_open',
    int weight = 1,
    required SessionRouterController Function(H host) controllerOf,
    required Module Function(H host, PbtContext ctx) moduleOf,
    bool Function(H host)? guard,
    void Function(H host, Future<Scope?> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final module = moduleOf(host, ctx);
      final future = controllerOf(host).openSession(module);
      if (onPending != null) {
        onPending(host, _guardScopeFuture(host, future, onError));
      } else {
        _handleSessionAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action calling `controller.closeSession()` without
  /// blocking.
  static PbtAction<H> closeSession<H>({
    String name = 'session_close',
    int weight = 1,
    required SessionRouterController Function(H host) controllerOf,
    bool Function(H host)? guard,
    void Function(H host, Future<void> future)? onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: guard,
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final future = controllerOf(host).closeSession();
      if (onPending != null) {
        onPending(host, _guardSessionVoidFuture(host, future, onError));
      } else {
        _handleSessionAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action pushing a route through a [SessionRouterProxy]
  /// (including detached handles when [allowDetached] is `true`).
  static PbtAction<H> push<H>({
    String name = 'session_router_push',
    int weight = 1,
    required SessionRouterProxy? Function(H host) proxyOf,
    required NavigationRoute Function(H host, PbtContext ctx) routeOf,
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    bool allowDetached = false,
    bool Function(H host)? guard,
    void Function(H host, NavigationRoute route, Future<void> future)?
    onPending,
    void Function(H host, Object error, StackTrace stack)? onError,
    String? label,
    void Function(H host, NavigationRoute route)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final proxy = proxyOf(host);
      if (proxy == null) return false;
      return allowDetached || !proxy.isDetached;
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final proxy = proxyOf(host);
      if (proxy == null) return;
      final route = routeOf(host, ctx);
      final future = proxy.pushRoute(
        route,
        allowDuplicate: allowDuplicate,
        policy: policy,
      );
      if (onPending != null) {
        onPending(host, route, _guardSessionVoidFuture(host, future, onError));
      } else {
        _handleSessionAsyncFailure(host, future, onError);
      }
      onAfter?.call(host, route);
    },
  );

  /// Builds an atomic action popping a route through a [SessionRouterProxy].
  static PbtAction<H> pop<H>({
    String name = 'session_router_pop',
    int weight = 1,
    required SessionRouterProxy? Function(H host) proxyOf,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
    bool allowDetached = false,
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
      final proxy = proxyOf(host);
      if (proxy == null) return false;
      return allowDetached || !proxy.isDetached;
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      final proxy = proxyOf(host);
      if (proxy == null) return;
      final future = proxy.pop(policy: policy);
      if (onPending != null) {
        onPending(host, _guardSessionVoidFuture(host, future, onError));
      } else {
        _handleSessionAsyncFailure(host, future, onError);
      }
      onAfter?.call(host);
    },
  );

  /// Builds an atomic action detaching a [SessionRouterProxy].
  static PbtAction<H> detach<H>({
    String name = 'session_router_detach',
    int weight = 1,
    required SessionRouterProxy? Function(H host) proxyOf,
    bool allowDetached = false,
    bool Function(H host)? guard,
    String? label,
    void Function(H host)? onAfter,
  }) => PbtAction<H>.guided(
    name: name,
    weight: weight,
    guard: (host) {
      if (!(guard?.call(host) ?? true)) return false;
      final proxy = proxyOf(host);
      if (proxy == null) return false;
      return allowDetached || !proxy.isDetached;
    },
    run: (host, ctx) {
      if (label != null) ctx.classify(label);
      proxyOf(host)?.detach();
      onAfter?.call(host);
    },
  );
}
