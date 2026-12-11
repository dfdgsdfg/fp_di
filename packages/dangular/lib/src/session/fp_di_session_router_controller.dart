import 'dart:async';

import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/foundation.dart';
import 'package:fp_di/fp_di.dart';

import 'contract.dart';

/// Coordinates a session child [Scope] with a [SessionRouterProxy].
class FpDiSessionRouterController implements SessionRouterController {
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

  @override
  Scope? get activeSessionScope => _activeSessionScope;

  @override
  SessionRouterProxy? get activeSessionRouter => _activeSessionRouter;

  @override
  bool get hasActiveSession => _activeSessionScope != null;

  @override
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

  @override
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
