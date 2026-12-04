// Diamond glitch-freedom and coalescing batches with SignalBatch.run.
import 'package:fp_signal/fp_signal.dart';

void main() {
  final basePrice = MutableSignal<int>(100, debugLabel: 'basePrice');
  final shippingFee = MutableSignal<int>(10, debugLabel: 'shippingFee');

  final discounted = basePrice.map((int p) => (p * 9) ~/ 10);
  final tax = basePrice.map((int p) => p ~/ 10);

  var evalCount = 0;
  final grandTotal = CombiningSignal3<int, int, int, int>(
    source1: discounted,
    source2: tax,
    source3: shippingFee,
    combiner: (int d, int t, int ship) {
      evalCount++;
      return d + t + ship;
    },
    debugLabel: 'grandTotal',
  );

  final notifications = <int>[];
  void listener() => notifications.add(grandTotal.value);
  grandTotal.addListener(listener);
  print('Initial: value=${grandTotal.value}, evals=$evalCount');

  // Diamond propagation evaluates and notifies grandTotal at most once.
  basePrice.value = 200;
  print(
    'After diamond write (basePrice=200): '
    'value=${grandTotal.value}, evals=$evalCount, events=$notifications',
  );

  // Coalescing batch across multiple sources: staged writes are readable
  // inline, while downstream recomputes once in topological order on exit.
  SignalBatch.run(() {
    basePrice.value = 300;
    shippingFee.value = 25;
    print('  mid-batch read-your-own-write: basePrice=${basePrice.value}');
    print('  mid-batch attached derived snapshot: ${grandTotal.value}');
  });
  print(
    'After batch exit: value=${grandTotal.value}, '
    'evals=$evalCount, events=$notifications',
  );

  // Transient A -> B -> A revert inside a batch yields zero notifications.
  final eventsBefore = notifications.length;
  SignalBatch.run(() {
    basePrice.value = 999;
    basePrice.value = 300;
  });
  print(
    'After A -> B -> A coalesce: '
    'newEvents=${notifications.length - eventsBefore}',
  );

  grandTotal.removeListener(listener);
  basePrice.dispose();
  shippingFee.dispose();
}
