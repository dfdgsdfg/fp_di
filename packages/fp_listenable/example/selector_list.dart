// Fine-grained list-row rebuilds using ValueListenableSelector.
//
// Each row observes the full catalog notifier via a custom `equals` selector so
// updating item 0 rebuilds only item 0 while preserving static `child` widgets.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fp_listenable/fp_listenable.dart';

/// Immutable item state displayed by one list row.
@immutable
final class CatalogItem {
  const CatalogItem({
    required this.id,
    required this.title,
    required this.count,
  });

  final int id;
  final String title;
  final int count;

  CatalogItem increment() =>
      CatalogItem(id: id, title: title, count: count + 1);
}

/// Holds the catalog state and updates one item by id inside a batch.
final class CatalogStore {
  CatalogStore()
    : _items = BatchValueNotifier<List<CatalogItem>>(const <CatalogItem>[
        CatalogItem(id: 0, title: 'Apples', count: 1),
        CatalogItem(id: 1, title: 'Oranges', count: 2),
      ], debugLabel: 'catalogItems');

  final BatchValueNotifier<List<CatalogItem>> _items;

  ValueListenable<List<CatalogItem>> get items => _items.readOnly;
  bool get hasListeners => _items.hasListeners;

  void incrementItem(int id) {
    ListenableBatch.run(() {
      _items.value = <CatalogItem>[
        for (final item in _items.value)
          if (item.id == id) item.increment() else item,
      ];
    });
  }

  void dispose() => _items.dispose();
}

void main() {
  runApp(SelectorListApp(store: CatalogStore()));
}

/// Renders one [ValueListenableSelector] row per item and tracks row rebuilds.
final class SelectorListApp extends StatelessWidget {
  SelectorListApp({required this.store, super.key});

  final CatalogStore store;
  final Map<int, int> rowBuilds = <int, int>{};

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final id in const <int>[0, 1])
              ValueListenableSelector<List<CatalogItem>, CatalogItem>(
                valueListenable: store.items,
                selector: (List<CatalogItem> list) =>
                    list.firstWhere((CatalogItem item) => item.id == id),
                equals: (CatalogItem a, CatalogItem b) =>
                    a.count == b.count && a.title == b.title,
                builder:
                    (BuildContext context, CatalogItem item, Widget? child) {
                      rowBuilds[id] = (rowBuilds[id] ?? 0) + 1;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          ?child,
                          Text('${item.title}:${item.count}'),
                          TextButton(
                            onPressed: () => store.incrementItem(id),
                            child: Text('Inc $id'),
                          ),
                        ],
                      );
                    },
                child: const SizedBox(width: 4),
              ),
          ],
        ),
      ),
    );
  }
}
