// Flutter catalog filter showcasing ViewEventTransformBuilder.debounceDistinct
// paired with a CommandViewModel and StateSource listenable UI.
import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/material.dart';

/// Immutable filter state exposed by [FilterViewModel].
final class FilterState {
  /// Creates a [FilterState].
  const FilterState({required this.query, required this.matches});

  /// Latest applied search query.
  final String query;

  /// Catalog entries matching [query].
  final List<String> matches;
}

/// Event emitted when the transformed text input changes.
final class QueryChanged {
  /// Creates a [QueryChanged] event.
  const QueryChanged(this.query);

  /// Normalized query text.
  final String query;
}

final class _QueryChangedCommand
    extends ViewCommand<FilterState, Never, QueryChanged> {
  static const List<String> _catalog = <String>[
    'Apple',
    'Apricot',
    'Banana',
    'Blueberry',
  ];

  @override
  void execute(ViewCommandContext<FilterState, Never, QueryChanged> context) {
    final owner = context.capability<FilterViewModel>();
    if (owner != null) {
      owner.handledQueries++;
    }
    final q = context.event.query.trim().toLowerCase();
    final matches = q.isEmpty
        ? _catalog
        : _catalog
              .where((String item) => item.toLowerCase().contains(q))
              .toList();
    context.emit(FilterState(query: context.event.query, matches: matches));
  }
}

/// View model filtering a static fruit catalog on [QueryChanged] events.
final class FilterViewModel
    extends CommandViewModel<FilterState, Never, QueryChanged> {
  /// Creates a [FilterViewModel].
  FilterViewModel()
    : super(
        initialState: const FilterState(
          query: '',
          matches: <String>['Apple', 'Apricot', 'Banana', 'Blueberry'],
        ),
      ) {
    registerCapability<FilterViewModel>(this);
  }

  /// Number of [QueryChanged] commands actually delivered after filtering.
  int handledQueries = 0;

  @override
  List<Command<FilterState, dynamic>> get commands =>
      <Command<FilterState, dynamic>>[_QueryChangedCommand()];
}

void main() => runApp(const SearchFilterApp());

/// App wiring [ViewEventTransformBuilder.debounceDistinct] into
/// [FilterViewModel].
final class SearchFilterApp extends StatelessWidget {
  /// Creates a [SearchFilterApp].
  const SearchFilterApp({super.key, this.viewModel});

  /// Optional externally owned [FilterViewModel].
  final FilterViewModel? viewModel;

  @override
  Widget build(BuildContext context) {
    final child = const _SearchFilterBody();
    final external = viewModel;
    return MaterialApp(
      home: external == null
          ? ViewModelScope<FilterViewModel>(
              create: (BuildContext _) => FilterViewModel(),
              child: child,
            )
          : ViewModelScope<FilterViewModel>.value(
              viewModel: external,
              child: child,
            ),
    );
  }
}

final class _SearchFilterBody extends StatelessWidget {
  const _SearchFilterBody();

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<FilterViewModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('Debounced Catalog Filter')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            ViewEventTransformBuilder<String>.debounceDistinct(
              duration: const Duration(milliseconds: 150),
              onEvent: (String query) => vm.add(QueryChanged(query)),
              builder: (BuildContext _, void Function(String) emit) =>
                  TextField(
                    key: const Key('filter-input'),
                    decoration: const InputDecoration(
                      labelText: 'Search fruit',
                    ),
                    onChanged: emit,
                  ),
            ),
            const SizedBox(height: 12),
            ValueListenableBuilder<FilterState?>(
              valueListenable: vm.state.listenable,
              builder: (BuildContext _, FilterState? state, Widget? _) {
                final items = state?.matches ?? const <String>[];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: items.map(Text.new).toList(),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
