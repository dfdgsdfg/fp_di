---
type: spec
title: "Algebraic Signal Composition — Design"
description: "Pure-Dart fp_signal package design for synchronous time-axis composition, push-pull batching, and static DAG shape tooling."
tags: [runtime, signal, algebra, dart]
depends_on: ["specs/signal/architecture/spec.md", "specs/verification/test/spec.md", "specs/verification/formal/spec.md"]
---

# Algebraic Signal Composition — Design

[Requirements](requirements.md) · [Decision log](log.md)

Architecture: [Project architecture](../architecture/spec.md). Flutter binding sibling: [ValueListenable algebra](../listenable/spec.md).

## Overview

This topic specifies `fp_signal`, a pure-Dart package inside the `fp_di_workspace` monorepo satisfying [requirements.md](requirements.md).
Dart provides synchronous pull sequences (`Iterable<T>`), single async computations (`Future<T>`), and async event streams (`Stream<T>`), whereas `Signal<T>` supplies the missing pure-Dart synchronous time-axis (`Time -> T`: synchronous `.value` lookup plus synchronous push invalidation) using method signatures compatible with Flutter's `ValueListenable<T>`.
Following `fp_di` conventions (`Dependency`, `.map`, record `.zip` / `.mapN`, static `DiShapeGraph`, property-tested laws), `fp_signal` models derived synchronous signals as pure immutable expressions backed by a rank-ordered two-phase push-pull scheduler.
Derived classes and `MutableSignal<T>` use Dart `base class` modifiers so downstream platform adapters (such as `fp_listenable`) inherit the scheduler and ref-counted engine directly while implementing platform interfaces like `ValueListenable<T>` with zero engine duplication.

## Conventions Shared with fp_di

| Concept | `fp_di` (`Dependency`) | `fp_signal` (`Signal`) |
|---|---|---|
| **Core abstraction** | `Dependency<R>` (immutable recipe, carries output `<R>`) | `Signal<TOut>` (synchronous time-axis value + listeners, derived nodes inert until observed) |
| **Type-first constructors** | `Dependency1<A, R>` .. `Dependency8` (`extends Dependency<R>`, named args) | `MapSignal<TIn, TOut>`, `DistinctSignal<T>`, `CombiningSignal2..8<..., TOut>` (`base class` implementing `Signal<TOut>`, named args) |
| **Mutable / Extensible Source** | `Component<T>` / `Component.value` | `MutableSignal<T>` + `BatchSignalNotifiable<T>` protocol (`SignalBatch.run`, `SignalBatch.schedule`) |
| **Unit / Constant** | `Dependency(create: () => x)` / `Component.value` | `ConstantSignal<T>` / `Signals.constant(x)` |
| **Functor** | `dep.map(f)` | `signal.map(f, equals:, debugLabel:)` (shortcut for `MapSignal`) |
| **Deduplication** | Explicit scope phase transitions | `signal.distinct(equals:, debugLabel:)` (shortcut for `DistinctSignal`) |
| **Applicative product** | `(d1, d2).zip.mapN((a, b) => ...)` (2..8) | `(s1, s2).zip.mapN((a, b) => ...)` (2..8, shortcut for `CombiningSignal2..8`) |
| **Selective branching** | `DiChoice` (`DiLeft`, `DiRight`), `.select`, `.branch`, `.choose`, `.when`, `.orElse` (`Under`/`Over` conditional gating) | `SignalChoice` (`SignalLeft`, `SignalRight`), `SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`, `.select`, `.branch`, `.choose`, `.when`, `.orElse` (static rank/shape over-approximation + active-branch-only subscriptions) |
| **API boundary** | Functional chaining for algebra; named args for `Component` / `Module` / `Scope` | Functional chaining for `map` / `zip` / `mapN` / `distinct` / `select` / `branch` / `choose` / `when` / `orElse`; named args for `*Signal`, `MutableSignal` |
| **Static graph tooling** | `package:fp_di/tooling.dart` `DiShapeGraph.of(module)` (`toMermaid`, `toJsonObject`, `toJson`) | `package:fp_signal/tooling.dart` `SignalShapeGraph.of(root)` (`sources`, `depth`, `nodeCount`, `hasDiamond`, `nodes`, `toMermaid`, `toJsonObject`, `toJson`) |
| **Law verification** | `laws_test.dart` (`temporal_prop` property tests) | Algebraic law and stateful property tests in pure Dart (`temporal_prop`) |

## Context & Boundaries

Package placement within `fp_di_workspace`:
- `packages/fp_signal/` **MUST** depend only on the Dart SDK, `fp_key`, and `temporal_prop_core` (strictly behind `temporal.dart` and `testing.dart`) and **MUST NOT** depend on Flutter (`package:flutter/*`), `fp_key_flutter`, `fp_di`, `fp_di_flutter`, or `fp_listenable`.
- `fp_signal` **MUST NOT** inspect, reference, or branch on `ValueListenable` or any Flutter type; interoperability relies purely on structural signature alignment (`value`, `addListener`, `removeListener`) and library-controlled inheritance (`base class`).
- `packages/fp_di/` **MAY** remain independent of `fp_signal`; pure-Dart domain hosts and `packages/fp_listenable/` compose over public `package:fp_signal/fp_signal.dart` and `package:fp_signal/tooling.dart` APIs.

```mermaid
flowchart LR
    subgraph PureDart["package:fp_signal (Dart SDK only)"]
        SignalIf["Signal<T> / ConstantSignal / SignalEquals"]
        Source["MutableSignal / BatchSignalNotifiable / SignalBatch"]
        Combinators["base class MapSignal / DistinctSignal / CombiningSignal2..8 / SelectSignal / BranchSignal / IfSignal / OrElseSignal"]
        Ext["SignalAlgebra (.map, .distinct) + Record .zip/.mapN + Selective (.select, .branch, .choose, .when, .orElse)"]
        Scheduler["Two-phase Push-Pull Scheduler (rank 0 + rank 1..N DAG) + Expando"]
        Tooling["package:fp_signal/tooling.dart (SignalShapeGraph)"]
    end

    subgraph FlutterAdapter["package:fp_listenable (Optional Flutter Adapter)"]
        VLSub["*ValueListenable extends *Signal implements ValueListenable"]
        BVN["BatchValueNotifier extends MutableSignal implements ValueNotifier"]
    end

    subgraph Hosts["Pure-Dart Domain / CLI / Server / Test"]
        DartHost["Domain State & Custom BatchSignalNotifiable"]
        PlainExt["External Signal<T> Implementations"]
    end

    Source -->|scheduled in| Scheduler
    Combinators -->|scheduled in| Scheduler
    Ext -->|constructs| Combinators
    Tooling -->|inspects without listening| Combinators
    VLSub -->|inherits engine| Combinators
    BVN -->|inherits staging & notify| Source
    DartHost -->|implements| Source
    PlainExt -->|adapted via Expando| Scheduler
```

## Provided Types and API

All runtime API exports from `package:fp_signal/fp_signal.dart`. Pure contract interfaces (`Signal`, `WritableSignal`, `SignalBridge`, `BatchSignalNotifiable`, `SignalIdentityKeyBridge`, `SignalChoice`, `SignalLeft`, `SignalRight`, `SignalListener`, `SignalEquals`, and `package:fp_key/contract.dart` symbols) export from `package:fp_signal/contract.dart` and re-export from `package:fp_signal/fp_signal.dart`. Static shape inspection exports from `package:fp_signal/tooling.dart`.

### 1. Synchronous Time-Axis Protocol, Write Contract, and Constant Unit (`package:fp_signal/contract.dart`, `package:fp_signal/fp_signal.dart`)

`SignalListener` (`void Function()`) deliberately matches Flutter's `VoidCallback`, and `Signal<T>` mirrors the three-member read/subscription shape of `ValueListenable<T>`, allowing downstream Flutter adapters to implement both `Signal<T>` and `ValueListenable<T>` cleanly on one object instance without stub forwarding.

```dart
/// Listener callback invoked synchronously when a [Signal] notifies dependents.
typedef SignalListener = void Function();

/// Custom equality predicate for filtering redundant updates.
typedef SignalEquals<T> = bool Function(T previous, T next);

/// Synchronous time-varying value (`Time -> T`) supporting direct lookup and
/// push invalidation callbacks.
abstract interface class Signal<T> {
  /// Current value at the caller's observation point.
  T get value;

  /// Registers [listener] to be notified when the signal changes.
  void addListener(SignalListener listener);

  /// Unregisters a previously added [listener].
  void removeListener(SignalListener listener);
}

/// Write-side contract for mutable rank-0 [Signal] sources and standalone fakes.
abstract interface class WritableSignal<T> implements Signal<T> {
  set value(T next);
  Signal<T> get readOnly;
  bool get hasListeners;
  bool get isDisposed;
  void dispose();
}

/// Pure immutable constant signal (identity unit for algebraic laws).
base class ConstantSignal<T> implements Signal<T> {
  @override
  final T value;
  final String? debugLabel;

  const ConstantSignal(this.value, {this.debugLabel});

  @override
  void addListener(SignalListener listener) {}

  @override
  void removeListener(SignalListener listener) {}
}

/// Entry-point constructors for constant [Signal] instances.
abstract final class Signals {
  static Signal<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantSignal<T>(value, debugLabel: debugLabel);
}

/// Optional contract for a bridge adapter that wraps an external observable
/// source.
abstract interface class SignalBridge<T> implements Signal<T> {
  /// Opaque nominal [UniqueIdentityKey] that all covariant adapters of one source share.
  UniqueIdentityKey get sourceIdentity;

  /// Optional label used by [SignalShapeGraph] diagnostics.
  String? get debugLabel;
}

/// Projects any [Signal] onto an opaque nominal [UniqueIdentityKey].
extension SignalIdentityKeyBridge<T> on Signal<T> {
  /// Opaque nominal [UniqueIdentityKey] identifying the backing node of this signal.
  UniqueIdentityKey get identityKey;
}
```

`SignalBridge<T>` lets a platform adapter wrap one external source in several covariant views, such as `Signal<int>` and `Signal<Object?>`.
The scheduler and `SignalShapeGraph` **MUST** treat all `SignalBridge` views with the same `sourceIdentity` as one rank-0 source.
A diamond over two such views therefore attaches one upstream listener and notifies once for each change.
Using `UniqueIdentityKey` from `fp_key` guarantees an opaque nominal `Expando`-safe token by type without giving access to a writable source.
`SignalIdentityKeyBridge.identityKey` **MUST** return the identical `UniqueIdentityKey` for a `MutableSignal` and its `readOnly` view, and for covariant `SignalBridge` views sharing one `sourceIdentity`.

```dart
/// Disjoint sum value used by Selective Applicative signal combinators.
sealed class SignalChoice<TLeft, TRight> {
  const SignalChoice();

  const factory SignalChoice.left(TLeft value) = SignalLeft<TLeft, TRight>;
  const factory SignalChoice.right(TRight value) = SignalRight<TLeft, TRight>;
}

/// Left branch holding an input [value] for a selective handler.
final class SignalLeft<TLeft, TRight> extends SignalChoice<TLeft, TRight> {
  final TLeft value;

  const SignalLeft(this.value);
}

/// Right branch carrying an already settled output [value] that short-circuits
/// downstream selective handlers.
final class SignalRight<TLeft, TRight> extends SignalChoice<TLeft, TRight> {
  final TRight value;

  const SignalRight(this.value);
}
```

Both `SignalLeft` and `SignalRight` implement structural `==` and `hashCode` over their `value`.

### 2. Batch Participation Contract and `MutableSignal` (`package:fp_signal/fp_signal.dart`)

`BatchSignalNotifiable<T>` is the open rank-0 extension point of `fp_signal`.
Any `Signal<T>` implementing `BatchSignalNotifiable<T>` and calling `SignalBatch.schedule(this)` on mutation participates natively in `SignalBatch.run` batches, version-stamped memoization, diamond glitch-freedom, and `SignalShapeGraph` diagnostics without falling back to the external `Expando` adapter.
The scheduler drives a participant in two steps: `commitBatch()` commits a staged write and reports whether to notify, and `notifyBatchListeners()` dispatches the notification after every source of the wave committed. `discardStaged()` drops a staged write that did not commit when a flush aborts.
`MutableSignal<T>` is a pure-Dart `base class` implementing `BatchSignalNotifiable<T>` with synchronous listener management, `readOnly` view caching, and staged batch writes. `MutableSignal<T>` has no public unguarded `notifyListeners()`. Flutter's `BatchValueNotifier<T>` extends it and implements the `ChangeNotifier` hook as a `@protected` `notifyListeners()` that delegates to `notifyBatchListeners()`.

```dart
/// Contract for a [Signal<T>] that participates natively in [SignalBatch.run]
/// batches, version-stamped memoization, and diamond flushes.
abstract interface class BatchSignalNotifiable<T> implements Signal<T> {
  /// Monotonic revision incremented whenever a committed change alters the value.
  int get version;

  /// Optional label used by [SignalShapeGraph] diagnostics.
  String? get debugLabel;

  /// Phase 1a: commits the staged write, increments [version] when the value
  /// changes, and returns `true` only when Phase 1b must notify listeners.
  bool commitBatch();

  /// Phase 1b: dispatches notifications after every source of the wave
  /// committed.
  void notifyBatchListeners();

  /// Abort cleanup: discards an uncommitted staged write without changing
  /// [version] or notifying listeners. Implementations must not throw.
  void discardStaged();
}

/// Coordinator hook used by callers and [BatchSignalNotifiable] implementations.
abstract final class SignalBatch {
  /// True while execution is inside a [SignalBatch.run] batch.
  static bool get isBatching;

  /// Executes [fn] inside a synchronous deferred coalescing batch.
  ///
  /// Staged writes flush once in ascending topological rank order when the
  /// outermost [run] returns or throws. A throw does not roll back the staged
  /// writes. A callback that returns a [Future] throws [ArgumentError], and
  /// the outermost batch then discards its staged writes. A listener error
  /// during the flush never masks an error that [fn] threw.
  static R run<R>(R Function() fn);

  /// Schedules [notifiable] for the next rank-0 flush.
  static void schedule(BatchSignalNotifiable<Object?> notifiable);
}

/// Mutable rank-0 source [Signal] implementing [BatchSignalNotifiable<T>], skipping
/// equality checks while unobserved, supporting custom [equals], and exposing a
/// stable non-writable [readOnly] view.
base class MutableSignal<T> implements BatchSignalNotifiable<T> {
  MutableSignal(
    T initialValue, {
    SignalEquals<T>? equals,
    String? debugLabel,
  });

  /// Current value, returning the latest staged write during [SignalBatch.run].
  @override
  T get value;

  set value(T next);

  /// Stable non-writable [Signal<T>] view backed by this source.
  ///
  /// Returns the same cached wrapper instance on repeated reads. Cannot be cast
  /// back to [MutableSignal<T>] or [BatchSignalNotifiable<T>], while participating
  /// natively in [SignalBatch.run], version checks, and [SignalShapeGraph].
  Signal<T> get readOnly;

  bool get isDisposed;
  bool get hasListeners;

  @override
  int get version;

  @override
  String? get debugLabel;

  @override
  void addListener(SignalListener listener);

  @override
  void removeListener(SignalListener listener);

  @override
  bool commitBatch();

  @override
  void notifyBatchListeners();

  @override
  void discardStaged();

  /// Freezes the signal at its last committed value, discards a staged write,
  /// removes the signal from the scheduler queues, and clears its direct
  /// listeners. A downstream derived node stays attached until its own last
  /// `removeListener` call.
  void dispose();
}

/// Non-writable view backed by a [MutableSignal] that intentionally omits
/// writable and batch-coordinator interfaces. Platform adapters may extend it.
base class ReadOnlySignal<T> implements Signal<T> {
  ReadOnlySignal(MutableSignal<T> source);
}
```

### 3. Concrete Derived `Signal` Base Classes (`package:fp_signal/fp_signal.dart`)

Following `fp_di`'s `Dependency1..8`, concrete derived classes use named constructor arguments with explicit `<TIn..., TOut>` type parameters while implementing `Signal<TOut>` (erasing input types for consumers).
They carry the `base class` modifier rather than `final class`: application code cannot arbitrarily `implements` them and forge invalid scheduler ranks, while platform adapters (such as `fp_listenable`'s `MapValueListenable`) **MAY** extend them directly (`final class MapValueListenable<TIn, TOut> extends MapSignal<TIn, TOut> implements ValueListenable<TOut>`) with zero engine duplication.

```dart
/// Functor projection from one [Signal<TIn>] to [TOut].
base class MapSignal<TIn, TOut> implements Signal<TOut> {
  MapSignal({
    required Signal<TIn> source,
    required TOut Function(TIn value) transform,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });
}

/// Equality-filtering node suppressing consecutive equal values per [equals] (default `==`).
base class DistinctSignal<T> implements Signal<T> {
  DistinctSignal({
    required Signal<T> source,
    SignalEquals<T>? equals,
    String? debugLabel,
  });
}

/// 2-input combinator (`combineLatest` semantics over synchronous [Signal]s).
/// Defined symmetrically for `CombiningSignal2` through `CombiningSignal8`.
base class CombiningSignal2<TIn1, TIn2, TOut> implements Signal<TOut> {
  CombiningSignal2({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required TOut Function(TIn1 value1, TIn2 value2) combiner,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });
}

base class CombiningSignal3<TIn1, TIn2, TIn3, TOut> implements Signal<TOut> {
  CombiningSignal3({
    required Signal<TIn1> source1,
    required Signal<TIn2> source2,
    required Signal<TIn3> source3,
    required TOut Function(TIn1 value1, TIn2 value2, TIn3 value3) combiner,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });
}
// Symmetric base classes defined for CombiningSignal4 through CombiningSignal8.

/// Selective choice combinator over a [selector] yielding [SignalChoice<TLeft, TOut>].
///
/// Attaches to [onLeft] only while [selector] resolves to [SignalLeft].
base class SelectSignal<TLeft, TOut> implements Signal<TOut> {
  SelectSignal({
    required Signal<SignalChoice<TLeft, TOut>> selector,
    required Signal<TOut Function(TLeft value)> onLeft,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });
}

/// Two-way selective branch over a [selector] yielding [SignalChoice<TLeft, TRight>].
///
/// Attaches only to [onLeft] when [SignalLeft] is active, or [onRight] when [SignalRight] is active.
base class BranchSignal<TLeft, TRight, TOut> implements Signal<TOut> {
  BranchSignal({
    required Signal<SignalChoice<TLeft, TRight>> selector,
    required Signal<TOut Function(TLeft value)> onLeft,
    required Signal<TOut Function(TRight value)> onRight,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });
}

/// Boolean conditional signal attaching only to [onTrue] or [onFalse].
base class IfSignal<TOut> implements Signal<TOut> {
  IfSignal({
    required Signal<bool> condition,
    required Signal<TOut> onTrue,
    required Signal<TOut> onFalse,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });
}

/// Nullable fallback signal attaching to [fallback] only while [source] is `null`.
base class OrElseSignal<T extends Object> implements Signal<T> {
  OrElseSignal({
    required Signal<T?> source,
    required Signal<T> fallback,
    SignalEquals<T>? equals,
    String? debugLabel,
  });
}
```

### 4. Algebraic Chaining Extensions (`package:fp_signal/fp_signal.dart`)

Extensions construct `MapSignal`, `DistinctSignal`, `CombiningSignal2..8`, `SelectSignal`, `BranchSignal`, `IfSignal`, and `OrElseSignal` directly and return `Signal<TOut>`:

```dart
extension SignalAlgebra<T> on Signal<T> {
  /// Constructs a [MapSignal<T, R>] transforming each upstream value.
  Signal<R> map<R>(
    R Function(T value) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  });

  /// Constructs a [DistinctSignal<T>] suppressing equal emissions.
  Signal<T> distinct({
    SignalEquals<T>? equals,
    String? debugLabel,
  });
}

// Record tuple products (defined for arity 2 through 8, matching fp_di .zip / .mapN):
extension SignalRecord2<A, B> on (Signal<A>, Signal<B>) {
  /// Constructs a [CombiningSignal2<A, B, (A, B)>] yielding `(a, b)`.
  Signal<(A, B)> get zip;
}

extension SignalOfRecord2<A, B> on Signal<(A, B)> {
  /// Spreads any 2-tuple [Signal] into `(A, B) -> R`.
  ///
  /// When applied directly to `(a, b).zip`, fuses into a single
  /// [CombiningSignal2] (depth 1, zero tuple allocation). Otherwise wraps the
  /// tuple signal in a [MapSignal] (depth +1).
  Signal<R> mapN<R>(
    R Function(A a, B b) transform, {
    SignalEquals<R>? equals,
    String? debugLabel,
  });
}
// Symmetric extensions defined for SignalRecord3..8 and SignalOfRecord3..8.

extension SignalChoiceSelective<TLeft, TRight>
    on Signal<SignalChoice<TLeft, TRight>> {
  /// Constructs a [SelectSignal<TLeft, TRight>] applying [onLeft] only for [SignalLeft].
  Signal<TRight> select(
    Signal<TRight Function(TLeft value)> onLeft, {
    SignalEquals<TRight>? equals,
    String? debugLabel,
  });

  /// Constructs a [BranchSignal<TLeft, TRight, TOut>] selecting between [onLeft] and [onRight].
  Signal<TOut> branch<TOut>({
    required Signal<TOut Function(TLeft value)> onLeft,
    required Signal<TOut Function(TRight value)> onRight,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });
}

extension SignalBoolSelective on Signal<bool> {
  /// Constructs an [IfSignal<TOut>] selecting between [onTrue] and [onFalse].
  Signal<TOut> choose<TOut>({
    required Signal<TOut> onTrue,
    required Signal<TOut> onFalse,
    SignalEquals<TOut>? equals,
    String? debugLabel,
  });

  /// Constructs an [IfSignal<TOut?>] evaluating [onTrue] only when `this` is `true`, and yielding `null` otherwise.
  Signal<TOut?> when<TOut>(
    Signal<TOut> onTrue, {
    SignalEquals<TOut?>? equals,
    String? debugLabel,
  });
}

extension SignalNullableSelective<T extends Object> on Signal<T?> {
  /// Constructs an [OrElseSignal<T>] yielding `this` when non-null, or [fallback] otherwise.
  Signal<T> orElse(
    Signal<T> fallback, {
    SignalEquals<T>? equals,
    String? debugLabel,
  });
}
```

### 5. Static DAG Shape Tooling (`package:fp_signal/tooling.dart`)

Mirrors `DiShapeGraph` from `package:fp_di/tooling.dart` without attaching listeners or evaluating transforms.
A `ConstantSignal` without `debugLabel` **MUST** have the label `constant<Type>`, where `Type` is the runtime type of its value. The label never interpolates the value, so a shape export does not leak private data, copy a large collection, or call a throwing `toString`.
A `readOnly` view without a `debugLabel` on its signal **MUST** have the label `<Type>.readOnly`, where `Type` is the runtime type of the backing signal (for example `MutableSignal<int>.readOnly`).
A `SignalBridge` **MUST** have its `debugLabel` as its label, or its runtime type when `debugLabel` is `null`.
Unlabelled selective nodes **MUST** use default labels `select<TLeft, TOut>`, `branch<TLeft, TRight, TOut>`, `if<TOut>`, and `orElse<T>`.
For selective nodes (`SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`), `SignalShapeGraph.of` **MUST** over-approximate structure by walking every declared static input (selector or condition plus every declared branch) with zero listener attachments and zero transform evaluations. Because mutually exclusive branches stay in the static over-approximation, `hasDiamond` also reflects a static over-approximation when two branches share an upstream source. In `toMermaid()`, unconditional selector, condition, or `source` edges **SHOULD** render as solid arrows (`-->`) while conditional branch edges (`onLeft`, `onRight`, `onTrue`, `onFalse`, `fallback`) **SHOULD** render as dashed arrows (`-.->`):

```dart
/// Immutable static descriptor of one node in a composed [Signal] DAG.
final class SignalShapeNode {
  final String label;
  final int rank;
  final List<SignalShapeNode> inputs;
  final UniqueIdentityKey? identityKey;

  const SignalShapeNode({
    required this.label,
    required this.rank,
    required this.inputs,
    this.identityKey,
  });
}

/// Static dependency-graph analysis for an algebraic [Signal] root.
///
/// Inspects structure only: zero listeners attach and zero transforms execute.
final class SignalShapeGraph {
  factory SignalShapeGraph.of(Signal<Object?> root);

  SignalShapeNode get root;

  /// Leaf source nodes (`MutableSignal`, `MutableSignal.readOnly`, `BatchSignalNotifiable`, `ConstantSignal`, [SignalBridge], or external [Signal]).
  /// Covariant [SignalBridge] views with one `sourceIdentity` count as one source; [sources] keeps the first view that the walk reaches.
  ///
  /// Preserves read-only encapsulation and never unwraps `readOnly` views into their underlying writable signal.
  /// If only a `readOnly` view appears in the DAG, [sources] retains that `readOnly` instance; if both a mutable signal and its `readOnly` view appear, they count as one underlying source node across [nodeCount], [hasDiamond], [toMermaid], and [toJsonObject].
  Set<Signal<Object?>> get sources;

  /// Topological depth (0 for leaves/sources).
  int get depth;

  /// Total distinct nodes in the reachable DAG (deduplicating a mutable signal and its `readOnly` view as one node).
  int get nodeCount;

  /// True when any underlying source (including a shared backing signal of a `readOnly` view) reaches [root] through two or more distinct paths.
  bool get hasDiamond;

  /// Distinct reachable nodes in deterministic post-order (inputs before dependents), matching JSON `nodes` order and IDs.
  List<SignalShapeNode> get nodes;

  /// Exports the DAG as Mermaid `flowchart TD`.
  String toMermaid();

  /// Exports a deterministic JSON object for tests and diagnostics.
  Map<String, Object?> toJsonObject();

  /// Exports indented JSON text for tests and diagnostics.
  String toJson();
}
```

### Usage Example

```dart
// 1) Built-in MutableSignal + readOnly view + pure-Dart algebraic chaining:
final stateSignal = MutableSignal<CatalogState>(
  const CatalogState.initial(),
  debugLabel: 'catalogState',
);
final Signal<CatalogState> catalog = stateSignal.readOnly;

final selectedCategory = MapSignal<CatalogState, Category>(
  source: catalog,
  transform: (s) => s.category,
  debugLabel: 'selectedCategory',
);
final items = catalog.map((s) => s.items, debugLabel: 'items');
final query = catalog.map((s) => s.query, debugLabel: 'query');

// Diamond DAG: visibleItems recomputes at most once when selectedCategory, items, or query change.
final Signal<List<Item>> visibleItems =
    CombiningSignal3<Category, List<Item>, String, List<Item>>(
  source1: selectedCategory,
  source2: items,
  source3: query,
  combiner: filterItems,
  debugLabel: 'visibleItems',
);

final Signal<bool> isReady = (visibleItems, busySignal)
    .zip
    .mapN((list, busy) => !busy && list.isNotEmpty);

// Inspect DAG statically before adding listeners:
// SignalShapeGraph.of(visibleItems).hasDiamond == true;

// A coalescing batch updates multiple sources with 1 downstream flush:
SignalBatch.run(() {
  stateSignal.value = nextState;
  busySignal.value = false;
});
```

## Algebraic Laws

For pure, referentially transparent transforms (`f`, `g`) without external mutation of emitted values:

| Law | Equivalence | Condition / Equality Scope |
|---|---|---|
| **Functor identity** | `s.map((x) => x)` `≡` `s` | When `s` deduplicates with default `==` (same distinct value sequence and `.value`) |
| **Functor composition** | `s.map(f).map(g)` `≡` `s.map((x) => g(f(x)))` | When `g` is extensional with respect to `==` on `f`'s output (`a == b` implies `g(a) == g(b)`) |
| **Product associativity** | `((a, b).zip, c).zip` `≡` `(a, (b, c).zip).zip` | Equal modulo tuple nesting `((x, y), z)` vs `(x, (y, z))` under identical source writes |
| **Left / Right unit** | `(Signals.constant(u), a).zip.mapN((_, x) => x)` `≡` `a` | Unit constant adds zero upstream notifications or listener leaks |
| **Idempotent distinct** | `s.distinct().distinct()` `≡` `s.distinct()` | Same `SignalEquals<T>` predicate |
| **Diamond glitch-freedom** | `a` -> (`b`, `c`) -> `(b, c).zip.mapN(f)` | `f` evaluates and downstream listeners fire at most once per `a` change |
| **Batch coalescing** | `SignalBatch.run(() { x.value = x1; y.value = y1; })` | Active `(x, y).zip` observes only `(x1, y1)`, never `(x1, y0)`; a throw inside the callback does not roll back `x1` or `y1` |
| **Zero-leak purity** | Constructing `expr` without `addListener` (or after `removeListener` to 0) | Upstream listener count remains `0` |
| **Selective identity** | `x.select(Signals.constant((a) => a))` `≡` `x.map(unwrapChoice)` | Holds for pure `SignalChoice<T, T>` inputs where `unwrapChoice` extracts either branch |
| **Selective short-circuit** | `Signals.constant(SignalChoice.right(b)).select(h)` `≡` `Signals.constant(b)` | `h` attaches `0` listeners and evaluates `0` times; symmetric `SignalLeft(a)` matches `h.map((fn) => fn(a))` |
| **Selective distributivity** | `c.choose(onTrue: t, onFalse: f).map(g)` `≡` `c.choose(onTrue: t.map(g), onFalse: f.map(g))` | Holds when `g` is extensional with respect to `==` (naturality), and under canonical constant-choice distribution over `select` (`Signals.constant(choice).select(...)`) per Mokhov et al. §2.1 |
| **Branch / Choose / When / OrElse equivalence** | `x.branch(onLeft: l, onRight: r)`, `c.choose(onTrue: t, onFalse: f)`, `c.when(t)`, `n.orElse(fb)` | Equivalent to `SelectSignal` / `IfSignal` lowering with identical active-branch detachment |
| **Selective associativity** | `x.select(h).select(k)` reassociates via `DiChoice`/`SignalChoice` sum reassociation ([Mokhov et al., ICFP 2019](../../di/lifecycle/researches/selective-applicative.researches.md)) | Extensional equality of `.value` and listener emissions across random write histories |
| **Extensional Applicative parity** | `x.select(h)` / `c.choose(onTrue: t, onFalse: f)` vs `.zip.mapN` | Matches Applicative outputs on pure total inputs while inactive branches stay detached and unevaluated |
| **Zip-mapN fusion** | `(a, b).zip.mapN(f)` `≡` `CombiningSignal2(source1: a, source2: b, combiner: f)` | Holds when `f` is extensional; fused depth-1 `CombiningSignal2` skips intermediate `(A, B)` tuple `==` deduplication |

**Explicit preconditions and non-laws:** All laws assuming deduplication require `SignalEquals<T>` to be an equivalence relation (reflexive, symmetric, transitive); non-transitive tolerance predicates or `double.nan` break idempotence and functor composition. When `e1 != e2`, `s.distinct(equals: e1).distinct(equals: e2)` is not generally idempotent (`≠ s.distinct(equals: e1)`).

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
    participant A as MutableSignal (rank 0)
    participant T as Custom BatchSignalNotifiable (rank 0)
    participant S as SignalBatch Scheduler
    participant B as Left Map (rank 1)
    participant D as Right Map (rank 1)
    participant Z as CombiningSignal2 (rank 2)
    participant L as Downstream Listener

    C->>S: SignalBatch.run(depth = 1)
    C->>A: value = a1
    A->>S: SignalBatch.schedule(A) [staged]
    C->>T: write(t1)
    T->>S: SignalBatch.schedule(T) [staged]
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
        Z->>L: notifyListeners() [exactly once]
    end
```

### Selective Branch Switching (Glitch-Free)

```mermaid
sequenceDiagram
    participant C as Caller
    participant Cond as Condition (rank 0)
    participant Inactive as FalseBranchSource (rank 0, detached)
    participant S as SignalBatch Scheduler
    participant If as IfSignal (fixed rank)
    participant Old as TrueBranch (detached on switch)
    participant L as Downstream Listener

    Note over If,Old: Condition == true; only Cond and Old are attached
    C->>S: SignalBatch.run(depth = 1)
    C->>Cond: value = false
    C->>Inactive: value = v2
    C->>S: SignalBatch.run(depth = 0 -> flush)
    S->>Cond: Phase 1a: commitBatch() -> true
    S->>Inactive: Phase 1a: commitBatch() -> true (version advances)
    S->>Cond: Phase 1b: notifyBatchListeners() -> enqueue If
    S->>If: Phase 2: evaluate Condition -> switch true to false
    If->>Inactive: attach FalseBranch first (0 -> 1, reads settled v2)
    If->>Old: detach OldBranch second (1 -> 0; shared ancestors keep >= 1)
    If->>L: notifyListeners() once with settled v2
```

### Internal Push-Pull Engine Contracts

1. **Pure construction**: `ConstantSignal`, `MapSignal`, `DistinctSignal`, `CombiningSignal2..8`, `SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`, and `.map` / `.distinct` / `.zip` / `.mapN` / `.select` / `.branch` / `.choose` / `.when` / `.orElse` **MUST NOT** call `addListener` on inputs or evaluate transforms during construction.
2. **Automatic ref-counted attach/detach**: A derived node **MUST** attach listeners to its direct inputs only when its listener count transitions `0 -> 1` (cascading upward), and **MUST** remove those listeners when its count transitions `1 -> 0` (cascading upward). Each newly attached ancestor **MUST** refresh after its own parents attach. When a parent attach or a refresh throws, `addListener` **MUST** remove every edge that the call attached, in reverse order, remove the listener, and rethrow, so a retry starts from a clean detached state.
3. **Version-stamped detached memoization**: Every `BatchSignalNotifiable` and derived node tracks a monotonic integer `version`, and derived nodes record upstream versions or snapshots at last evaluation. Reading `.value` while `Detached` **MUST** validate upstream versions (for `BatchSignalNotifiable`, `readOnly` views, and derived nodes) or input snapshot values (for plain external `Signal` inputs) up to the sources, skip recomputation when unchanged, and propagate exceptions without mutating the prior cached value or leaving dirty flags stuck (when an initial evaluation throws before any cache exists, the node **MUST** remain uninitialized and retry on the next read). While `SignalBatch.isBatching` is true, detached `.value` reads **MUST** evaluate against current staged upstream values without committing staged values or input versions into cached state, preventing cache poisoning if a later write in the same batch reverts to the original committed value. Each reachable detached node **MUST** compute at most once for each outermost read, through a memo that the outermost read owns. A detached read **MUST NOT** refresh an attached derived ancestor outside the flush path: during a flush that allows pulls, it pulls the ancestor through `_pullIfStaleDuringFlush`, which marks the ancestor for notification; otherwise the ancestor keeps its committed snapshot.
4. **Two-phase topological flush, batch reads & re-entrancy**: Every node computes `rank = max(input.rank) + 1` statically from its immutable DAG inputs (`0` for `MutableSignal`, `MutableSignal.readOnly`, custom `BatchSignalNotifiable`, `ConstantSignal`, and external adapters). Inside `SignalBatch.run` (before Phase 1 begins), `MutableSignal.value` **MUST** return its latest staged value while `version` increments, downstream notifications, and attached derived recomputations defer until Phase 1 flush, and reading `.value` on an attached derived node **MUST** return its last committed cached snapshot. When `SignalBatch.schedule(notifiable)` runs outside `SignalBatch.run`, or when the outermost `SignalBatch.run` exits inside `finally`, the scheduler **MUST** execute a two-phase flush:
   - **Phase 1a (rank-0 commits)**: Call `commitBatch()` on every scheduled source, `MutableSignal` and custom `BatchSignalNotifiable` alike, before Phase 1b fires any listener, so a rank-0 listener that reads another batched source during Phase 1b sees all committed rank-0 values consistently.
   - **Phase 1b (rank-0 notifications)**: Call `notifyBatchListeners()` on each source whose `commitBatch()` returned `true`, while coalescing downstream invalidations from their notifications. Mid-flush on-demand pulls become active once Phase 1a commits complete, with the same rule for every source kind.
   - **Phase 2 (rank 1..N)**: Evaluate enqueued derived signals in ascending `rank` order so all parents settle before any child runs, evaluating and notifying each active node at most once per flush.
   - **Flush observation & re-entrancy**: Reading `.value` on an attached derived node during an active flush after Phase 1a when an upstream `version` has advanced **MUST** pull and recompute that node (and any dirty ancestors) on demand rather than returning a stale cached value. Writes scheduled via `SignalBatch.schedule` during an active flush **MUST** enqueue for the next flush wave, and a nested `SignalBatch.run` called inside a listener during an active flush **MUST** hold its writes until that inner batch finishes and merge them into the outer scheduler's next flush wave without interrupting the current rank walk. A derived node whose listener count drops to `0` during a flush **MUST** be skipped before its rank executes, and exceeding the bounded consecutive wave limit (100 waves) **MUST** throw a `StateError` after resetting scheduler state.
5. **External `Signal` adaptation**: A process-wide `Expando` adapter **MUST** wrap plain external `Signal` implementations (those not implementing `BatchSignalNotifiable`) into a shared rank-0 node for each backing identity (attaching lazily on first consumer and detaching at zero consumers). The backing identity of a `SignalBridge` is its `sourceIdentity`, and the backing identity of any other external `Signal` is the instance itself, ensuring diamonds and `SignalBatch.run` deduplication over external signals remain glitch-free without leaking memory.
6. **Zero-cost unobserved writes & equality filtering**: `MutableSignal` **MUST** check `identical` first and **MUST NOT** invoke custom `equals` or `==` during commit while `hasListeners == false` (zero attached listeners and zero active derived dependents); it still increments `version` when the committed value changes reference so detached readers observe fresh inputs. When `equals` (or `==` when `equals` is omitted) returns `true` for a recomputed derived value, the node **MUST** retain its previously cached value instance, **MUST NOT** increment `version`, and **MUST NOT** notify downstream listeners.
7. **Exception-safe batching, flush recovery & disposal**: `SignalBatch.run()` is a synchronous deferred coalescing batch, not a transaction. Nested `SignalBatch.run()` increments a depth counter and flushes inside `finally`, so the outermost batch flushes its staged writes on return or throw without rollback. When the callback throws, that error **MUST** propagate even if a listener throws during the flush. A callback that returns a `Future` **MUST** throw `ArgumentError`; when the outermost batch runs outside a flush, it then **MUST** call `discardStaged()` on its pending sources instead of committing them, and still flushes the queued derived nodes. A rejected batch that a listener starts during a flush has already queued its writes for the next wave, and those writes still commit. If `commitBatch()`, `notifyBatchListeners()`, a transform/combiner, `equals`, or a listener throws during a flush, or the re-entrant wave limit triggers, the scheduler **MUST** call `discardStaged()` on every pending and next-wave source, reset its active flush state, and clear its queues in `finally` (the `Listenable` model invariant clearing `hasStaged` on abort), so no staged value resurrects in a later batch. `MutableSignal.dispose()` sets `isDisposed` to true, discards a staged write, removes the signal from the scheduler queues, clears its direct listeners, ignores subsequent writes and `addListener` calls, and keeps `removeListener` a safe no-op; the signal keeps its last committed value. `MutableSignal.readOnly` **MUST** return a stable (cached) wrapper instance per signal that cannot be cast to `MutableSignal<T>` or `BatchSignalNotifiable<T>` while participating natively in two-phase flushes, `version` checks, and `SignalShapeGraph` (where `SignalShapeGraph.sources` **MUST NOT** unwrap `readOnly` views into writable signals).
8. **Asymptotic scaling contracts**:
   - `_ListenerList` stores a single listener inline with zero collection allocation (`O(1)` add, remove, and dispatch) and promotes lazily to an insertion-ordered `LinkedHashMap<SignalListener, int>` so wide fan-out add, remove, and notification dispatch remain `O(L)` rather than `O(L^2)`.
   - The `_Scheduler` wave queue uses a binary min-heap (`_dirtyHeap`) over dirty derived nodes sorted by static `rank` with `_enqueued` deduplication, avoiding `O(R^2)` linear rank scans on deep or dense graphs (`O(R log R)` per wave).
   - Phase 2 flush recomputes each dequeued node locally against its settled parents (`_recomputeIfStale`) without recursive ancestor walks (`O(V + E)`).
   - Mid-flush pulls (`_pullIfStaleDuringFlush`) and detached multi-hop validation (`_ensureFreshDetached`) stamp traversal epochs (`_pullVisitEpoch`, `_detachedVisitEpoch`) on visited nodes so shared diamond paths evaluate in `O(V + E)` time instead of exponential `O(2^D)`.
   - Detached reads inside a batch share one memo for each outermost read, so a detached diamond of `D` layers computes `D` nodes instead of `O(2^D)`. Nested detached reads outside a batch reuse the visit epoch of the outermost read and return the validated cache in `O(1)`.
   - `SignalShapeGraph.of` memoizes visited nodes by backing identity and computes path counts iteratively in reverse post-order (`O(V + E)`).
   - Attach, detach, detached validation, batch reads, mid-flush pulls, and `SignalShapeGraph.of` use explicit stacks instead of recursion, so a chain of 10,000 hops does not overflow the call stack.
   - `(a, b, ...).zip.mapN(f)` fuses directly into a single `CombiningSignal2..8` without an intermediate tuple `MapSignal` node, and Phase 2 propagation evaluates unexposed single-consumer `MapSignal` / `DistinctSignal` chains in a flat in-place loop without heap churn when no lower-rank node is pending in `_dirtyHeap`.
9. **Selective Applicative branching & active-branch lifecycle**: `SelectSignal`, `BranchSignal`, `IfSignal`, and `OrElseSignal` compute their static `rank` across all declared static inputs (`max(allStaticInputs.rank) + 1`), keeping `rank` invariant across runtime branch switches, while managing upstream listeners dynamically for only the selector/condition and currently active branch:
   - **Initial `0 -> 1` attach (including inside `SignalBatch.run`)**: Attach first to the selector or condition (and refresh it if attached for the first time), read its settled value (or staged value when `SignalBatch.isBatching` is true) to determine the active branch slot (`none`, `branch1`, or `branch2`), and attach only to that active branch (skipping `ConstantSignal` and any branch sharing the same backing identity as the selector or condition). When attached inside `SignalBatch.run` (`lastVersions[0] == -1`), Phase 2 flush **MUST** re-validate the active branch slot against the committed wave values so transient write-and-revert sequences or rejected `Future` batches never leave the wrong branch attached. If attaching or evaluating throws, unwind every edge attached by that call in reverse order and restore the node to `Detached`.
   - **Glitch-free branch switch (`Phase 2` or two-stage mid-flush pull)**: Mid-flush pulls on an attached selective node **MUST** run in two stages: pull the selector or condition first, read its settled value to identify the target branch, and pull or attach only that target branch (never pulling an inactive branch even if another downstream listener attaches it elsewhere). When the selector or condition flips to a different active branch slot, attach to the new active branch **before** detaching the previous active branch so shared ancestors transition `1 -> 2 -> 1` without a transient `0` drop, evaluate the new active branch against the current wave's settled values, and only then detach the previous active branch (skipping detach when the previous branch shares a backing identity with the selector/condition or new branch). On a single-branch evaluation update without a slot change, recompute using the already-attached active branch.
   - **Exception isolation during switch**: If attaching or evaluating the newly selected branch throws during a branch switch, unwind any edges attached for the new branch, preserve the prior active branch subscription and prior valid cached value, and rethrow so the scheduler performs its normal `finally` abort cleanup. If detaching an old external branch during `removeListener` throws after the new branch committed, isolate the failure without corrupting the newly committed active slot.
   - **Full `1 -> 0` detach**: Detach the currently active branch (when distinct and attached) and the selector/condition, clearing active-branch tracking state.
   - **Short-circuiting detached `.value` reads (outside and inside batches)**: Validate and read the selector or condition first, then validate and read only the selected active branch without validating or evaluating inactive branches; inside `SignalBatch.run`, `_evaluateDetachedInBatch` **MUST** evaluate only the selector/condition and the selected branch into the outermost batch memo. Record the active branch slot alongside its version or snapshot and recompute whenever `activeSlot` changes even if the newly selected branch's `version` equals its previous stored value.
   - **Iterative stack safety**: Attach, detach, detached validation, batch reads, mid-flush pulls, and `SignalShapeGraph.of` traverse selective nodes using explicit stacks so a 10,000-hop selective chain never overflows the call stack.

### Performance Cost Bounds and Reproducible Runs

- **Cost-bound regression suite**: Mirroring `fp_di`'s `shape_cost_test.dart` and `module_test.dart` `initialize cost` group, [cost_test.dart](../../../packages/fp_signal/test/quality/cost_test.dart) asserts generous 1-second `Stopwatch` upper bounds across 14 fixed workloads while printing per-workload elapsed milliseconds: `construct.chain_10000`, `lifecycle.fanout_1000`, `lifecycle.chain_1000`, `propagate.chain_1000`, `propagate.fanout_1000`, `propagate.selector_fanout_1000_hit_1`, `propagate.diamond_100_layers` (detached and attached), `propagate.dense_ranks_200`, `batch.multi_source_100`, `batch.coalesce_noop_1000`, `read.attached_1000000`, `read.detached_10hop_100000`, `shape.diamond_100_layers`, and `deep.chain_10000` (detached read, batch read, attach, write, detach, and shape inspection on a 10,000-hop chain).
- **Sequential measurement and curated snapshot**: Reproducible runs execute `dart run agents/scripts/test_core.dart packages/fp_signal/test/quality/cost_test.dart --concurrency=1 --reporter=expanded` across fresh sequential Dart VMs. Curated median and min-max snapshots live in [performance.md](../../../packages/fp_signal/doc/performance.md); reported timings describe the recorded machine and SDK rather than a production latency target.

## Constraints & Trade-offs

- **Pure-Dart `base class` hierarchy for zero-duplication adapters**: Making `ConstantSignal`, `MutableSignal`, `MapSignal`, `DistinctSignal`, `CombiningSignal2..8`, `SelectSignal`, `BranchSignal`, `IfSignal`, and `OrElseSignal` `base` classes with `SignalListener = void Function()` lets `fp_listenable` implement `ValueListenable<T>` and `ValueNotifier<T>` by direct inheritance (`extends *Signal implements ValueListenable`) without duplicating the push-pull scheduler, version tracking, or ref-counting logic, while preserving rank encapsulation against unauthorized `implements`.
- **Static Selective Applicative over ambient dynamic tracking or monadic `flatMap`**: Omitting monadic runtime dependency switching (`flatMap` or implicit `.value` read tracking) keeps the dependency graph statically bounded with fixed topological ranks and `SignalShapeGraph` over-approximation, while Selective Applicative (`SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`) enables short-circuiting inactive-branch detachment without Dart tuple-plumbing overhead (`Arrow`). Because a failed branch switch unwinds the new branch subscription to keep the prior branch alive, fixes inside the unwound branch will not notify the selective node until the selector/condition or retained branch updates. Also, Dart closures allocated inside `.map` carry reference equality for `==`, so `Signal<TOut Function(TLeft)>` handlers in `SelectSignal`/`BranchSignal` rely on the downstream node's output `equals` to suppress redundant notifications (prefer `IfSignal` / `OrElseSignal` / `.choose` / `.when` / `.orElse` when no input payload closure is needed).
- **Sibling pure-Dart core boundary**: Keeping `fp_signal` free of Flutter and `fp_di` preserves the same core/adapter symmetry established between `fp_di` and `fp_di_flutter`.

## Verification

Every criterion in [requirements.md](requirements.md#verification) binds to automated checks covering `fp_signal` following [Test specification](../../verification/test/spec.md) and [Formal verification](../../verification/formal/spec.md):

- <a id="v-t-rt-sg-001"></a>**V-T-RT-SG-001** — `[test]` Algebraic law property suite
  - **Layer:** unit + property (`temporal_prop`, Dart VM)
  - **Target:** `ConstantSignal`, `MutableSignal`, `MapSignal`, `DistinctSignal`, `CombiningSignal2..8`, and `map` / `distinct` / `zip` / `mapN`
  - **Files:** `packages/fp_signal/test/pbt/laws_test.dart`
  - **Pass:** generated pure DAGs and random write histories satisfy functor identity, functor composition, product associativity (arity 2..8), left/right unit, and idempotent `distinct`.
- <a id="v-t-rt-sg-002"></a>**V-T-RT-SG-002** — `[test]` Zero-cost construction, auto attach/detach, `readOnly` encapsulation, and `MutableSignal` disposal
  - **Layer:** unit (Dart VM)
  - **Target:** derived graph listener lifecycle, `MutableSignal.readOnly`, and `MutableSignal.dispose()`
  - **Files:** `packages/fp_signal/test/unit/lifecycle_test.dart`, `packages/fp_signal/test/quality/regression_test.dart` (attach rollback)
  - **Pass:** upstream listener count stays `0` on construction, transitions `0 -> 1` on first downstream listener, returns to `0` on last removal, re-attaches cleanly, returns a stable cached `readOnly` instance (`identical(s.readOnly, s.readOnly)`), rejects `s.readOnly is MutableSignal` and `s.readOnly is BatchSignalNotifiable`, ignores writes/`addListener` after `dispose()`, and keeps `removeListener` safe.
- <a id="v-t-rt-sg-003"></a>**V-T-RT-SG-003** — `[test]` Version-stamped memoization, equality skip, and error isolation
  - **Layer:** unit (Dart VM)
  - **Target:** attached/detached `.value` caching, custom `SignalEquals`, transform exception recovery
  - **Files:** `packages/fp_signal/test/unit/memoization_test.dart`
  - **Pass:** repeated attached/detached reads (including multi-hop detached chains) increment transform call count at most once per version change; equal outputs emit `0` downstream notifications and retain the previously cached value instance (`identical`); unobserved writes invoke custom `equals` `0` times; thrown transform errors propagate without corrupting prior cache, and initial-read throws leave the node uninitialized for subsequent retry.
- <a id="v-t-rt-sg-004"></a>**V-T-RT-SG-004** — `[test]` Diamond glitch-freedom, custom `BatchSignalNotifiable`, external adaptation, and `SignalBatch.run()` recovery
  - **Layer:** unit + fuzz (`temporal_prop`, Dart VM)
  - **Target:** two-phase rank-ordered scheduler, custom `BatchSignalNotifiable` + `SignalBatch.schedule`, external `Signal` `Expando`, `SignalBatch.run()` staged reads, detached non-poisoning, mid-flush consistency, nested re-entrant batches, wave limit guard, and exception recovery
  - **Files:** `packages/fp_signal/test/unit/diamond_batch_test.dart`, `packages/fp_signal/test/quality/regression_test.dart` (two-phase custom sources, abort cleanup, error masking, async rejection, detached reads mid-flush, and `SignalBridge` identity)
  - **Pass:** generated and fixed diamond graphs expose staged writes via `.value` inside `SignalBatch.run()`, keep attached derived nodes on committed snapshots until flush, do not poison detached caches across `1 -> 2 -> 1` writes, execute Phase 1a commits before Phase 1b notifications, evaluate derived nodes and invoke listeners at most once per wave, pull on demand when read mid-flush, merge nested `SignalBatch.run` writes into the next wave, skip nodes detached mid-flush, throw `StateError` past 100 re-entrant waves, and recover scheduler state cleanly after exceptions.
- <a id="v-t-rt-sg-005"></a>**V-T-RT-SG-005** — `[test]` Static `SignalShapeGraph` inspection
  - **Layer:** unit (Dart VM)
  - **Target:** `SignalShapeGraph.of`, `sources`, `depth`, `nodeCount`, `hasDiamond`, `nodes`, `toMermaid`, `toJsonObject`, `toJson`
  - **Files:** `packages/fp_signal/test/unit/shape_graph_test.dart`, `packages/fp_signal/test/quality/regression_test.dart` (constant, `readOnly`, and `SignalBridge` labels)
  - **Pass:** shape metadata and JSON/Mermaid exports match expected topology with `0` transform calls and `0` upstream listener attachments, `sources` never unwraps `readOnly` views, and graphs mixing a `MutableSignal` and its `readOnly` view deduplicate them across `nodeCount` / `hasDiamond` / exports.
- <a id="v-t-rt-sg-006"></a>**V-T-RT-SG-006** — `[test]` Stateful model-based property suite (`temporal_prop`)
  - **Layer:** stateful property (`temporal_prop`, Dart VM)
  - **Target:** interleaved lifecycle, batching, coalescing, mid-flush pulls, re-entrancy, disposal, and static shape over generated signal DAGs
  - **Files:** `packages/fp_signal/test/pbt/stateful_property_test.dart`
  - **Pass:** all generated command sequences satisfy reference-model equivalence, at-most-once evaluation/notification per wave, exact listener ref-counting, and all coverage floors.
- <a id="v-t-rt-sg-007"></a>**V-T-RT-SG-007** — `[test]` Pure-Dart formal model verification (`Listenable`)
  - **Layer:** formal (`temporal_prop`)
  - **Target:** two-phase rank-ordered scheduler, Phase 1a/1b commit-before-notify, attach/detach lifecycle, detached multi-hop memoization, mid-flush pull, next-wave promotion, and flush abort cleanup
  - **Files:** `verification/test/tla_port_listenable_test.dart`
  - **Pass:** all conforming, progress, witness, and negative-control scenarios pass under `dart run agents/scripts/test_core.dart verification/test/tla_port_listenable_test.dart`.
- <a id="v-t-rt-sg-008"></a>**V-T-RT-SG-008** — `[test]` Cost-bound scaling suite and sequential performance fixtures
  - **Layer:** cost-bound unit (Dart VM)
  - **Target:** `_ListenerList`, binary min-heap rank scheduler, Phase 2 local recomputation, epoch-guarded mid-flush and detached diamond traversal, and `SignalShapeGraph.of`
  - **Files:** `packages/fp_signal/test/quality/cost_test.dart`, `packages/fp_signal/test/quality/regression_test.dart` (detached batch diamond and deep chain)
  - **Pass:** every one of the 14 fixtures in `cost_test.dart` completes under `1s` with exact evaluation, notification, and listener counts and prints elapsed milliseconds under sequential `--concurrency=1 --reporter=expanded` execution.
- <a id="v-l-rt-sg-001"></a>**V-L-RT-SG-001** — `[lint]` Spec validation, pure-Dart dependency check, vocabulary check, and Dart static analysis
  - **Layer:** lint + static-analysis
  - **Target:** `specs/signal/core` and `packages/fp_signal`
  - **Pass:** `dart run agents/scripts/validate_specs.dart --final specs/signal/core`, `dart run agents/scripts/check_vocabulary.dart --prose`, zero `package:flutter/*` dependencies/imports in `packages/fp_signal`, and `dart analyze` exit `0` with zero warnings or issues.
- <a id="v-t-rt-sg-009"></a>**V-T-RT-SG-009** — `[test]` Selective Applicative laws, active-branch lifecycle, glitch-free switching, and static shape over-approximation
  - **Layer:** unit + property + formal (`temporal_prop`, Dart VM)
  - **Target:** `SignalChoice`, `SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal`, `.select` / `.branch` / `.choose` / `.when` / `.orElse`, active-branch-only attach/detach, `SignalBatch.run` attach reconciliation, two-stage mid-flush pull, attach-new-before-detach-old switching, exception rollback on failed branch switch, short-circuiting detached reads, `SignalShapeGraph`, and `Listenable` selective model scenarios
  - **Files:** `packages/fp_signal/test/pbt/laws_test.dart`, `packages/fp_signal/test/unit/selective_test.dart`, `packages/fp_signal/test/pbt/stateful_property_test.dart`, `packages/fp_signal/test/unit/shape_graph_test.dart`, `packages/fp_signal/test/quality/cost_test.dart`, `verification/test/tla_port_listenable_test.dart`
  - **Pass:** Selective laws (including distributivity) hold across generated histories; inactive branches retain `0` upstream listeners and `0` transform evaluations; shared ancestors stay continuously attached across switches; two-stage mid-flush pulls ignore externally attached inactive branches; batched attaches reconcile reverted or rejected batches cleanly; detached batch reads short-circuit; failed branch switches retain the prior active branch and cache cleanly; 10,000-hop selective chains pass without stack overflow; `SignalShapeGraph.of` over-approximates all declared branches with `0` listener attachments; and `Listenable` selective model scenarios pass.
