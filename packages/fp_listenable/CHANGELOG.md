## 0.5.1

- Require `fp_signal: ^0.5.1` and `fp_key: ^0.1.2`.
- Inherit `fp_signal 0.5.1` scheduler, Selective Phase-2, async batch, wave
  error isolation, duplicate listener removal, and re-entrant compute-write
  fixes across `BatchValueNotifier`, derived listenables, and bridges.
- Fix `ValueListenableSelector` lifecycle and swap-throw hazards,
  `notifyListeners` re-entrancy isolation, `ValueShapeGraph` precedence, and
  `ListenableTemporalObserver` violation routing.
- Reorganize internal `lib/src/` into unidirectional layers (`contract`,
  `runtime`, `widget`, `tooling`, `testing`) with zero runtime `temporal_prop`
  dependencies.
- Add fault-injection, re-entrancy, widget swap-throw, and composable
  atomic-action `TemporalGenerator` property-based test suites for
  listenables and `ValueListenableSelector`.

## 0.5.0

- **Breaking:** Require `fp_signal: ^0.5.0`, `fp_key: ^0.1.1`, and
  `fp_key_flutter: ^0.2.0` (`SignalBridge.sourceIdentity` is now typed as
  `UniqueIdentityKey`).
- Add `ValueListenableIdentityKeyBridge` (`ValueListenable.identityKey`) and
  `SignalValueListenableIdentityKeyBridge` to project plain `ValueListenable`
  instances onto shared `UniqueIdentityKey` tokens without adapter allocation.
- Re-export `package:fp_key_flutter/fp_key_flutter.dart` and
  `SignalIdentityKeyBridge` from `package:fp_listenable/fp_listenable.dart`
  so signal and listenable `.identityKey` values convert losslessly with
  Flutter `LocalKey` via `.toLocalKey()` and `.tryToIdentityKey()`.
- Align plain external `ValueNotifier` covariant `.asSignal()` adapters and
  `ValueShapeNode.identityKey` (`UniqueIdentityKey?`) onto shared opaque
  `UniqueIdentityKey` tokens.
- Expand property-based test coverage: Mokhov §2.1 nested Selective
  associativity, Selective stateful model PBT (`V-T-RT-VL-010`), mixed
  notifier complexity PBTs (`test/complexity_pbt_test.dart`), `identityKey`
  order-permutation PBTs, and `ValueListenableSelector` swap/unmount
  temporal PBT.

## 0.4.1

- Require `fp_signal: ^0.4.1` (and `temporal_prop: ^0.1.4` in dev
  dependencies) with zero direct `temporal_prop*` runtime dependencies.
- Inherit `fp_signal 0.4.1` leak fixes and runtime optimizations across
  `BatchValueNotifier`, derived/selective listenables, and
  `ListenableTemporalObserver` (partial-detach isolation, inactive external
  snapshot clearing, post-disposal handle release, and hot-path inline
  splitting).
- Split `.asValueListenable()` and `.asSignal()` bridge fast-paths from cold
  `Expando` cache lookups using VM inline pragmas, and inline bridge `.value`
  getters and `ValueListenableSelector._same`.
- Add 7-pattern GC and widget regression tests (`test/memory_leak_test.dart`)
  covering `ValueListenableSelector` swaps and eviction, plain `ValueNotifier`
  selective branches, non-LIFO detach, and observer ring-buffer eviction.

## 0.4.0

- Require `fp_signal: ^0.4.0` with zero direct `temporal_prop*` runtime
  dependencies.
- Add `package:fp_listenable/temporal.dart` re-exporting
  `package:fp_signal/temporal.dart`.
- Add test-only `package:fp_listenable/testing.dart`
  (`ListenableTemporalObserver<T>` over `BatchValueNotifier`, `readOnly` views,
  plain `ValueNotifier`, derived/selective listenables, `ListenableBatch.run`,
  and `testWidgets`, with zero spurious `FlutterError` reports under
  `TemporalTestZone.capture` or `onTemporalViolation`).
- Keep `fp_listenable.dart`, `contract.dart`, and `tooling.dart` free of
  temporal imports.

## 0.3.0

- Require `fp_signal: ^0.3.0`.
- Re-export `SignalChoice`, `SignalLeft`, and `SignalRight` from
  `package:fp_listenable/fp_listenable.dart`.
- Add Selective Applicative `ValueListenable` combinators:
  `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, and
  `OrElseValueListenable`, plus `.select`, `.branch`, `.choose`, `.when`, and
  `.orElse` extensions on both `ValueListenable` and `SignalValueListenable`
  (conflict-free when both `fp_signal` and `fp_listenable` are imported).
- Keep inactive Flutter `ValueNotifier` / `TextEditingController` branches at
  zero upstream listeners, flush widget branch switches once per
  `ListenableBatch.run`, and render selective branch edges as dashed `-.->` in
  `ValueShapeGraph.toMermaid()`.
- Expose pure contract entrypoint `package:fp_listenable/contract.dart` with
  `WritableValueListenable<T>` (re-exporting `package:fp_signal/contract.dart`)
  for widget-free domain contracts and standalone fakes without importing
  `flutter/widgets.dart`, `ListenableBatch`, or combinators.

## 0.2.0

- Require `fp_signal: ^0.2.0`.
- Inherit `fp_signal 0.2.0` runtime improvements across `BatchValueNotifier`,
  `MapValueListenable`, `DistinctValueListenable`, and
  `CombiningValueListenable2` through `CombiningValueListenable8` (identical
  write short-circuiting, detached global-version caching, hot/cold read
  splitting, direct derived-child propagation, and `O(1)` rank-bucket
  scheduling).
- Reflect fused `fp_signal` `.zip.mapN` subgraphs in `ValueShapeGraph` when
  bridged via `.asValueListenable()`.

## 0.1.0

- Initial release adapting pure-Dart `fp_signal` onto Flutter
  `ValueListenable<T>` and `ValueNotifier<T>`.
- `ConstantValueListenable`, `ValueListenables`, `BatchValueNotifier` (with
  non-writable `.readOnly` view), `BatchValueNotifiable`, `ListenableBatch`,
  `MapValueListenable`, `DistinctValueListenable`,
  `CombiningValueListenable2` through `CombiningValueListenable8`, and `.map`,
  `.distinct`, `.zip`, `.mapN` chaining extensions.
- Bidirectional cached `.asValueListenable()` and `.asSignal()` bridges
  implementing `SignalBridge` and deduplicating covariant views of a single
  external `ValueListenable`.
- `ValueListenableSelector` widget for inline slice projection with custom
  equality and static `child` reuse.
- Static DAG inspection (`package:fp_listenable/tooling.dart`) with
  `ValueShapeGraph`, `ValueShapeNode`, `nodes`, `toMermaid()`, and `toJson()`.
- Bundled Dart `package:skills` Agent Skill (`skills/fp-listenable-flutter`).
