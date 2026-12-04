# fp_listenable

Flutter `ValueListenable<T>` adapter over pure-Dart `fp_signal`: pure algebraic
composition, version-stamped memoization, automatic ref-counted lifecycle
management, glitch-free batched propagation, and bidirectional `Signal<T>`
bridges.

## Features

- **Built on `fp_signal`**: `*ValueListenable` combinators extend `fp_signal`
  `base` classes, `BatchValueNotifier` extends `MutableSignal`, and
  `ListenableBatch` delegates to `SignalBatch` with zero duplicated engine logic.
- **Bidirectional bridges**: `.asValueListenable()` and `.asSignal()` expose
  pure-Dart `Signal<T>` and Flutter `ValueListenable<T>` interchangeably while
  preserving identity, `readOnly` encapsulation, and diamond deduplication.

- **Pure derived expressions**: `ConstantValueListenable`, `MapValueListenable`,
  `DistinctValueListenable`, `CombiningValueListenable2` through
  `CombiningValueListenable8`, and `.map`, `.distinct`, `.zip`, `.mapN`
  combinators.
- **Automatic lifecycle**: upstream subscriptions attach on the first listener
  (`0 -> 1`) and detach when the last listener is removed (`1 -> 0`).
- **Atomic batching and diamond glitch-freedom**: `BatchValueNotifier`,
  `BatchValueNotifiable`, and `ListenableBatch.run` commit rank-0 sources before
  flushing derived nodes in topological rank order.
- **Static DAG tooling**: `package:fp_listenable/tooling.dart` exposes
  `ValueGraphShape` and `ValueGraphNode` without attaching listeners or running
  transforms.
- **Widget selector**: `ValueListenableSelector` projects slices inline with
  custom equality filtering and static `child` reuse.
