import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';

import '../cancel/contract.dart';
import '../command/contract.dart';
import '../machine/contract.dart';
import '../state/contract.dart';
import '../state/state_emitter.dart';
import 'contract.dart';

final class _ChildErrorBridgeObserver implements StateMachineObserver {
  _ChildErrorBridgeObserver(this._onError);

  final void Function(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  )
  _onError;

  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {}

  @override
  void onEvent(StateMachine<dynamic, dynamic> machine, Object? event) {}

  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previousState,
    Object? nextState,
  ) {}

  @override
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) => _onError(machine, error, stackTrace);

  @override
  void onDispose(StateMachine<dynamic, dynamic> machine) {}
}

/// Supervises monotonic single-use [StateMachine] children governed by a
/// [SupervisorPlan].
base class StateMachineSupervisor<K, S, E> implements StateMachine<S, E> {
  /// Creates a [StateMachineSupervisor] starting at [initialKey] (defaults to
  /// `plan.initial`).
  StateMachineSupervisor({
    required this.plan,
    required SupervisedMachineFactory<K, StateMachine<S, E>> create,
    K? initialKey,
    S? initialState,
    this.disposeBeforeCreate = false,
    CancelToken? parentCancelToken,
    Iterable<StateMachineObserver> observers = const [],
    MutableStateSource<S>? stateEmitter,
    List<StateSelectorOverride<S?, Object?>> selectorOverrides = const [],
  }) : _create = create,
       _currentKey = _requireValidKey(plan, initialKey ?? plan.initial),
       _keySignal = null,
       _emitter =
           stateEmitter ??
           StateEmitter<S>(
             initialState: initialState,
             overrides: selectorOverrides,
           ),
       _ownsEmitter = stateEmitter == null {
    if (stateEmitter != null) {
      for (final entry in selectorOverrides) {
        stateEmitter.overrideSelector(entry.selector, entry.replacement);
      }
    }
    _initWiring(parentCancelToken, observers);
  }

  /// Creates a [StateMachineSupervisor] synchronized with [keySignal].
  ///
  /// Starts at `keySignal.value` (which must belong to `plan.nodes`) and
  /// triggers serialized transitions whenever [keySignal] changes after [init].
  StateMachineSupervisor.fromSignal({
    required Signal<K> keySignal,
    required this.plan,
    required SupervisedMachineFactory<K, StateMachine<S, E>> create,
    S? initialState,
    this.disposeBeforeCreate = false,
    CancelToken? parentCancelToken,
    Iterable<StateMachineObserver> observers = const [],
    MutableStateSource<S>? stateEmitter,
    List<StateSelectorOverride<S?, Object?>> selectorOverrides = const [],
  }) : _create = create,
       _keySignal = keySignal,
       _currentKey = _requireValidKey(plan, keySignal.value),
       _emitter =
           stateEmitter ??
           StateEmitter<S>(
             initialState: initialState,
             overrides: selectorOverrides,
           ),
       _ownsEmitter = stateEmitter == null {
    if (stateEmitter != null) {
      for (final entry in selectorOverrides) {
        stateEmitter.overrideSelector(entry.selector, entry.replacement);
      }
    }
    _initWiring(parentCancelToken, observers);
  }

  static K _requireValidKey<K>(SupervisorPlan<K> plan, K key) {
    if (!plan.transitions.containsKey(key)) {
      throw ArgumentError.value(
        key,
        'initialKey',
        'Key is not declared in supervisor plan.',
      );
    }
    return key;
  }

  void _initWiring(
    CancelToken? parentCancelToken,
    Iterable<StateMachineObserver> observers,
  ) {
    _supervisorCancelToken = parentCancelToken == null
        ? _disposeCancel.token
        : CancelToken.any(<CancelToken>[
            parentCancelToken,
            _disposeCancel.token,
          ], onListenerError: _reportError);
    _observers.addAll(observers);
    _lastCommittedState = _emitter.valueOrNull;
    _detachEmitterCommit = _emitter.listen(_onCommittedState);
    _detachSupervisorCancel = _supervisorCancelToken.addListener(
      _onSupervisorCancelled,
    );
    if (_observers.isNotEmpty) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        _notify(() => observer.onCreate(this));
      }
    }
  }

  /// Directed graph governing allowed key transitions.
  final SupervisorPlan<K> plan;

  /// Whether outgoing children dispose before calling incoming `create`.
  final bool disposeBeforeCreate;

  final SupervisedMachineFactory<K, StateMachine<S, E>> _create;
  final Signal<K>? _keySignal;
  final MutableStateSource<S> _emitter;
  final bool _ownsEmitter;
  final LinkedHashSet<StateMachineObserver> _observers =
      LinkedHashSet<StateMachineObserver>.identity();

  late final CancelSource _disposeCancel = CancelSource(
    onListenerError: _reportError,
  );
  late final CancelToken _supervisorCancelToken;
  late final _childErrorObserver = _ChildErrorBridgeObserver(_onChildError);

  K _currentKey;
  int _generation = 0;
  StateMachine<S, E>? _activeMachine;
  CancelSource? _activeChildCancel;
  VoidCallback? _detachChildState;
  VoidCallback? _detachEmitterCommit;
  void Function()? _detachSupervisorCancel;
  bool _keyListenerAttached = false;

  bool _initialized = false;
  bool _disposing = false;
  bool _disposed = false;
  Future<void> _opChain = Future<void>.value();
  Future<void>? _disposeFuture;
  S? _lastCommittedState;

  /// Currently active key (`plan.initial` or override before first transition).
  K get currentKey => _currentKey;

  /// Monotonically incremented on every successful child activation.
  int get generation => _generation;

  /// Currently active child machine, or `null` when uninitialized or disposed.
  StateMachine<S, E>? get activeMachine => _activeMachine;

  /// Future resolving once currently queued lifecycle operations finish.
  Future<void> get settled => _opChain;

  @override
  StateSource<S> get state => _emitter;

  @override
  bool get isInitialized => _initialized;

  @override
  bool get isDisposing => _disposing;

  @override
  bool get isDisposed => _disposed;

  /// Whether this supervisor or its parent cancel token has been cancelled.
  bool get isCancelled => _supervisorCancelToken.isCancelled;

  bool get _isClosedOrCancelled =>
      _disposing || _disposed || _supervisorCancelToken.isCancelled;

  @override
  Future<void> init() => _enqueueOp(_initInternal);

  /// Transitions the supervisor to [target] along a legal [plan] edge.
  ///
  /// Idempotent when an active child already owns [target]. Throws [StateError]
  /// when the supervisor is disposed, cancelled, or `[currentKey] -> [target]`
  /// is not declared in [plan].
  Future<void> transitionTo(K target) => _enqueueOp(
    () => _transitionInternal(target, forceCreate: false, throwOnIllegal: true),
  );

  /// Attempts to transition to [target], returning `false` without throwing on
  /// illegal edges or when disposed/cancelled.
  Future<bool> tryTransitionTo(K target) => _enqueueOp(
    () =>
        _transitionInternal(target, forceCreate: false, throwOnIllegal: false),
  );

  /// Replaces the active child for [currentKey] with a fresh instance.
  Future<void> reboot() => _enqueueOp(() {
    if (_isClosedOrCancelled) {
      throw StateError('StateMachineSupervisor is disposed or cancelled.');
    }
    if (_keySignal != null && !_initialized) {
      _currentKey = _requireValidKey(plan, _keySignal.value);
    }
    return _transitionInternal(
      _currentKey,
      forceCreate: true,
      throwOnIllegal: true,
    );
  });

  /// Re-synchronizes a `fromSignal` supervisor to the current `keySignal`
  /// value, bypassing single-edge checks from a diverged [currentKey].
  Future<void> resync() => _enqueueOp(() async {
    if (_isClosedOrCancelled) {
      throw StateError('StateMachineSupervisor is disposed or cancelled.');
    }
    final signal = _keySignal;
    if (signal == null) {
      throw StateError(
        'resync() requires a StateMachineSupervisor created with fromSignal.',
      );
    }
    final target = _requireValidKey(plan, signal.value);
    await _swapTo(target);
  });

  Future<void> _initInternal() async {
    if (_isClosedOrCancelled) {
      throw StateError('Cannot initialize a disposed StateMachineSupervisor.');
    }
    if (_activeMachine != null || _initialized) return;
    final startKey = _keySignal != null
        ? _requireValidKey(plan, _keySignal.value)
        : _currentKey;
    _currentKey = startKey;
    await _swapTo(startKey);
  }

  void _attachKeySignalAndSync() {
    final signal = _keySignal;
    if (signal == null || _keyListenerAttached || _isClosedOrCancelled) {
      return;
    }
    signal.addListener(_onKeySignalChanged);
    _keyListenerAttached = true;
    final latestKey = signal.value;
    if (latestKey != _currentKey) {
      unawaited(_enqueueOp(() => _signalTransition(latestKey)));
    }
  }

  void _detachKeySignal() {
    if (!_keyListenerAttached) return;
    _keySignal?.removeListener(_onKeySignalChanged);
    _keyListenerAttached = false;
  }

  void _onKeySignalChanged() {
    if (_isClosedOrCancelled) return;
    final nextKey = _keySignal!.value;
    unawaited(_enqueueOp(() => _signalTransition(nextKey)));
  }

  Future<void> _signalTransition(K nextKey) async {
    if (_isClosedOrCancelled || !_initialized) return;
    if (_activeMachine != null && _currentKey == nextKey) return;
    if (_currentKey != nextKey && !plan.canTransition(_currentKey, nextKey)) {
      _reportError(
        StateError('Illegal supervisor transition: $_currentKey -> $nextKey.'),
        StackTrace.current,
      );
      return;
    }
    try {
      await _swapTo(nextKey);
    } catch (error, stackTrace) {
      if (_isSupervisorTemporalViolation(error)) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      /* _swapTo already reported error and rolled back incoming child. */
    }
  }

  Future<bool> _transitionInternal(
    K target, {
    required bool forceCreate,
    required bool throwOnIllegal,
  }) async {
    if (_isClosedOrCancelled) {
      if (throwOnIllegal) {
        throw StateError('StateMachineSupervisor is disposed or cancelled.');
      }
      return false;
    }
    if (!forceCreate && _activeMachine != null && _currentKey == target) {
      return true;
    }
    if (_currentKey != target && !plan.canTransition(_currentKey, target)) {
      if (throwOnIllegal) {
        throw StateError(
          'Illegal supervisor transition: $_currentKey -> $target.',
        );
      }
      return false;
    }
    try {
      await _swapTo(target);
      return true;
    } catch (_) {
      if (!throwOnIllegal && _isClosedOrCancelled) {
        return false;
      }
      rethrow;
    }
  }

  Future<void> _swapTo(K target) async {
    _invokeHook(() => onTransitionStarting(target));
    if (disposeBeforeCreate) {
      final previous = _activeMachine;
      final previousCancel = _activeChildCancel;
      _detachActiveChild();
      _activeMachine = null;
      _activeChildCancel = null;
      if (previous != null) {
        _invokeHook(() => onActiveMachineChanged(previous, null));
        previousCancel?.cancel(SupersededCancelReason(target));
        try {
          await Future.sync(previous.dispose);
        } catch (error, stackTrace) {
          _reportError(error, stackTrace);
        }
        previousCancel?.dispose();
      }
      if (_isClosedOrCancelled) {
        final error = StateError(
          'StateMachineSupervisor was closed during transition teardown.',
        );
        final stack = StackTrace.current;
        _invokeHook(() => onTransitionFailed(target, error, stack));
        throw error;
      }
    }

    final nextCancel = CancelSource(
      parent: _supervisorCancelToken,
      onListenerError: _reportError,
    );
    late final StateMachine<S, E> incoming;
    StateMachine<S, E>? created;
    try {
      created = _create(target, nextCancel.token);
      await Future.sync(created.init);
      if (_isClosedOrCancelled) {
        throw StateError(
          'StateMachineSupervisor was closed during child init.',
        );
      }
      incoming = created;
    } catch (error, stackTrace) {
      await _rollbackChild(created, nextCancel);
      _reportError(error, stackTrace);
      _invokeHook(() => onTransitionFailed(target, error, stackTrace));
      rethrow;
    }

    final previous = _activeMachine;
    final previousCancel = _activeChildCancel;
    _detachActiveChild();
    if (!disposeBeforeCreate) {
      _activeMachine = null;
      _activeChildCancel = null;
      if (previous != null) {
        previousCancel?.cancel(SupersededCancelReason(target));
        try {
          await Future.sync(previous.dispose);
        } catch (error, stackTrace) {
          _reportError(error, stackTrace);
        }
        previousCancel?.dispose();
      }
      if (_isClosedOrCancelled) {
        await _rollbackChild(incoming, nextCancel);
        final error = StateError(
          'StateMachineSupervisor was closed during outgoing child teardown.',
        );
        final stack = StackTrace.current;
        _invokeHook(() => onTransitionFailed(target, error, stack));
        throw error;
      }
    }

    _currentKey = target;
    _generation++;
    _initialized = true;
    _activeMachine = incoming;
    _activeChildCancel = nextCancel;
    _attachKeySignalAndSync();
    _attachChild(incoming);
    _invokeHook(() => onActiveMachineChanged(previous, incoming));
    if (incoming.state.hasValue) {
      _emitter.emit(incoming.state.value);
    }
    _invokeHook(() => onTransitionSucceeded(target, _generation));
  }

  Future<void> _rollbackChild(
    StateMachine<S, E>? child,
    CancelSource cancelSource,
  ) async {
    cancelSource.cancel(
      const ExternalCancelReason('Rollback after failed supervisor transition'),
    );
    if (child != null) {
      try {
        await Future.sync(child.dispose);
      } catch (_) {
        /* Swallow secondary cleanup errors during rollback. */
      }
    }
    cancelSource.dispose();
  }

  void _attachChild(StateMachine<S, E> child) {
    _detachChildState = child.state.listen((next) {
      if (!identical(_activeMachine, child) || _isClosedOrCancelled) return;
      _emitter.emit(next);
    });
    child.registerObserver(_childErrorObserver);
  }

  void _detachActiveChild() {
    _detachChildState?.call();
    _detachChildState = null;
    final active = _activeMachine;
    if (active != null && !active.isDisposed) {
      active.unregisterObserver(_childErrorObserver);
    }
  }

  void _onChildError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {
    if (!identical(machine, _activeMachine) || _isClosedOrCancelled) return;
    _reportError(error, stackTrace);
  }

  void _onSupervisorCancelled() {
    _activeChildCancel?.cancel(_supervisorCancelToken.reason);
  }

  Future<T> _enqueueOp<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opChain = _opChain.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _settleDroppedEvent(E event, UnstartedEventReason reason) {
    try {
      _invokeHook(() => onUnstartedEventSettled(event, reason));
    } finally {
      if (event is CompletableEvent && !event.completer.isCompleted) {
        event.completer.complete();
      }
      if (event is DelegatableEvent) {
        final inner = event.event;
        if (inner is CompletableEvent && !inner.completer.isCompleted) {
          inner.completer.complete();
        }
      }
    }
  }

  @override
  void add(E event) {
    final active = _activeMachine;
    if (_isClosedOrCancelled || active == null || active.isDisposed) {
      _settleDroppedEvent(event, UnstartedEventReason.inactive);
      return;
    }
    final Object? boxedEvent = event;
    if (boxedEvent != null && _observers.isNotEmpty) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        _notify(() => observer.onEvent(this, boxedEvent));
      }
    }
    active.add(event);
  }

  @override
  Future<void> addCompletable(E event) {
    final active = _activeMachine;
    if (_isClosedOrCancelled || active == null || active.isDisposed) {
      _settleDroppedEvent(event, UnstartedEventReason.inactive);
      if (event is CompletableEvent) {
        return event.completer.future;
      }
      return Future<void>.value();
    }
    final Object? boxedEvent = event;
    if (boxedEvent != null && _observers.isNotEmpty) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        _notify(() => observer.onEvent(this, boxedEvent));
      }
    }
    return active.addCompletable(event);
  }

  @override
  void registerObserver(StateMachineObserver observer) {
    if (_disposing || _disposed) return;
    if (_observers.add(observer)) {
      _notify(() => observer.onCreate(this));
    }
  }

  @override
  void unregisterObserver(StateMachineObserver observer) {
    _observers.remove(observer);
  }

  @override
  FutureOr<void> dispose() {
    if (_disposing || _disposed) return _disposeFuture;
    _disposing = true;
    final completion = Completer<void>();
    _disposeFuture = completion.future;
    _detachKeySignal();
    _detachEmitterCommit?.call();
    _detachEmitterCommit = null;
    _disposeCancel.cancel(const DisposedCancelReason());
    _invokeHook(onSupervisorDisposeStart);
    _detachActiveChild();

    _opChain = _opChain.then((_) async {
      try {
        final active = _activeMachine;
        final activeCancel = _activeChildCancel;
        _activeMachine = null;
        _activeChildCancel = null;
        if (active != null) {
          try {
            await Future.sync(active.dispose);
          } catch (error, stackTrace) {
            _reportError(error, stackTrace);
          }
        }
        activeCancel?.dispose();
        if (_ownsEmitter) {
          _emitter.close();
        }
        _detachSupervisorCancel?.call();
        _detachSupervisorCancel = null;
        _disposeCancel.dispose();
        _disposed = true;
        _disposing = false;
        _invokeHook(onSupervisorDisposeComplete);
        if (_observers.isNotEmpty) {
          for (final observer in List<StateMachineObserver>.of(_observers)) {
            _notify(() => observer.onDispose(this));
          }
          _observers.clear();
        }
        _lastCommittedState = null;
      } finally {
        if (!completion.isCompleted) {
          completion.complete();
        }
      }
    });
    return completion.future;
  }

  void _onCommittedState(S next) {
    if (_disposing || _disposed) return;
    final previous = _lastCommittedState;
    _lastCommittedState = next;
    if (_observers.isNotEmpty) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        _notify(() => observer.onChange(this, previous, next));
      }
    }
  }

  void _notify(void Function() callback) {
    try {
      callback();
    } catch (error, stackTrace) {
      if (_isSupervisorTemporalViolation(error)) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      /* Isolate observers cleanly. */
    }
  }

  void _invokeHook(void Function() callback) {
    try {
      callback();
    } catch (error, stackTrace) {
      if (_isSupervisorTemporalViolation(error)) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      _reportError(error, stackTrace);
    }
  }

  void _reportError(Object error, StackTrace stackTrace) {
    if (_observers.isNotEmpty) {
      for (final observer in List<StateMachineObserver>.of(_observers)) {
        try {
          observer.onError(this, error, stackTrace);
        } catch (innerError, innerStack) {
          if (_isSupervisorTemporalViolation(innerError)) {
            Error.throwWithStackTrace(innerError, innerStack);
          }
        }
      }
    }
  }

  /// Subclass hook called when a transition or reboot begins for [target].
  ///
  /// Exceptions thrown by overrides are isolated through error reporting.
  void onTransitionStarting(K target) {}

  /// Subclass hook called when [activeMachine] switches from [previous] to
  /// [current].
  ///
  /// Exceptions thrown by overrides are isolated through error reporting.
  void onActiveMachineChanged(
    StateMachine<S, E>? previous,
    StateMachine<S, E>? current,
  ) {}

  /// Subclass hook called when a transition to [key] succeeds at [generation].
  ///
  /// Exceptions thrown by overrides are isolated through error reporting.
  void onTransitionSucceeded(K key, int generation) {}

  /// Subclass hook called when a transition to [target] fails with [error].
  ///
  /// Exceptions thrown by overrides are isolated through error reporting.
  void onTransitionFailed(K target, Object error, StackTrace stackTrace) {}

  /// Subclass hook called synchronously at the start of [dispose].
  ///
  /// Exceptions thrown by overrides are isolated through error reporting.
  void onSupervisorDisposeStart() {}

  /// Subclass hook called synchronously when an [event] dispatched to this
  /// supervisor settles without reaching an active child machine (for example
  /// before [init], during a `disposeBeforeCreate` swap gap, or after
  /// cancellation or [dispose]).
  ///
  /// Called strictly before any [CompletableEvent] completer settles.
  /// Exceptions thrown by overrides are isolated through error reporting.
  void onUnstartedEventSettled(E event, UnstartedEventReason reason) {}

  /// Subclass hook called when [dispose] finishes shutting down active
  /// children.
  ///
  /// Exceptions thrown by overrides are isolated through error reporting.
  void onSupervisorDisposeComplete() {}
}

bool _isSupervisorTemporalViolation(Object error) =>
    error is AssertionError &&
    error.runtimeType.toString() == 'TemporalViolation';
