// Bidirectional bridge between a pure-Dart fp_signal domain store and Flutter
// widgets / TextEditingController via .asValueListenable() and .asSignal().
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_signal/fp_signal.dart';

/// Pure-Dart domain state layer free of any Flutter imports in real apps.
final class DomainCounterStore {
  DomainCounterStore()
    : _count = MutableSignal<int>(1, debugLabel: 'domainCount') {
    doubled = _count.readOnly.map(
      (int c) => c * 2,
      debugLabel: 'domainDoubled',
    );
  }

  final MutableSignal<int> _count;

  Signal<int> get count => _count.readOnly;
  late final Signal<int> doubled;

  bool get hasListeners => _count.hasListeners;

  void increment() => _count.value = _count.value + 1;

  void dispose() => _count.dispose();
}

void main() {
  final store = DomainCounterStore();
  final labelController = TextEditingController(text: 'Score');
  runApp(SignalBridgeApp(store: store, labelController: labelController));
}

/// Combines pure-Dart [DomainCounterStore] signals with a Flutter
/// [TextEditingController] over one shared [SignalBatch] coordinator.
final class SignalBridgeApp extends StatefulWidget {
  const SignalBridgeApp({
    required this.store,
    required this.labelController,
    super.key,
  });

  final DomainCounterStore store;
  final TextEditingController labelController;

  @override
  State<SignalBridgeApp> createState() => _SignalBridgeAppState();
}

class _SignalBridgeAppState extends State<SignalBridgeApp> {
  late final ValueListenable<String> _banner =
      CombiningValueListenable3<int, int, TextEditingValue, String>(
        source1: widget.store.count.asValueListenable(),
        source2: widget.store.doubled.asValueListenable(),
        source3: widget.labelController,
        combiner: (int c, int d, TextEditingValue label) =>
            '${label.text}:$c->$d',
        debugLabel: 'banner',
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ValueListenableBuilder<String>(
              valueListenable: _banner,
              builder: (BuildContext context, String value, Widget? _) {
                return Text(value);
              },
            ),
            TextButton(
              onPressed: () {
                SignalBatch.run(() {
                  widget.store.increment();
                  widget.labelController.text = 'Updated';
                });
              },
              child: const Text('Update Both'),
            ),
          ],
        ),
      ),
    );
  }
}
