import 'package:dangular_router/contract.dart';
import 'package:fp_di/contract.dart';

/// Coordinates a session child [Scope] with a [NavigationRouter] session
/// handle.
abstract interface class SessionRouterController {
  /// Currently active session [Scope], or `null` when closed.
  Scope? get activeSessionScope;

  /// Router handle bound to the active session, or `null` when closed.
  NavigationRouter? get activeSessionRouter;

  /// Whether a session is currently active.
  bool get hasActiveSession;

  /// Initializes [sessionModule] in a child scope and publishes the session.
  Future<Scope> openSession(Module sessionModule);

  /// Detaches the session router, restores the parent scope, and disposes.
  Future<void> closeSession();
}
