// Zero-cost `extension type` domain keys bridged losslessly to Flutter LocalKey
// via `fp_key_flutter` (excluding GlobalKey).
import 'package:flutter/material.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

/// Zero-cost domain key for dashboard tabs implementing [IdentityKey].
extension type const TabItemKey._(IdentityKey _raw) implements IdentityKey {
  /// Scoped key for a tab [section] and [index].
  factory TabItemKey(String section, int index) => TabItemKey._(
    const ValueIdentityKey<String>('tab') /
        ValueIdentityKey<String>(section) /
        ValueIdentityKey<int>(index),
  );
}

/// Minimal Flutter app keying stateful tiles with `TabItemKey.toLocalKey()`.
class KeyedTabsApp extends StatelessWidget {
  /// Creates a [KeyedTabsApp].
  const KeyedTabsApp({super.key});

  @override
  Widget build(BuildContext context) {
    final tabKeys = <TabItemKey>[
      TabItemKey('overview', 0),
      TabItemKey('metrics', 1),
    ];
    return MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            for (final tabKey in tabKeys)
              _StatefulTabTile(key: tabKey.toLocalKey(), tabKey: tabKey),
          ],
        ),
      ),
    );
  }
}

class _StatefulTabTile extends StatefulWidget {
  const _StatefulTabTile({super.key, required this.tabKey});

  final TabItemKey tabKey;

  @override
  State<_StatefulTabTile> createState() => _StatefulTabTileState();
}

class _StatefulTabTileState extends State<_StatefulTabTile> {
  int _taps = 0;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text('${widget.tabKey}'),
    subtitle: Text('taps: $_taps'),
    onTap: () => setState(() => _taps++),
  );
}

void main() => runApp(const KeyedTabsApp());
