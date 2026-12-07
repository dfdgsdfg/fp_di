import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/foundation.dart';
import 'package:fp_di/fp_di.dart';

/// Coordinates a session child [Scope] with a [SessionRouterProxy].
final class FpDiSessionRouterController {
  /// Creates a controller backed by [appScope], [scopeListenable], and
  /// [rootRouter].
  FpDiSessionRouterController({
    required this.appScope,
    required this.scopeListenable,
    required this.rootRouter,
  });

  /// Root application scope used when no session is active.
  final Scope appScope;

  /// Notifier updated synchronously with the currently published [Scope].
  final ValueNotifier<Scope> scopeListenable;

  /// Root router wrapped by each session's [SessionRouterProxy].
  final AppRouter rootRouter;
  Scope? _activeSessionScope;
  SessionRouterProxy? _activeSessionRouter;
  Future<void>? _closing;

  /// Currently active session [Scope], or `null` when closed.
  Scope? get activeSessionScope => _activeSessionScope;

  /// Router proxy bound to the active session, or `null` when closed.
  SessionRouterProxy? get activeSessionRouter => _activeSessionRouter;

  /// Whether a session is currently active.
  bool get hasActiveSession => _activeSessionScope != null;

  /// Initializes [sessionModule] in a child scope and publishes the session.
  Future<Scope> openSession(Module sessionModule) async {
    await closeSession();
    final scope = appScope.child(module: sessionModule);
    try {
      await scope.initialize();
    } catch (_) {
      await scope.dispose();
      rethrow;
    }
    _activeSessionScope = scope;
    _activeSessionRouter = SessionRouterProxy(rootRouter);
    scopeListenable.value = scope;
    return scope;
  }

  /// Detaches the session router, restores [appScope], and disposes the scope.
  Future<void> closeSession() {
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
    unawaited(_disposeSession(scope, completion));
    return completion.future;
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
