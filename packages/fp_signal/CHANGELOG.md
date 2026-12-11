## 0.2.0

- Fuse `.zip.mapN` (arities 2 through 8) directly into `CombiningSignal2`
  through `CombiningSignal8` without allocating an intermediate tuple node;
  `SignalShapeGraph` reflects the fused node count.
- Short-circuit `identical` writes in `MutableSignal.value=` when no staged
  write is pending; subclasses that must always commit equal writes call
  `SignalBatch.schedule(this)` explicitly.
- Add detached global-version caching (`_cleanGlobalVersion`), hot/cold read
  splitting with VM inline pragmas, and fast-path single-source flush.
- Fuse unexposed single-consumer `.map`/`.distinct` chain flushes and
  specialize unary/binary attached recomputation (`MapSignal`,
  `DistinctSignal`, `CombiningSignal2`).
- Separate internal derived-child references from external `SignalListener`s
  and use an `O(1)` shallow rank-bucket dirty queue with binary min-heap
  fallback.
- Invalidate detached caches whenever any committed `BatchSignalNotifiable`
  advances its `version`.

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
