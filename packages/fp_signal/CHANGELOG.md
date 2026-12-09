## Unreleased

- Breaking: `BatchSignalNotifiable.flushBatch()` is replaced by
  `commitBatch()`, `notifyBatchListeners()`, and `discardStaged()`. Every
  scheduled source commits before any Phase-1 notification.
- Breaking: `MutableSignal.notifyListeners()` is removed; the scheduler
  notifies through `notifyBatchListeners()`.
- `SignalBatch.run` rejects a callback that returns a `Future`, keeps the
  callback error when a listener also throws during the flush, and is
  documented as a coalescing batch without rollback.
- An aborted flush discards uncommitted staged values, and
  `MutableSignal.dispose()` removes the signal from the scheduler queues.
- A detached read inside a Phase-1 listener no longer suppresses the
  notification of an attached parent.
- A failed `addListener` removes every upstream subscription it added, so a
  retry works.
- Detached reads inside a batch compute each node once per read, and all graph
  traversals are iterative (no stack overflow on 10,000-hop chains).
- Breaking: `SignalGraphShape` and `SignalGraphNode` in
  `package:fp_signal/tooling.dart` are renamed to `SignalShapeGraph` and
  `SignalShapeNode`. Added `SignalShapeGraph.nodes`.
- `SignalShapeGraph` labels an unlabelled constant `constant<Type>` instead of
  interpolating its value.
- New `SignalBridge<T>` interface for adapters of an external source. Bridge
  views with one `sourceIdentity` share one rank-0 node: a diamond over them
  attaches one upstream listener and notifies once for each change.
  `SignalShapeGraph` labels a bridge with its `debugLabel` or its type.
- `SignalShapeGraph` labels an unlabelled `readOnly` view `<Type>.readOnly`
  (for example `MutableSignal<int>.readOnly`) instead of `ReadOnlySignal`.

## 0.1.0

- Initial release with pure-Dart synchronous time-axis interface `Signal<T>`,
  `ConstantSignal`, `Signals`, `MutableSignal` (with cached `ReadOnlySignal`
  `readOnly` view), `BatchSignalNotifiable`, `SignalBatch`, `base` combinator
  classes (`MapSignal`, `DistinctSignal`, `CombiningSignal2` through
  `CombiningSignal8`), algebraic chaining extensions (`.map`, `.distinct`,
  `.zip`, `.mapN`), and static DAG shape inspection (`package:fp_signal/tooling.dart`).
