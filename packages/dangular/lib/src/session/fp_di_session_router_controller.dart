import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/foundation.dart';
import 'package:fp_di/fp_di.dart';

import 'contract.dart';
import 'session_router_proxy.dart';

/// Coordinates a session child [Scope] with a [SessionRouterProxy] and
/// optional [RouterProxy] transitions across guest and session routers.
final class FpDiSessionRouterController implements SessionRouterController {
  /// Creates a controller backed by [appScope], [scopeListenable], and
  /// [rootRouter].
  ///
  /// When [rootRouter] is a [RouterProxy] and [sessionRouterResolver] is
  /// provided, opening a session switches [rootRouter] to the resolved
  /// session router (with optional [sessionPageDecoratorBuilder] decoration)
  /// and closing switches back to [guestRouter] (defaulting to the initial
  /// router of [rootRouter]) before disposing the session [Scope].
  FpDiSessionRouterController({
    required this.appScope,
    required this.scopeListenable,
    required this.rootRouter,
    NavigationRouter? guestRouter,
    this.guestScopeId = 'guest',
    this.guestPageDecorator,
    this.sessionRouterResolver,
    this.sessionPageDecoratorBuilder,
  }) : guestRouter =
           guestRouter ??
           (rootRouter is RouterProxy ? rootRouter.activeRouter : null);

  /// Root application scope used when no session is active.
  final Scope appScope;

  /// Notifier updated synchronously with the currently published [Scope].
  final ValueNotifier<Scope> scopeListenable;

  /// Root router wrapped by each session's [SessionRouterProxy] or switched
  /// between guest and session routers when it is a [RouterProxy].
  final NavigationRouter rootRouter;

  /// Guest/unauthenticated router restored on [closeSession] when switching.
  final NavigationRouter? guestRouter;

  /// Scope identifier applied when switching back to [guestRouter].
  final String? guestScopeId;

  /// Optional page decorator restored alongside [guestRouter] on close.
  final RoutePageDecorator? guestPageDecorator;

  /// Optional resolver extracting the session-owned [NavigationRouter] from an
  /// initialized session [Scope].
  final NavigationRouter Function(Scope sessionScope)? sessionRouterResolver;

  /// Optional builder creating a session-owned [RoutePageDecorator] from an
  /// initialized session [Scope] (for example wrapping routes in
  /// `ScopeBoundary`).
  final RoutePageDecorator Function(Scope sessionScope)?
  sessionPageDecoratorBuilder;

  Scope? _activeSessionScope;
  SessionRouterProxy? _activeSessionRouter;
  Future<void>? _closing;
  int _sessionEpoch = 0;

  @override
  Scope? get activeSessionScope => _activeSessionScope;

  @override
  SessionRouterProxy? get activeSessionRouter => _activeSessionRouter;

  @override
  bool get hasActiveSession => _activeSessionScope != null;

  @override
  Future<Scope> openSession(Module sessionModule) async {
    final myEpoch = ++_sessionEpoch;
    await _closeActiveSession();
    if (myEpoch != _sessionEpoch) {
      throw StateError('Session open was superseded or closed.');
    }
    final scope = appScope.child(module: sessionModule);
    try {
      await scope.initialize();
    } catch (_) {
      await scope.dispose();
      rethrow;
    }
    if (myEpoch != _sessionEpoch) {
      await scope.dispose();
      throw StateError(
        'Session open was superseded or closed before activation.',
      );
    }

    final resolver = sessionRouterResolver;
    final switchingHost = rootRouter is RouterProxy && resolver != null
        ? rootRouter as RouterProxy
        : null;
    final NavigationRouter targetRouter;
    try {
      targetRouter = switchingHost != null ? resolver!(scope) : rootRouter;
      final decorator = switchingHost != null
          ? sessionPageDecoratorBuilder?.call(scope)
          : null;
      _activeSessionScope = scope;
      _activeSessionRouter = SessionRouterProxy(targetRouter);
      scopeListenable.value = scope;
      switchingHost?.switchRouter(
        targetRouter,
        scopeId: 'session',
        pageDecorator: decorator,
      );
    } catch (_) {
      _activeSessionRouter?.detach();
      _activeSessionRouter = null;
      _activeSessionScope = null;
      scopeListenable.value = appScope;
      _restoreGuestRouter();
      await scope.dispose();
      rethrow;
    }
    return scope;
  }

  @override
  Future<void> closeSession() {
    ++_sessionEpoch;
    return _closeActiveSession();
  }

  Future<void> _closeActiveSession() {
    final closing = _closing;
    if (closing != null) return closing;
    final scope = _activeSessionScope;
    if (scope == null) return Future<void>.value();
    final completion = Completer<void>();
    _closing = completion.future;
    _activeSessionRouter?.detach();
    _activeSessionRouter = null;
    _activeSessionScope = null;
    scopeListenable.value = appScope;
    _restoreGuestRouter();
    unawaited(_disposeSession(scope, completion));
    return completion.future;
  }

  void _restoreGuestRouter() {
    final guest = guestRouter;
    if (guest == null ||
        sessionRouterResolver == null ||
        rootRouter is! RouterProxy) {
      return;
    }
    final switching = rootRouter as RouterProxy;
    if (switching.isDisposed ||
        switching.isDisposing ||
        guest.isDisposed ||
        guest.isDisposing) {
      return;
    }
    if (!identical(switching.activeRouter, guest)) {
      switching.switchRouter(
        guest,
        scopeId: guestScopeId,
        pageDecorator: guestPageDecorator,
      );
    }
  }

  Future<void> _disposeSession(Scope scope, Completer<void> completion) async {
    try {
      await scope.dispose();
      completion.complete();
    } catch (error, stack) {
      completion.completeError(error, stack);
    } finally {
      _closing = null;
    }
  }
}
