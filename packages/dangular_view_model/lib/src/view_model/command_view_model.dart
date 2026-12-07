import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';

import 'contract.dart';

final class _ViewChannels<N> implements ViewChannels<N> {
  const _ViewChannels(
    this.transition,
    this._emitTransition,
    this._emitNotification,
  );
  @override
  final StateSource<TransitionStatus> transition;
  final void Function(TransitionStatus) _emitTransition;
  final void Function(N) _emitNotification;

  @override
  void emitTransition(TransitionStatus status) => _emitTransition(status);

  @override
  void emitNotification(N notification) => _emitNotification(notification);
}

/// Command-driven implementation of [ViewModel] built on [CommandStateMachine].
abstract class CommandViewModel<S, N, E> extends CommandStateMachine<S, E>
    implements ViewModel<S, N, E> {
  /// Creates a [CommandViewModel] with optional state, cancellation, and
  /// channels.
  CommandViewModel({
    super.initialState,
    super.parentCancelToken,
    super.stateCell,
    Iterable<StateMachineObserver> observers = const [],
    MutableStateSource<TransitionStatus>? transitionCell,
    Sink<N>? notificationSink,
  }) : _transition =
           transitionCell ??
           StateCell<TransitionStatus>(initialState: TransitionStatus.init),
       _ownsTransition = transitionCell == null,
       _notificationSink = notificationSink,
       super(observers: observers) {
    _viewObservers.addAll(observers.whereType<ViewModelObserver>());
    if (_ownsTransition) registerDisposer(_transition.close);
    registerDisposer(_notifications.close);
    registerCapability<ViewChannels<N>>(
      _ViewChannels(_transition, emitTransition, emitNotification),
    );
  }

  final MutableStateSource<TransitionStatus> _transition;
  final bool _ownsTransition;
  final Sink<N>? _notificationSink;
  final _notifications = StreamController<N>.broadcast();
  final _viewObservers = LinkedHashSet<ViewModelObserver>.identity();
  @override
  StateSource<TransitionStatus> get transition => _transition;
  @override
  Stream<N> get notification => _notifications.stream;
  @override
  bool get isBusy => transition.value.isBusy;

  /// Emits a new transition [status] and notifies view observers.
  void emitTransition(TransitionStatus status) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    _transition.emit(status);
    for (final observer in List<ViewModelObserver>.of(_viewObservers)) {
      _notifyView(() => observer.onTransition(this, status));
    }
  }

  /// Emits a [notification] to listeners, [notificationSink], and observers.
  void emitNotification(N notification) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    _notifications.add(notification);
    _notificationSink?.add(notification);
    if (notification != null) {
      for (final observer in List<ViewModelObserver>.of(_viewObservers)) {
        _notifyView(
          () => observer.onNotification(this, notification as Object),
        );
      }
    }
  }

  void _notifyView(void Function() callback) {
    try {
      callback();
    } catch (error, stack) {
      onError(error, stack);
    }
  }

  @override
  void registerObserver(StateMachineObserver observer) {
    if (isDisposing || isDisposed) return;
    if (observer is ViewModelObserver) _viewObservers.add(observer);
    super.registerObserver(observer);
  }

  @override
  void unregisterObserver(StateMachineObserver observer) {
    _viewObservers.remove(observer);
    super.unregisterObserver(observer);
  }

  @override
  FutureOr<void> dispose() {
    final result = super.dispose();
    _viewObservers.clear();
    return result;
  }
}
