/// Pure [Signal] and [ValueListenable] contracts for `fp_listenable`.
///
/// Import this entrypoint in non-widget contracts, domain layers, and fake
/// listenables that depend on [SignalValueListenable],
/// [WritableValueListenable], [BatchValueNotifiable], [ValueEquals], and
/// `package:fp_signal/contract.dart` without pulling in `flutter/widgets.dart`,
/// [ListenableBatch], [BatchValueNotifier], or widget selectors.
library;

export 'package:fp_signal/contract.dart';

export 'src/contract/contract.dart';
