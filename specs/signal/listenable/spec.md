---
type: spec
title: "Algebraic ValueListenable Composition — Design"
description: "Flutter ValueListenable adapter design over the pure-Dart fp_signal engine, matching fp_di algebraic conventions."
tags: [runtime, listenable, algebra, flutter]
depends_on: ["specs/signal/architecture/spec.md", "specs/signal/core/spec.md", "specs/verification/test/spec.md"]
---

# Algebraic ValueListenable Composition — Design

[Requirements](requirements.md) · [Decision log](log.md)

Architecture: [Project architecture](../architecture/spec.md). Pure-Dart core: [Signal algebra](../core/spec.md).

## Overview

This topic specifies `fp_listenable`, a Flutter adapter package inside the `fp_di_workspace` monorepo satisfying [requirements.md](requirements.md) over the pure-Dart core in [Signal algebra](../core/spec.md).
Following `fp_di` / `fp_di_flutter` separation and conventions (`Dependency`, `.map`, record `.zip` / `.mapN`, static `DiShapeGraph`, property-tested laws), `fp_listenable` exposes derived synchronous observables as Flutter `ValueListenable<T>` instances by subclassing `fp_signal` `base` combinators and `MutableSignal<T>` with zero duplicated scheduler logic.
Every `BatchValueNotifier`, `readOnly` view, concrete `*ValueListenable`, and combinator output is both a standard `ValueListenable<T>` and a `Signal<T>`, while hosts can also implement `BatchValueNotifiable<T>` (`extends BatchSignalNotifiable<T>`) or bridge seamlessly via `.asValueListenable()` and `.asSignal()`.

## Conventions Shared with fp_di

| Concept | `fp_di` (`Dependency`) | `fp_listenable` (`ValueListenable`) |
|---|---|---|
| **Core abstraction** | `Dependency<R>` (immutable recipe, carries output `<R>`) | `ValueListenable<TOut>` (`implements Signal<TOut>`, inert until observed) |
| **Type-first constructors** | `Dependency1<A, R>` .. `Dependency8` (`extends Dependency<R>`, named args) | `MapValueListenable<TIn, TOut>`, `DistinctValueListenable<T>`, `CombiningValueListenable2..8<..., TOut>` (`extends *Signal implements ValueListenable<TOut>`, named args) |
| **Mutable / Extensible Source** | `Component<T>` / `Component.value` | `BatchValueNotifier<T>` (`extends MutableSignal<T> implements ValueNotifier<T>`) + `BatchValueNotifiable<T>` (`ListenableBatch` -> `SignalBatch`) |
| **Unit / Constant** | `Dependency(create: () => x)` / `Component.value` | `ConstantValueListenable<T>` / `ValueListenables.constant(x)` |
| **Functor** | `dep.map(f)` | `listenable.map(f, equals:, debugLabel:)` (shortcut for `MapValueListenable`) |
| **Deduplication** | Explicit scope phase transitions | `listenable.distinct(equals:, debugLabel:)` (shortcut for `DistinctValueListenable`) |
| **Applicative product** | `(d1, d2).zip.mapN((a, b) => ...)` (2..8) | `(v1, v2).zip.mapN((a, b) => ...)` (2..8, shortcut for `CombiningValueListenable2..8`) |
| **Selective branching** | `DiChoice` (`DiLeft`, `DiRight`), `.select`, `.branch`, `.choose`, `.when`, `.orElse` (`Under`/`Over` conditional gating) | `SignalChoice` (`SignalLeft`, `SignalRight`), `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, `OrElseValueListenable`, `.select`, `.branch`, `.choose`, `.when`, `.orElse` (static rank/shape over-approximation + active-branch-only subscriptions) |
| **API boundary** | Functional chaining for algebra; named args for `Component` / `Module` / `Scope` | Functional chaining for `map` / `zip` / `mapN` / `distinct` / `select` / `branch` / `choose` / `when` / `orElse` / `asValueListenable` / `asSignal`; named args for `*ValueListenable`, `BatchValueNotifier`, `ValueListenableSelector` |
| **Static graph tooling** | `package:fp_di/tooling.dart` `DiShapeGraph.of(module)` (`toMermaid`, `toJsonObject`, `toJson`) | `package:fp_listenable/tooling.dart` `ValueShapeGraph.of(root)` wrapping `SignalShapeGraph` (`nodes`, `sources`, `depth`, `nodeCount`, `hasDiamond`, `toMermaid`, `toJsonObject`, `toJson`) |
| **Law verification** | `laws_test.dart` (`temporal_prop` property tests) | Algebraic law property tests in `fp_listenable` (`temporal_prop`) |

## Context & Boundaries

Package placement within `fp_di_workspace`:
- `packages/fp_listenable/` **MUST** depend only on `fp_signal` and the Flutter SDK (`package:flutter/foundation.dart`, `package:flutter/widgets.dart`), and **MUST NOT** depend on `fp_di`, `fp_di_flutter`, or any application-specific library.
- `packages/fp_listenable/` **MUST NOT** duplicate the rank-ordered push-pull scheduler, version memoization, or ref-counting logic owned by `fp_signal`.
- `packages/fp_di/` and `packages/fp_signal/` remain pure Dart and **MUST NOT** depend on `fp_listenable` or Flutter.
- `fp_di_flutter` (`ScopeProvider.listenable`), Flutter widgets (`ValueListenableBuilder`, `ValueListenableSelector`), pure-Dart domain `Signal<T>` sources, and custom `BatchValueNotifiable` / `BatchSignalNotifiable` emitters interoperate through `ValueListenable<T>` and shared `SignalBatch` coordination.

```mermaid
flowchart LR
    subgraph PureCore["package:fp_signal (Pure Dart)"]
        SigEngine["Signal / MutableSignal / SignalBatch / base *Signal"]
        SigTool["SignalShapeGraph"]
    end

    subgraph Lib["package:fp_listenable (Flutter Adapter)"]
        Source["BatchValueNotifier / BatchValueNotifiable / ListenableBatch (-> SignalBatch)"]
        Unit["ConstantValueListenable / ValueEquals"]
        Classes["MapValueListenable / DistinctValueListenable / CombiningValueListenable2..8 / SelectValueListenable / BranchValueListenable / IfValueListenable / OrElseValueListenable (extends *Signal)"]
        Bridge["asValueListenable() / asSignal() + Expando Bridge"]
        Ext["ValueListenableAlgebra (.map, .distinct) + Record .zip/.mapN + Selective (.select, .branch, .choose, .when, .orElse)"]
        Selector["ValueListenableSelector"]
        Tooling["package:fp_listenable/tooling.dart (ValueShapeGraph)"]
    end

    subgraph FlutterSDK["Flutter SDK (foundation + widgets)"]
        VN["ValueListenable / ValueNotifier"]
        VLB["ValueListenableBuilder"]
    end

    subgraph Hosts["Apps, Domain Signals & fp_di_flutter"]
        DomainSig["Pure-Dart Signal<T> / BatchSignalNotifiable"]
        HostEmitter["Custom BatchValueNotifiable / BatchValueNotifier.readOnly"]
        ScopeProv["ScopeProvider.listenable"]
    end

    Source -->|extends & delegates| SigEngine
    Classes -->|extends| SigEngine
    Bridge -->|adapts external| SigEngine
    Ext -->|constructs| Classes
    Tooling -->|wraps| SigTool
    Classes -->|implements| VN
    Source -->|implements| VN
    DomainSig -->|asValueListenable| Bridge
    HostEmitter -->|implements| Source
    VN -->|injected into| VLB
    VN -->|injected into| Selector
    VN -->|injected into| ScopeProv
```

## Provided Types and API

All runtime API exports from `package:fp_listenable/fp_listenable.dart`. Pure contracts (`package:fp_signal/contract.dart`, `SignalValueListenable`, `WritableValueListenable`, `BatchValueNotifiable`, `ValueEquals`) export from `package:fp_listenable/contract.dart` without `flutter/widgets.dart`. Static shape inspection exports from `package:fp_listenable/tooling.dart`.

### 1. Contracts, Equality, Bridges, and Constant Unit (`package:fp_listenable/contract.dart`, `package:fp_listenable/fp_listenable.dart`)

```dart
/// Custom equality predicate for filtering redundant updates.
typedef ValueEquals<T> = SignalEquals<T>;

/// Read-only intersection view implementing both [Signal] and [ValueListenable].
abstract interface class SignalValueListenable<T>
    implements Signal<T>, ValueListenable<T> {}

/// Write-side contract for mutable [SignalValueListenable] sources and fakes.
abstract interface class WritableValueListenable<T>
    implements WritableSignal<T>, SignalValueListenable<T> {
  @override
  SignalValueListenable<T> get readOnly;
}

/// Pure immutable constant observable bridging [ConstantSignal] and [ValueListenable].
final class ConstantValueListenable<T> extends ConstantSignal<T>
    implements SignalValueListenable<T> {
  const ConstantValueListenable(super.value, {super.debugLabel});
}

/// Entry-point constructors for constant [ValueListenable] instances.
abstract final class ValueListenables {
  static ValueListenable<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantValueListenable<T>(value, debugLabel: debugLabel);
}

extension SignalValueListenableBridge<T> on Signal<T> {
  /// Exposes any pure-Dart [Signal<T>] as a [ValueListenable<T>].
  ///
  /// If `this` already implements [ValueListenable<T>], returns `this`.
  /// Otherwise returns a cached thin wrapper preserving read-only encapsulation
  /// and forwarding directly to the underlying [Signal<T>]. The cache keeps one
  /// wrapper for each type argument; a call at a supertype argument reuses a
  /// cached wrapper of a subtype argument.
  ValueListenable<T> asValueListenable();
}

extension ValueListenableSignalBridge<T> on ValueListenable<T> {
  /// Exposes any [ValueListenable<T>] as a [Signal<T>].
  ///
  /// If `this` already implements [Signal<T>], returns `this`. If `this` is a
  /// bridged view created by [SignalValueListenableBridge.asValueListenable],
  /// unwraps the underlying [Signal<T>] without adding a listener hop. Otherwise
  /// adapts plain external Flutter listenables via a cached [SignalBridge]
  /// adapter. The cache keeps one adapter for each type argument; a call at a
  /// supertype argument reuses a cached adapter of a subtype argument.
  Signal<T> asSignal();
}

extension ValueListenableIdentityKeyBridge<T> on ValueListenable<T> {
  /// Returns the shared opaque nominal [UniqueIdentityKey] without allocating
  /// an adapter.
  UniqueIdentityKey get identityKey;
}

extension SignalValueListenableIdentityKeyBridge<T>
    on SignalValueListenable<T> {
  /// Disambiguates [identityKey] when `fp_signal` and `fp_listenable` are
  /// both imported.
  UniqueIdentityKey get identityKey;
}
```

`package:fp_listenable/fp_listenable.dart` also re-exports `SignalChoice`, `SignalLeft`, `SignalRight`, and `SignalIdentityKeyBridge` from `package:fp_signal/fp_signal.dart`. It also re-exports `package:fp_key_flutter/fp_key_flutter.dart` (`IdentityKey`, `UniqueIdentityKey`, `IdentityKeyLocalKeyBridge.toLocalKey()`, and `LocalKeyIdentityBridge.tryToIdentityKey()`). Flutter callers can construct selective choice inputs, read direct `.identityKey` values, and project or unwrap widget `LocalKey`s without extra imports.

### 2. Batch Participation Contract and `BatchValueNotifier` (`package:fp_listenable/fp_listenable.dart`)

`BatchValueNotifiable<T>` extends `BatchSignalNotifiable<T>` with `ValueListenable<T>` compatibility. Any custom `BatchValueNotifiable<T>` calling `ListenableBatch.schedule(this)` participates directly in `SignalBatch` batches, `Signal<T>` / `ValueListenable<T>` diamonds, and `ValueShapeGraph`. A participant implements the three steps of the batch participation contract of [Signal algebra](../core/spec.md): `commitBatch()`, `notifyBatchListeners()`, and `discardStaged()`. `ListenableBatch.run` is the same synchronous deferred coalescing batch as `SignalBatch.run`: it flushes staged writes on return or throw without rollback, and it rejects a callback that returns a `Future`.

```dart
/// Contract for a [ValueListenable<T>] that participates natively in
/// [ListenableBatch.run] / [SignalBatch.run] batches, version-stamped
/// memoization, and diamond flushes.
abstract interface class BatchValueNotifiable<T>
    implements BatchSignalNotifiable<T>, SignalValueListenable<T> {}

/// Thin Flutter-side coordinator forwarding directly to [SignalBatch].
abstract final class ListenableBatch {
  static bool get isBatching => SignalBatch.isBatching;
  static R run<R>(R Function() fn) => SignalBatch.run(fn);
  static void schedule(BatchSignalNotifiable<Object?> notifiable) =>
      SignalBatch.schedule(notifiable);
}

/// Flutter [ValueNotifier]-compatible mutable source extending [MutableSignal<T>]
/// and implementing [BatchValueNotifiable<T>].
base class BatchValueNotifier<T> extends MutableSignal<T>
    implements ValueNotifier<T>, BatchValueNotifiable<T> {
  BatchValueNotifier(
    super.initialValue, {
    super.equals,
    super.debugLabel,
  });

  /// Stable non-writable view implementing both [ValueListenable<T>] and [Signal<T>].
  ///
  /// Returns the same cached wrapper instance on repeated reads. Cannot be cast
  /// to [MutableSignal<T>], [BatchValueNotifier<T>], [BatchSignalNotifiable<T>],
  /// or [BatchValueNotifiable<T>], while participating natively in batches and
  /// [ValueShapeGraph].
  @override
  SignalValueListenable<T> get readOnly;

  /// Satisfies the [ChangeNotifier] interface; delegates to
  /// [notifyBatchListeners]. Not part of the public writable surface.
  @protected
  @override
  void notifyListeners();
}
```

### 3. Concrete Derived ValueListenable Classes (`package:fp_listenable/fp_listenable.dart`)

Following `fp_di`'s `Dependency1..8`, concrete derived classes extend their pure-Dart `fp_signal` counterparts and implement `ValueListenable<TOut>`. Input constructors adapt incoming `ValueListenable` instances once via `.asSignal()`.

```dart
/// Functor projection from one [ValueListenable<TIn>] to [TOut].
final class MapValueListenable<TIn, TOut> extends MapSignal<TIn, TOut>
    implements ValueListenable<TOut> {
  MapValueListenable({
    required ValueListenable<TIn> source,
    required TOut Function(TIn value) transform,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) : super(
         source: source.asSignal(),
         transform: transform,
         equals: equals,
         debugLabel: debugLabel,
       );
}

/// Equality-filtering node suppressing consecutive equal values per [equals] (default `==`).
final class DistinctValueListenable<T> extends DistinctSignal<T>
    implements ValueListenable<T> {
  DistinctValueListenable({
    required ValueListenable<T> source,
    ValueEquals<T>? equals,
    String? debugLabel,
  }) : super(
         source: source.asSignal(),
         equals: equals,
         debugLabel: debugLabel,
       );
}

/// 2-input combinator (`combineLatest` semantics over synchronous [ValueListenable]s).
/// Defined symmetrically for `CombiningValueListenable2` through `CombiningValueListenable8`.
final class CombiningValueListenable2<TIn1, TIn2, TOut>
    extends CombiningSignal2<TIn1, TIn2, TOut>
    implements ValueListenable<TOut> {
  CombiningValueListenable2({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required TOut Function(TIn1 value1, TIn2 value2) combiner,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         combiner: combiner,
         equals: equals,
         debugLabel: debugLabel,
       );
}

final class CombiningValueListenable3<TIn1, TIn2, TIn3, TOut>
    extends CombiningSignal3<TIn1, TIn2, TIn3, TOut>
    implements ValueListenable<TOut> {
  CombiningValueListenable3({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required TOut Function(TIn1 value1, TIn2 value2, TIn3 value3) combiner,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) : super(
         source1: source1.asSignal(),
         source2: source2.asSignal(),
         source3: source3.asSignal(),
         combiner: combiner,
         equals: equals,
         debugLabel: debugLabel,
       );
}
// Symmetric classes defined for CombiningValueListenable4 through CombiningValueListenable8.

/// Selective choice combinator extending [SelectSignal] and implementing
/// [SignalValueListenable].
final class SelectValueListenable<TLeft, TOut>
    extends SelectSignal<TLeft, TOut>
    implements SignalValueListenable<TOut> {
  SelectValueListenable({
    required ValueListenable<SignalChoice<TLeft, TOut>> selector,
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) : super(
         selector: selector.asSignal(),
         onLeft: onLeft.asSignal(),
         equals: equals,
         debugLabel: debugLabel,
       );
}

/// Two-way selective branch extending [BranchSignal] and implementing
/// [SignalValueListenable].
final class BranchValueListenable<TLeft, TRight, TOut>
    extends BranchSignal<TLeft, TRight, TOut>
    implements SignalValueListenable<TOut> {
  BranchValueListenable({
    required ValueListenable<SignalChoice<TLeft, TRight>> selector,
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    required ValueListenable<TOut Function(TRight value)> onRight,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) : super(
         selector: selector.asSignal(),
         onLeft: onLeft.asSignal(),
         onRight: onRight.asSignal(),
         equals: equals,
         debugLabel: debugLabel,
       );
}

/// Boolean conditional listenable extending [IfSignal] and implementing
/// [SignalValueListenable].
final class IfValueListenable<TOut> extends IfSignal<TOut>
    implements SignalValueListenable<TOut> {
  IfValueListenable({
    required ValueListenable<bool> condition,
    required ValueListenable<TOut> onTrue,
    required ValueListenable<TOut> onFalse,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  }) : super(
         condition: condition.asSignal(),
         onTrue: onTrue.asSignal(),
         onFalse: onFalse.asSignal(),
         equals: equals,
         debugLabel: debugLabel,
       );
}

/// Nullable fallback listenable extending [OrElseSignal] and implementing
/// [SignalValueListenable].
final class OrElseValueListenable<T extends Object> extends OrElseSignal<T>
    implements SignalValueListenable<T> {
  OrElseValueListenable({
    required ValueListenable<T?> source,
    required ValueListenable<T> fallback,
    ValueEquals<T>? equals,
    String? debugLabel,
  }) : super(
         source: source.asSignal(),
         fallback: fallback.asSignal(),
         equals: equals,
         debugLabel: debugLabel,
       );
}
```

### 4. Algebraic Chaining Extensions (`package:fp_listenable/fp_listenable.dart`)

Extensions construct `MapValueListenable`, `DistinctValueListenable`, `CombiningValueListenable2..8`, `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, and `OrElseValueListenable` directly and return `SignalValueListenable<TOut>` (implementing both `Signal<TOut>` and `ValueListenable<TOut>`). Disambiguating extensions (`SignalValueListenableAlgebra`, `SignalValueListenableRecord2..8`, `SignalValueListenableOfRecord2..8`, and `SignalValueListenable*Selective`) avoid extension-resolution ambiguity when both `fp_signal` and `fp_listenable` are imported together:

```dart
extension ValueListenableAlgebra<T> on ValueListenable<T> {
  /// Constructs a [MapValueListenable<T, R>] transforming each upstream value.
  SignalValueListenable<R> map<R>(
    R Function(T value) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  });

  /// Constructs a [DistinctValueListenable<T>] suppressing equal emissions.
  SignalValueListenable<T> distinct({
    ValueEquals<T>? equals,
    String? debugLabel,
  });
}

// Record tuple products (defined for arity 2 through 8, matching fp_di .zip / .mapN):
extension ValueListenableRecord2<A, B>
    on (ValueListenable<A>, ValueListenable<B>) {
  /// Constructs a [CombiningValueListenable2<A, B, (A, B)>] yielding `(a, b)`.
  SignalValueListenable<(A, B)> get zip;
}

extension ValueListenableOfRecord2<A, B> on ValueListenable<(A, B)> {
  /// Spreads any 2-tuple [ValueListenable] into `(A, B) -> R` via [MapValueListenable].
  ///
  /// Chaining `(a, b).zip.mapN(f)` creates a [CombiningValueListenable2] followed by
  /// a [MapValueListenable] (depth 2, unlike `fp_signal`'s depth-1 fusion). Construct
  /// [CombiningValueListenable2] directly when a single fused node is desired.
  SignalValueListenable<R> mapN<R>(
    R Function(A a, B b) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  });
}
// Symmetric extensions defined for ValueListenableRecord3..8, ValueListenableOfRecord3..8,
// and disambiguating SignalValueListenable* extensions.

extension ValueListenableChoiceSelective<TLeft, TRight>
    on ValueListenable<SignalChoice<TLeft, TRight>> {
  /// Constructs a [SelectValueListenable<TLeft, TRight>].
  SignalValueListenable<TRight> select(
    ValueListenable<TRight Function(TLeft value)> onLeft, {
    ValueEquals<TRight>? equals,
    String? debugLabel,
  });

  /// Constructs a [BranchValueListenable<TLeft, TRight, TOut>].
  SignalValueListenable<TOut> branch<TOut>({
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    required ValueListenable<TOut Function(TRight value)> onRight,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  });
}

/// Disambiguating selective choice extensions when both `fp_signal` and
/// `fp_listenable` are imported.
extension SignalValueListenableChoiceSelective<TLeft, TRight>
    on SignalValueListenable<SignalChoice<TLeft, TRight>> {
  SignalValueListenable<TRight> select(
    ValueListenable<TRight Function(TLeft value)> onLeft, {
    ValueEquals<TRight>? equals,
    String? debugLabel,
  });

  SignalValueListenable<TOut> branch<TOut>({
    required ValueListenable<TOut Function(TLeft value)> onLeft,
    required ValueListenable<TOut Function(TRight value)> onRight,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  });
}

extension ValueListenableBoolSelective on ValueListenable<bool> {
  /// Constructs an [IfValueListenable<TOut>].
  SignalValueListenable<TOut> choose<TOut>({
    required ValueListenable<TOut> onTrue,
    required ValueListenable<TOut> onFalse,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  });

  /// Constructs an [IfValueListenable<TOut?>] yielding `null` when false.
  SignalValueListenable<TOut?> when<TOut>(
    ValueListenable<TOut> onTrue, {
    ValueEquals<TOut?>? equals,
    String? debugLabel,
  });
}

/// Disambiguating boolean selective extension when both `fp_signal` and
/// `fp_listenable` are imported.
extension SignalValueListenableBoolSelective on SignalValueListenable<bool> {
  SignalValueListenable<TOut> choose<TOut>({
    required ValueListenable<TOut> onTrue,
    required ValueListenable<TOut> onFalse,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  });

  SignalValueListenable<TOut?> when<TOut>(
    ValueListenable<TOut> onTrue, {
    ValueEquals<TOut?>? equals,
    String? debugLabel,
  });
}

extension ValueListenableNullableSelective<T extends Object> on ValueListenable<T?> {
  /// Constructs an [OrElseValueListenable<T>].
  SignalValueListenable<T> orElse(
    ValueListenable<T> fallback, {
    ValueEquals<T>? equals,
    String? debugLabel,
  });
}

/// Disambiguating nullable selective extension when both `fp_signal` and
/// `fp_listenable` are imported.
extension SignalValueListenableNullableSelective<T extends Object>
    on SignalValueListenable<T?> {
  SignalValueListenable<T> orElse(
    ValueListenable<T> fallback, {
    ValueEquals<T>? equals,
    String? debugLabel,
  });
}
```

### 5. Static DAG Shape Tooling (`package:fp_listenable/tooling.dart`)

Mirrors `DiShapeGraph` from `package:fp_di/tooling.dart` without attaching listeners or evaluating transforms.
Labels follow the shape labels of [Signal algebra](../core/spec.md#5-static-dag-shape-tooling-packagefp_signaltoolingdart). An unlabelled `BatchValueNotifier<int>.readOnly` view has the label `BatchValueNotifier<int>.readOnly`. A plain external listenable has the label of its runtime type, such as `ValueNotifier<int>`, and never the label of an internal adapter type.
For selective nodes (`SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, `OrElseValueListenable`), `ValueShapeGraph.of` over-approximates every declared static branch (including `hasDiamond`) while preserving original external `ValueListenable` sources and un-unwrapped `readOnly` views, rendering conditional branch edges as dashed arrows (`-.->`) in `toMermaid()`:

```dart
/// Immutable static descriptor of one node in a composed [ValueListenable] DAG.
typedef ValueShapeNode = SignalShapeNode;

/// Static dependency-graph analysis for an algebraic [ValueListenable] root.
///
/// Inspects structure only: zero listeners attach and zero transforms execute.
final class ValueShapeGraph {
  factory ValueShapeGraph.of(ValueListenable<Object?> root);

  ValueShapeNode get root;

  /// Leaf source nodes (`BatchValueNotifier`, `BatchValueNotifier.readOnly`, `BatchValueNotifiable`, `ConstantValueListenable`, or external [ValueListenable]).
  ///
  /// Preserves read-only encapsulation and never unwraps `readOnly` views into their underlying writable notifier.
  /// If only a `readOnly` view appears in the DAG, [sources] retains that `readOnly` instance; if both a notifier and its `readOnly` view appear, they count as one underlying source node across [nodeCount], [hasDiamond], [toMermaid], and [toJsonObject].
  Set<ValueListenable<Object?>> get sources;

  /// Topological depth (0 for leaves/sources).
  int get depth;

  /// Total distinct nodes in the reachable DAG (deduplicating a notifier and its `readOnly` view as one node).
  int get nodeCount;

  /// True when any underlying source (including a shared backing notifier of a `readOnly` view) reaches [root] through two or more distinct paths.
  bool get hasDiamond;

  /// Distinct reachable nodes in deterministic post-order (inputs before dependents), matching JSON `nodes` order and IDs.
  List<ValueShapeNode> get nodes;

  /// Exports the DAG as Mermaid `flowchart TD`.
  String toMermaid();

  /// Exports a deterministic JSON object for tests and diagnostics.
  Map<String, Object?> toJsonObject();

  /// Exports indented JSON text for tests and diagnostics.
  String toJson();
}
```

### 6. Flutter Widget Binding (`package:fp_listenable/fp_listenable.dart`)

Standard Flutter `ValueListenableBuilder<T>` works directly with every source and derived expression.
For dynamic per-item slices inside lists, views inject the source into `ValueListenableSelector<T, R>`:

```dart
typedef ValueSelectorWidgetBuilder<R> =
    Widget Function(BuildContext context, R selected, Widget? child);

/// Widget-injected inline selector for dynamic per-slice projections.
///
/// Rebuilds only when [selector] produces a distinct value according to [equals]
/// (default `==`). Preserves static [child] across rebuilds and detaches on dispose.
class ValueListenableSelector<T, R> extends StatefulWidget {
  final ValueListenable<T> valueListenable;
  final R Function(T value) selector;
  final ValueEquals<R>? equals;
  final ValueSelectorWidgetBuilder<R> builder;
  final Widget? child;

  const ValueListenableSelector({
    super.key,
    required this.valueListenable,
    required this.selector,
    this.equals,
    required this.builder,
    this.child,
  });

  @override
  State<ValueListenableSelector<T, R>> createState() =>
      _ValueListenableSelectorState<T, R>();
}
```

### Usage Example

```dart
// 1) Built-in BatchValueNotifier + custom BatchValueNotifiable + chaining:
final stateNotifier = BatchValueNotifier<CatalogState>(
  const CatalogState.initial(),
  debugLabel: 'catalogState',
);
final ValueListenable<CatalogState> catalog = stateNotifier.readOnly;

final selectedCategory = MapValueListenable<CatalogState, Category>(
  source: catalog,
  transform: (s) => s.category,
  debugLabel: 'selectedCategory',
);
final items = catalog.map((s) => s.items, debugLabel: 'items');
final query = catalog.map((s) => s.query, debugLabel: 'query');

// Diamond DAG: visibleItems only recomputes when selectedCategory, items, or query change.
final ValueListenable<List<Item>> visibleItems = CombiningValueListenable3<
  Category,
  List<Item>,
  String,
  List<Item>
>(
  source1: selectedCategory,
  source2: items,
  source3: query,
  combiner: filterItems,
  debugLabel: 'visibleItems',
);

// Record tuple chaining builds CombiningValueListenable2 + MapValueListenable;
// construct CombiningValueListenable2 directly when a single fused node is desired:
final ValueListenable<bool> isReady = (visibleItems, busyListenable)
    .zip
    .mapN((list, busy) => !busy && list.isNotEmpty);

// Inspect DAG statically before UI mount:
// ValueShapeGraph.of(visibleItems).hasDiamond == true;

// A coalescing batch updates multiple sources with 1 downstream flush:
ListenableBatch.run(() {
  stateNotifier.value = nextState;
  busyNotifier.value = false;
});

// 2) Custom host BatchValueNotifiable with bespoke staging / coalescing logic:
class CustomHostEmitter<T>
    with ChangeNotifier
    implements BatchValueNotifiable<T> {
  CustomHostEmitter(this._committed, {this.debugLabel});

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  bool _disposed = false;
  int _version = 0;

  @override
  final String? debugLabel;
  @override
  int get version => _version;
  @override
  T get value =>
      (_hasStaged && ListenableBatch.isBatching) ? _staged as T : _committed;

  void write(T next) {
    if (_disposed) return;
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this); // Commits in phase 1 of batch or immediate flush
  }

  @override
  bool commitBatch() {
    if (_disposed || !_hasStaged) return false;
    final next = _staged as T;
    _staged = null;
    _hasStaged = false;
    if (identical(_committed, next)) return false;
    if (hasListeners && _committed == next) return false;
    _committed = next;
    _version++;
    return hasListeners;
  }

  @override
  void notifyBatchListeners() => notifyListeners();

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _staged = null;
    _hasStaged = false;
    super.dispose();
  }
}

// 3) Declarative Flutter widget injection:
ValueListenableBuilder<List<Item>>(
  valueListenable: visibleItems,
  builder: (context, items, _) => ItemList(items: items),
);

ValueListenableSelector<CatalogState, Item?>(
  valueListenable: catalog,
  selector: (s) => s.itemById(itemId),
  builder: (context, item, _) => ItemCard(item: item),
);
```

## Algebraic Laws

For pure, referentially transparent transforms (`f`, `g`) without external mutation of emitted values:

| Law | Equivalence | Condition / Equality Scope |
|---|---|---|
| **Functor identity** | `v.map((x) => x)` `≡` `v` | When `v` deduplicates with default `==` (same distinct value sequence and `.value`) |
| **Functor composition** | `v.map(f).map(g)` `≡` `v.map((x) => g(f(x)))` | When `g` is extensional with respect to `==` on `f`'s output (`a == b` implies `g(a) == g(b)`) |
| **Product associativity** | `((a, b).zip, c).zip` `≡` `(a, (b, c).zip).zip` | Equal modulo tuple nesting `((x, y), z)` vs `(x, (y, z))` under identical source writes |
| **Left / Right unit** | `(ValueListenables.constant(u), a).zip.mapN((_, x) => x)` `≡` `a` | Unit constant adds zero upstream notifications or listener leaks |
| **Idempotent distinct** | `v.distinct().distinct()` `≡` `v.distinct()` | Same `ValueEquals<T>` predicate |
| **Diamond glitch-freedom** | `a` -> (`b`, `c`) -> `(b, c).zip.mapN(f)` | `f` evaluates and downstream listeners fire at most once per `a` change |
| **Batch coalescing** | `ListenableBatch.run(() { x.value = x1; y.value = y1; })` | Active `(x, y).zip` observes only `(x1, y1)`, never `(x1, y0)`; a throw inside the callback does not roll back `x1` or `y1` |
| **Zero-leak purity** | Constructing `expr` without `addListener` (or after `removeListener` to 0) | Upstream listener count remains `0` |
| **Selective identity** | `v.select(ValueListenables.constant((a) => a))` `≡` `v.map(unwrapChoice)` | Holds for pure `SignalChoice<T, T>` inputs where `unwrapChoice` extracts either branch |
| **Selective short-circuit** | `ValueListenables.constant(SignalChoice.right(b)).select(h)` `≡` `ValueListenables.constant(b)` | `h` attaches `0` listeners and evaluates `0` times; symmetric `SignalLeft(a)` matches `h.map((fn) => fn(a))` |
| **Selective distributivity** | `c.choose(onTrue: t, onFalse: f).map(g)` `≡` `c.choose(onTrue: t.map(g), onFalse: f.map(g))` | Holds when `g` is extensional with respect to `==` (naturality), and under canonical constant-choice distribution over `select` (`ValueListenables.constant(choice).select(...)`) per Mokhov et al. §2.1 |
| **Branch / Choose / When / OrElse equivalence** | `v.branch(onLeft: l, onRight: r)`, `c.choose(onTrue: t, onFalse: f)`, `c.when(t)`, `n.orElse(fb)` | Equivalent to `SelectValueListenable` / `IfValueListenable` lowering with identical active-branch detachment |
| **Selective associativity** | Nested `select` reassociation (Mokhov et al., ICFP 2019) | Extensional equality of `.value` and listener emissions across random write histories |
| **Extensional Applicative parity** | `v.select(h)` / `c.choose(onTrue: t, onFalse: f)` vs `.zip.mapN` | Matches Applicative outputs on pure total inputs while inactive branches stay detached and unevaluated |

## Runtime Behavior

### Lifecycle State Machine

```mermaid
stateDiagram-v2
    [*] --> Detached: created (listenerCount == 0)
    Detached --> Attached: first addListener (attach to parents)
    Attached --> Attached: addListener / removeListener (count > 0)
    Attached --> Detached: last removeListener (detach from parents)
    Detached --> Detached: .value read (check parent versions/snapshots)
```

### Topological Diamond and Batch Flush

```mermaid
sequenceDiagram
    participant C as Caller
    participant A as BatchValueNotifier (rank 0)
    participant T as Custom BatchValueNotifiable (rank 0)
    participant S as SignalBatch Scheduler (via ListenableBatch)
    participant B as Left Map (rank 1)
    participant D as Right Map (rank 1)
    participant Z as CombiningValueListenable2 (rank 2)
    participant W as Widget Listener

    C->>S: ListenableBatch.run(depth = 1)
    C->>A: value = a1
    A->>S: ListenableBatch.schedule(A) [staged]
    C->>T: write(idle)
    T->>S: ListenableBatch.schedule(T) [staged]
    Note over S: Inside SignalBatch.run; zero flushes or recomputations yet
    C->>S: SignalBatch.run(depth = 0 -> two-phase flush)
    S->>A: Phase 1a (rank 0): commitBatch() -> true
    S->>T: Phase 1a (rank 0): commitBatch() -> true
    S->>A: Phase 1b (rank 0): notifyBatchListeners() -> enqueue B, D
    S->>T: Phase 1b (rank 0): notifyBatchListeners()
    S->>B: Phase 2 (rank 1): recompute -> enqueue Z (rank 2)
    S->>D: Phase 2 (rank 1): recompute -> Z already enqueued
    S->>Z: Phase 2 (rank 2): recompute ONCE with (b1, d1)
    alt Z output unchanged (equals/==)
        Z-->>S: suppress notification
    else Z output changed
        Z->>W: notifyListeners() [exactly once]
    end
```

### Adapter and Delegated Engine Contracts

`fp_listenable` delegates all graph rank calculation, reference-counted attach/detach cascading, version-stamped detached multi-hop memoization, two-phase topological flushes (Phase 1a commits before Phase 1b notifications), mid-flush pulls, next-wave re-entrancy, bounded cycle recovery, and unobserved equality skipping to the shared `fp_signal` core contracts in [Signal algebra](../core/spec.md#internal-push-pull-engine-contracts). The Flutter adapter enforces four boundary contracts on top:

1. **Bidirectional zero-duplication bridges**: `*ValueListenable` and `ConstantValueListenable` implement `Signal<T>` directly via `fp_signal` inheritance, so `.asSignal()` returns `this` in O(1); bridged `Signal<T>` instances wrapped with `.asValueListenable()` return a cached identity wrapper that unwraps cleanly back on `.asSignal()` without inserting an extra listener hop.
2. **External Flutter `ValueListenable` adaptation**: Calling `.asSignal()` on a plain external `ValueListenable<T>` (such as `ValueNotifier<T>` or `TextEditingController`) uses a process-wide `Expando` to return one cached adapter for each instance and type argument. A new adapter **MUST NOT** replace the cached adapter of another type argument. Each adapter implements `SignalBridge<T>`: all adapters of one listenable share one opaque `UniqueIdentityKey` `sourceIdentity` matching `ValueShapeNode.identityKey` and `ValueListenableIdentityKeyBridge.identityKey` (which computes the key without allocating an adapter), so `fp_signal` schedules them as one rank-0 source, and each adapter labels the runtime type of the listenable (for example `ValueNotifier<int>`) in `ValueShapeGraph`. Any signal or listenable `.identityKey` projects to Flutter `LocalKey` via `toLocalKey()` and unwraps via `tryToIdentityKey()`. The adapters keep one shared rank-0 node for each listenable, ensuring diamonds and `ListenableBatch.run` / `SignalBatch.run` deduplication over external Flutter listenables remain glitch-free without leaking memory. Direct listeners attached to a plain Flutter `ValueNotifier` still fire synchronously on write; `ListenableBatch.run` defers and deduplicates all downstream derived nodes.
3. **`readOnly` & `ValueShapeGraph` encapsulation**: `BatchValueNotifier.readOnly` implements both `ValueListenable<T>` and `Signal<T>` while rejecting casts to `MutableSignal<T>`, `BatchValueNotifier<T>`, `BatchSignalNotifiable<T>`, and `BatchValueNotifiable<T>`. `ValueShapeGraph.of(root)` delegates to `SignalShapeGraph.of(root.asSignal())` while surfacing original external `ValueListenable` sources and un-unwrapped `readOnly` views.
4. **Widget selector contract**: `ValueListenableSelector` **MUST** attach in `initState`, skip `setState` when selected output is equal per `equals`/`==`, re-subscribe cleanly in `didUpdateWidget` if `valueListenable` changes, re-evaluate `selector(valueListenable.value)` immediately whenever `valueListenable` or `selector` changes (preventing stale item data when a reused widget binds a new key or filter), reuse static `child`, and detach in `State.dispose()`.
5. **Delegated selective branching**: `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, and `OrElseValueListenable` delegate static rank over-approximation, active-branch-only attach/detach (including external Flutter `ValueListenable` adapters via `SignalBridge`), two-stage mid-flush pulls, `SignalBatch.run` attach reconciliation, attach-new-before-detach-old switching, exception isolation, and detached short-circuiting directly to [Signal algebra](../core/spec.md#internal-push-pull-engine-contracts).

### Performance Cost Bounds and Adapter Overhead

- **Adapter and widget cost suite**: Mirroring `fp_di` cost fixtures, [cost_test.dart](../../../packages/fp_listenable/test/quality/cost_test.dart) runs via `flutter test packages/fp_listenable/test/quality/cost_test.dart --concurrency=1 --reporter=expanded` across three workloads: `adapter.10hop_10000_writes` (`MutableSignal`, `BatchValueNotifier`, plain `ValueNotifier`, and `.readOnly.asValueListenable()`), `adapter.diamond_50_layers_200_writes` (`CombiningSignal2` vs `CombiningValueListenable2`), and `adapter.widget_selector_100_rows_50_updates` (100 `ValueListenableSelector` rows updated across 50 pumps).
- **Zero-duplication scaling**: Because `*ValueListenable` and `BatchValueNotifier` inherit the shared `fp_signal` scheduler, adapter propagation inherits [R-UC-RT-SG-006](../core/requirements.md#r-uc-rt-sg-006) scaling while single-row updates trigger only one extra selector rebuild per pump. Curated results are recorded alongside pure-Dart runs in [performance.md](../../../packages/fp_signal/doc/performance.md).

## Constraints & Trade-offs

- **Subclassing `fp_signal` `base` combinators over duplicating an engine**: Inheriting `ConstantSignal`, `MutableSignal`, `MapSignal`, `DistinctSignal`, and `CombiningSignal2..8` while implementing `ValueListenable` / `ValueNotifier` guarantees zero duplicated scheduling logic, single-coordinator batching across Dart domain signals and Flutter UI widgets, and adapter code limited to interface implementations: `*ValueListenable` subclasses of the `fp_signal` combinators, `BatchValueNotifier`, the `Signal` / `ValueListenable` bridges, the `ValueListenable` chaining extensions, `ValueShapeGraph`, and `ValueListenableSelector`. The adapter contains no scheduler, ref-counting, or version-tracking code.
- **Read-only `*ValueListenable` naming over writable `*ValueNotifier`**: Flutter treats `ValueListenable` as read-only and `ValueNotifier` as writable. Naming derived classes `MapValueListenable`, `DistinctValueListenable`, and `CombiningValueListenable2..8` prevents caller confusion about mutability.
- **Sibling Flutter package boundary**: Keeping `fp_listenable` separate from pure-Dart `fp_di` and `fp_signal` upholds [Project architecture](../architecture/spec.md)'s rule that pure-Dart packages never depend on Flutter.

## Verification

Every criterion in [requirements.md](requirements.md#verification) binds to automated tests and checks in `fp_listenable` following [Test specification](../../verification/test/spec.md):

- <a id="v-t-rt-vl-001"></a>**V-T-RT-VL-001** — `[test]` Algebraic law property suite
  - **Layer:** unit + property (`temporal_prop`)
  - **Target:** `ConstantValueListenable`, `BatchValueNotifier`, `MapValueListenable`, `DistinctValueListenable`, `CombiningValueListenable2..8`, and `map` / `distinct` / `zip` / `mapN`
  - **Files:** `packages/fp_listenable/test/pbt/laws_test.dart` (mirroring `fp_di`'s `laws_test.dart`)
  - **Pass:** generated pure DAGs and random write histories satisfy functor identity, functor composition, product associativity (arity 2..8), left/right unit, and idempotent `distinct`.
- <a id="v-t-rt-vl-002"></a>**V-T-RT-VL-002** — `[test]` Zero-cost construction, auto attach/detach, `readOnly` encapsulation, and notifier disposal
  - **Layer:** unit
  - **Target:** derived graph listener lifecycle, `BatchValueNotifier.readOnly`, and `BatchValueNotifier.dispose()`
  - **Files:** `packages/fp_listenable/test/unit/lifecycle_test.dart`, `packages/fp_listenable/test/unit/signal_bridge_test.dart`, `packages/fp_listenable/test/quality/regression_test.dart` (attach rollback)
  - **Pass:** upstream listener count stays `0` on construction, transitions `0 -> 1` on first downstream listener, returns to `0` on last removal, re-attaches cleanly, returns a stable cached `readOnly` instance (`identical(n.readOnly, n.readOnly)`), rejects `notifier.readOnly is BatchValueNotifier` and `notifier.readOnly is BatchValueNotifiable`, ignores writes/`addListener` after `dispose()`, and keeps `removeListener` safe.
- <a id="v-t-rt-vl-003"></a>**V-T-RT-VL-003** — `[test]` Version-stamped memoization, equality skip, and error isolation
  - **Layer:** unit
  - **Target:** attached/detached `.value` caching, custom `ValueEquals`, transform exception recovery
  - **Files:** `packages/fp_listenable/test/unit/memoization_test.dart`
  - **Pass:** repeated attached/detached reads (including multi-hop detached chains) increment transform call count at most once per version change; equal outputs emit `0` downstream notifications and retain the previously cached value instance (`identical`); unobserved writes invoke custom `equals` `0` times; thrown transform errors propagate without corrupting prior cache, and initial-read throws leave the node uninitialized for subsequent retry.
- <a id="v-t-rt-vl-004"></a>**V-T-RT-VL-004** — `[test]` Diamond glitch-freedom, custom `BatchValueNotifiable`, external adaptation, and `ListenableBatch.run()` recovery
  - **Layer:** unit + fuzz (`temporal_prop`)
  - **Target:** two-phase rank-ordered scheduler, custom `BatchValueNotifiable` + `ListenableBatch.schedule`, `_ExternalSourceAdapter` `Expando`, `ListenableBatch.run()` read-your-own-writes, detached non-poisoning, mid-flush consistency, nested re-entrant batches, wave limit guard, and exception recovery
  - **Files:** `packages/fp_listenable/test/unit/diamond_batch_test.dart`, `packages/fp_listenable/test/unit/signal_bridge_test.dart` (covariant bridge views), `packages/fp_listenable/test/quality/regression_test.dart` (two-phase custom hosts, the committed read of a second custom host, abort cleanup, error masking, async rejection, detached reads mid-flush, and the protected `notifyListeners` hook)
  - **Pass:** generated and fixed diamond graphs (over `BatchValueNotifier`, `BatchValueNotifier.readOnly`, custom `BatchValueNotifiable`, and plain `ValueNotifier`) expose staged writes via `.value` inside `ListenableBatch.run()`, keep attached derived nodes on committed snapshots until flush, do not poison detached caches across `1 -> 2 -> 1` writes, commit rank-0 updates first, evaluate derived nodes and invoke listeners at most once per wave, pull on demand when read mid-flush, merge nested `ListenableBatch.run` writes cleanly into the next wave, skip nodes detached mid-flush, throw `StateError` past 100 re-entrant waves, and recover scheduler state cleanly after exceptions.
- <a id="v-t-rt-vl-005"></a>**V-T-RT-VL-005** — `[test]` Static `ValueShapeGraph` inspection
  - **Layer:** unit
  - **Target:** `ValueShapeGraph.of`, `sources`, `depth`, `nodeCount`, `hasDiamond`, `nodes`, `toMermaid`, `toJsonObject`, `toJson`
  - **Files:** `packages/fp_listenable/test/unit/shape_graph_test.dart`, `packages/fp_listenable/test/unit/signal_bridge_test.dart`, `packages/fp_listenable/test/quality/regression_test.dart` (constant, external, and `readOnly` labels)
  - **Pass:** shape metadata and JSON/Mermaid exports match expected topology with `0` transform calls and `0` upstream listener attachments, `sources` never unwraps `readOnly` views, and graphs mixing a notifier and its `readOnly` view deduplicate them across `nodeCount` / `hasDiamond` / exports.
- <a id="v-t-rt-vl-006"></a>**V-T-RT-VL-006** — `[test]` `ValueListenableBuilder` and `ValueListenableSelector` widget behavior
  - **Layer:** widget
  - **Target:** `ValueListenableBuilder`, `ValueListenableSelector` wired to `BatchValueNotifier`, `BatchValueNotifier.readOnly`, custom `BatchValueNotifiable`, `MapValueListenable`, `DistinctValueListenable`, and `CombiningValueListenable2..8`
  - **Files:** `packages/fp_listenable/test/unit/widget_selector_test.dart`, `packages/fp_listenable/test/unit/signal_bridge_test.dart`
  - **Pass:** unrelated source changes trigger `0` child rebuilds; static `child` widget instance stays `identical`; `didUpdateWidget` swaps listeners cleanly on source swap and immediately updates the selected value when `selector` changes on the same source; unmounting drops upstream listener counts to `0`.
- <a id="v-t-rt-vl-007"></a>**V-T-RT-VL-007** — `[test]` Stateful model-based property suite (`temporal_prop`)
  - **Layer:** stateful property (`temporal_prop`)
  - **Target:** interleaved lifecycle, batching, coalescing, mid-flush pulls, re-entrancy, disposal, and static shape over generated DAGs
  - **Files:** `packages/fp_listenable/test/pbt/stateful_property_test.dart`
  - **Pass:** all generated command sequences satisfy reference-model equivalence, at-most-once evaluation/notification per wave, exact listener ref-counting, and all coverage floors.
- <a id="v-t-rt-vl-008"></a>**V-T-RT-VL-008** — `[test]` Pure-Dart formal model verification (`Listenable`)
  - **Layer:** formal (`temporal_prop`)
  - **Target:** shared two-phase rank-ordered scheduler, Phase 1a/1b commit-before-notify, attach/detach lifecycle, detached multi-hop memoization, mid-flush pull, next-wave promotion, and flush abort cleanup (shared with [`V-T-RT-SG-007`](../core/requirements.md#v-t-rt-sg-007))
  - **Files:** `verification/test/tla_port_listenable_test.dart`
  - **Pass:** `ListenableConforming`, `ListenableAbortConforming`, `ListenableProgress`, all 3 witness scenarios, and all 6 negative controls pass under `dart run agents/scripts/test_core.dart verification/test/tla_port_listenable_test.dart`.
- <a id="v-t-rt-vl-009"></a>**V-T-RT-VL-009** — `[test]` Adapter overhead comparison and widget selector cost suite
  - **Layer:** Flutter unit + widget cost test
  - **Target:** `BatchValueNotifier`, plain `ValueNotifier`, `.asValueListenable()`, `CombiningValueListenable2`, and `ValueListenableSelector`
  - **Files:** `packages/fp_listenable/test/quality/cost_test.dart`, `packages/fp_listenable/test/quality/regression_test.dart` (detached batch diamond and 10,000-hop chain)
  - **Pass:** `adapter.10hop_10000_writes`, `adapter.diamond_50_layers_200_writes`, and `adapter.widget_selector_100_rows_50_updates` complete within their bounds (`1s` pure/adapter, `5s` widget pumps) with exactly `50` extra row rebuilds across 50 single-row updates and clean unmount listener detachment.
- <a id="v-l-rt-vl-001"></a>**V-L-RT-VL-001** — `[lint]` Spec validation, vocabulary check, and Dart static analysis
  - **Layer:** lint + static-analysis
  - **Target:** `specs/signal/listenable` and `packages/fp_listenable`
  - **Pass:** `dart run agents/scripts/validate_specs.dart --final specs/signal/listenable`, `dart run agents/scripts/check_vocabulary.dart --prose`, and `dart analyze` exit `0` with zero warnings or issues.
- <a id="v-t-rt-vl-010"></a>**V-T-RT-VL-010** — `[test]` Selective ValueListenable laws, active-branch listener isolation, batched switching, and Flutter widgets
  - **Layer:** unit + property + widget (building on [`V-T-RT-SG-009`](../core/requirements.md#v-t-rt-sg-009))
  - **Target:** `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, `OrElseValueListenable`, `.select` / `.branch` / `.choose` / `.when` / `.orElse`, active-branch-only attachment over external Flutter `ValueListenable` sources, `ListenableBatch.run` switches, `ValueShapeGraph`, and `ValueListenableBuilder` / `ValueListenableSelector`
  - **Files:** `packages/fp_listenable/test/pbt/laws_test.dart`, `packages/fp_listenable/test/unit/selective_test.dart`, `packages/fp_listenable/test/pbt/stateful_property_test.dart`, `packages/fp_listenable/test/unit/shape_graph_test.dart`
  - **Pass:** Selective laws (including distributivity) hold across generated histories; inactive Flutter `ValueNotifier` / `TextEditingController` branches hold `0` listeners; `ListenableBatch.run` branch switches trigger at most `1` widget rebuild; `ValueShapeGraph.of` over-approximates every static branch with `0` listeners attached; and `SelectSignal`, `BranchSignal`, `IfSignal`, and `OrElseSignal` core guarantees pass via [`V-T-RT-SG-009`](../core/requirements.md#v-t-rt-sg-009).
