import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/temporal.dart';
import 'package:temporal_prop_core/runtime.dart';

/// Assert-only [ViewModelObserver] attaching an external [TemporalSpec] to
/// a [ViewModel] across all 6+2 channels.
class TemporalViewModelObserver<S, N, E, ExtE, ExtN>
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
      try {
        if (recordDispose) {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            machine,
            (m) => m.onDispose(),
          );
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
      if (TemporalRegistry.monitorOf<
            dynamic,
            dynamic,
            dynamic,
            dynamic,
            dynamic
          >(sm) ==
          null) {
        TemporalRegistry.attachSpec<S, N, E, ExtE, ExtN>(
          sm,
          spec: spec,
          name: name,
          initialState: sm.state.hasValue ? sm.state.value as S : null,
        );
      }
      return true;
    }());
  }

  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {
    assert(() {
      if (event is E) {
        try {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onEvent(event as E),
          );
        } on TemporalViolation catch (error, stack) {
          onError(sm, error, stack);
        }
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
      if (next is S) {
        try {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onStateChange(next),
          );
        } on TemporalViolation catch (error, stack) {
          onError(sm, error, stack);
        }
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
      try {
        TemporalRegistry.record<S, N, E, ExtE, ExtN>(
          vm,
          (m) => m.onTransitionStatus(status.toTemporalTransitionStatus()),
        );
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
      if (notification is N) {
        try {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            vm,
            (m) => m.onNotification(notification as N),
          );
        } on TemporalViolation catch (error, stack) {
          onError(vm, error, stack);
        }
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
      if (externalEvent is ExtE) {
        try {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onExternalEvent(externalEvent as ExtE),
          );
        } on TemporalViolation catch (error, stack) {
          onError(sm, error, stack);
        }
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
      if (externalNotification is ExtN) {
        try {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onExternalNotification(externalNotification as ExtN),
          );
        } on TemporalViolation catch (error, stack) {
          onError(sm, error, stack);
        }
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
        try {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onFailure(error),
          );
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
      try {
        try {
          TemporalRegistry.record<S, N, E, ExtE, ExtN>(
            sm,
            (m) => m.onDispose(),
          );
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
