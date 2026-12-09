import 'package:dangular_state_machine/view_model_contract.dart';
import 'package:temporal_prop/temporal_prop.dart';

import 'temporal_state_machine_observer.dart';
import 'transition_mapper.dart';

/// Assert-only [ViewModelObserver] that monitors [TemporalSpec] properties.
class TemporalViewModelObserver<S, N, E, ExtE, ExtN>
    extends TemporalStateMachineObserver<S, E, ExtE, ExtN>
    implements ViewModelObserver {
  /// Creates a view-model observer backed by the [spec] factory.
  TemporalViewModelObserver({
    required TemporalSpec<S, N, E, ExtE, ExtN> Function() spec,
    super.name,
    super.onViolation,
    super.surfaceUncaughtViolations,
  }) : _typedSpec = spec,
       super(spec: spec);

  final TemporalSpec<S, N, E, ExtE, ExtN> Function() _typedSpec;

  @override
  void attachTo(StateMachine<S, E> machine) {
    assert(() {
      onCreate(machine);
      machine.registerObserver(this);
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
        TemporalRegistry.attachSpec<S, N, E, ExtE, ExtN>(
          sm,
          spec: _typedSpec,
          name: name,
          initialState: sm.state.hasValue ? sm.state.value as S : null,
        );
      }
      return true;
    }());
  }

  @override
  void record(
    Object host,
    void Function(TemporalMonitor<S, dynamic, E, ExtE, ExtN>) action,
  ) {
    assert(() {
      TemporalRegistry.record<S, N, E, ExtE, ExtN>(host, (m) => action(m));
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
        // CommandViewModel isolates view callbacks through its domain error
        // hook.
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
}
