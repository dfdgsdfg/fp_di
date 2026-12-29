import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_listenable/fp_listenable.dart';

import 'contract.dart';
import 'listenable_state_emitter.dart';

final class _ViewChannels<N> implements EpochViewChannels<N> {
  const _ViewChannels(
    this.transition,
    this._emitTransition,
    this._emitNotification,
    this._getEpoch,
    this._emitIfEpoch,
  );

  @override
  final SeededListenableStateSource<TransitionStatus> transition;
  final void Function(TransitionStatus) _emitTransition;
  final void Function(N) _emitNotification;
  final int Function() _getEpoch;
  final bool Function(int, TransitionStatus) _emitIfEpoch;

  @override
  int get transitionEpoch => _getEpoch();

  @override
  void emitTransition(TransitionStatus status) => _emitTransition(status);

  @override
  bool emitTransitionIfEpoch(int expectedEpoch, TransitionStatus status) =>
      _emitIfEpoch(expectedEpoch, status);

  @override
  void emitNotification(N notification) => _emitNotification(notification);
}

/// Command-driven Flutter [ViewModel] built on [CommandStateMachine] and
/// `fp_listenable`.
abstract class CommandViewModel<S, N, E> extends CommandStateMachine<S, E>
    implements ViewModel<S, N, E> {
  /// Creates a [CommandViewModel] with optional state, cancellation, channels,
  /// and selector overrides.
  CommandViewModel({
    super.initialState,
    super.parentCancelToken,
    super.stateEmitter,
    super.selectorOverrides,
    Iterable<StateMachineObserver> observers = const [],
    MutableSeededStateSource<TransitionStatus>? transitionEmitter,
    List<StateSelectorOverride<TransitionStatus, Object?>>
        transitionSelectorOverrides =
        const [],
    Sink<N>? notificationSink,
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
       _notificationSink = notificationSink,
       super(observers: observers) {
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
    if (_ownsTransition) registerDisposer(_transition.close);
    registerDisposer(() {
      if (!_notifications.isClosed) {
        unawaited(_notifications.close());
      }
    });
    registerCapability<ViewChannels<N>>(
      _ViewChannels<N>(
        _transition,
        emitTransition,
        emitNotification,
        () => _transitionEpoch,
        _emitTransitionIfEpoch,
      ),
    );
  }

  final SeededListenableStateEmitter<TransitionStatus> _transition;
  final bool _ownsTransition;
  final Sink<N>? _notificationSink;
  final _notifications = StreamController<N>.broadcast();
  final _viewObservers = LinkedHashSet<ViewModelObserver>.identity();
  final _removedDuringConstruct = LinkedHashSet<ViewModelObserver>.identity();
  bool _viewWired = false;
  int _transitionEpoch = 0;
  VoidCallback? _detachTransitionCommit;
  late final ListenableStateSource<S> _state = ListenableStateSourceView<S>(
    super.state,
  );

  @override
  ListenableStateSource<S> get state => _state;

  @override
  SeededListenableStateSource<TransitionStatus> get transition => _transition;

  @override
  Stream<N> get notification => _notifications.stream;

  @override
  bool get isBusy => transition.value.isBusy;

  @override
  String get machineStatusTag => transition.value.name;

  /// Registers a replacement [Signal] for transition [selector] before its
  /// first lookup.
  void overrideTransitionSelector<R>(
    StateSelector<TransitionStatus, R> selector,
    Signal<R> replacement,
  ) => _transition.overrideSelectorSeeded(selector, replacement);

  /// Creates a standalone [BatchValueNotifier] whose lifecycle is tied to this
  /// view model via [registerDisposer].
  BatchValueNotifier<T> registerNotifier<T>(
    T initialValue, {
    ValueEquals<T>? equals,
    String? debugLabel,
  }) {
    final slot = BatchValueNotifier<T>(
      initialValue,
      equals: equals,
      debugLabel: debugLabel,
    );
    registerDisposer(slot.dispose);
    return slot;
  }

  /// Emits a new transition [status] and notifies view observers upon commit.
  void emitTransition(TransitionStatus status) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    _transitionEpoch++;
    _transition.emit(status);
  }

  bool _emitTransitionIfEpoch(int expectedEpoch, TransitionStatus status) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return false;
    if (_transitionEpoch != expectedEpoch || !_transition.value.isBusy) {
      return false;
    }
    emitTransition(status);
    return true;
  }

  void _onCommittedTransition(TransitionStatus status) {
    if (isDisposing || isDisposed) return;
    notifyMachineTransition(status.name);
    if (_viewObservers.isNotEmpty) {
      for (final observer in List<ViewModelObserver>.of(_viewObservers)) {
        _notifyView(() => observer.onTransition(this, status));
      }
    }
  }

  /// Emits a [notification] to listeners, [notificationSink], and observers.
  void emitNotification(N notification) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    _notifications.add(notification);
    final sink = _notificationSink;
    if (sink != null) {
      try {
        sink.add(notification);
      } catch (error, stack) {
        reportError(error, stack);
      }
    }
    notifyMachineNotification(notification);
    if (notification != null && _viewObservers.isNotEmpty) {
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
      reportError(error, stack);
    }
  }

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
    _viewObservers.remove(observer);
    if (!_viewWired && observer is ViewModelObserver) {
      _removedDuringConstruct.add(observer);
    }
    super.unregisterObserver(observer);
  }

  @override
  FutureOr<void> dispose() {
    _detachTransitionCommit?.call();
    _detachTransitionCommit = null;
    final result = super.dispose();
    if (result is Future<void>) {
      return result.whenComplete(_viewObservers.clear);
    }
    _viewObservers.clear();
    return result;
  }
}
