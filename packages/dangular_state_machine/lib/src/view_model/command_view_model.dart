import 'dart:async';
import 'dart:collection';

import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../machine/command_state_machine.dart';
import '../machine/contract.dart';
import '../state/contract.dart';
import '../state/state_emitter.dart';
import 'contract.dart';
import 'temporal_transition_mapper.dart';

final class _ViewChannels<N> implements ViewChannels<N> {
  const _ViewChannels(
    this.transition,
    this._emitTransition,
    this._emitNotification,
  );
  @override
  final SeededStateSource<TransitionStatus> transition;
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
  /// Creates a [CommandViewModel] with optional state, cancellation, channels,
  /// selector overrides, and [temporalSpec].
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
    TemporalSpec<S, N, E, dynamic, dynamic> Function()? temporalSpec,
    super.temporalMonitorName,
    super.onTemporalViolation,
  }) : _transition =
           transitionEmitter ??
           SeededStateEmitter<TransitionStatus>(
             initialState: TransitionStatus.init,
             overrides: transitionSelectorOverrides,
           ),
       _ownsTransition = transitionEmitter == null,
       _notificationSink = notificationSink,
       super(observers: observers, temporalSpec: temporalSpec) {
    if (transitionEmitter != null) {
      for (final entry in transitionSelectorOverrides) {
        transitionEmitter.overrideSelectorSeeded(
          entry.selector,
          entry.replacement,
        );
      }
    }
    _viewObservers.addAll(observers.whereType<ViewModelObserver>());
    if (_ownsTransition) registerDisposer(_transition.close);
    registerDisposer(_notifications.close);
    registerCapability<ViewChannels<N>>(
      _ViewChannels(_transition, emitTransition, emitNotification),
    );
  }

  final MutableSeededStateSource<TransitionStatus> _transition;
  final bool _ownsTransition;
  final Sink<N>? _notificationSink;
  final _notifications = StreamController<N>.broadcast();
  final _viewObservers = LinkedHashSet<ViewModelObserver>.identity();

  @override
  SeededStateSource<TransitionStatus> get transition => _transition;
  @override
  Stream<N> get notification => _notifications.stream;
  @override
  bool get isBusy => transition.value.isBusy;

  @override
  TemporalSpec<S, N, E, dynamic, dynamic>? buildTemporalSpec() {
    final spec = super.buildTemporalSpec();
    return spec is TemporalSpec<S, N, E, dynamic, dynamic> ? spec : null;
  }

  /// Registers a replacement [Signal] for transition [selector] before its
  /// first lookup.
  void overrideTransitionSelector<R>(
    StateSelector<TransitionStatus, R> selector,
    Signal<R> replacement,
  ) => _transition.overrideSelectorSeeded(selector, replacement);

  /// Creates a standalone [MutableSignal] whose lifecycle is tied to this
  /// view model via `registerDisposer`.
  MutableSignal<T> registerSignal<T>(
    T initialValue, {
    SignalEquals<T>? equals,
    String? debugLabel,
  }) {
    final slot = MutableSignal<T>(
      initialValue,
      equals: equals,
      debugLabel: debugLabel,
    );
    registerDisposer(slot.dispose);
    return slot;
  }

  /// Emits a new transition [status] and notifies view observers.
  void emitTransition(TransitionStatus status) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    _transition.emit(status);
    assert(() {
      recordOwnedTemporalAction(
        this,
        (m) => m.onTransitionStatus(status.toTemporalTransitionStatus()),
      );
      return true;
    }());
    for (final observer in List<ViewModelObserver>.of(_viewObservers)) {
      _notifyView(() => observer.onTransition(this, status));
    }
  }

  /// Emits a [notification] to listeners, [notificationSink], and observers.
  void emitNotification(N notification) {
    if (isDisposing || isDisposed || cancelToken.isCancelled) return;
    _notifications.add(notification);
    _notificationSink?.add(notification);
    assert(() {
      recordOwnedTemporalAction(this, (m) => m.onNotification(notification));
      return true;
    }());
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
      var handled = false;
      assert(() {
        if (error is TemporalViolation) {
          handled = true;
          reportMachineTemporalViolation(this, error, stack);
        }
        return true;
      }());
      if (handled) return;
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
