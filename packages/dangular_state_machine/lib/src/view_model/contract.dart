import 'dart:async';

import '../cancel/contract.dart';
import '../command/contract.dart';
import '../machine/contract.dart';
import '../state/contract.dart';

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

/// Read-only facet exposing a seeded [TransitionStatus] source.
abstract interface class TransitionReadable {
  /// Seeded observable transition status source.
  SeededStateSource<TransitionStatus> get transition;

  /// Whether [transition] is currently [TransitionStatus.busy].
  bool get isBusy;
}

/// Read-only facet exposing a broadcast stream of view notifications.
abstract interface class NotificationReadable<N> {
  /// Broadcast stream of view notifications.
  Stream<N> get notification;
}

/// State machine extended with seeded transition status and notification
/// channels via ISP facet composition.
abstract interface class ViewModel<S, N, E>
    implements
        StateMachine<S, E>,
        TransitionReadable,
        NotificationReadable<N> {}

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

/// Capability interface exposing view transition and notification channels.
abstract interface class ViewChannels<N> {
  /// Seeded observable transition status source.
  SeededStateSource<TransitionStatus> get transition;

  /// Emits a new transition [status].
  void emitTransition(TransitionStatus status);

  /// Emits a one-shot [notification].
  void emitNotification(N notification);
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
  ViewCommandContext<S, N, E> bindContext(
    CommandContext<dynamic, dynamic> context,
  ) {
    final bound = super.bindContext(context);
    final channels = bound.capability<ViewChannels<N>>();
    if (channels == null) {
      throw StateError(
        'ViewCommand requires a ViewChannels<$N> capability from the host.',
      );
    }
    return _ViewContext<S, N, E>(bound, channels);
  }

  @override
  FutureOr<void> execute(covariant ViewCommandContext<S, N, E> context) =>
      executeView(context);

  @override
  FutureOr<void> before(covariant ViewCommandContext<S, N, E> context) =>
      beforeView(context);

  @override
  FutureOr<void> after(covariant ViewCommandContext<S, N, E> context) =>
      afterView(context);

  @override
  FutureOr<void> afterSuccess(covariant ViewCommandContext<S, N, E> context) =>
      afterSuccessView(context);

  @override
  FutureOr<void> afterFailure(
    covariant ViewCommandContext<S, N, E> context,
    Object error,
    StackTrace stackTrace,
  ) => afterFailureView(context, error, stackTrace);

  /// Executes this command using the view-aware [context].
  FutureOr<void> executeView(covariant ViewCommandContext<S, N, E> context);

  /// View-aware hook invoked before [executeView].
  FutureOr<void> beforeView(covariant ViewCommandContext<S, N, E> context) {}

  /// View-aware hook invoked after execution finishes.
  FutureOr<void> afterView(covariant ViewCommandContext<S, N, E> context) {}

  /// View-aware hook invoked after [executeView] succeeds.
  FutureOr<void> afterSuccessView(
    covariant ViewCommandContext<S, N, E> context,
  ) {}

  /// View-aware hook invoked after [executeView] or [beforeView] fails.
  FutureOr<void> afterFailureView(
    covariant ViewCommandContext<S, N, E> context,
    Object error,
    StackTrace stackTrace,
  ) {}
}

final class _ViewContext<S, N, E> implements ViewCommandContext<S, N, E> {
  const _ViewContext(this.source, this.channels);
  final CommandContext<S, E> source;
  final ViewChannels<N> channels;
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
  void emitTransition(TransitionStatus status) {
    if (!emit.isDone && !cancelToken.isCancelled) {
      channels.emitTransition(status);
    }
  }

  @override
  void emitNotification(N notification) {
    if (!emit.isDone && !cancelToken.isCancelled) {
      channels.emitNotification(notification);
    }
  }
}
