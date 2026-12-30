# dangular_view_model

**Provider-free Flutter ViewModels over [`dangular_state_machine`](https://pub.dev/packages/dangular_state_machine) and [`fp_listenable`](https://pub.dev/packages/fp_listenable).**

`dangular_view_model` binds command-driven state machines to Flutter widget
trees with `ValueListenable` state and transition channels, one-shot
notifications, `ViewModelScope` lifecycle ownership, `ViewEventTransformBuilder`
event transforms, `FakeViewModel` test doubles, and `ViewModelSupervisor`.

## Quick start

```dart
import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/widgets.dart';

final class CounterState {
  const CounterState(this.count);
  final int count;
}

sealed class CounterEvent {
  const CounterEvent();
}

final class IncrementCounter extends CounterEvent {
  const IncrementCounter();
}

final class _IncrementCommand
    extends ViewCommand<CounterState, String, IncrementCounter> {
  @override
  void execute(
    ViewCommandContext<CounterState, String, IncrementCounter> context,
  ) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(CounterState(context.currentState.count + 1));
    context.emitTransition(TransitionStatus.idle);
    context.emitNotification('Updated');
  }
}

final class CounterViewModel
    extends CommandViewModel<CounterState, String, CounterEvent> {
  CounterViewModel() : super(initialState: const CounterState(0)) {
    on(_IncrementCommand());
  }

  static final StateSelector<CounterState?, int> countSelector =
      StateSelector<CounterState?, int>(
        (Signal<CounterState?> source) =>
            source.map((CounterState? s) => s?.count ?? 0),
      );
}

Widget buildCounter() => ViewModelScope<CounterViewModel>(
  create: (BuildContext _) => CounterViewModel(),
  child: Builder(
    builder: (BuildContext context) {
      final vm = context.vmOf<CounterViewModel>();
      return ViewModelNotificationListener<String>(
        viewModel: vm,
        onNotification: (BuildContext _, String message) {
          debugPrint(message);
        },
        child: ValueListenableBuilder<int>(
          valueListenable: vm.state.selectListenable(
            CounterViewModel.countSelector,
          ),
          builder: (BuildContext _, int count, Widget? _) =>
              GestureDetector(
                onTap: () =>
                    context.readVm<CounterViewModel>().add(
                      const IncrementCounter(),
                    ),
                child: Text('Count: $count'),
              ),
        ),
      );
    },
  ),
);
```

## Why dangular_view_model

- **Provider-free scoping.** `ViewModelScope` owns a view model created by
  `create`, while `ViewModelScope.value` leaves a caller-owned instance under
  caller control.
- **Cached `ValueListenable` projections.** `selectListenable` and
  `transition.listenable` reuse `fp_listenable` bridges so unrelated widget
  rebuilds never churn listeners.
- **Batch-consistent notifications.** `CommandViewModel` coordinates state,
  transition status, and one-shot notifications without exposing torn snapshots.
- **Test doubles and supervisors.** `FakeViewModel` supports widget tests with
  deterministic emission, and `ViewModelSupervisor` keeps listenables and
  notification subscriptions stable across child rotations.

## Core constructs

| Construct | Role |
|---|---|
| `CommandViewModel<S, N, E>` | Flutter-bound state machine with `transition`, `notification`, and `ViewChannels<N>` |
| `ViewCommand<S, N, E>` | Command with `emitTransition`, `emitNotification`, and local-cancel routing |
| `FakeViewModel<S, N, E>` | Deterministic test double supporting `ListenableBatch.run` and inner `CompletableEvent` settlement |
| `ViewModelSupervisor<K, S, N, E>` | Supervisor keeping stable state, transition, and notification streams across child swaps |
| `ListenableStateEmitter<S>` | `StateEmitter` exposing cached `ValueListenable` views via `fp_listenable` |
| `ViewCommandContextAlgebra` | `ViewCommandContext` projections (`withCancel`, `withEvent`, `withCapability`, `focus`) preserving view channels |
| `ViewModelScope<VM>` | Inherited scope providing `context.vmOf<VM>()` and `context.readVm<VM>()` |
| `ViewModelNotificationListener<N>` | Widget subscribing to one-shot notifications without rebuilding children |
| `ViewEventTransformBuilder<T>` | Debounce and distinct event transformer paired with `CommandViewModel` |

## Barrel separation

| Import | Purpose |
|---|---|
| `package:dangular_view_model/dangular_view_model.dart` | Runtime ViewModel engine, widgets, `fp_key_flutter`, and `fp_listenable` re-exports |
| `package:dangular_view_model/contract.dart` | Contract-only ViewModel and transition interfaces |
| `package:dangular_view_model/temporal.dart` | ViewModel temporal spec contracts |
| `package:dangular_view_model/testing.dart` | `ViewModelTemporalObserver` for tests and verification suites |

## Examples

Run all Flutter examples via `flutter test packages/dangular_view_model/test/example_test.dart`:

| Example | Focus |
|---|---|
| [`main.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_view_model/example/main.dart) | `ViewModelScope`, `selectListenable`, `ViewModelNotificationListener` |
| [`search_transform.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_view_model/example/search_transform.dart) | `ViewEventTransformBuilder.debounceDistinct` with `CommandViewModel` |
| [`media_coordination.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_view_model/example/media_coordination.dart) | `CommandLane`, `DispatchPolicy`, `CancelGroup` barriers, `CommandPolicy.restartable` / `droppable`, `parentCancelToken` |
| [`supervised_view_model.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_view_model/example/supervised_view_model.dart) | `ViewModelSupervisor`, `ViewModelScope`, child rotations, rollback, and `reboot` |

## Specifications

- [ViewModel spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/state_machine/view_model/spec.md)
- [Supervisor spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/state_machine/supervisor/spec.md)
- [Temporal spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/state_machine/temporal/spec.md)
