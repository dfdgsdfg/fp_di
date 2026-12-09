// Static DAG inspection and JSON/Mermaid export with SignalShapeGraph.
//
//   dart run packages/fp_signal/example/shape_export.dart
//   dart run packages/fp_signal/example/shape_export.dart tmp/signal_shape
import 'dart:io';

import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';

void main(List<String> args) {
  final cart = MutableSignal<int>(3, debugLabel: 'cartItems');
  final coupon = MutableSignal<int>(10, debugLabel: 'couponPercent');

  var evals = 0;
  final gross = cart.readOnly.map((int n) {
    evals++;
    return n * 100;
  }, debugLabel: 'gross');
  final discounted = (gross, coupon.readOnly).zip.mapN((int g, int c) {
    evals++;
    return g * (100 - c) ~/ 100;
  }, debugLabel: 'discounted');
  final finalBill = CombiningSignal2<int, int, String>(
    source1: cart.readOnly,
    source2: discounted,
    combiner: (int count, int amount) {
      evals++;
      return '$count items = \$$amount';
    },
    debugLabel: 'finalBill',
  );

  // Inspect DAG statically: zero listeners attach and zero transforms run.
  final shape = SignalShapeGraph.of(finalBill);
  print(
    'depth=${shape.depth}, nodeCount=${shape.nodeCount}, '
    'sources=${shape.sources.length}, hasDiamond=${shape.hasDiamond}, '
    'evals=$evals, hasListeners=${cart.hasListeners}',
  );
  print('--- Mermaid ---\n${shape.toMermaid()}');

  if (args.isNotEmpty) {
    final outDir = Directory(args.first)..createSync(recursive: true);
    File('${outDir.path}/signal.json').writeAsStringSync('${shape.toJson()}\n');
    File(
      '${outDir.path}/signal.mmd',
    ).writeAsStringSync('${shape.toMermaid()}\n');
    print('wrote ${outDir.path}/');
  }

  cart.dispose();
  coupon.dispose();
}
