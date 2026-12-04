// Pure algebraic signal composition with zero-cost construction, automatic
// ref-counted attach/detach lifecycle, and detached reads.
import 'package:fp_signal/fp_signal.dart';

void main() {
  final price = MutableSignal<int>(100, debugLabel: 'price');
  final quantity = MutableSignal<int>(2, debugLabel: 'quantity');
  final Signal<int> readOnlyPrice = price.readOnly;

  // Derived expressions allocate zero upstream listeners at construction.
  var evals = 0;
  final subtotal = (readOnlyPrice, quantity).zip.mapN((int p, int q) {
    evals++;
    return p * q;
  }, debugLabel: 'subtotal');
  final formatted = subtotal.map((int s) => 'Total: $s', debugLabel: 'label');

  print('Before listen: hasListeners=${price.hasListeners}, evals=$evals');

  // Detached reads compute lazily and memoize without retaining listeners.
  print('Detached read 1: ${formatted.value} (evals=$evals)');
  print('Detached read 2: ${formatted.value} (evals=$evals)');
  print('Still unobserved: hasListeners=${price.hasListeners}');

  // First listener cascades attach upward (0 -> 1).
  void onChanged() => print('  notified -> ${formatted.value}');
  formatted.addListener(onChanged);
  print('After addListener: hasListeners=${price.hasListeners}');

  price.value = 150;
  quantity.value = 3;

  // Last listener removal cascades detach upward (1 -> 0).
  formatted.removeListener(onChanged);
  print('After removeListener: hasListeners=${price.hasListeners}');

  price.dispose();
  quantity.dispose();
}
