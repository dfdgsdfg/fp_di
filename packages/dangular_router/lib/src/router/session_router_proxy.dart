import 'package:dangular_state_machine/dangular_state_machine.dart';

import '../route/contract.dart';
import 'contract.dart';

/// A session handle whose dispatch authority ends synchronously at detach.
final class SessionRouterProxy implements AppRouter {
  /// Creates a [SessionRouterProxy] wrapping [_router].
  SessionRouterProxy(this._router);
  final AppRouter _router;
  SeededStateEmitter<RouterState>? _detachedState;

  /// Whether [detach] has been called on this session handle.
  bool get isDetached => _detachedState != null;

  /// Freezes [state] at its current snapshot and rejects further dispatches.
  void detach() {
    if (isDetached) return;
    _detachedState = SeededStateEmitter(initialState: _router.currentState)
      ..close();
  }

  @override
  StateSource<RouterState> get state => _detachedState ?? _router.state;
  @override
  RouterState get currentState => state.value;
  @override
  bool get isDisposing => !isDetached && _router.isDisposing;
  @override
  bool get isDisposed => isDetached || _router.isDisposed;

  void _settle(RouterEvent event) {
    final Object candidate = event;
    if (candidate is CompletableEvent && !candidate.completer.isCompleted) {
      candidate.completer.complete();
    }
  }

  @override
  void add(RouterEvent event) {
    if (isDetached) {
      _settle(event);
      return;
    }
    _router.add(event);
  }

  @override
  Future<void> addCompletable(RouterEvent event) {
    if (isDetached) {
      _settle(event);
      return Future<void>.value();
    }
    return _router.addCompletable(event);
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
}
