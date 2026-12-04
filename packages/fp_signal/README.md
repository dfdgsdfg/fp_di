# fp_signal

Pure-Dart synchronous time-axis composition (`Signal<T>`): algebraic combinators,
version-stamped memoization, automatic ref-counted lifecycle management, and
glitch-free atomic batching with zero Flutter dependencies.

## Features

- **Pure-Dart `Signal<T>` time axis**: synchronous `.value` lookup plus
  synchronous `addListener` / `removeListener` notifications compatible with
  platform adapters (`fp_listenable` extends these `base` classes directly to
  implement `ValueListenable<T>`).
- **Pure derived expressions**: `ConstantSignal`, `MapSignal`, `DistinctSignal`,
  `CombiningSignal2` through `CombiningSignal8`, and `.map`, `.distinct`,
  `.zip`, `.mapN` combinators.
- **Automatic lifecycle**: upstream subscriptions attach on the first listener
  (`0 -> 1`) and detach when the last listener is removed (`1 -> 0`).
- **Atomic batching and diamond glitch-freedom**: `MutableSignal`,
  `BatchSignalNotifiable`, and `SignalBatch.run` commit built-in rank-0 sources
  before Phase-1 notifications and flush derived nodes once in topological rank
  order.
- **Static DAG tooling**: `package:fp_signal/tooling.dart` exposes
  `SignalGraphShape` and `SignalGraphNode` without attaching listeners or
  evaluating transforms.
