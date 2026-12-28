# dangular_state_machine

**Pure-Dart command-driven state machines over [`fp_signal`](https://pub.dev/packages/fp_signal).**

`dangular_state_machine` executes typed commands against an immutable state
machine with explicit concurrency policies, two-axis coordination barriers,
cooperative cancellation, vertical `CommandPlan` workflows, supervised child
lifecycles, and isolated temporal verification.

The package has zero Flutter dependencies. Use
[`dangular_view_model`](https://pub.dev/packages/dangular_view_model) to bind
state machines to Flutter widgets and `ValueListenable`.

## Quick start

```dart
import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';

final class SearchState {
  const SearchState({this.query = '', this.results = const <String>[]});
  final String query;
  final List<String> results;
}

sealed class SearchEvent {
  const SearchEvent();
}

final class SearchSubmitted extends SearchEvent {
  const SearchSubmitted(this.query);
  final String query;
}

final StateSelector<SearchState?, int> resultCountSelector =
    StateSelector<SearchState?, int>(
      (Signal<SearchState?> source) =>
          source.map((SearchState? s) => s?.results.length ?? 0),
    );

final class _SearchCommand extends Command<SearchState, SearchSubmitted> {
  @override
  EventPolicy get policy => const EventPolicy.restartable();

  @override
  Future<void> execute(
    CommandContext<SearchState, SearchSubmitted> context,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (context.cancelToken.isCancelled) return;
    context.emit(
      SearchState(
        query: context.event.query,
        results: <String>[context.event.query],
      ),
    );
  }
}

final class SearchStateMachine
    extends CommandStateMachine<SearchState, SearchEvent> {
  SearchStateMachine() : super(initialState: const SearchState()) {
    on(_SearchCommand());
  }
}

Future<void> main() async {
  final machine = SearchStateMachine();
  await machine.init();

  final count = machine.state.selectBy(resultCountSelector);
  void onCount() => print('count=${count.value}');
  count.addListener(onCount);

  try {
    final first = machine.addCompletable(const SearchSubmitted('fp'));
    final second = machine.addCompletable(const SearchSubmitted('dangular'));
    await Future.wait(<Future<void>>[first, second]);
  } finally {
    count.removeListener(onCount);
    await machine.dispose();
  }
}
```

## Why dangular_state_machine

- **Explicit concurrency policies.** Register each command with `inline`,
  `concurrent`, `sequential`, `restartable`, `droppable`, or debounced policies.
- **Two-axis coordination.** Combine `ExecutionLane` queues, `CancelGroup`
  cancellation sets, `afterLanes` / `afterGroups` barriers, and
  `dropWhile*` / `cancelAndAwaitGroups` rules.
- **Vertical sequential workflows.** Compose `CommandPlan` sequences, guards,
  branches, `awaitEffect`, `recover`, and uninterruptible `ensure` cleanup.
- **Composable commands.** Transform reusable commands with `focusState`,
  `contramapEvent`, `filterEvent`, and `withTimeout`.
- **Cooperative cancellation.** Propagate `CancelToken` across parent tokens,
  disposal, `CancelGroup` rotation, and `onEach` / `forEach` streams.
- **Supervised lifecycles.** Manage keyed child state machines with
  `SupervisorPlan`, atomic rollback, `reboot`, and `fromSignal` transitions.
- **Isolated temporal verification.** Keep production barrels free of
  `ModelChecker` and `TemporalGenerator` overhead.

## Core constructs

| Construct | Role |
|---|---|
| `CommandStateMachine<S, E>` | Lifecycle-managed machine owning command dispatch, observers, capabilities, and disposal |
| `Command<S, E>` | Typed event handler with `policy`, `before`, `execute`, and `after` hooks |
| `StateEmitter<S>` / `SeededStateEmitter<S>` | Batched state source over `fp_signal` with replay streams and cached `StateSelector` views |
| `EventPolicy` | Per-command concurrency and debounce strategy |
| `ExecutionLane` / `CancelGroup` / `CommandCoordination` | Two-axis ordering, barrier, and group-cancellation graph |
| `CommandPlan<S, E>` | Reusable sequential orchestration AST with `recover` and `ensure` |
| `SupervisorPlan<K>` / `StateMachineSupervisor<K, S, E>` | Graph-constrained child machine rotation with rollback and `resync` |
| `ExternalChannelMixin`, `PeriodicEventMixin`, `ShadowStateMixin` | Opt-in capability mixins for external streams, timers, and non-UI state |

## Barrel separation and AOT tree-shaking

| Import | Purpose |
|---|---|
| `package:dangular_state_machine/dangular_state_machine.dart` | Pure-Dart runtime engine, algebra, coordination, mixins, and supervisors |
| `package:dangular_state_machine/contract.dart` | Zero-implementation contracts and `CommandPlan` AST |
| `package:dangular_state_machine/temporal.dart` | `StateMachineTemporalSpecifiable`, `StateMachineTemporalSpecs`, and `buildCoordinationTemporalSpec` |
| `package:dangular_state_machine/testing.dart` | `StateMachineTemporalObserver` and `CoordinationTemporalObserver` |
| `package:dangular_state_machine/verification.dart` | `StateMachineVerifier`, `ModelChecker`, and `TemporalGenerator` helpers |

`dangular_state_machine` declares `temporal_prop` as a pure-Dart dependency
so applications and test suites can import `verification.dart`. Core barrels
never import `temporal_prop`, and release AOT builds tree-shake unreferenced
temporal specs and observers.

## Runtime semantics notes

- **Lazy signal cancellation.** `cancelTokenWhen` and `Signal.toCancelToken`
  subscribe to the source signal on `0 -> 1` listener attachment and detach on
  `1 -> 0`. A `true -> false` pulse while zero listeners are attached is not
  latched.
- **State reads during a `SignalBatch` flush.** `StateEmitter.value` exposes
  staged writes so sequential commands triggered by listeners do not overwrite
  earlier updates. `state.signal.value` exposes committed values until the
  batch wave commits.

## Examples

| Example | Command | Focus |
|---|---|---|
| [`state_machine_basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_basic.dart) | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_basic.dart` | `CommandStateMachine`, `EventPolicy.restartable`, `StateSelector` |
| [`state_machine_lanes_and_coordination.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_lanes_and_coordination.dart) | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_lanes_and_coordination.dart` | `ExecutionLane`, `CancelGroup`, barriers, `CommandObserver` |
| [`state_machine_cancellation_and_algebra.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_cancellation_and_algebra.dart) | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_cancellation_and_algebra.dart` | `CommandAlgebra`, `cancelTokenWhen`, `parentCancelToken`, mixins |
| [`state_machine_supervisor.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_supervisor.dart) | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_supervisor.dart` | `SupervisorPlan`, `StateMachineSupervisor`, rollback, `reboot`, `fromSignal` |
| [`state_machine_temporal_verification.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_temporal_verification.dart) | `dart run --enable-asserts packages/dangular_state_machine/example/state_machine_temporal_verification.dart` | External `TemporalSpec` and `StateMachineVerifier` |

## Specifications

- [Core spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/state_machine/core/spec.md)
- [Coordination spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/state_machine/coordination/spec.md)
- [Supervisor spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/state_machine/supervisor/spec.md)
- [Temporal spec](https://github.com/dfdgsdfg/fp_di/blob/main/specs/state_machine/temporal/spec.md)
