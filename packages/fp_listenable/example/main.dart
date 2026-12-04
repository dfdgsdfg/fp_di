// Flutter diamond DAG with readOnly views and ListenableBatch.run.
//
// Builds a reactive cart total where `unitPrice` flows through two branches
// (`subtotal` and `discount`) plus `quantity` into a single fused total
// expression that evaluates and rebuilds once per batched update.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fp_listenable/fp_listenable.dart';

/// Application controller owning writable [BatchValueNotifier] sources while
/// exposing only read-only [ValueListenable]s to the UI.
final class CartController {
  CartController({int initialPrice = 100, int initialQuantity = 2})
    : _price = BatchValueNotifier<int>(initialPrice, debugLabel: 'unitPrice'),
      _quantity = BatchValueNotifier<int>(initialQuantity, debugLabel: 'qty') {
    final discountedUnit = _price.readOnly.map(
      (int p) => (p * 9) ~/ 10,
      debugLabel: 'discountedUnit',
    );
    final taxPerUnit = _price.readOnly.map(
      (int p) => p ~/ 10,
      debugLabel: 'taxPerUnit',
    );

    totalSummary = CombiningValueListenable3<int, int, int, String>(
      source1: discountedUnit,
      source2: taxPerUnit,
      source3: _quantity.readOnly,
      combiner: (int disc, int tax, int qty) {
        evalCount++;
        return 'qty=$qty total=${(disc + tax) * qty}';
      },
      debugLabel: 'totalSummary',
    );
  }

  final BatchValueNotifier<int> _price;
  final BatchValueNotifier<int> _quantity;

  /// Number of times `totalSummary`'s combiner has evaluated.
  int evalCount = 0;

  /// Read-only derived observable bound to Flutter UI.
  late final ValueListenable<String> totalSummary;

  bool get hasListeners => _price.hasListeners || _quantity.hasListeners;

  /// Atomically updates both price and quantity in one batch flush.
  void applyBulkUpgrade() {
    ListenableBatch.run(() {
      _price.value = _price.value + 50;
      _quantity.value = _quantity.value + 1;
    });
  }

  void dispose() {
    _price.dispose();
    _quantity.dispose();
  }
}

void main() {
  final controller = CartController();
  runApp(CartApp(controller: controller));
}

/// Root widget rendering [CartController.totalSummary] with a static header.
final class CartApp extends StatelessWidget {
  const CartApp({required this.controller, super.key});

  final CartController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ValueListenableBuilder<String>(
                valueListenable: controller.totalSummary,
                builder: (BuildContext context, String text, Widget? child) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[?child, Text(text)],
                  );
                },
                child: const Text('Cart Summary'),
              ),
              TextButton(
                onPressed: controller.applyBulkUpgrade,
                child: const Text('Upgrade Cart'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
