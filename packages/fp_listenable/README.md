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
- **Coalescing batches and diamond glitch-freedom**: `ListenableBatch.run`
  delegates to `SignalBatch.run`, a synchronous deferred coalescing batch that
  flushes staged writes on return or throw without rollback. `BatchValueNotifier`
  and custom `BatchValueNotifiable` sources all commit before any rank-0
  notification, and derived nodes flush in topological rank order.
- **Static DAG tooling**: `package:fp_listenable/tooling.dart` exposes
  `ValueGraphShape` and `ValueGraphNode` without attaching listeners or running
  transforms.
- **Widget selector**: `ValueListenableSelector` projects slices inline with
  custom equality filtering and static `child` reuse.

## Examples

Each file in [`example/`](example/) is a standalone Flutter app verified by a
widget test in [`test/example_test.dart`](test/example_test.dart):

| Example | Shows |
|---|---|
| [`main.dart`](example/main.dart) | Diamond DAG with `BatchValueNotifier.readOnly`, `ListenableBatch.run`, and `ValueListenableBuilder` |
| [`selector_list.dart`](example/selector_list.dart) | Per-row filtering with `ValueListenableSelector`, custom `equals`, and static `child` reuse |
| [`signal_bridge.dart`](example/signal_bridge.dart) | Pure-Dart `fp_signal` store combined with a `TextEditingController` via `.asValueListenable()` and `SignalBatch.run` |

```sh
flutter test packages/fp_listenable/test/example_test.dart
```

## Performance

Adapter overhead and `ValueListenableSelector` rebuild cost tests live in
[`test/cost_test.dart`](test/cost_test.dart):

```sh
flutter test packages/fp_listenable/test/cost_test.dart --concurrency=1 --reporter=expanded
```

Curated numbers are recorded alongside the pure-Dart cost suite in
[`fp_signal/doc/performance.md`](../fp_signal/doc/performance.md).
