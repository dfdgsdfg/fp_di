## 0.1.0

- Initial release with pure-Dart synchronous time-axis interface `Signal<T>`,
  `ConstantSignal`, `Signals`, `MutableSignal` (with cached `ReadOnlySignal`
  `readOnly` view), `BatchSignalNotifiable`, `SignalBatch`, `base` combinator
  classes (`MapSignal`, `DistinctSignal`, `CombiningSignal2` through
  `CombiningSignal8`), algebraic chaining extensions (`.map`, `.distinct`,
  `.zip`, `.mapN`), and static DAG shape inspection (`package:fp_signal/tooling.dart`).
