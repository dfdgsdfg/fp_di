---
type: log
title: "Algebraic ValueListenable Composition — Decision Log"
description: "Accepted architectural decisions for the standalone fp_listenable package."
tags: [runtime, listenable, algebra, flutter]
---

# Algebraic ValueListenable Composition — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-04] decision | Host fp_listenable in the fp_di workspace and generalize public API to ValueListenable

- Context: an application host needed pure algebraic composition, safe
  memoization, automatic attach/detach lifecycle, and diamond glitch-freedom
  for synchronous observables without relying on third-party libraries that
  lack cross-source `ListenableBatch.run` (`listen_it`) or rely on ambient tracking
  (`signals_core`). Because `fp_di` keeps its core runtime free of Flutter and
  explicitly leaves mutable reactive state to `ValueListenable`, a dedicated
  sibling Flutter package fits the `fp_di` workspace without coupling either
  side to host-specific types.
- Decision: place the standalone `fp_listenable` package in `fp_di_workspace`,
  depend only on Flutter SDK primitives, generalize every public reactive
  surface exclusively to `ValueListenable<T>`, align with `fp_di`'s
  types-only namespace rule (`ListenableBatch.run`, `ValueListenableRecord2..8`,
  `ValueListenableOfRecord2..8`, `toJsonObject`/`toJson`), expose read-only
  concrete classes (`ConstantValueListenable`, `MapValueListenable`,
  `DistinctValueListenable`, `CombiningValueListenable2..8`) alongside `.map` /
  `.distinct` / record `.zip` / `.mapN` chaining, `BatchValueNotifier<T>`
  (`ValueNotifier`-compatible, with a stable non-writable `readOnly` view that
  stays un-unwrapped in `ValueGraphShape.sources`), an open
  `BatchValueNotifiable<T>` + `ListenableBatch.schedule` protocol for custom host
  staging/flush logic, `ValueGraphShape`, and `ValueListenableSelector`.
- Consequences: adds zero dependencies to pure-Dart `fp_di`, hides the
  two-phase rank-ordered push-pull engine completely behind Flutter's
  `ValueListenable` / `ValueNotifier` conventions, lets host emitters customize
  batch staging cleanly via `BatchValueNotifiable`, prevents accidental cast
  back to writable state or inspection leakage via `BatchValueNotifier.readOnly`,
  and shares `fp_di`'s algebraic law, namespace, and static shape conventions.

## [2026-12-04] decision | Split pure-Dart fp_signal core from Flutter fp_listenable adapter

- Context: Dart provides `Iterable<T>` (sync pull), `Future<T>`, and `Stream<T>`,
  leaving synchronous time-varying values (`Time -> T`) coupled to Flutter's
  `ValueListenable<T>` when all batching and DAG logic lives directly inside
  `fp_listenable`. Because `ValueListenable<T>` matches `value`, `addListener`,
  and `removeListener` signatures trivially with a pure-Dart `Signal<T>` interface,
  pure-Dart layers can own the engine while `fp_listenable` bridges Flutter types.
- Decision: extract the pure-Dart synchronous time-axis core (`Signal<T>`,
  `SignalBatch`, `BatchSignalNotifiable<T>`, `MutableSignal<T>`, `base` combinator
  classes, extensions, and `SignalGraphShape`) into `specs/signal/core/`
  (`fp_signal`), and redefine `fp_listenable` as the thin Flutter adapter
  subclassing `*Signal` into `*ValueListenable` / `BatchValueNotifier`, delegating
  `ListenableBatch` to `SignalBatch`, exposing bidirectional `asValueListenable()`
  and `asSignal()` bridges, and wrapping `SignalGraphShape` in `ValueGraphShape`.
- Consequences: mirrors `fp_di` / `fp_di_flutter` package symmetry across the
  workspace, removes duplicated push-pull scheduling logic, enables pure-Dart
  domain signals and unified `SignalBatch` transactions, and introduces a tracked
  implementation gap (`G-RT-VL-001`) until `packages/fp_signal` lands and
  `packages/fp_listenable` migrates onto it.
- Supersedes: standalone Flutter-only engine boundary in the 2026-12-04 decision above.

## [2026-12-04] decision | Adopt the three-step batch participant contract and the batch fixes of fp_signal

- Context: `fp_listenable` delegates its batch engine to `fp_signal`. The `fp_signal` decision of the same date replaced `flushBatch()` with `commitBatch()`, `notifyBatchListeners()`, and `discardStaged()`, and removed the public `MutableSignal.notifyListeners()`. `BatchValueNotifier` still implements `ValueNotifier`, which requires a `notifyListeners()` member.
- Decision: implement `notifyListeners()` on `BatchValueNotifier` as a `@protected` override that delegates to `notifyBatchListeners()`. Custom `BatchValueNotifiable` hosts implement the three methods. Describe `ListenableBatch.run` as the shared synchronous deferred coalescing batch, and describe the adapter by its structure instead of a line count.
- Consequences: custom hosts migrate to the three methods. `ListenableBatch.run` inherits async callback rejection, preserved callback errors, abort cleanup, and the iterative traversals. `packages/fp_listenable/test/quality/regression_test.dart` holds the adapter evidence.

## [2026-12-04] decision | Cache one bridge view for each type argument and implement SignalBridge

- Context: `asSignal()` and `asValueListenable()` kept one cached wrapper for each source. A call at another type argument made a second wrapper and replaced the cache entry, so later calls allocated again, and `ValueGraphShape.of` could replace a cached `<int>` wrapper with an `<Object?>` wrapper. The two adapters of one `ValueNotifier` were two scheduler sources, so a diamond over them notified twice for each write. Shape labels showed `_ValueListenableSignalAdapter<int>` instead of the listenable type.
- Decision: keep a map from the type argument to the wrapper in each bridge cache. A call returns the exact entry, or else a cached wrapper that is a subtype of the requested type, or else stores a new wrapper under its own type argument. Each `asSignal()` adapter implements the `SignalBridge` interface of [Signal algebra](../core/spec.md), shares one opaque `sourceIdentity` for each listenable, and labels the runtime type of the listenable.
- Consequences: the bridge views of one listenable share one scheduler node, one upstream listener, and one notification for each write, and no bridge call replaces a cached view. A call at a supertype first and a subtype second keeps two views, which forward to one source. `fp_listenable` exports `SignalBridge`.

## [2026-12-09] decision | Rename ValueGraphShape to ValueShapeGraph and expose nodes

- Context: `fp_di`, `fp_signal`, and `fp_listenable` unify static shape tooling types on the `*ShapeGraph` / `*ShapeNode` naming convention, and `ValueGraphShape` did not expose the reachable node list.
- Decision: rename `ValueGraphShape` to `ValueShapeGraph`, rename `ValueGraphNode` (`typedef` of `SignalShapeNode`) to `ValueShapeNode`, move the part file to `value_shape_graph.dart`, and expose `final List<ValueShapeNode> nodes`.
- Consequences: `ValueShapeGraph` aligns with `DiShapeGraph` and `SignalShapeGraph`, and callers can read reachable nodes directly for both composed observables and plain external `ValueListenable` leaves.
- References: [spec](spec.md#5-static-dag-shape-tooling-packagefp_listenabletoolingdart), [value_shape_graph.dart](../../../packages/fp_listenable/lib/src/tooling/value_shape_graph.dart).

## [2026-12-12] decision | Expose Selective ValueListenable combinators by subclassing fp_signal selective base classes

- Context: `fp_signal` adopted Selective Applicative combinators (`SignalChoice` with `SignalLeft` / `SignalRight`, `SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`) with active-branch-only subscriptions. Flutter callers need the same short-circuiting conditional composition over `ValueListenable<T>` (such as `ValueNotifier` and `TextEditingController`) without duplicating scheduler logic or adding a separate `fp_signal` import for `SignalChoice`.
- Decision: re-export `SignalChoice`, `SignalLeft`, and `SignalRight` from `package:fp_listenable/fp_listenable.dart`; add `final class` adapters `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, and `OrElseValueListenable` extending their `fp_signal` `base class` counterparts and implementing `SignalValueListenable<TOut>`; and provide `.select`, `.branch`, `.choose`, `.when`, and `.orElse` extensions (including `SignalValueListenable` disambiguating overloads).
- Consequences: inactive Flutter listenable branches detach through their `SignalBridge` adapters automatically, `ListenableBatch.run` switches branches without glitches, and `ValueShapeGraph.of` over-approximates all declared branches without attaching listeners. Introduces tracked implementation gap `G-RT-VL-002` depending on `G-RT-SG-001`.
- References: [requirements](requirements.md#r-uc-rt-vl-007), [spec](spec.md#3-concrete-derived-valuelistenable-classes-packagefp_listenablefp_listenabledart), [fp_signal decision](../core/log.md).
