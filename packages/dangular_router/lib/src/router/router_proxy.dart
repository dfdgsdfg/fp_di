import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';

import '../route/contract.dart';
import 'contract.dart';
import 'route_scope_graph.dart';

/// Signature for per-route [Page] wrappers owned by the active route scope.
typedef RoutePageDecorator =
    Page<dynamic> Function(NavigationRoute route, Page<dynamic> page);

/// Capability interface implemented by routers providing an active
/// [RoutePageDecorator] to [NavigationRouterDelegate].
abstract interface class RoutePageDecoratorHost {
  /// Optional [Page] decorator applied to pages built for the current scope.
  RoutePageDecorator? get activePageDecorator;
}

/// Settles any [CompletableEvent] (directly or nested inside [DelegatableEvent]
/// wrappers) when an event is dropped without executing on an active router.
void settleDroppedRouterEvent(Object? event) {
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

/// Switches [proxy] to [nextRouter] while stamping an internal [scopeToken]
/// onto this generation's layer prefix for nested exit-tracker matching.
void switchRouterWithScopeToken(
  RouterProxy proxy,
  NavigationRouter nextRouter, {
  required String? scopeId,
  required RoutePageDecorator? pageDecorator,
  required IdentityKey scopeToken,
}) => proxy._applySwitch(
  nextRouter,
  scopeId: scopeId,
  pageDecorator: pageDecorator,
  scopeToken: scopeToken,
);

/// Stable [NavigationRouter] proxy delegating navigation to an active scoped
/// [NavigationRouter] while isolating page identities and system-back handling
/// across scope transitions.
final class RouterProxy
    implements
        NavigationRouter,
        OwnedSystemBackHandleable,
        RoutePageDecoratorHost {
  /// Creates a [RouterProxy] initially delegating to [initialRouter].
  RouterProxy({
    required NavigationRouter initialRouter,
    String? initialScopeId,
    RoutePageDecorator? initialPageDecorator,
    bool disposeActiveOnDispose = false,
  }) : this._(
         initialRouter: initialRouter,
         initialScopeId: initialScopeId,
         initialPageDecorator: initialPageDecorator,
         disposeActiveOnDispose: disposeActiveOnDispose,
         scopeSignal: null,
         lastScope: null,
       );

  /// Creates a declarative [RouterProxy] driven by [scopeSignal].
  ///
  /// Changes on [scopeSignal] update delegation atomically via
  /// `switchLatest` semantics, skipping equivalent [RouteScope] values and
  /// rejecting imperative [switchRouter] calls.
  factory RouterProxy.fromSignal(
    Signal<RouteScope> scopeSignal, {
    bool disposeActiveOnDispose = false,
  }) {
    final initial = scopeSignal.value;
    return RouterProxy._(
      initialRouter: initial.router,
      initialScopeId: initial.id,
      initialPageDecorator: initial.pageDecorator,
      disposeActiveOnDispose: disposeActiveOnDispose,
      scopeSignal: scopeSignal,
      lastScope: initial,
    );
  }

  RouterProxy._({
    required NavigationRouter initialRouter,
    required String? initialScopeId,
    required RoutePageDecorator? initialPageDecorator,
    required bool disposeActiveOnDispose,
    required Signal<RouteScope>? scopeSignal,
    required RouteScope? lastScope,
  }) : _disposeActiveOnDispose = disposeActiveOnDispose,
       _scopeSignal = scopeSignal,
       _lastScope = lastScope,
       _activeRouter = _requireLiveRouter(initialRouter),
       _activeScopeId = initialScopeId,
       _activePageDecorator = initialPageDecorator,
       _emitter = SeededStateEmitter<RouterState>(
         initialState: initialRouter.currentState.withScope(
           scopeId: initialScopeId,
           scopeGeneration: 0,
         ),
       ) {
    _unlistenActive = initialRouter.state.listen(
      (next) => _onActiveState(initialRouter, next),
    );
    _scopeSignal?.addListener(_onScopeSignalChanged);
  }

  static NavigationRouter _requireLiveRouter(NavigationRouter router) {
    if (router.isDisposed || router.isDisposing) {
      throw StateError(
        'Cannot attach a disposed NavigationRouter to RouterProxy.',
      );
    }
    return router;
  }

  final bool _disposeActiveOnDispose;
  final SeededStateEmitter<RouterState> _emitter;

  Signal<RouteScope>? _scopeSignal;
  RouteScope? _lastScope;
  NavigationRouter? _activeRouter;
  String? _activeScopeId;
  RoutePageDecorator? _activePageDecorator;
  IdentityKey? _activeScopeToken;
  int _generation = 0;
  void Function()? _unlistenActive;
  Future<bool> Function()? _onSystemBack;
  bool _disposing = false;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  /// Currently attached delegate router, or `null` once disposed.
  NavigationRouter? get activeRouter => _activeRouter;

  /// Optional identifier of the active scope attached to this router.
  String? get activeScopeId => _activeScopeId;

  /// Monotonic switch generation incremented on every [switchRouter] call.
  int get scopeGeneration => _generation;

  @override
  RoutePageDecorator? get activePageDecorator {
    final outer = _activePageDecorator;
    final router = _activeRouter;
    final inner = router is RoutePageDecoratorHost
        ? (router as RoutePageDecoratorHost).activePageDecorator
        : null;
    if (outer == null) return inner;
    if (inner == null) return outer;
    return (route, page) => outer(route, inner(route, page));
  }

  @override
  StateSource<RouterState> get state => _emitter;

  @override
  RouterState get currentState => _emitter.value;

  @override
  bool get isDisposing => _disposing;

  @override
  bool get isDisposed => _disposed;

  @override
  Future<bool> Function()? get onSystemBack {
    final globalHandler = _onSystemBack;
    final router = _activeRouter;
    final activeHandler = router is SystemBackHandleable
        ? (router as SystemBackHandleable).onSystemBack
        : null;
    if (globalHandler == null) return activeHandler;
    if (activeHandler == null) return globalHandler;
    return () async {
      if (await globalHandler()) return true;
      if (_disposed || _disposing) return false;
      final current = _activeRouter;
      final currentHandler = current is SystemBackHandleable
          ? (current as SystemBackHandleable).onSystemBack
          : null;
      if (currentHandler == null) return false;
      return currentHandler();
    };
  }

  @override
  set onSystemBack(Future<bool> Function()? handler) {
    _onSystemBack = handler;
  }

  /// Clears this proxy's global [onSystemBack] handler only when it is
  /// identical to [handler].
  @override
  bool clearOnSystemBack(Future<bool> Function() handler) {
    if (!identical(_onSystemBack, handler)) return false;
    _onSystemBack = null;
    return true;
  }

  /// Synchronously switches delegation to [nextRouter], incrementing
  /// [scopeGeneration], installing [scopeId] and [pageDecorator], and emitting
  /// [nextRouter]'s current stack under the new generation.
  void switchRouter(
    NavigationRouter nextRouter, {
    String? scopeId,
    RoutePageDecorator? pageDecorator,
  }) {
    if (_scopeSignal != null) {
      throw StateError(
        'Cannot call switchRouter on a signal-driven RouterProxy.',
      );
    }
    _applySwitch(nextRouter, scopeId: scopeId, pageDecorator: pageDecorator);
  }

  void _onScopeSignalChanged() {
    if (_disposed || _disposing) return;
    final signal = _scopeSignal;
    if (signal == null) return;
    final next = signal.value;
    if (next == _lastScope) return;
    _lastScope = next;
    _applySwitch(
      next.router,
      scopeId: next.id,
      pageDecorator: next.pageDecorator,
    );
  }

  void _applySwitch(
    NavigationRouter nextRouter, {
    required String? scopeId,
    required RoutePageDecorator? pageDecorator,
    IdentityKey? scopeToken,
  }) {
    if (_disposed || _disposing) {
      throw StateError('Cannot switch a disposed RouterProxy.');
    }
    _requireLiveRouter(nextRouter);
    _unlistenActive?.call();
    _unlistenActive = null;
    _generation++;
    _activeRouter = nextRouter;
    _activeScopeId = scopeId;
    _activePageDecorator = pageDecorator;
    _activeScopeToken = scopeToken;
    _unlistenActive = nextRouter.state.listen(
      (next) => _onActiveState(nextRouter, next),
    );
    _emitter.emit(_wrapState(nextRouter.currentState));
  }

  void _onActiveState(NavigationRouter source, RouterState next) {
    if (_disposed || _disposing || !identical(_activeRouter, source)) {
      return;
    }
    _emitter.emit(_wrapState(next));
  }

  IdentityKey get _layerPrefix {
    final token = _activeScopeToken;
    return token == null
        ? RouterState.scopePrefix(_generation)
        : RouterState.scopePrefix(_generation) / token;
  }

  RouterState _wrapState(RouterState raw) => raw.withScope(
    scopeId: _activeScopeId,
    scopeGeneration: _generation,
    scopeToken: _activeScopeToken,
  );

  void _settleEvent(Object? event) => settleDroppedRouterEvent(event);

  bool _hasCompletable(Object? event) {
    Object? cursor = event;
    for (var depth = 0; cursor != null && depth < 16; depth++) {
      if (cursor is CompletableEvent) return true;
      if (cursor is DelegatableEvent) {
        final next = cursor.event;
        if (identical(next, cursor)) break;
        cursor = next;
      } else {
        break;
      }
    }
    return false;
  }

  void _failCompletable(Object? event, Object error, StackTrace stackTrace) {
    Object? cursor = event;
    for (var depth = 0; cursor != null && depth < 16; depth++) {
      if (cursor is CompletableEvent && !cursor.completer.isCompleted) {
        cursor.completer.completeError(error, stackTrace);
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

  RouterEvent? _translateEvent(RouterEvent event) {
    Object? cursor = event;
    List<CancelToken>? cancelTokens;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      if (cursor is CancelGuardedRouterEvent) {
        if (cursor.cancelToken.isCancelled) return null;
        (cancelTokens ??= <CancelToken>[]).add(cursor.cancelToken);
      }
      final next = cursor.event;
      if (identical(next, cursor) || next is! RouterEvent) break;
      cursor = next;
    }
    if (cursor is CancelGuardedRouterEvent && cursor.cancelToken.isCancelled) {
      return null;
    }
    if (cursor is PopRouterEvent && cursor.pageIdentity != null) {
      final stripped = cursor.pageIdentity!.stripPrefix(_layerPrefix);
      if (stripped == null) {
        return null;
      }
      RouterEvent rewritten = PopRouterEvent.forPage(
        stripped,
        policy: cursor.policy,
      );
      if (cancelTokens != null) {
        for (var i = cancelTokens.length - 1; i >= 0; i--) {
          rewritten = CancelGuardedRouterEvent(
            rewritten,
            cancelToken: cancelTokens[i],
          );
        }
      }
      return rewritten;
    }
    return event;
  }

  Future<void> _forwardRewrittenCompletable(
    NavigationRouter active,
    RouterEvent original,
    RouterEvent translated,
  ) {
    final future = active.addCompletable(translated);
    if (!identical(translated, original) && _hasCompletable(original)) {
      return future.then(
        (_) => _settleEvent(original),
        onError: (Object error, StackTrace stackTrace) {
          _failCompletable(original, error, stackTrace);
          Error.throwWithStackTrace(error, stackTrace);
        },
      );
    }
    return future;
  }

  @override
  void add(RouterEvent event) {
    final active = _activeRouter;
    if (_disposed || _disposing || active == null) {
      _settleEvent(event);
      return;
    }
    final translated = _translateEvent(event);
    if (translated == null) {
      _settleEvent(event);
      return;
    }
    if (!identical(translated, event) && _hasCompletable(event)) {
      unawaited(
        _forwardRewrittenCompletable(
          active,
          event,
          translated,
        ).catchError((Object _, StackTrace _) {}),
      );
      return;
    }
    active.add(translated);
  }

  @override
  Future<void> addCompletable(RouterEvent event) {
    final active = _activeRouter;
    if (_disposed || _disposing || active == null) {
      _settleEvent(event);
      return Future<void>.value();
    }
    final translated = _translateEvent(event);
    if (translated == null) {
      _settleEvent(event);
      return Future<void>.value();
    }
    return _forwardRewrittenCompletable(active, event, translated);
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

  /// Detaches the active router listener, clears retained scope references,
  /// closes [state], and optionally disposes the currently attached router when
  /// created with `disposeActiveOnDispose: true`.
  FutureOr<void> dispose() {
    if (_disposed || _disposing) return _disposeFuture;
    _disposing = true;
    _scopeSignal?.removeListener(_onScopeSignalChanged);
    _scopeSignal = null;
    _lastScope = null;
    _unlistenActive?.call();
    _unlistenActive = null;
    final active = _activeRouter;
    _activeRouter = null;
    _activeScopeId = null;
    _activePageDecorator = null;
    _activeScopeToken = null;
    _onSystemBack = null;
    _emitter.close();

    if (_disposeActiveOnDispose &&
        active != null &&
        !active.isDisposed &&
        !active.isDisposing) {
      FutureOr<void> result;
      if (active is LifecycleManageable) {
        result = (active as LifecycleManageable).dispose();
      } else if (active is RouterProxy) {
        result = active.dispose();
      }
      if (result is Future<void>) {
        final future = result.whenComplete(() {
          _disposing = false;
          _disposed = true;
        });
        _disposeFuture = future;
        return future;
      }
    }
    _disposing = false;
    _disposed = true;
    return null;
  }
}
