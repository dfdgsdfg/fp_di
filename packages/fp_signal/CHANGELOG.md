## 0.5.1

- Require `fp_key: ^0.1.2`.
- Fix scheduler, Selective Phase-2 propagation, async batch rejection, wave
  error isolation, duplicate listener removal, detached re-entrancy, and
  re-entrant compute-write cache-clobber edge cases.
- Align `SignalShapeGraph` precedence, `when()` constant handling,
  `SignalTemporalObserver` violation routing, and custom `BatchSignalNotifiable`
  documentation.
- Re-export `TemporalSpecRuntime` from `package:fp_signal/testing.dart` and
  enforce unidirectional `lib/src/` layers (`model` / `runtime` / `testing`).
- Add fault-injection, re-entrancy, and composable atomic-action
  `TemporalGenerator` property-based test suites (`test/support/`).

## 0.5.0

- **Breaking:** Depend on `fp_key: ^0.1.1`, re-export
  `package:fp_key/contract.dart` from `fp_signal.dart` and `contract.dart`,
  and type `SignalBridge.sourceIdentity` directly as `UniqueIdentityKey`
  instead of `Object`.
- Add `SignalIdentityKeyBridge` (`Signal.identityKey`) projecting any signal
  onto an opaque nominal `UniqueIdentityKey` shared across `MutableSignal`,
  its `.readOnly` view (preserving `debugLabel` regardless of access order),
  and covariant `SignalBridge` views without pinning disposed signals in GC.
- Expose `SignalShapeNode.identityKey` (`UniqueIdentityKey?`) across
  `SignalShapeGraph.of`.
- Support standalone package layouts in `temporal_aot_treeshake_test.dart`.
- Expand property-based test coverage: Mokhov §2.1 nested Selective
  associativity, Selective stateful model PBT (`V-T-RT-SG-009`), Selective
  and `distinct` complexity PBTs, and `identityKey` order-permutation PBTs.

## 0.4.1

- Require `temporal_prop_core: ^0.1.2` (and `temporal_prop: ^0.1.4` in dev
  dependencies).
- Complete multi-parent, Selective, and branch-switch detach cascades even
  when a parent `removeListener` throws, preventing partial-detach retention
  before rethrowing the first error.
- Clear inactive external branch snapshots in `_SelectiveSignal` on attached
  and detached switches so replaced payloads can be garbage collected.
- Release `_signal`, `_onTemporalViolation`, and `MutableSignal._equals`
  references on `dispose()` so retained post-disposal observer or signal
  handles do not pin observed graphs or callbacks.
- Optimize hot propagation, write, and flush paths with fast/cold VM inline
  pragmas (`vm:prefer-inline` / `vm:never-inline`) and deduplicated
  `_versionOf` checks in `MapSignal`, `DistinctSignal`, and
  `CombiningSignal2`.
- Add 7-pattern GC regression tests (`test/memory_leak_test.dart`) with
  `DisposalLeakTracker` and `memoryRetentionPropertyTest`.

## 0.4.0

- Require `temporal_prop_core: ^0.1.1`.
- Add contract-only `package:fp_signal/temporal.dart` (`SignalTemporalSpec<T>`,
  `SignalTemporalSnapshot<T>`, `SignalTemporalSpecifiable<T>`,
  `SignalTemporalSpecs` (`empty`, `all`, `invariant`, `never`, `transition`,
  `always`, `leadsTo`, `eventually`), and `SignalTemporalSpecLift`
  (`projectState`, 5-channel `liftTo`)) with types-only re-exports, zero
  `runtime.dart` imports, and AOT tree-shaken zero hot-path overhead.
- Add test-only `package:fp_signal/testing.dart` (`SignalTemporalObserver<T>`
  with `attach`, `attachHost`, `recordDispose`, `checkQuiescence`, idempotent
  `dispose`, attach-failure rollback, `hasInitialState: true`,
  `onTemporalViolation` routing, `TemporalTestZone`, and `TemporalGenerator`
  stateful PBT integration).
- Keep `fp_signal.dart`, `contract.dart`, and `tooling.dart` free of
  `temporal_prop_core` imports.

## 0.3.0

- Add Selective Applicative algebraic branching over `Signal<T>`:
  `SignalChoice<TLeft, TRight>` (`SignalLeft`, `SignalRight`), `base` signal
  nodes `SelectSignal`, `BranchSignal`, `IfSignal`, and `OrElseSignal`, plus
  `.select`, `.branch`, `.choose`, `.when`, and `.orElse` chaining extensions.
- Subscribe only to the selector/condition and currently active branch
  (`attach-new-before-detach-old` preserves shared upstream ancestors without
  transient `1 -> 0 -> 1` drops and keeps `addListener`/`removeListener` 1:1
  paired across matching `backingIdentity` views).
- Enforce active-branch-only semantics across two-stage mid-flush pulls,
  `SignalBatch.run` batched `0 -> 1` attach reconciliation (including revert and
  async batch rejection), and detached short-circuit reads.
- Over-approximate all selective branches in `SignalShapeGraph.of` with dashed
  Mermaid branch edges (`-.->`) and zero runtime listener attachments.
- Expose pure contract entrypoint `package:fp_signal/contract.dart` with
  `WritableSignal<T>` alongside `Signal<T>`, `SignalBridge<T>`,
  `BatchSignalNotifiable<T>`, and `SignalChoice` sum types so domain layers
  and rank-0 fakes compile without importing `SignalBatch` or combinators.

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
