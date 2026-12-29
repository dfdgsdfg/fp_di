import 'dart:async';

import 'package:dangular_state_machine/contract.dart';
import 'package:flutter/foundation.dart';

/// Observable state source exposing a direct Flutter [ValueListenable] view.
abstract interface class ListenableStateSource<S> implements StateSource<S> {
  /// Synchronous non-throwing Flutter [ValueListenable] view of this state.
  ValueListenable<S?> get listenable;

  /// Returns a cached [ValueListenable] derived via [selector].
  ValueListenable<R> selectListenable<R>(StateSelector<S?, R> selector);
}

/// Seeded [ListenableStateSource] guaranteeing a non-null [ValueListenable].
abstract interface class SeededListenableStateSource<S>
    implements SeededStateSource<S>, ListenableStateSource<S> {
  @override
  ValueListenable<S> get listenable;

  /// Returns a cached [ValueListenable] derived via seeded [selector].
  ValueListenable<R> selectSeededListenable<R>(StateSelector<S, R> selector);
}

/// Mutable [ListenableStateSource] backed by `fp_listenable`.
abstract interface class MutableListenableStateSource<S>
    implements MutableStateSource<S>, ListenableStateSource<S> {}

/// Mutable seeded [SeededListenableStateSource] backed by `fp_listenable`.
abstract interface class MutableSeededListenableStateSource<S>
    implements
        MutableSeededStateSource<S>,
        SeededListenableStateSource<S>,
        MutableListenableStateSource<S> {}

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

/// Read-only facet exposing a seeded [TransitionStatus] listenable source.
abstract interface class TransitionReadable {
  /// Seeded observable transition status source.
  SeededListenableStateSource<TransitionStatus> get transition;

  /// Whether [transition] is currently [TransitionStatus.busy].
  bool get isBusy;
}

/// Read-only facet exposing a broadcast stream of view notifications.
abstract interface class NotificationReadable<N> {
  /// Broadcast stream of view notifications.
  Stream<N> get notification;
}

/// Flutter-ready state machine composing transition and notification facets
/// over `fp_listenable`.
abstract interface class ViewModel<S, N, E>
    implements StateMachine<S, E>, TransitionReadable, NotificationReadable<N> {
  @override
  ListenableStateSource<S> get state;
}

/// Observer receiving transition and notification callbacks from a [ViewModel].
///
/// Use `with StateMachineObserver, ViewModelObserver` to inherit no-op
/// defaults, or `implements ViewModelObserver` to define every callback
/// explicitly.
abstract mixin class ViewModelObserver implements StateMachineObserver {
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
  SeededListenableStateSource<TransitionStatus> get transition;

  /// Emits a new transition [status].
  void emitTransition(TransitionStatus status);

  /// Emits a one-shot [notification].
  void emitNotification(N notification);
}

/// Optional [ViewChannels] extension tracking transition epochs so cancelled
/// commands can reset `busy` status without clobbering newer transitions.
abstract interface class EpochViewChannels<N> implements ViewChannels<N> {
  /// Monotonically incremented whenever a transition emission is accepted.
  int get transitionEpoch;

  /// Emits [status] only if [expectedEpoch] matches [transitionEpoch] and the
  /// current transition is still [TransitionStatus.busy].
  bool emitTransitionIfEpoch(int expectedEpoch, TransitionStatus status);
}

/// Execution context passed to [ViewCommand.execute].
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

  /// Resets [TransitionStatus.busy] to [status] if this context emitted the
  /// currently active busy transition.
  ///
  /// Returns `true` if [status] was emitted, or `false` if another transition
  /// superseded it or this context never emitted `busy`.
  bool resetBusyIfOwned([TransitionStatus status = TransitionStatus.idle]);
}

/// Base class for commands that emit view transitions and notifications.
abstract class ViewCommand<S, N, E> extends Command<S, E> {
  /// Creates a [ViewCommand].
  const ViewCommand();

  /// Optional transition status emitted in [after] when this command cancels
  /// while still owning [TransitionStatus.busy].
  TransitionStatus? get cancelledTransition => null;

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
  FutureOr<void> execute(covariant ViewCommandContext<S, N, E> context);

  @override
  FutureOr<void> before(covariant ViewCommandContext<S, N, E> context) {}

  @override
  FutureOr<void> onError(
    covariant ViewCommandContext<S, N, E> context,
    Object error,
    StackTrace stackTrace,
  ) {}

  @override
  FutureOr<void> after(covariant ViewCommandContext<S, N, E> context) {
    final status = cancelledTransition;
    if (status != null && context.cancelToken.isCancelled) {
      context.resetBusyIfOwned(status);
    }
  }
}

final class _ViewContext<S, N, E> implements ViewCommandContext<S, N, E> {
  _ViewContext(this.source, this.channels);

  final CommandContext<S, E> source;
  final ViewChannels<N> channels;
  int? _busyEpoch;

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
      if (status.isBusy) {
        final activeChannels = channels;
        _busyEpoch = activeChannels is EpochViewChannels<N>
            ? activeChannels.transitionEpoch
            : -1;
      } else {
        _busyEpoch = null;
      }
    }
  }

  @override
  void emitNotification(N notification) {
    if (!emit.isDone && !cancelToken.isCancelled) {
      channels.emitNotification(notification);
    }
  }

  @override
  bool resetBusyIfOwned([TransitionStatus status = TransitionStatus.idle]) {
    final epoch = _busyEpoch;
    _busyEpoch = null;
    if (epoch == null) return false;
    final activeChannels = channels;
    if (activeChannels is EpochViewChannels<N>) {
      return activeChannels.emitTransitionIfEpoch(epoch, status);
    }
    if (activeChannels.transition.value.isBusy) {
      activeChannels.emitTransition(status);
      return true;
    }
    return false;
  }
}
