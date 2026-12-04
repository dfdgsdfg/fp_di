# fp_signal

Pure-Dart synchronous time-axis composition (`Signal<T>`): algebraic combinators,
version-stamped memoization, automatic ref-counted lifecycle management, and
glitch-free coalescing batches with zero Flutter dependencies.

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
- **Coalescing batches and diamond glitch-freedom**: `SignalBatch.run` is a
  synchronous deferred coalescing batch. It flushes staged writes once when the
  callback returns or throws, without rollback, and rejects a callback that
  returns a `Future`. The flush commits every scheduled rank-0 source
  (`MutableSignal` or custom `BatchSignalNotifiable`) before any Phase-1
  notification, then evaluates derived nodes once in topological rank order.
- **Deep graphs**: attach, detach, detached reads, and `SignalGraphShape.of`
  use explicit stacks, so a chain of 10,000 hops does not overflow the stack.
- **Static DAG tooling**: `package:fp_signal/tooling.dart` exposes
  `SignalGraphShape` and `SignalGraphNode` without attaching listeners or
  evaluating transforms.

## Examples

Each script in [`example/`](example/) runs directly on the Dart VM with zero
Flutter dependencies:

| Example | Shows |
|---|---|
| [`basic.dart`](example/basic.dart) | `MutableSignal`, `.readOnly`, `.map`, `.zip.mapN`, detached reads, and `0 -> 1` / `1 -> 0` attach/detach |
| [`diamond_batch.dart`](example/diamond_batch.dart) | Diamond glitch-freedom, `SignalBatch.run` staged reads, and `A -> B -> A` coalescing |
| [`custom_batch_source.dart`](example/custom_batch_source.dart) | Custom `BatchSignalNotifiable` source sharing `SignalBatch.run` with `MutableSignal` and external `Signal`s |
| [`memoization_and_distinct.dart`](example/memoization_and_distinct.dart) | Multi-hop detached memoization, `.distinct(equals: ...)`, and unobserved equality skipping |
| [`shape_export.dart`](example/shape_export.dart) | Static `SignalGraphShape.of` inspection plus Mermaid and JSON export |

```sh
dart run packages/fp_signal/example/basic.dart
dart run packages/fp_signal/example/diamond_batch.dart
```

## Performance

Cost-bound regression tests matching `fp_di`'s `cost` suite live in
[`test/cost_test.dart`](test/cost_test.dart):

```sh
dart run agents/scripts/test_core.dart packages/fp_signal/test/cost_test.dart --concurrency=1 --reporter=expanded
```

Curated environment snapshots are documented in [`doc/performance.md`](doc/performance.md).
