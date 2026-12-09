## Unreleased

- Breaking: custom `BatchValueNotifiable` sources implement `commitBatch()`,
  `notifyBatchListeners()`, and `discardStaged()` instead of `flushBatch()`.
- `BatchValueNotifier.notifyListeners()` is `@protected` and delegates to
  `notifyBatchListeners()`.
- `ListenableBatch.run` inherits the `fp_signal` batch fixes: async callback
  rejection, preserved callback errors, abort cleanup, and iterative traversals.
- `asSignal()` and `asValueListenable()` cache one view for each type
  argument. A call at another type argument no longer replaces the cached
  view, and a call at a supertype reuses a cached subtype view.
- The `asSignal()` adapters of one `ValueListenable` implement `SignalBridge`
  and share one scheduler node, so a diamond over `Signal<Object?>` and
  `Signal<int>` views of one `ValueNotifier` notifies once for each write.
- Breaking: `ValueGraphShape` and `ValueGraphNode` in
  `package:fp_listenable/tooling.dart` are renamed to `ValueShapeGraph` and
  `ValueShapeNode`. Added `ValueShapeGraph.nodes`.
- `ValueShapeGraph` labels an external listenable with its own type (for
  example `ValueNotifier<int>`) and an unlabelled `readOnly` view
  `BatchValueNotifier<int>.readOnly`.
- `fp_listenable` exports `SignalBridge`.

## 0.1.0

- Initial release with `ConstantValueListenable`, `ValueListenables`,
  `BatchValueNotifier` (with `readOnly` view), `BatchValueNotifiable`,
  `ListenableBatch`, `MapValueListenable`, `DistinctValueListenable`,
  `CombiningValueListenable2` through `CombiningValueListenable8`, algebraic
  extensions (`.map`, `.distinct`, `.zip`, `.mapN`), `ValueListenableSelector`,
  and static DAG shape inspection (`package:fp_listenable/tooling.dart`).
