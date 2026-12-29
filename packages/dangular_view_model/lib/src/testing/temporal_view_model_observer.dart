import 'dart:async';

import 'package:dangular_state_machine/contract.dart';
import 'package:dangular_state_machine/testing.dart';

import '../temporal/view_model_temporal.dart';
import '../view_model/contract.dart';

final class _HostTemporalDispatch {
  const _HostTemporalDispatch({
    required this.onEvent,
    required this.onStateChange,
    required this.onTransitionStatus,
    required this.onNotification,
    required this.onExternalEvent,
    required this.onExternalNotification,
    required this.onFailure,
    required this.onDispose,
  });

  final void Function(Object event) onEvent;
  final void Function(Object? nextState) onStateChange;
  final void Function(TemporalTransitionStatus status) onTransitionStatus;
  final void Function(Object notification) onNotification;
  final void Function(Object externalEvent) onExternalEvent;
  final void Function(Object externalNotification) onExternalNotification;
  final void Function(Object failure) onFailure;
  final void Function() onDispose;
}

_HostTemporalDispatch _buildHostDispatch<S1, N1, E1, ExtE1, ExtN1>(
  TemporalMonitor<S1, N1, E1, ExtE1, ExtN1> monitor,
) => _HostTemporalDispatch(
  onEvent: (event) {
    if (event is E1) monitor.onEvent(event as E1);
  },
  onStateChange: (next) {
    if (next is S1) monitor.onStateChange(next);
  },
  onTransitionStatus: monitor.onTransitionStatus,
  onNotification: (notification) {
    if (notification is N1) monitor.onNotification(notification as N1);
  },
  onExternalEvent: (externalEvent) {
    if (externalEvent is ExtE1) {
      monitor.onExternalEvent(externalEvent as ExtE1);
    }
  },
  onExternalNotification: (externalNotification) {
    if (externalNotification is ExtN1) {
      monitor.onExternalNotification(externalNotification as ExtN1);
    }
  },
  onFailure: monitor.onFailure,
  onDispose: monitor.onDispose,
);

/// Assert-only [ViewModelObserver] attaching an external [TemporalSpec] to
/// a [ViewModel] across all 6+2 channels.
final class TemporalViewModelObserver<S, N, E, ExtE, ExtN>
    implements ViewModelObserver, ExternalChannelObserver {
  /// Creates a view-model observer backed by the [spec] factory.
  TemporalViewModelObserver({
    required this.spec,
    this.name,
    this.onViolation,
    this.surfaceUncaughtViolations = true,
  });

  /// Factory returning the [TemporalSpec] evaluated for attached view models.
  final TemporalSpec<S, N, E, ExtE, ExtN> Function() spec;

  /// Optional monitor label shown in violation diagnostics.
  final String? name;

  /// Optional callback invoked when a [TemporalViolation] is surfaced.
  final void Function(TemporalViolation violation)? onViolation;

  /// Whether uncaught violations propagate outside [TemporalTestZone].
  final bool surfaceUncaughtViolations;

  final Expando<bool> _created = Expando<bool>('temporal_vm_observer_created');
  final Expando<_HostTemporalDispatch> _dispatchers =
      Expando<_HostTemporalDispatch>('temporal_vm_observer_dispatchers');

  /// Attaches monitoring and registers this observer on [machine] in debug.
  void attachTo(StateMachine<S, E> machine) {
    assert(() {
      onCreate(machine);
      machine.registerObserver(this);
      return true;
    }());
  }

  /// Unregisters this observer from [machine] and detaches its monitor.
  void detachFrom(StateMachine<S, E> machine, {bool recordDispose = false}) {
    assert(() {
      machine.unregisterObserver(this);
      _created[machine] = null;
      final dispatch = _dispatchers[machine];
      _dispatchers[machine] = null;
      try {
        if (recordDispose) {
          if (dispatch != null) {
            dispatch.onDispose();
          } else {
            TemporalRegistry.record<S, N, E, ExtE, ExtN>(
              machine,
              (m) => m.onDispose(),
            );
          }
        }
      } finally {
        TemporalRegistry.detach(machine);
      }
      return true;
    }());
  }

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {
    assert(() {
      if (_created[sm] == true) return true;
      _created[sm] = true;
      if (!TemporalRegistry.enabled) return true;
      if (TemporalRegistry.monitorOf<
            dynamic,
            dynamic,
            dynamic,
            dynamic,
            dynamic
          >(sm) ==
          null) {
        final resolved = spec();
        resolved.withReifiedTypes<void>(<S1, N1, E1, ExtE1, ExtN1>(
          reifiedSpec,
        ) {
          late final TemporalMonitor<S1, N1, E1, ExtE1, ExtN1> monitor;
          TemporalRegistry.attach<S1, N1, E1, ExtE1, ExtN1>(
            sm,
            build: () {
              monitor = reifiedSpec.createMonitor(
                name:
                    name ?? reifiedSpec.debugLabel ?? sm.runtimeType.toString(),
              );
              return monitor;
            },
          );
          try {
            if (sm.state.hasValue && sm.state.value is S1) {
              monitor.onCreate(
                initialState: sm.state.value as S1,
                hasInitialState: true,
              );
            } else {
              monitor.onCreate();
            }
          } on TemporalViolation catch (error, stack) {
            onError(sm, error, stack);
          }
          _dispatchers[sm] = _buildHostDispatch<S1, N1, E1, ExtE1, ExtN1>(
            monitor,
          );
        });
      }
      return true;
    }());
  }

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {
    assert(() {
      final dispatch = _dispatchers[sm];
      try {
        if (dispatch != null) {
          dispatch.onEvent(event);
        } else if (event is E) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onEvent(event as E),
          );
        }
      } on TemporalViolation catch (error, stack) {
        onError(sm, error, stack);
      }
      return true;
    }());
  }

  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) {
    assert(() {
      final dispatch = _dispatchers[sm];
      try {
        if (dispatch != null) {
          dispatch.onStateChange(next);
        } else if (next is S) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onStateChange(next),
          );
        }
      } on TemporalViolation catch (error, stack) {
        onError(sm, error, stack);
      }
      return true;
    }());
  }

  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) {
    assert(() {
      final dispatch = _dispatchers[vm];
      try {
        final mapped = status.toTemporalTransitionStatus();
        if (dispatch != null) {
          dispatch.onTransitionStatus(mapped);
        } else {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            vm,
            (m) => m.onTransitionStatus(mapped),
          );
        }
      } on TemporalViolation catch (error, stack) {
        onError(vm, error, stack);
      }
      return true;
    }());
  }

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) {
    assert(() {
      final dispatch = _dispatchers[vm];
      try {
        if (dispatch != null) {
          dispatch.onNotification(notification);
        } else if (notification is N) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            vm,
            (m) => m.onNotification(notification as N),
          );
        }
      } on TemporalViolation catch (error, stack) {
        onError(vm, error, stack);
      }
      return true;
    }());
  }

  @override
  void onExternalEvent(
    StateMachine<dynamic, dynamic> sm,
    Object externalEvent,
  ) {
    assert(() {
      final dispatch = _dispatchers[sm];
      try {
        if (dispatch != null) {
          dispatch.onExternalEvent(externalEvent);
        } else if (externalEvent is ExtE) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onExternalEvent(externalEvent as ExtE),
          );
        }
      } on TemporalViolation catch (error, stack) {
        onError(sm, error, stack);
      }
      return true;
    }());
  }

  @override
  void onExternalNotification(
    StateMachine<dynamic, dynamic> sm,
    Object externalNotification,
  ) {
    assert(() {
      final dispatch = _dispatchers[sm];
      try {
        if (dispatch != null) {
          dispatch.onExternalNotification(externalNotification);
        } else if (externalNotification is ExtN) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onExternalNotification(externalNotification as ExtN),
          );
        }
      } on TemporalViolation catch (error, stack) {
        onError(sm, error, stack);
      }
      return true;
    }());
  }

  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) {
    assert(() {
      if (error is TemporalViolation) {
        if (onViolation != null) {
          onViolation!(error);
        } else if (surfaceUncaughtViolations &&
            (TemporalTestZone.current == null ||
                TemporalTestZone.current!.throwOnViolation)) {
          Zone.current.handleUncaughtError(error, stackTrace);
        }
      } else {
        final dispatch = _dispatchers[sm];
        try {
          if (dispatch != null) {
            dispatch.onFailure(error);
          } else {
            TemporalRegistry.record<S, N, E, ExtE, ExtN>(
              sm,
              (m) => m.onFailure(error),
            );
          }
        } on TemporalViolation catch (violation, stack) {
          onError(sm, violation, stack);
        }
      }
      return true;
    }());
  }

  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {
    assert(() {
      _created[sm] = null;
      final dispatch = _dispatchers[sm];
      _dispatchers[sm] = null;
      try {
        try {
          if (dispatch != null) {
            dispatch.onDispose();
          } else {
            TemporalRegistry.record<S, N, E, ExtE, ExtN>(
              sm,
              (m) => m.onDispose(),
            );
          }
        } on TemporalViolation catch (error, stack) {
          onError(sm, error, stack);
        }
      } finally {
        TemporalRegistry.detach(sm);
      }
      return true;
    }());
  }
}
