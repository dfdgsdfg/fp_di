## Unreleased

- Breaking: custom `BatchValueNotifiable` sources implement `commitBatch()`,
  `notifyBatchListeners()`, and `discardStaged()` instead of `flushBatch()`.
- `BatchValueNotifier.notifyListeners()` is `@protected` and delegates to
  `notifyBatchListeners()`.
- `ListenableBatch.run` inherits the `fp_signal` batch fixes: async callback
  rejection, preserved callback errors, abort cleanup, and iterative traversals.

## 0.1.0

- Initial release with `ConstantValueListenable`, `ValueListenables`,
  `BatchValueNotifier` (with `readOnly` view), `BatchValueNotifiable`,
  `ListenableBatch`, `MapValueListenable`, `DistinctValueListenable`,
  `CombiningValueListenable2` through `CombiningValueListenable8`, algebraic
  extensions (`.map`, `.distinct`, `.zip`, `.mapN`), `ValueListenableSelector`,
  and static DAG shape inspection (`package:fp_listenable/tooling.dart`).
