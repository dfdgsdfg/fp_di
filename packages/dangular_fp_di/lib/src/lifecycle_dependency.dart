import 'package:dangular_state_machine/view_model_contract.dart';
import 'package:fp_di/fp_di.dart';

/// Lifecycle helpers for [StateMachine] dependencies in `fp_di`.
extension DangularStateMachineDependency<
  SM extends StateMachine<dynamic, dynamic>
>
    on Dependency<SM> {
  /// Initializes and disposes the produced machine with its component.
  Dependency<SM> withStateMachineLifecycle({bool autoInit = true}) =>
      map((machine) async {
        if (autoInit && !machine.isInitialized) {
          try {
            await machine.init();
          } catch (_) {
            await machine.dispose();
            rethrow;
          }
        }
        return machine;
      }, dispose: (machine) => machine.dispose());
}

/// Wraps a [StateMachine] dependency in a lifecycle-managed [Component].
Component<SM> stateMachineComponent<SM extends StateMachine<dynamic, dynamic>>({
  required Dependency<SM> dependency,
  DiKey<SM>? key,
  bool autoInit = true,
  String? debugLabel,
}) => Component<SM>(
  dependency: dependency.withStateMachineLifecycle(autoInit: autoInit),
  key: key,
  debugLabel: debugLabel,
);

/// Wraps a [ViewModel] dependency in a lifecycle-managed [Component].
Component<VM>
viewModelComponent<VM extends ViewModel<dynamic, dynamic, dynamic>>({
  required Dependency<VM> dependency,
  DiKey<VM>? key,
  bool autoInit = true,
  String? debugLabel,
}) => stateMachineComponent<VM>(
  dependency: dependency,
  key: key,
  autoInit: autoInit,
  debugLabel: debugLabel,
);
