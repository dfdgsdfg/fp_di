import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

import '../route/contract.dart';
import 'contract.dart';
import 'router_proxy.dart';

/// Cleanup callback invoked after an outgoing [SupervisedRouteScope] finishes
/// its exit window (or times out).
typedef SupervisedRouteScopeDisposer =
    FutureOr<void> Function({required bool exitTimedOut});

/// Builds a [SupervisedRouteScope] for [key], bound to a per-scope
/// [cancelToken].
typedef SupervisedRouterFactory<K> =
    FutureOr<SupervisedRouteScope> Function(K key, CancelToken cancelToken);

/// A phase-owned [NavigationRouter] paired with scope metadata and cleanup
/// hooks managed by [RouterSupervisor].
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
  /// [RouteExitObserver] times out).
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
///   emitted [RouterState] snapshots so `NavigationRouterDelegate` isolates
///   Navigator page identities across phases.
/// - Drops stale [PopRouterEvent.forPage] events emitted by exiting pages from
///   prior generations, and strips the active generation prefix before
///   forwarding current-generation page pops.
/// - Rolls back a failed or cancelled incoming scope cleanly while leaving any
///   active previous scope untouched.
/// - Waits for outgoing generation routes via an optional [RouteExitObserver]
///   before tearing down the previous router and running `onDispose`.
/// - Cancels each outgoing scope's [CancelToken] immediately upon leaving or
///   rolling back that scope (before exit animation teardown completes), and
///   routes teardown or signal-driven transition failures to [onError].
final class RouterSupervisor<K>
    implements
        NavigationRouter,
        LifecycleManageable,
        OwnedSystemBackHandleable,
        RoutePageDecoratorHost,
        SupervisedRouterHost {
  /// Creates a [RouterSupervisor] controlled explicitly via [transitionTo],
  /// [tryTransitionTo], and [reboot].
  RouterSupervisor({
    required SupervisorPlan<K> plan,
    required SupervisedRouterFactory<K> factory,
    required List<NavigationRoute> initialRoutes,
    RouteExitObserver? exitTracker,
    Duration exitTimeout = const Duration(milliseconds: 1500),
    CancelToken? parentCancelToken,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) : _plan = plan,
       _keySignal = null,
       _factory = factory,
       _exitTracker = exitTracker,
       _exitTimeout = exitTimeout,
       _onError = onError,
       _currentKey = plan.initial,
       _rootCancel = CancelSource(parent: parentCancelToken),
       _proxy = RouterProxy(
         initialRouter: _UnattachedSeedRouter(initialRoutes),
       );

  /// Creates a [RouterSupervisor] synchronized automatically with [keySignal]
  /// (typically `StateMachinePlanKeySource<K>`).
  ///
  /// Throws [ArgumentError] if `keySignal.value` is not declared in [plan].
  RouterSupervisor.fromSignal({
    required SupervisorPlan<K> plan,
    required Signal<K> keySignal,
    required SupervisedRouterFactory<K> factory,
    required List<NavigationRoute> initialRoutes,
    RouteExitObserver? exitTracker,
    Duration exitTimeout = const Duration(milliseconds: 1500),
    CancelToken? parentCancelToken,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) : _plan = plan,
       _keySignal = keySignal,
       _factory = factory,
       _exitTracker = exitTracker,
       _exitTimeout = exitTimeout,
       _onError = onError,
       _currentKey = plan.initial,
       _rootCancel = CancelSource(parent: parentCancelToken),
       _proxy = RouterProxy(
         initialRouter: _UnattachedSeedRouter(initialRoutes),
       ) {
    final initialSignalKey = keySignal.value;
    if (!plan.transitions.containsKey(initialSignalKey)) {
      throw ArgumentError.value(
        initialSignalKey,
        'keySignal',
        'Initial key is not declared in supervisor plan.',
      );
    }
  }

  final SupervisorPlan<K> _plan;
  final Signal<K>? _keySignal;
  final SupervisedRouterFactory<K> _factory;
  final RouteExitObserver? _exitTracker;
  final Duration _exitTimeout;
  final void Function(Object error, StackTrace stackTrace)? _onError;
  final CancelSource _rootCancel;
  final RouterProxy _proxy;
  final Queue<K> _pendingSignalKeys = Queue<K>();

  K _currentKey;
  int _inFlightOps = 0;
  _ActiveScope? _active;
  CancelSource? _pendingIncomingCancel;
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

  @override
  bool get hasActiveRouter => _active != null;

  /// Active [SupervisedRouteScope], or `null` before [init] or after [dispose].
  SupervisedRouteScope? get currentScope => _active?.scope;

  /// Monotonically increasing generation counter incremented on each commit.
  int get scopeGeneration => _proxy.scopeGeneration;

  /// Whether this supervisor's root [CancelToken] has been cancelled.
  @override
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
  StateSource<RouterState> get state => _proxy.state;

  @override
  RouterState get currentState => _proxy.currentState;

  @override
  RoutePageDecorator? get activePageDecorator => _proxy.activePageDecorator;

  @override
  Future<bool> Function()? get onSystemBack =>
      _isDisposed || _isDisposing || _rootCancel.isCancelled
      ? null
      : _proxy.onSystemBack;

  @override
  set onSystemBack(Future<bool> Function()? value) {
    if (_isDisposed || _isDisposing || _rootCancel.isCancelled) return;
    _proxy.onSystemBack = value;
  }

  /// Clears this supervisor's global [onSystemBack] handler only when it is
  /// identical to [handler].
  @override
  bool clearOnSystemBack(Future<bool> Function() handler) =>
      _proxy.clearOnSystemBack(handler);

  void _reportError(Object error, StackTrace stackTrace) {
    final callback = _onError;
    if (callback != null) {
      try {
        callback(error, stackTrace);
      } catch (callbackError, callbackStack) {
        Zone.current.handleUncaughtError(callbackError, callbackStack);
      }
      return;
    }
    Zone.current.handleUncaughtError(error, stackTrace);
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
    if (signal != null && !_signalListenerAttached) {
      signal.addListener(_onSignalChanged);
      _signalListenerAttached = true;
    }
    final startKey = signal != null ? signal.value : _plan.initial;
    await _swapTo(startKey, isReboot: true);
    if (_isDisposed || _isDisposing || _rootCancel.isCancelled) return;
    _isInitialized = true;
    if (signal != null &&
        (signal.value != _currentKey || _pendingSignalKeys.isNotEmpty)) {
      _scheduleSignalSync();
    }
  }

  void _onSignalChanged() {
    if (_isDisposed || _isDisposing || _rootCancel.isCancelled) {
      return;
    }
    final signal = _keySignal;
    if (signal == null) return;
    final nextKey = signal.value;
    if (_pendingSignalKeys.isEmpty || _pendingSignalKeys.last != nextKey) {
      _pendingSignalKeys.add(nextKey);
    }
    if (!_isInitialized) {
      if (_active == null) {
        _pendingIncomingCancel?.cancel(SupersededCancelReason(nextKey));
      }
      return;
    }
    if (nextKey == _currentKey && _active != null) {
      _pendingSignalKeys.clear();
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
    _scheduleSignalSync();
  }

  void _scheduleSignalSync() {
    if (_signalSyncScheduled) return;
    _signalSyncScheduled = true;
    unawaited(
      _enqueueOp<void>(() async {
        _signalSyncScheduled = false;
        while (!_isDisposed &&
            !_isDisposing &&
            _isInitialized &&
            !_rootCancel.isCancelled) {
          final desired = _keySignal?.value;
          if (desired == null || (desired == _currentKey && _active != null)) {
            _pendingSignalKeys.clear();
            return;
          }
          K? nextStep;
          if (_plan.canTransition(_currentKey, desired)) {
            _pendingSignalKeys.clear();
            nextStep = desired;
          } else {
            while (_pendingSignalKeys.isNotEmpty) {
              final candidate = _pendingSignalKeys.removeFirst();
              if (candidate == _currentKey) continue;
              if (_plan.canTransition(_currentKey, candidate)) {
                nextStep = candidate;
                break;
              }
            }
          }
          if (nextStep == null) return;
          try {
            final committed = await _swapTo(nextStep, isReboot: false);
            if (!committed) continue;
          } catch (error, stackTrace) {
            _pendingSignalKeys.clear();
            _reportError(error, stackTrace);
            return;
          }
        }
      }).catchError((Object error, StackTrace stackTrace) {
        _reportError(error, stackTrace);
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

  Future<T> _raceWithCancel<T>(
    Future<T> future,
    CancelToken token, {
    void Function(T lateValue)? onLateValue,
  }) {
    if (token.isCancelled) {
      if (onLateValue != null) {
        unawaited(
          future.then<void>(onLateValue, onError: (Object _, StackTrace _) {}),
        );
      }
      return Future<T>.error(
        CancelledException(token.reason ?? const ExternalCancelReason()),
      );
    }
    final completer = Completer<T>();
    final detach = token.addListener(() {
      if (!completer.isCompleted) {
        completer.completeError(
          CancelledException(token.reason ?? const ExternalCancelReason()),
        );
      }
    });
    future.then(
      (value) {
        detach();
        if (!completer.isCompleted) {
          completer.complete(value);
        } else if (onLateValue != null) {
          onLateValue(value);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        detach();
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );
    return completer.future;
  }

  Future<bool> _swapTo(K target, {required bool isReboot}) async {
    if (_isDisposed || _isDisposing || _rootCancel.isCancelled) return false;
    final incomingCancel = CancelSource(parent: _rootCancel.token);
    _pendingIncomingCancel = incomingCancel;
    final nextGeneration = _proxy.scopeGeneration + 1;
    SupervisedRouteScope? incoming;
    try {
      final rawBuild = _factory(target, incomingCancel.token);
      if (rawBuild is Future<SupervisedRouteScope>) {
        incoming = await _raceWithCancel<SupervisedRouteScope>(
          rawBuild,
          incomingCancel.token,
          onLateValue: (lateScope) {
            unawaited(
              _rollbackIncoming(
                lateScope,
                incomingCancel,
                disposeCancelSource: false,
              ).catchError((Object error, StackTrace stackTrace) {
                _reportError(error, stackTrace);
              }),
            );
          },
        );
      } else {
        incoming = rawBuild;
      }
      if (_shouldAbortIncoming(incomingCancel)) {
        await _rollbackIncoming(incoming, incomingCancel);
        return false;
      }
      if (incoming.router is LifecycleManageable) {
        final lifecycle = incoming.router as LifecycleManageable;
        if (!lifecycle.isInitialized) {
          final initResult = lifecycle.init();
          if (initResult is Future<void>) {
            await _raceWithCancel<void>(initResult, incomingCancel.token);
          }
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
    final scopeToken = UniqueIdentityKey();
    final outgoing = _active;
    final previousKey = _currentKey;
    final entry = _ActiveScope(
      scope: incoming,
      generation: nextGeneration,
      scopeId: scopeId,
      scopeToken: scopeToken,
      cancelSource: incomingCancel,
    );

    _active = entry;
    _currentKey = target;
    try {
      switchRouterWithScopeToken(
        _proxy,
        incoming.router,
        scopeId: scopeId,
        pageDecorator: incoming.pageDecorator,
        scopeToken: scopeToken,
      );
    } catch (_) {
      _active = outgoing;
      _currentKey = previousKey;
      await _rollbackIncoming(incoming, incomingCancel);
      rethrow;
    }

    if (outgoing != null) {
      await _teardownScope(
        outgoing,
        cancelReason: SupersededCancelReason(target),
      );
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
    } else if (router is RouterProxy) {
      await router.dispose();
    }
  }

  Future<void> _rollbackIncoming(
    SupervisedRouteScope? scope,
    CancelSource cancelSource, {
    bool disposeCancelSource = true,
  }) async {
    try {
      if (!cancelSource.isCancelled) {
        cancelSource.cancel(
          const ExternalCancelReason(
            'Rollback after failed or cancelled RouterSupervisor transition',
          ),
        );
      }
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
      if (disposeCancelSource) {
        cancelSource.dispose();
      }
    }
  }

  Future<void> _teardownScope(
    _ActiveScope entry, {
    required CancelReason cancelReason,
    bool waitForExit = true,
  }) async {
    if (!entry.cancelSource.isCancelled) {
      entry.cancelSource.cancel(cancelReason);
    }
    var exitTimedOut = false;
    final tracker = waitForExit ? _exitTracker : null;
    if (tracker != null) {
      try {
        final exited = await tracker.waitForExit(
          (route) => _matchesOutgoingScope(route, entry),
          timeout: _exitTimeout,
        );
        exitTimedOut = !exited;
      } catch (_) {
        exitTimedOut = true;
      }
    }

    try {
      if (entry.scope.disposeRouter) {
        try {
          await _disposeScopeRouter(entry.scope.router);
        } catch (error, stackTrace) {
          _reportError(error, stackTrace);
        }
      }
      try {
        await entry.scope.onDispose?.call(exitTimedOut: exitTimedOut);
      } catch (error, stackTrace) {
        _reportError(error, stackTrace);
      }
    } finally {
      entry.cancelSource.dispose();
    }
  }

  static bool _matchesOutgoingScope(Route<dynamic> route, _ActiveScope entry) {
    final settings = route.settings;
    if (settings is! Page<dynamic>) return false;
    final key = settings.key;
    if (key == null) return false;
    final identity = key.tryToIdentityKey();
    if (identity == null) return false;
    return identity.segments.contains(entry.scopeToken);
  }

  bool get _isDispatchBlocked =>
      _isDisposed || _isDisposing || _active == null || _rootCancel.isCancelled;

  @override
  void add(RouterEvent event) {
    if (_isDispatchBlocked) {
      settleDroppedRouterEvent(event);
      return;
    }
    _proxy.add(event);
  }

  @override
  Future<void> addCompletable(RouterEvent event) {
    if (_isDispatchBlocked) {
      settleDroppedRouterEvent(event);
      return Future<void>.value();
    }
    return _proxy.addCompletable(event);
  }

  @override
  Future<void> pushRoute(
    NavigationRoute route, {
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => _isDispatchBlocked
      ? Future<void>.value()
      : _proxy.pushRoute(route, allowDuplicate: allowDuplicate, policy: policy);

  @override
  Future<void> pop({RouterQueuePolicy policy = RouterQueuePolicy.sequential}) =>
      _isDispatchBlocked ? Future<void>.value() : _proxy.pop(policy: policy);

  @override
  Future<void> popUntil(
    bool Function(NavigationRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => _isDispatchBlocked
      ? Future<void>.value()
      : _proxy.popUntil(predicate, policy: policy);

  @override
  Future<void> replaceTop(
    NavigationRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => _isDispatchBlocked
      ? Future<void>.value()
      : _proxy.replaceTop(route, policy: policy);

  @override
  Future<void> setStack(
    List<NavigationRoute> stack, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => _isDispatchBlocked
      ? Future<void>.value()
      : _proxy.setStack(stack, policy: policy);

  @override
  Future<void> dispose() => _disposeFuture ??= _performDispose();

  Future<void> _performDispose() async {
    if (_isDisposed) return;
    _isDisposing = true;
    _proxy.onSystemBack = null;
    _pendingSignalKeys.clear();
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
    await _proxy.dispose();
    try {
      if (active != null) {
        await _teardownScope(
          active,
          cancelReason: const DisposedCancelReason(),
          waitForExit: false,
        );
      }
    } finally {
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
    required this.scopeToken,
    required this.cancelSource,
  });

  final SupervisedRouteScope scope;
  final int generation;
  final String scopeId;
  final IdentityKey scopeToken;
  final CancelSource cancelSource;
}

final class _UnattachedSeedRouter implements NavigationRouter {
  _UnattachedSeedRouter(List<NavigationRoute> initialRoutes)
    : _emitter = SeededStateEmitter<RouterState>(
        initialState: RouterState(
          stack: List<NavigationRoute>.unmodifiable(initialRoutes),
        ),
      );

  final SeededStateEmitter<RouterState> _emitter;

  @override
  StateSource<RouterState> get state => _emitter;

  @override
  RouterState get currentState => _emitter.value;

  @override
  bool get isDisposing => false;

  @override
  bool get isDisposed => false;

  @override
  void add(RouterEvent event) => settleDroppedRouterEvent(event);

  @override
  Future<void> addCompletable(RouterEvent event) {
    settleDroppedRouterEvent(event);
    return Future<void>.value();
  }

  @override
  Future<void> pushRoute(
    NavigationRoute route, {
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => Future<void>.value();

  @override
  Future<void> pop({RouterQueuePolicy policy = RouterQueuePolicy.sequential}) =>
      Future<void>.value();

  @override
  Future<void> popUntil(
    bool Function(NavigationRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => Future<void>.value();

  @override
  Future<void> replaceTop(
    NavigationRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => Future<void>.value();

  @override
  Future<void> setStack(
    List<NavigationRoute> stack, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => Future<void>.value();
}
