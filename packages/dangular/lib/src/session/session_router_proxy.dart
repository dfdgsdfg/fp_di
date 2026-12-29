import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';

/// A session handle whose dispatch authority ends synchronously at detach.
final class SessionRouterProxy implements NavigationRouter {
  /// Creates a [SessionRouterProxy] wrapping [_router].
  SessionRouterProxy(NavigationRouter router) : _router = router;

  NavigationRouter? _router;
  RouterState? _frozenState;
  SeededStateEmitter<RouterState>? _stateMirror;
  void Function()? _unlistenRouter;
  final CancelSource _detachCancel = CancelSource();

  /// Whether [detach] has been called on this session handle.
  bool get isDetached => _frozenState != null;

  /// Freezes [state] at its current snapshot, cancels any queued events
  /// submitted through this handle, and rejects further dispatches.
  void detach() {
    if (isDetached) return;
    final router = _router!;
    final snapshot = router.currentState;
    _frozenState = snapshot;
    _unlistenRouter?.call();
    _unlistenRouter = null;
    if (!_detachCancel.isCancelled) {
      _detachCancel.cancel(const DisposedCancelReason());
    }
    _detachCancel.dispose();
    final mirror = _stateMirror;
    if (mirror != null) {
      if (!identical(mirror.value, snapshot)) {
        mirror.emit(snapshot);
      }
      mirror.close();
      if (!identical(mirror.value, snapshot)) {
        _stateMirror = SeededStateEmitter<RouterState>(initialState: snapshot)
          ..close();
      }
    }
    _router = null;
  }

  @override
  StateSource<RouterState> get state {
    final existing = _stateMirror;
    if (existing != null) return existing;
    final frozen = _frozenState;
    if (frozen != null) {
      final mirror = SeededStateEmitter<RouterState>(initialState: frozen)
        ..close();
      _stateMirror = mirror;
      return mirror;
    }
    final router = _router!;
    final mirror = SeededStateEmitter<RouterState>(
      initialState: router.currentState,
    );
    _stateMirror = mirror;
    _unlistenRouter = router.state.listen((next) {
      if (!isDetached) mirror.emit(next);
    });
    return mirror;
  }

  @override
  RouterState get currentState => _frozenState ?? _router!.currentState;
  @override
  bool get isDisposing => !isDetached && (_router?.isDisposing ?? false);
  @override
  bool get isDisposed => isDetached || (_router?.isDisposed ?? true);

  void _settle(Object? event) {
    Object? cursor = event;
    for (var depth = 0; cursor != null && depth < 16; depth++) {
      if (cursor is CompletableEvent && !cursor.completer.isCompleted) {
        cursor.completer.complete();
      }
      if (cursor is DelegatableEvent) {
        final next = cursor.event;
        if (identical(next, cursor)) break;
        cursor = next;
      } else {
        break;
      }
    }
  }

  @override
  void add(RouterEvent event) {
    if (isDetached) {
      _settle(event);
      return;
    }
    _router!.add(
      CancelGuardedRouterEvent(event, cancelToken: _detachCancel.token),
    );
  }

  @override
  Future<void> addCompletable(RouterEvent event) {
    if (isDetached) {
      _settle(event);
      return Future<void>.value();
    }
    return _router!.addCompletable(
      CancelGuardedRouterEvent(event, cancelToken: _detachCancel.token),
    );
  }

  @override
  Future<void> pushRoute(
    NavigationRoute route, {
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
    bool Function(NavigationRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(PopUntilRouterEvent(predicate, policy: policy));
  @override
  Future<void> replaceTop(
    NavigationRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(ReplaceTopRouterEvent(route, policy: policy));
  @override
  Future<void> setStack(
    List<NavigationRoute> routes, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(SetStackRouterEvent(routes, policy: policy));
}
