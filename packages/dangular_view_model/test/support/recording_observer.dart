import 'package:dangular_view_model/dangular_view_model.dart';

class RecordingObserver implements ViewModelObserver {
  final calls = <Object?>[];
  @override
  void onCreate(StateMachine<dynamic, dynamic> sm) => calls.add('create');
  @override
  void onEvent(StateMachine<dynamic, dynamic> sm, Object event) =>
      calls.add(event);
  @override
  void onChange(
    StateMachine<dynamic, dynamic> sm,
    Object? previous,
    Object? next,
  ) => calls.add((previous, next));
  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> vm,
    TransitionStatus status,
  ) => calls.add(status);
  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> vm,
    Object notification,
  ) => calls.add(notification);
  @override
  void onDispose(StateMachine<dynamic, dynamic> sm) => calls.add('dispose');
  @override
  void onError(
    StateMachine<dynamic, dynamic> sm,
    Object error,
    StackTrace stackTrace,
  ) => calls.add(error);
}
