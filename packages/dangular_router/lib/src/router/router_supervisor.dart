import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

import '../delegate/route_exit_tracker.dart';
import '../route/contract.dart';
import 'contract.dart';
import 'switching_router.dart';

/// Cleanup callback invoked after an outgoing [SupervisedRouteScope] finishes
/// its exit window (or times out).
typedef SupervisedRouteScopeDisposer =
    FutureOr<void> Function({required bool exitTimedOut});

/// Builds a [SupervisedRouteScope] for [key], bound to a per-scope
/// [cancelToken].
typedef SupervisedRouterFactory<K> =
    FutureOr<SupervisedRouteScope> Function(K key, CancelToken cancelToken);

/// A phase-owned [NavigationRouter] paired with scope metadata and cleanup hooks
/// managed by [RouterSupervisor].
final class SupervisedRouteScope {
  /// Creates a [SupervisedRouteScope].
  const SupervisedRouteScope({
    required this.router,
    this.scopeId,
    this.pageDecorator,
    this.disposeRouter = true,
    this.onDispose,
  });

  /// Active router for this phase.
  final NavigationRouter router;

  /// Optional identifier stamped onto emitted [RouterState.scopeId].
  ///
  /// When omitted, [RouterSupervisor] stamps the phase key's string form.
  final String? scopeId;

  /// Optional page decorator active while this scope is attached.
  final RoutePageDecorator? pageDecorator;

  /// Whether [RouterSupervisor] disposes [router] when leaving this scope.
  final bool disposeRouter;

  /// Optional cleanup invoked after outgoing routes finish exiting (or after
  /// [RouteExitTracker] times out).
  final SupervisedRouteScopeDisposer? onDispose;
}

/// Supervises phase-scoped [NavigationRouter] instances across [SupervisorPlan]
/// transitions while keeping one stable [NavigationRouter] facade for
/// `NavigationRouterDelegate`.
///
/// Mirrors [StateMachineSupervisor] and `ViewModelSupervisor` for navigation:
/// - Validates phase jumps against [plan] (`transitionTo` / `tryTransitionTo`).
/// - Serializes phase switches through an async operation queue (`_opChain`).
/// - Stamps `scopeId` and monotonically increasing `scopeGeneration` onto
///   emitted [RouterState] snapshots so `NavigationRouterDelegate` isolates Navigator
///   page identities across phases.
/// - Drops stale [PopRouterEvent.forPage] events emitted by exiting pages from
///   prior generations, and strips the active generation prefix before
///   forwarding current-generation page pops.
/// - Rolls back a failed or cancelled incoming scope cleanly while leaving any
///   active previous scope untouched.
/// - Waits for outgoing generation routes via an optional [RouteExitTracker]
///   before tearing down the previous router and running `onDispose`.
final class RouterSupervisor<K>
    implements
        NavigationRouter,
        LifecycleManageable,
        SystemBackHandleable,
        RoutePageDecoratorHost {
  /// Creates a [RouterSupervisor] controlled explicitly via [transitionTo],
  /// [tryTransitionTo], and [reboot].
  RouterSupervisor({
    required SupervisorPlan<K> plan,
    required SupervisedRouterFactory<K> factory,
    required List<NavigationRoute> initialRoutes,
    RouteExitTracker? exitTracker,
    Duration exitTimeout = const Duration(milliseconds: 1500),
    CancelToken? parentCancelToken,
  }) : _plan = plan,
       _keySignal = null,
       _factory = factory,
       _exitTracker = exitTracker,
       _exitTimeout = exitTimeout,
       _currentKey = plan.initial,
       _rootCancel = CancelSource(parent: parentCancelToken),
       _emitter = SeededStateEmitter<RouterState>(
         initialState: RouterState(
           stack: List<NavigationRoute>.unmodifiable(initialRoutes),
         ),
       );

  /// Creates a [RouterSupervisor] synchronized automatically with [keySignal]
  /// (typically `StateMachinePlanKeySource<K>`).
  RouterSupervisor.fromSignal({
    required SupervisorPlan<K> plan,
    required Signal<K> keySignal,
    required SupervisedRouterFactory<K> factory,
    required List<NavigationRoute> initialRoutes,
    RouteExitTracker? exitTracker,
    Duration exitTimeout = const Duration(milliseconds: 1500),
    CancelToken? parentCancelToken,
  }) : _plan = plan,
       _keySignal = keySignal,
       _factory = factory,
       _exitTracker = exitTracker,
       _exitTimeout = exitTimeout,
       _currentKey = plan.initial,
       _rootCancel = CancelSource(parent: parentCancelToken),
       _emitter = SeededStateEmitter<RouterState>(
         initialState: RouterState(
           stack: List<NavigationRoute>.unmodifiable(initialRoutes),
         ),
       );

  final SupervisorPlan<K> _plan;
  final Signal<K>? _keySignal;
  final SupervisedRouterFactory<K> _factory;
  final RouteExitTracker? _exitTracker;
  final Duration _exitTimeout;
  final CancelSource _rootCancel;
  final SeededStateEmitter<RouterState> _emitter;

  K _currentKey;
  int _generation = 0;
  int _inFlightOps = 0;
  _ActiveScope? _active;
  CancelSource? _pendingIncomingCancel;
  Future<bool> Function()? _onSystemBack;
  Future<void> _opChain = Future<void>.value();
  Future<void>? _disposeFuture;

  bool _signalListenerAttached = false;
  bool _signalSyncScheduled = false;
  bool _isInitialized = false;
  bool _isDisposing = false;
  bool _isDisposed = false;

  /// Valid phase transition graph enforced by this supervisor.
  SupervisorPlan<K> get plan => _plan;

  /// Key of the currently active (or initial before [init]) phase.
  K get currentKey => _currentKey;

  /// Active inner router, or `null` before [init] or after [dispose].
  NavigationRouter? get currentRouter => _active?.scope.router;

  /// Active [SupervisedRouteScope], or `null` before [init] or after [dispose].
  SupervisedRouteScope? get currentScope => _active?.scope;

  /// Monotonically increasing generation counter incremented on each commit.
  int get scopeGeneration => _generation;

  /// Whether this supervisor's root [CancelToken] has been cancelled.
  bool get isCancelled => _rootCancel.isCancelled;

  /// Root [CancelToken] for this supervisor.
  CancelToken get cancelToken => _rootCancel.token;

  @override
  bool get isInitialized => _isInitialized;

  @override
  bool get isDisposing => _isDisposing;

  @override
  bool get isDisposed => _isDisposed;

  @override
  StateSource<RouterState> get state => _emitter;

  @override
  RouterState get currentState => _emitter.value;

  @override
  RoutePageDecorator? get activePageDecorator => _active?.scope.pageDecorator;

  @override
  Future<bool> Function()? get onSystemBack {
    final selfHandler = _onSystemBack;
    final activeRouter = _active?.scope.router;
    final childHandler = activeRouter is SystemBackHandleable
        ? (activeRouter as SystemBackHandleable).onSystemBack
        : null;
    if (selfHandler == null && childHandler == null) return null;
    return () async {
      if (selfHandler != null && await selfHandler()) return true;
      if (childHandler != null && await childHandler()) return true;
      return false;
    };
  }

  @override
  set onSystemBack(Future<bool> Function()? value) {
    _onSystemBack = value;
  }

  @override
  Future<void> init() {
    if (_isDisposed || _isDisposing) {
      return Future<void>.error(
        StateError('Cannot initialize a disposed RouterSupervisor.'),
      );
    }
    if (_isInitialized) return Future<void>.value();
    return _enqueueOp(_initInternal);
  }

  Future<void> _initInternal() async {
    if (_isDisposed || _isDisposing || _isInitialized) return;
    if (_rootCancel.isCancelled) return;
    final signal = _keySignal;
    final startKey = signal != null ? signal.value : _plan.initial;
    await _swapTo(startKey, isReboot: true);
    if (_isDisposed || _isDisposing || _rootCancel.isCancelled) return;
    _isInitialized = true;
    if (signal != null && !_signalListenerAttached) {
      signal.addListener(_onSignalChanged);
      _signalListenerAttached = true;
      if (signal.value != _currentKey) {
        _onSignalChanged();
      }
    }
  }

  void _onSignalChanged() {
    if (_isDisposed ||
        _isDisposing ||
        !_isInitialized ||
        _rootCancel.isCancelled) {
      return;
    }
    final signal = _keySignal;
    if (signal == null) return;
    final nextKey = signal.value;
    if (nextKey == _currentKey && _active != null) {
      // Cancel any superseded in-flight factory (e.g. A -> B -> A) so B cannot
      // commit after the signal already returned to A.
      _pendingIncomingCancel?.cancel(SupersededCancelReason(nextKey));
      return;
    }
    // Only cancel an in-flight incoming build when the target is directly
    // reachable from _currentKey; otherwise let the stepping-stone commit first
    // so multi-hop plans (A -> B -> C) stay synchronized with the signal.
    if (_plan.canTransition(_currentKey, nextKey)) {
      _pendingIncomingCancel?.cancel(SupersededCancelReason(nextKey));
    }
    if (_signalSyncScheduled) return;
    _signalSyncScheduled = true;
    unawaited(
      _enqueueOp<void>(() async {
        _signalSyncScheduled = false;
        if (!_isInitialized ||
            _isDisposed ||
            _isDisposing ||
            _rootCancel.isCancelled) {
          return;
        }
        final desired = _keySignal?.value;
        if (desired == null || (desired == _currentKey && _active != null)) {
          return;
        }
        if (!_plan.canTransition(_currentKey, desired)) return;
        await _swapTo(desired, isReboot: false);
        if (!_isDisposed &&
            !_isDisposing &&
            !_rootCancel.isCancelled &&
            _keySignal != null &&
            _keySignal.value != _currentKey) {
          _onSignalChanged();
        }
      }),
    );
  }

  /// Transitions to [target] according to [plan], returning cleanly if the
  /// supervisor switches to [target].
  ///
  /// Throws [StateError] if not initialized, already disposed or cancelled, or
  /// if `plan.canTransition(currentKey, target)` is `false`.
  Future<void> transitionTo(K target) {
    _requireReadyForOp();
    if (_plan.canTransition(_currentKey, target)) {
      _pendingIncomingCancel?.cancel(SupersededCancelReason(target));
    }
    return _enqueueOp(() async {
      _requireReadyForOp();
      if (!_plan.canTransition(_currentKey, target)) {
        throw StateError(
          'Transition $_currentKey -> $target is not allowed by '
          'SupervisorPlan.',
        );
      }
      await _swapTo(target, isReboot: false);
    });
  }

  /// Attempts to transition to [target] according to [plan].
  ///
  /// Returns `true` when the transition commits, or `false` if the supervisor
  /// is uninitialized, disposed/disposing, cancelled, if [plan] forbids the
  /// transition, or if the incoming activation is cancelled before commit.
  Future<bool> tryTransitionTo(K target) {
    if (!_isInitialized ||
        _isDisposed ||
        _isDisposing ||
        _rootCancel.isCancelled) {
      return Future<bool>.value(false);
    }
    if (_plan.canTransition(_currentKey, target)) {
      _pendingIncomingCancel?.cancel(SupersededCancelReason(target));
    }
    return _enqueueOp<bool>(() async {
      if (!_isInitialized ||
          _isDisposed ||
          _isDisposing ||
          _rootCancel.isCancelled) {
        return false;
      }
      if (!_plan.canTransition(_currentKey, target)) return false;
      return _swapTo(target, isReboot: false);
    });
  }

  /// Tears down the active scope for [currentKey] and activates a fresh one
  /// with an incremented [scopeGeneration].
  Future<void> reboot() {
    _requireReadyForOp();
    _pendingIncomingCancel?.cancel(SupersededCancelReason(_currentKey));
    return _enqueueOp(() async {
      _requireReadyForOp();
      await _swapTo(_currentKey, isReboot: true);
    });
  }

  /// Re-synchronizes a `fromSignal` supervisor to the current `keySignal`
  /// value, bypassing single-edge checks from a diverged [currentKey].
  ///
  /// Throws [StateError] if this supervisor was not created with
  /// [RouterSupervisor.fromSignal] or is disposed or cancelled, and throws
  /// [ArgumentError] if the signal value is not declared in [plan].
  Future<void> resync() {
    if (_isDisposed || _isDisposing) {
      return Future<void>.error(
        StateError('RouterSupervisor has been disposed.'),
      );
    }
    if (_rootCancel.isCancelled) {
      return Future<void>.error(
        StateError('RouterSupervisor has been cancelled.'),
      );
    }
    final signal = _keySignal;
    if (signal == null) {
      return Future<void>.error(
        StateError(
          'resync() requires a RouterSupervisor created with fromSignal.',
        ),
      );
    }
    final initialTarget = signal.value;
    if (!_plan.transitions.containsKey(initialTarget)) {
      return Future<void>.error(
        ArgumentError.value(
          initialTarget,
          'keySignal',
          'Key is not declared in supervisor plan.',
        ),
      );
    }
    _pendingIncomingCancel?.cancel(SupersededCancelReason(initialTarget));
    return _enqueueOp(() async {
      if (_isDisposed || _isDisposing) {
        throw StateError('RouterSupervisor has been disposed.');
      }
      if (_rootCancel.isCancelled) {
        throw StateError('RouterSupervisor has been cancelled.');
      }
      final desired = signal.value;
      if (!_plan.transitions.containsKey(desired)) {
        throw ArgumentError.value(
          desired,
          'keySignal',
          'Key is not declared in supervisor plan.',
        );
      }
      await _swapTo(desired, isReboot: true);
      if (!_isDisposed && !_isDisposing && !_rootCancel.isCancelled) {
        _isInitialized = true;
        if (!_signalListenerAttached) {
          signal.addListener(_onSignalChanged);
          _signalListenerAttached = true;
        }
      }
    });
  }

  void _requireReadyForOp() {
    if (_isDisposed || _isDisposing) {
      throw StateError('RouterSupervisor has been disposed.');
    }
    if (_rootCancel.isCancelled) {
      throw StateError('RouterSupervisor has been cancelled.');
    }
    if (!_isInitialized) {
      throw StateError(
        'RouterSupervisor must be initialized before transitions.',
      );
    }
  }

  Future<T> _enqueueOp<T>(Future<T> Function() op) {
    _inFlightOps++;
    final completer = Completer<T>();
    _opChain = _opChain.catchError((Object _, StackTrace _) {}).then((_) async {
      try {
        final result = await op();
        if (!completer.isCompleted) completer.complete(result);
      } catch (error, stackTrace) {
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      } finally {
        _inFlightOps--;
      }
    });
    return completer.future;
  }

  Future<bool> _swapTo(K target, {required bool isReboot}) async {
    if (_isDisposed || _isDisposing || _rootCancel.isCancelled) return false;
    final incomingCancel = CancelSource(parent: _rootCancel.token);
    _pendingIncomingCancel = incomingCancel;
    final nextGeneration = _generation + 1;
    SupervisedRouteScope? incoming;
    try {
      incoming = await _factory(target, incomingCancel.token);
      if (_shouldAbortIncoming(incomingCancel)) {
        await _rollbackIncoming(incoming, incomingCancel);
        return false;
      }
      if (incoming.router is LifecycleManageable) {
        final lifecycle = incoming.router as LifecycleManageable;
        if (!lifecycle.isInitialized) {
          await lifecycle.init();
        }
      }
      if (_shouldAbortIncoming(incomingCancel)) {
        await _rollbackIncoming(incoming, incomingCancel);
        return false;
      }
    } catch (error) {
      await _rollbackIncoming(incoming, incomingCancel);
      if (_shouldAbortIncoming(incomingCancel) && error is CancelledException) {
        return false;
      }
      rethrow;
    } finally {
      if (identical(_pendingIncomingCancel, incomingCancel)) {
        _pendingIncomingCancel = null;
      }
    }

    final scopeId = incoming.scopeId ?? target.toString();
    RouterState stamp(RouterState raw) =>
        raw.withScope(scopeId: scopeId, scopeGeneration: nextGeneration);

    final outgoing = _active;
    final entry = _ActiveScope(
      scope: incoming,
      generation: nextGeneration,
      scopeId: scopeId,
      cancelSource: incomingCancel,
    );
    entry.unlistenState = incoming.router.state.listen((next) {
      if (identical(_active, entry) && !_isDisposed && !_isDisposing) {
        _emitter.emit(stamp(next));
      }
    });

    _active = entry;
    _currentKey = target;
    _generation = nextGeneration;
    _emitter.emit(stamp(incoming.router.currentState));

    if (outgoing != null) {
      await _teardownScope(outgoing);
    }
    return true;
  }

  bool _shouldAbortIncoming(CancelSource incomingCancel) =>
      incomingCancel.isCancelled ||
      _rootCancel.isCancelled ||
      _isDisposed ||
      _isDisposing;

  Future<void> _disposeScopeRouter(NavigationRouter router) async {
    if (router is LifecycleManageable) {
      await (router as LifecycleManageable).dispose();
    }
  }

  Future<void> _rollbackIncoming(
    SupervisedRouteScope? scope,
    CancelSource cancelSource,
  ) async {
    try {
      if (scope != null) {
        try {
          if (scope.disposeRouter) {
            await _disposeScopeRouter(scope.router);
          }
        } finally {
          await scope.onDispose?.call(exitTimedOut: false);
        }
      }
    } finally {
      cancelSource.dispose();
    }
  }

  Future<void> _teardownScope(_ActiveScope entry) async {
    entry.unlistenState?.call();
    entry.unlistenState = null;

    var exitTimedOut = false;
    final tracker = _exitTracker;
    if (tracker != null) {
      try {
        final exited = await tracker.waitForExit(
          (route) => _matchesGeneration(route, entry.generation),
          timeout: _exitTimeout,
        );
        exitTimedOut = !exited;
      } catch (_) {
        exitTimedOut = true;
      }
    }

    try {
      if (entry.scope.disposeRouter) {
        await _disposeScopeRouter(entry.scope.router);
      }
    } finally {
      try {
        await entry.scope.onDispose?.call(exitTimedOut: exitTimedOut);
      } finally {
        entry.cancelSource.dispose();
      }
    }
  }

  static bool _matchesGeneration(Route<dynamic> route, int generation) {
    final settings = route.settings;
    if (settings is! Page<dynamic>) return false;
    final key = settings.key;
    if (key == null) return false;
    return generation > 0 &&
        (key.tryToIdentityKey()?.hasPrefix(
              RouterState.scopePrefix(generation),
            ) ??
            false);
  }

  RouterEvent? _rewriteEvent(RouterEvent event) {
    if (event is! PopRouterEvent) return event;
    final identity = event.pageIdentity;
    if (identity == null) return event;
    if (_generation > 0) {
      final stripped = identity.stripPrefix(
        RouterState.scopePrefix(_generation),
      );
      if (stripped != null) {
        return PopRouterEvent.forPage(stripped, policy: event.policy);
      }
      return null;
    }
    return event;
  }

  void _completeDroppedEvent(Object? event) {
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
    final router = _active?.scope.router;
    if (_isDisposed || _isDisposing || router == null) {
      _completeDroppedEvent(event);
      return;
    }
    final forwarded = _rewriteEvent(event);
    if (forwarded == null) {
      _completeDroppedEvent(event);
      return;
    }
    if (!identical(forwarded, event)) {
      final Object original = event;
      if (original is CompletableEvent) {
        unawaited(
          router
              .addCompletable(forwarded)
              .then(
                (_) {
                  if (!original.completer.isCompleted) {
                    original.completer.complete();
                  }
                },
                onError: (Object error, StackTrace stackTrace) {
                  if (!original.completer.isCompleted) {
                    original.completer.completeError(error, stackTrace);
                  }
                },
              ),
        );
        return;
      }
    }
    router.add(forwarded);
  }

  @override
  Future<void> addCompletable(RouterEvent event) {
    final router = _active?.scope.router;
    if (_isDisposed || _isDisposing || router == null) {
      _completeDroppedEvent(event);
      return Future<void>.value();
    }
    final forwarded = _rewriteEvent(event);
    if (forwarded == null) {
      _completeDroppedEvent(event);
      return Future<void>.value();
    }
    final future = router.addCompletable(forwarded);
    if (!identical(forwarded, event)) {
      final Object original = event;
      if (original is CompletableEvent) {
        return future.then(
          (_) {
            if (!original.completer.isCompleted) {
              original.completer.complete();
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!original.completer.isCompleted) {
              original.completer.completeError(error, stackTrace);
            }
            Error.throwWithStackTrace(error, stackTrace);
          },
        );
      }
    }
    return future;
  }

  @override
  Future<void> pushRoute(
    NavigationRoute route, {
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) {
    final router = _active?.scope.router;
    if (_isDisposed || _isDisposing || router == null) {
      return Future<void>.value();
    }
    return router.pushRoute(
      route,
      allowDuplicate: allowDuplicate,
      policy: policy,
    );
  }

  @override
  Future<void> pop({RouterQueuePolicy policy = RouterQueuePolicy.sequential}) {
    final router = _active?.scope.router;
    if (_isDisposed || _isDisposing || router == null) {
      return Future<void>.value();
    }
    return router.pop(policy: policy);
  }

  @override
  Future<void> popUntil(
    bool Function(NavigationRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) {
    final router = _active?.scope.router;
    if (_isDisposed || _isDisposing || router == null) {
      return Future<void>.value();
    }
    return router.popUntil(predicate, policy: policy);
  }

  @override
  Future<void> replaceTop(
    NavigationRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) {
    final router = _active?.scope.router;
    if (_isDisposed || _isDisposing || router == null) {
      return Future<void>.value();
    }
    return router.replaceTop(route, policy: policy);
  }

  @override
  Future<void> setStack(
    List<NavigationRoute> stack, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) {
    final router = _active?.scope.router;
    if (_isDisposed || _isDisposing || router == null) {
      return Future<void>.value();
    }
    return router.setStack(stack, policy: policy);
  }

  @override
  Future<void> dispose() => _disposeFuture ??= _performDispose();

  Future<void> _performDispose() async {
    if (_isDisposed) return;
    _isDisposing = true;
    _onSystemBack = null;
    _pendingIncomingCancel?.cancel(const DisposedCancelReason());
    _rootCancel.cancel(const DisposedCancelReason());
    if (_signalListenerAttached) {
      _keySignal?.removeListener(_onSignalChanged);
      _signalListenerAttached = false;
    }
    if (_inFlightOps > 0) {
      await _opChain.catchError((Object _, StackTrace _) {});
    }
    final active = _active;
    _active = null;
    try {
      if (active != null) {
        await _teardownScope(active);
      }
    } finally {
      _emitter.close();
      _rootCancel.dispose();
      _isDisposing = false;
      _isDisposed = true;
    }
  }
}

final class _ActiveScope {
  _ActiveScope({
    required this.scope,
    required this.generation,
    required this.scopeId,
    required this.cancelSource,
  });

  final SupervisedRouteScope scope;
  final int generation;
  final String scopeId;
  final CancelSource cancelSource;
  VoidCallback? unlistenState;
}
