import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';
import 'listenable_state_emitter.dart';

/// Supervises monotonic single-use [ViewModel] children over `fp_listenable`
/// and exposes stable [state], [transition], and [notification] channels.
base class ViewModelSupervisor<K, S, N, E>
    extends StateMachineSupervisor<K, S, E>
    implements ViewModel<S, N, E> {
  /// Creates a [ViewModelSupervisor] starting at [initialKey] (defaults to
  /// `plan.initial`).
  ViewModelSupervisor({
    required super.plan,
    required SupervisedMachineFactory<K, ViewModel<S, N, E>> create,
    super.initialKey,
    super.initialState,
    super.disposeBeforeCreate,
    super.parentCancelToken,
    Iterable<StateMachineObserver> observers = const [],
    super.stateEmitter,
    super.selectorOverrides,
    MutableSeededStateSource<TransitionStatus>? transitionEmitter,
    List<StateSelectorOverride<TransitionStatus, Object?>>
        transitionSelectorOverrides =
        const [],
  }) : _transition = transitionEmitter == null
           ? SeededListenableStateEmitter<TransitionStatus>(
               initialState: TransitionStatus.init,
               overrides: transitionSelectorOverrides,
             )
           : SeededListenableStateEmitter<TransitionStatus>.from(
               transitionEmitter,
               overrides: transitionSelectorOverrides,
             ),
       _ownsTransition = transitionEmitter == null,
       super(create: create, observers: observers) {
    _wireViewSupervisor(observers);
  }

  /// Creates a [ViewModelSupervisor] synchronized with [keySignal].
  ViewModelSupervisor.fromSignal({
    required super.keySignal,
    required super.plan,
    required SupervisedMachineFactory<K, ViewModel<S, N, E>> create,
    super.initialState,
    super.disposeBeforeCreate,
    super.parentCancelToken,
    Iterable<StateMachineObserver> observers = const [],
    super.stateEmitter,
    super.selectorOverrides,
    MutableSeededStateSource<TransitionStatus>? transitionEmitter,
    List<StateSelectorOverride<TransitionStatus, Object?>>
        transitionSelectorOverrides =
        const [],
  }) : _transition = transitionEmitter == null
           ? SeededListenableStateEmitter<TransitionStatus>(
               initialState: TransitionStatus.init,
               overrides: transitionSelectorOverrides,
             )
           : SeededListenableStateEmitter<TransitionStatus>.from(
               transitionEmitter,
               overrides: transitionSelectorOverrides,
             ),
       _ownsTransition = transitionEmitter == null,
       super.fromSignal(create: create, observers: observers) {
    _wireViewSupervisor(observers);
  }

  void _wireViewSupervisor(Iterable<StateMachineObserver> observers) {
    _viewWired = true;
    if (isDisposing || isDisposed) {
      _removedDuringConstruct.clear();
      if (_ownsTransition) _transition.close();
      if (!_notifications.isClosed) unawaited(_notifications.close());
      return;
    }
    for (final observer in observers.whereType<ViewModelObserver>()) {
      if (!_removedDuringConstruct.contains(observer)) {
        _viewObservers.add(observer);
      }
    }
    _removedDuringConstruct.clear();
    _detachTransitionCommit = _transition.listen(_onCommittedTransition);
  }

  final SeededListenableStateEmitter<TransitionStatus> _transition;
  final bool _ownsTransition;
  final _notifications = StreamController<N>.broadcast();
  final _viewObservers = LinkedHashSet<ViewModelObserver>.identity();
  final _removedDuringConstruct = LinkedHashSet<ViewModelObserver>.identity();
  bool _viewWired = false;

  late final ListenableStateSource<S> _state = ListenableStateSourceView<S>(
    super.state,
  );

  VoidCallback? _detachTransitionCommit;
  VoidCallback? _detachChildTransition;
  VoidCallback? _detachChildNotification;

  @override
  ListenableStateSource<S> get state => _state;

  @override
  SeededListenableStateSource<TransitionStatus> get transition => _transition;

  @override
  Stream<N> get notification => _notifications.stream;

  @override
  bool get isBusy => transition.value.isBusy;

  @override
  ViewModel<S, N, E>? get activeMachine =>
      super.activeMachine as ViewModel<S, N, E>?;

  @override
  void registerObserver(StateMachineObserver observer) {
    if (isDisposing || isDisposed) return;
    if (observer is ViewModelObserver) {
      _removedDuringConstruct.remove(observer);
      _viewObservers.add(observer);
    }
    super.registerObserver(observer);
  }

  @override
  void unregisterObserver(StateMachineObserver observer) {
    super.unregisterObserver(observer);
    if (observer is ViewModelObserver) {
      _viewObservers.remove(observer);
      if (!_viewWired) {
        _removedDuringConstruct.add(observer);
      }
    }
  }

  void _detachChildChannels() {
    _detachChildTransition?.call();
    _detachChildTransition = null;
    _detachChildNotification?.call();
    _detachChildNotification = null;
  }

  VoidCallback _listenStream(Stream<N> stream, void Function(N) onData) {
    final subscription = stream.listen(onData);
    return () => unawaited(subscription.cancel());
  }

  void _emitTransition(TransitionStatus status) {
    if (isDisposing || isDisposed || isCancelled) return;
    _transition.emit(status);
  }

  void _emitNotification(N value) {
    if (isDisposing || isDisposed || isCancelled || _notifications.isClosed) {
      return;
    }
    _notifications.add(value);
    final Object? boxed = value;
    if (boxed != null && _viewObservers.isNotEmpty) {
      for (final observer in List<ViewModelObserver>.of(_viewObservers)) {
        try {
          observer.onNotification(this, boxed);
        } catch (error, stackTrace) {
          if (_isViewSupervisorTemporalViolation(error)) {
            Error.throwWithStackTrace(error, stackTrace);
          }
          /* Isolate view observers cleanly. */
        }
      }
    }
  }

  void _onCommittedTransition(TransitionStatus status) {
    if (isDisposing || isDisposed || _viewObservers.isEmpty) return;
    for (final observer in List<ViewModelObserver>.of(_viewObservers)) {
      try {
        observer.onTransition(this, status);
      } catch (error, stackTrace) {
        if (_isViewSupervisorTemporalViolation(error)) {
          Error.throwWithStackTrace(error, stackTrace);
        }
        /* Isolate view observers cleanly. */
      }
    }
  }

  /// Subclasses overriding this hook MUST invoke `super.onTransitionStarting`.
  @override
  void onTransitionStarting(K target) {
    _emitTransition(TransitionStatus.busy);
  }

  /// Subclasses overriding this hook MUST invoke
  /// `super.onActiveMachineChanged` to keep child channel bridges attached.
  @override
  void onActiveMachineChanged(
    StateMachine<S, E>? previous,
    StateMachine<S, E>? current,
  ) {
    _detachChildChannels();
    if (current is! ViewModel<S, N, E>) return;
    _detachChildTransition = current.transition.listen((status) {
      if (!identical(activeMachine, current) ||
          isDisposing ||
          isDisposed ||
          isCancelled) {
        return;
      }
      _emitTransition(status);
    });
    _detachChildNotification = _listenStream(current.notification, (event) {
      if (!identical(activeMachine, current) ||
          isDisposing ||
          isDisposed ||
          isCancelled) {
        return;
      }
      _emitNotification(event);
    });
  }

  /// Subclasses overriding this hook MUST invoke `super.onTransitionSucceeded`.
  @override
  void onTransitionSucceeded(K key, int generation) {
    final active = activeMachine;
    if (active == null) {
      _emitTransition(TransitionStatus.idle);
      return;
    }
    final childStatus = active.transition.value;
    _emitTransition(childStatus.isInit ? TransitionStatus.idle : childStatus);
  }

  /// Subclasses overriding this hook MUST invoke `super.onTransitionFailed`.
  @override
  void onTransitionFailed(K target, Object error, StackTrace stackTrace) {
    if (!isDisposing && !isDisposed) {
      _transition.emit(TransitionStatus.failure);
    }
  }

  /// Subclasses overriding this hook MUST invoke
  /// `super.onSupervisorDisposeStart` to detach child channels promptly.
  @override
  void onSupervisorDisposeStart() {
    _detachChildChannels();
    _detachTransitionCommit?.call();
    _detachTransitionCommit = null;
  }

  /// Subclasses overriding this hook MUST invoke
  /// `super.onSupervisorDisposeComplete` to close owned emitters and streams.
  @override
  void onSupervisorDisposeComplete() {
    _detachChildChannels();
    _detachTransitionCommit?.call();
    _detachTransitionCommit = null;
    if (_ownsTransition) {
      _transition.close();
    }
    if (!_notifications.isClosed) {
      unawaited(_notifications.close());
    }
    _viewObservers.clear();
  }
}

bool _isViewSupervisorTemporalViolation(Object error) =>
    error is AssertionError &&
    error.runtimeType.toString() == 'TemporalViolation';
