import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';

/// Lifecycle status of a view model transition.
enum TransitionStatus {
  /// Initial status before any transition starts.
  init,

  /// A transition is currently running.
  busy,

  /// The last transition completed without failure.
  idle,

  /// The last transition ended with a failure.
  failure;

  /// Whether this status is [TransitionStatus.init].
  bool get isInit => this == init;

  /// Whether this status is [TransitionStatus.busy].
  bool get isBusy => this == busy;

  /// Whether this status is [TransitionStatus.idle].
  bool get isIdle => this == idle;

  /// Whether this status is [TransitionStatus.failure].
  bool get isFailure => this == failure;
}

/// State machine extended with transition status and notification channels.
abstract interface class ViewModel<S, N, E> implements StateMachine<S, E> {
  /// Observable transition status source.
  StateSource<TransitionStatus> get transition;

  /// Broadcast stream of view notifications.
  Stream<N> get notification;

  /// Whether [transition] is currently [TransitionStatus.busy].
  bool get isBusy;
}

/// Observer receiving transition and notification callbacks from a [ViewModel].
abstract interface class ViewModelObserver implements StateMachineObserver {
  /// Called after [vm] emits a transition [status].
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) {}

  /// Called after [vm] emits a [notification].
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) {}
}

/// Execution context passed to [ViewCommand.executeView].
abstract interface class ViewCommandContext<S, N, E>
    implements CommandContext<S, E> {
  /// Current transition status of the owning view model.
  TransitionStatus get currentTransition;

  /// Whether [currentTransition] is [TransitionStatus.busy].
  bool get isBusy;

  /// Emits a transition [status] if the command is still active.
  void emitTransition(TransitionStatus status);

  /// Emits a [notification] if the command is still active.
  void emitNotification(N notification);
}

/// Base class for commands that emit view transitions and notifications.
abstract class ViewCommand<S, N, E> extends Command<S, E> {
  /// Creates a [ViewCommand].
  const ViewCommand();

  @override
  FutureOr<void> execute(CommandContext<S, E> context) {
    final channels = context.capability<_ViewChannels<N>>();
    if (channels == null) {
      throw StateError(
        'ViewCommand requires a ViewModelBase with matching notification type.',
      );
    }
    return executeView(_ViewContext(context, channels));
  }

  /// Executes this command using the view-aware [context].
  FutureOr<void> executeView(ViewCommandContext<S, N, E> context);
}

final class _ViewChannels<N> {
  const _ViewChannels(
    this.transition,
    this.emitTransition,
    this.emitNotification,
  );
  final StateSource<TransitionStatus> transition;
  final void Function(TransitionStatus) emitTransition;
  final void Function(N) emitNotification;
}

final class _ViewContext<S, N, E> implements ViewCommandContext<S, N, E> {
  const _ViewContext(this.source, this.channels);
  final CommandContext<S, E> source;
  final _ViewChannels<N> channels;
  @override
  E get event => source.event;
  @override
  S get currentState => source.currentState;
  @override
  S? get currentStateOrNull => source.currentStateOrNull;
  @override
  bool get hasState => source.hasState;
  @override
  CommandEmitter<S> get emit => source.emit;
  @override
  CancelToken get cancelToken => source.cancelToken;
  @override
  T? capability<T extends Object>() => source.capability<T>();
  @override
  void reportError(Object error, [StackTrace? stackTrace]) =>
      source.reportError(error, stackTrace);
  @override
  TransitionStatus get currentTransition => channels.transition.value;
  @override
  bool get isBusy => currentTransition.isBusy;
  @override
  /// Emits a new transition [status] and notifies view observers.
  void emitTransition(TransitionStatus status) {
    if (!emit.isDone && !cancelToken.isCancelled) {
      channels.emitTransition(status);
    }
  }

  @override
  /// Emits a [notification] to listeners, [notificationSink], and observers.
  void emitNotification(N notification) {
    if (!emit.isDone && !cancelToken.isCancelled) {
      channels.emitNotification(notification);
    }
  }
}

/// Base implementation of [ViewModel] built on [StateMachineBase].
abstract class ViewModelBase<S, N, E> extends StateMachineBase<S, E>
    implements ViewModel<S, N, E> {
  /// Creates a [ViewModelBase] with optional state, cancellation, and channels.
  ViewModelBase({
    super.initialState,
    super.parentCancelToken,
    super.stateCell,
    Iterable<StateMachineObserver> observers = const [],
    StateCell<TransitionStatus>? transitionCell,
    Sink<N>? notificationSink,
  }) : _transition =
           transitionCell ??
           StateCell<TransitionStatus>(initialState: TransitionStatus.init),
       _notificationSink = notificationSink,
       super(observers: observers) {
    _viewObservers.addAll(observers.whereType<ViewModelObserver>());
    if (transitionCell == null) registerDisposer(_transition.close);
    registerDisposer(_notifications.close);
    registerCapability<_ViewChannels<N>>(
      _ViewChannels(_transition, emitTransition, emitNotification),
    );
  }

  final StateCell<TransitionStatus> _transition;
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
    if (isDisposed) return;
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
