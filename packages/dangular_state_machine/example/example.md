# Examples

Run each example with `dart run --enable-asserts`. The first example,
`state_machine_basic.dart`, defines a pure-Dart `CommandStateMachine` with a
`restartable` search command and a cached `StateSelector`.

```dart
import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';

final class SearchState {
  const SearchState({
    this.query = '',
    this.results = const <String>[],
    this.completedLoads = 0,
  });

  final String query;
  final List<String> results;
  final int completedLoads;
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
  static const List<String> _catalog = <String>[
    'dart',
    'dangular',
    'dangular_state_machine',
    'fp_di',
    'fp_signal',
  ];

  @override
  EventPolicy get policy => const EventPolicy.restartable();

  @override
  Future<void> execute(
    CommandContext<SearchState, SearchSubmitted> context,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (context.cancelToken.isCancelled) return;
    final query = context.event.query.toLowerCase();
    final matches = _catalog
        .where((String item) => item.contains(query))
        .toList();
    context.emit(
      SearchState(
        query: context.event.query,
        results: matches,
        completedLoads: context.currentState.completedLoads + 1,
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

  final countSignal = machine.state.selectBy(resultCountSelector);
  void onCountChanged() => print('count=${countSignal.value}');
  countSignal.addListener(onCountChanged);

  try {
    final first = machine.addCompletable(const SearchSubmitted('fp'));
    final second = machine.addCompletable(const SearchSubmitted('dangular'));
    await Future.wait(<Future<void>>[first, second]);
  } finally {
    countSignal.removeListener(onCountChanged);
    await machine.dispose();
  }
}
```

The other examples:

| Example | Focus |
|---|---|
| [`state_machine_basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_basic.dart) | `CommandStateMachine`, `on(command)`, `EventPolicy.restartable`, `StateSelector` |
| [`state_machine_lanes_and_coordination.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_lanes_and_coordination.dart) | `ExecutionLane`, `CancelGroup`, coordination barriers, `EventPolicy.droppable`, `CommandObserver` |
| [`state_machine_cancellation_and_algebra.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_cancellation_and_algebra.dart) | `CommandAlgebra` (`focusState`, `contramapEvent`, `withTimeout`), `cancelTokenWhen`, `parentCancelToken`, capability mixins |
| [`state_machine_supervisor.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_supervisor.dart) | `SupervisorPlan` (`product`, `toMermaid`), `StateMachinePlanKeySource`, `StateMachineSupervisor` rollback, `reboot`, `fromSignal` |
| [`state_machine_temporal_verification.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/dangular_state_machine/example/state_machine_temporal_verification.dart) | Pure `CommandStateMachine`, external `TemporalSpec`, `StateMachineVerifier` |
