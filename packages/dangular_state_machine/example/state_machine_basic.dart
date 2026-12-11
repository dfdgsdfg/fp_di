// Pure-Dart state machine with restartable search commands, cached
// StateSelector projection, and structured cancellation.
import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';

/// Immutable state managed by [SearchStateMachine].
final class SearchState {
  /// Creates a [SearchState].
  const SearchState({
    this.query = '',
    this.results = const <String>[],
    this.completedLoads = 0,
  });

  /// Active query string.
  final String query;

  /// Matching items returned for [query].
  final List<String> results;

  /// Number of completed async searches (excludes cancelled runs).
  final int completedLoads;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SearchState) return false;
    if (other.query != query || other.completedLoads != completedLoads) {
      return false;
    }
    if (other.results.length != results.length) return false;
    for (var i = 0; i < results.length; i++) {
      if (other.results[i] != results[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(query, Object.hashAll(results), completedLoads);
}

/// Base event dispatched to [SearchStateMachine].
sealed class SearchEvent {
  const SearchEvent();
}

/// Requests an asynchronous catalog search for [query].
final class SearchSubmitted extends SearchEvent {
  /// Creates a [SearchSubmitted] event.
  const SearchSubmitted(this.query);

  /// Search term to match against catalog items.
  final String query;
}

/// Clears the current search query and results.
final class ClearSearch extends SearchEvent {
  /// Creates a [ClearSearch] event.
  const ClearSearch();
}

/// Cached selector computing the current result count.
final StateSelector<SearchState?, int> resultCountSelector =
    StateSelector<SearchState?, int>(
      (Signal<SearchState?> source) =>
          source.map((SearchState? s) => s?.results.length ?? 0),
    );

final class _SearchSubmittedCommand
    extends Command<SearchState, SearchSubmitted> {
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

final class _ClearSearchCommand extends Command<SearchState, ClearSearch> {
  @override
  EventPolicy get policy => const EventPolicy.sequential();

  @override
  void execute(CommandContext<SearchState, ClearSearch> context) {
    context.emit(
      SearchState(completedLoads: context.currentState.completedLoads),
    );
  }
}

/// Command-driven search machine demonstrating `restartable` cancellation.
final class SearchStateMachine
    extends CommandStateMachine<SearchState, SearchEvent> {
  /// Creates a [SearchStateMachine].
  SearchStateMachine() : super(initialState: const SearchState());

  @override
  List<Command<SearchState, dynamic>> get commands =>
      <Command<SearchState, dynamic>>[
        _SearchSubmittedCommand(),
        _ClearSearchCommand(),
      ];
}

Future<void> main() async {
  final machine = SearchStateMachine();
  await machine.init();

  final observedCounts = <int>[];
  final countSignal = machine.state.selectBy(resultCountSelector);
  void onCountChanged() => observedCounts.add(countSignal.value);
  countSignal.addListener(onCountChanged);

  // Dispatch two overlapping searches; `restartable` cancels the first run.
  final first = machine.addCompletable(const SearchSubmitted('fp'));
  final second = machine.addCompletable(const SearchSubmitted('dangular'));
  await Future.wait(<Future<void>>[first, second]);

  final afterSearch = machine.state.value;
  print(
    'query=${afterSearch.query}, results=${afterSearch.results}, '
    'completedLoads=${afterSearch.completedLoads}',
  );
  if (afterSearch.query != 'dangular' ||
      afterSearch.completedLoads != 1 ||
      afterSearch.results.length != 2) {
    throw StateError('Unexpected search state: $afterSearch');
  }

  await machine.addCompletable(const ClearSearch());
  final afterClear = machine.state.value;
  if (afterClear.query.isNotEmpty || afterClear.results.isNotEmpty) {
    throw StateError('Expected cleared search state');
  }
  print('observedCounts=$observedCounts');

  countSignal.removeListener(onCountChanged);
  await machine.dispose();
}
