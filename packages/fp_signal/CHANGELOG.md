## 0.1.0

- Initial release with pure-Dart synchronous `Signal<T>`, `ConstantSignal`,
  `Signals`, `MutableSignal` (with cached `ReadOnlySignal` `readOnly` view),
  `BatchSignalNotifiable`, and `SignalBridge<T>` for external source adapters.
- `base` derived signal combinators (`MapSignal`, `DistinctSignal`,
  `CombiningSignal2` through `CombiningSignal8`) and chaining extensions
  (`.map`, `.distinct`, `.zip`, `.mapN`).
- Lazy automatic `0 -> 1` attach and `1 -> 0` detach lifecycle with rollback on
  failed initial attach, detached epoch memoization, and iterative graph
  traversals supporting 10,000-hop chains.
- Synchronous deferred coalescing batches (`SignalBatch.run`) with staged
  commits (`commitBatch`, `notifyBatchListeners`, `discardStaged`), async
  callback rejection, and topological diamond glitch-freedom.
- Static DAG inspection (`package:fp_signal/tooling.dart`) with
  `SignalShapeGraph`, `SignalShapeNode`, `nodes`, `toMermaid()`, and `toJson()`.
- Bundled Dart `package:skills` Agent Skill (`skills/fp-signal-reactive`).
