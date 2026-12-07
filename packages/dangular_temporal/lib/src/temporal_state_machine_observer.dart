import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_temporal/fp_temporal.dart';

/// Assert-only [StateMachineObserver] that monitors [TemporalSpec] properties.
class TemporalStateMachineObserver<S, E, ExtE, ExtN>
    implements StateMachineObserver {
  /// Creates an observer backed by the [spec] factory.
  TemporalStateMachineObserver({
    required this.spec,
    this.name,
    this.onViolation,
    this.surfaceUncaughtViolations = true,
  });

  /// Factory returning the [TemporalSpec] evaluated for attached machines.
  final TemporalSpec<S, dynamic, E, ExtE, ExtN> Function() spec;

  /// Optional monitor label shown in violation diagnostics.
  final String? name;

  /// Optional callback invoked when a [TemporalViolation] is surfaced.
  final void Function(TemporalViolation violation)? onViolation;

  /// Whether uncaught violations propagate outside [TemporalTestZone].
  final bool surfaceUncaughtViolations;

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
      try {
        if (recordDispose) record(machine, (m) => m.onDispose());
      } finally {
        TemporalRegistry.detach(machine);
      }
      return true;
    }());
  }

  /// Subclasses reify their notification type for registry access.
  void record(
    Object host,
    void Function(TemporalMonitor<S, dynamic, E, ExtE, ExtN>) action,
  ) {
    assert(() {
      TemporalRegistry.record<S, dynamic, E, ExtE, ExtN>(host, action);
      return true;
    }());
  }

  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) {
    assert(() {
      if (TemporalRegistry.monitorOf<
            dynamic,
            dynamic,
            dynamic,
            dynamic,
            dynamic
          >(sm) ==
          null) {
        TemporalRegistry.attachSpec<S, dynamic, E, ExtE, ExtN>(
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
      if (event is E) record(sm, (m) => m.onEvent(event as E));
      return true;
    }());
  }

  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object next,
  ) {
    assert(() {
      if (next is S) record(sm, (m) => m.onStateChange(next as S));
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
        record(sm, (m) => m.onFailure(error));
      }
      return true;
    }());
  }

  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) {
    assert(() {
      try {
        record(sm, (m) => m.onDispose());
      } finally {
        TemporalRegistry.detach(sm);
      }
      return true;
    }());
  }
}
