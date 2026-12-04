---
type: spec
title: "Algebraic ValueListenable Composition — Design"
description: "Standalone fp_listenable package design aligned with fp_di algebraic conventions, generalized to Flutter ValueListenable."
tags: [runtime, listenable, algebra, flutter]
depends_on: ["specs/architecture/spec.md", "specs/verification/test/spec.md"]
---

# Algebraic ValueListenable Composition — Design

[Requirements](requirements.md) · [Decision log](log.md)

Architecture: [Project architecture](../../architecture/spec.md).

## Overview

This topic specifies `fp_listenable`, a standalone Flutter package inside the `fp_di_workspace` monorepo satisfying [requirements.md](requirements.md).
Following `fp_di` conventions (`Dependency`, `.map`, record `.zip` / `.mapN`, static `ShapeGraph`, property-tested laws), `fp_listenable` models derived synchronous observables as pure immutable `ValueListenable<T>` expressions backed by a hidden rank-ordered push-pull engine.
The package introduces zero custom reactive view abstraction above Flutter's `ValueListenable<T>`: every `BatchValueNotifier`, `readOnly` view, concrete `*ValueListenable`, and combinator output is a standard `ValueListenable<T>`, while hosts can also implement `BatchValueNotifiable<T>` to customize batch staging and flush behavior.

## Conventions Shared with fp_di

| Concept | `fp_di` (`Dependency`) | `fp_listenable` (`ValueListenable`) |
|---|---|---|
| **Core abstraction** | `Dependency<R>` (immutable recipe, carries output `<R>`) | `ValueListenable<TOut>` (immutable derived expression, carries output `<TOut>`, inert until observed) |
| **Type-first constructors** | `Dependency1<A, R>` .. `Dependency8` (`extends Dependency<R>`, named args) | `MapValueListenable<TIn, TOut>`, `DistinctValueListenable<T>`, `CombiningValueListenable2..8<..., TOut>` (`implements ValueListenable<TOut>`, named args) |
| **Mutable / Extensible Source** | `Component<T>` / `Component.value` | `BatchValueNotifier<T>` (`ValueNotifier<T>`) + `BatchValueNotifiable<T>` protocol (`ListenableBatch.run`, `ListenableBatch.schedule`) |
| **Unit / Constant** | `Dependency(create: () => x)` / `Component.value` | `ConstantValueListenable<T>` / `ValueListenables.constant(x)` |
| **Functor** | `dep.map(f)` | `listenable.map(f, equals:, debugLabel:)` (shortcut for `MapValueListenable`) |
| **Deduplication** | Explicit scope phase transitions | `listenable.distinct(equals:, debugLabel:)` (shortcut for `DistinctValueListenable`) |
| **Applicative product** | `(d1, d2).zip.mapN((a, b) => ...)` (2..8) | `(v1, v2).zip.mapN((a, b) => ...)` (2..8, shortcut for `CombiningValueListenable2..8`) |
| **API boundary** | Functional chaining for algebra; named args for `Component` / `Module` / `Scope` | Functional chaining for `map` / `zip` / `mapN` / `distinct`; named args for `*ValueListenable`, `BatchValueNotifier`, `ValueListenableSelector` |
| **Static graph tooling** | `package:fp_di/tooling.dart` `ShapeGraph.of(module)` (`toMermaid`, `toJsonObject`, `toJson`) | `package:fp_listenable/tooling.dart` `ValueGraphShape.of(root)` (`sources`, `depth`, `hasDiamond`, `toMermaid`, `toJsonObject`, `toJson`) |
| **Law verification** | `laws_test.dart` (`kiri_check` property tests) | Algebraic law property tests in `fp_listenable` |

## Context & Boundaries

Package placement within `fp_di_workspace`:
- `packages/fp_listenable/` **MUST** depend only on the Flutter SDK (`package:flutter/foundation.dart`, `package:flutter/widgets.dart`) and **MUST NOT** depend on `fp_di`, `fp_di_flutter`, or any application-specific library.
- `packages/fp_di/` remains pure Dart and **MUST NOT** depend on `fp_listenable`.
- `fp_di_flutter` (`ScopeProvider.listenable`), Flutter widgets (`ValueListenableBuilder`, `ValueListenableSelector`), and external host abstractions (wrapping `BatchValueNotifier.readOnly` or implementing `BatchValueNotifiable`) consume standard `ValueListenable<T>` directly.

```mermaid
flowchart LR
    subgraph Lib["package:fp_listenable"]
        Source["BatchValueNotifier / BatchValueNotifiable / ListenableBatch"]
        Unit["ConstantValueListenable / ValueEquals"]
        Classes["MapValueListenable / DistinctValueListenable / CombiningValueListenable2..8"]
        Ext["ValueListenableAlgebra (.map, .distinct) + Record .zip / .mapN"]
        Core["Two-phase Push-Pull Scheduler (rank 0 BatchValueNotifiable + rank 1..N DAG) + Expando"]
        Selector["ValueListenableSelector"]
        Tooling["package:fp_listenable/tooling.dart (ValueGraphShape)"]
    end

    subgraph FlutterSDK["Flutter SDK (foundation + widgets)"]
        VN["ValueListenable / ValueNotifier"]
        VLB["ValueListenableBuilder"]
    end

    subgraph Hosts["Apps, Host Emitters & fp_di_flutter"]
        HostEmitter["Custom BatchValueNotifiable / BatchValueNotifier.readOnly"]
        ScopeProv["ScopeProvider.listenable"]
    end

    Source -->|scheduled in| Core
    Classes -->|scheduled in| Core
    Ext -->|constructs| Classes
    Tooling -->|inspects without listening| Classes
    Classes -->|implements| VN
    Source -->|implements| VN
    HostEmitter -->|implements| Source
    VN -->|injected into| VLB
    VN -->|injected into| Selector
    VN -->|injected into| ScopeProv
```

## Provided Types and API

All runtime API exports from `package:fp_listenable/fp_listenable.dart`. Static shape inspection exports from `package:fp_listenable/tooling.dart`.

### 1. Equality and Constant Unit (`package:fp_listenable/fp_listenable.dart`)

```dart
/// Custom equality predicate for filtering redundant updates.
typedef ValueEquals<T> = bool Function(T previous, T next);

/// Pure immutable constant observable (identity unit for algebraic laws).
final class ConstantValueListenable<T> implements ValueListenable<T> {
  @override
  final T value;
  final String? debugLabel;

  const ConstantValueListenable(this.value, {this.debugLabel});

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Entry-point constructors for constant [ValueListenable] instances.
abstract final class ValueListenables {
  static ValueListenable<T> constant<T>(T value, {String? debugLabel}) =>
      ConstantValueListenable<T>(value, debugLabel: debugLabel);
}
```

### 2. Batch Participation Contract and `BatchValueNotifier` (`package:fp_listenable/fp_listenable.dart`)

`BatchValueNotifiable<T>` is the open rank-0 extension point of `fp_listenable`. Any `ValueListenable<T>` implementing `BatchValueNotifiable<T>` and calling `ListenableBatch.schedule(this)` on mutation participates natively in `ListenableBatch.run` transactions, version-stamped memoization, diamond glitch-freedom, and `ValueGraphShape` diagnostics without falling back to the external `Expando` adapter.
Hosts with custom batching, coalescing, async-stream mirroring, or equality skipping semantics (such as application state emitters) can implement `BatchValueNotifiable<T>` directly, or delegate to `BatchValueNotifier<T>` and expose `readOnly`.

```dart
/// Contract for a [ValueListenable<T>] that participates natively in
/// [ListenableBatch.run] transactions, version-stamped memoization, and diamond flushes.
abstract interface class BatchValueNotifiable<T>
    implements ValueListenable<T> {
  /// Monotonic revision incremented whenever a committed change alters the value.
  int get version;

  /// Optional label used by [ValueGraphShape] diagnostics.
  String? get debugLabel;

  /// Commits staged updates and notifies registered listeners when the active
  /// [ListenableBatch.run] coordinator executes phase-1 (rank-0) flush.
  void flushBatch();
}

/// Coordinator hook used by callers and [BatchValueNotifiable] implementations.
abstract final class ListenableBatch {
  /// True while execution is inside a [ListenableBatch.run] transaction.
  static bool get isBatching;

  /// Executes [fn] inside an atomic reactive transaction.
  ///
  /// Downstream attached nodes and listeners defer evaluation and flush once in
  /// ascending topological rank order when the outermost [run] returns or throws.
  static R run<R>(R Function() fn);

  /// Schedules [notifiable] for the next rank-0 flush.
  ///
  /// Inside [ListenableBatch.run], queues [notifiable] until the outermost batch exits.
  /// Outside [ListenableBatch.run], immediately runs a scoped two-phase flush (phase 1
  /// commits [notifiable], phase 2 recomputes downstream derived nodes once in
  /// topological rank order).
  static void schedule(BatchValueNotifiable<Object?> notifiable);
}

/// Flutter [ValueNotifier]-compatible mutable source that implements
/// [BatchValueNotifiable<T>], skips equality checks while unobserved, supports
/// custom [equals], and exposes a non-writable [readOnly] view.
class BatchValueNotifier<T>
    with ChangeNotifier
    implements ValueNotifier<T>, BatchValueNotifiable<T> {
  BatchValueNotifier(
    T initialValue, {
    ValueEquals<T>? equals,
    String? debugLabel,
  });

  /// Current value, returning the latest staged write during [ListenableBatch.run].
  @override
  T get value;

  @override
  set value(T next);

  /// Stable non-writable native [ValueListenable<T>] view backed by this notifier.
  ///
  /// Returns the same cached wrapper instance on repeated reads. Cannot be cast
  /// back to [BatchValueNotifier<T>] or [BatchValueNotifiable<T>], while
  /// participating natively in [ListenableBatch.run], version checks, and [ValueGraphShape].
  ValueListenable<T> get readOnly;

  bool get isDisposed;

  @override
  int get version;

  @override
  String? get debugLabel;

  @override
  void flushBatch();

  @override
  void dispose();
}
```

### 3. Concrete Derived ValueListenable Classes (`package:fp_listenable/fp_listenable.dart`)

Following `fp_di`'s `Dependency1..8`, concrete derived classes use named constructor arguments with explicit `<TIn..., TOut>` type parameters while implementing `ValueListenable<TOut>` (erasing input types for consumers).
They carry the `*ValueListenable` suffix rather than `*ValueNotifier` because derived outputs are strictly read-only (`ValueListenable` exposes no `set value`).

```dart
/// Functor projection from one [ValueListenable<TIn>] to [TOut].
final class MapValueListenable<TIn, TOut> implements ValueListenable<TOut> {
  MapValueListenable({
    required ValueListenable<TIn> source,
    required TOut Function(TIn value) transform,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  });
}

/// Equality-filtering node suppressing consecutive equal values per [equals] (default `==`).
final class DistinctValueListenable<T> implements ValueListenable<T> {
  DistinctValueListenable({
    required ValueListenable<T> source,
    ValueEquals<T>? equals,
    String? debugLabel,
  });
}

/// 2-input combinator (`combineLatest` semantics over synchronous [ValueListenable]s).
/// Defined symmetrically for `CombiningValueListenable2` through `CombiningValueListenable8`.
final class CombiningValueListenable2<TIn1, TIn2, TOut>
    implements ValueListenable<TOut> {
  CombiningValueListenable2({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required TOut Function(TIn1 value1, TIn2 value2) combiner,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  });
}

final class CombiningValueListenable3<TIn1, TIn2, TIn3, TOut>
    implements ValueListenable<TOut> {
  CombiningValueListenable3({
    required ValueListenable<TIn1> source1,
    required ValueListenable<TIn2> source2,
    required ValueListenable<TIn3> source3,
    required TOut Function(TIn1 value1, TIn2 value2, TIn3 value3) combiner,
    ValueEquals<TOut>? equals,
    String? debugLabel,
  });
}
// Symmetric classes defined for CombiningValueListenable4 through CombiningValueListenable8.
```

### 4. Algebraic Chaining Extensions (`package:fp_listenable/fp_listenable.dart`)

Extensions construct `MapValueListenable`, `DistinctValueListenable`, and `CombiningValueListenable2..8` directly and return `ValueListenable<TOut>`:

```dart
extension ValueListenableAlgebra<T> on ValueListenable<T> {
  /// Constructs a [MapValueListenable<T, R>] transforming each upstream value.
  ValueListenable<R> map<R>(
    R Function(T value) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  });

  /// Constructs a [DistinctValueListenable<T>] suppressing equal emissions.
  ValueListenable<T> distinct({
    ValueEquals<T>? equals,
    String? debugLabel,
  });
}

// Record tuple products (defined for arity 2 through 8, matching fp_di .zip / .mapN):
extension ValueListenableRecord2<A, B>
    on (ValueListenable<A>, ValueListenable<B>) {
  /// Constructs a [CombiningValueListenable2<A, B, (A, B)>] yielding `(a, b)`.
  ValueListenable<(A, B)> get zip;
}

extension ValueListenableOfRecord2<A, B> on ValueListenable<(A, B)> {
  /// Spreads any 2-tuple [ValueListenable] into `(A, B) -> R` via [MapValueListenable].
  ///
  /// Chaining `(a, b).zip.mapN(f)` creates a [CombiningValueListenable2] followed by
  /// a [MapValueListenable] (depth 2). Construct [CombiningValueListenable2] directly
  /// when a single fused node is desired.
  ValueListenable<R> mapN<R>(
    R Function(A a, B b) transform, {
    ValueEquals<R>? equals,
    String? debugLabel,
  });
}
// Symmetric extensions defined for ValueListenableRecord3..8 and ValueListenableOfRecord3..8.
```

### 5. Static DAG Shape Tooling (`package:fp_listenable/tooling.dart`)

Mirrors `ShapeGraph` from `package:fp_di/tooling.dart` without attaching listeners or evaluating transforms:

```dart
/// Immutable static descriptor of one node in a composed [ValueListenable] DAG.
final class ValueGraphNode {
  final String label;
  final int rank;
  final List<ValueGraphNode> inputs;

  const ValueGraphNode({
    required this.label,
    required this.rank,
    required this.inputs,
  });
}

/// Static dependency-graph analysis for an algebraic [ValueListenable] root.
///
/// Inspects structure only: zero listeners attach and zero transforms execute.
final class ValueGraphShape {
  factory ValueGraphShape.of(ValueListenable<Object?> root);

  ValueGraphNode get root;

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
// ValueGraphShape.of(visibleItems).hasDiamond == true;

// Atomic batch updates multiple sources with 1 downstream flush:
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
  T get value => _hasStaged ? _staged as T : _committed;

  void write(T next) {
    if (_disposed) return;
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this); // Commits in phase 1 of batch or immediate flush
  }

  @override
  void flushBatch() {
    if (_disposed || !_hasStaged) return;
    final next = _staged as T;
    _staged = null;
    _hasStaged = false;
    if (identical(_committed, next)) return;
    if (hasListeners && _committed == next) return;
    _committed = next;
    _version++;
    notifyListeners();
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
| **Batch atomicity** | `ListenableBatch.run(() { x.value = x1; y.value = y1; })` | Active `(x, y).zip` observes only `(x1, y1)`, never `(x1, y0)` |
| **Zero-leak purity** | Constructing `expr` without `addListener` (or after `removeListener` to 0) | Upstream listener count remains `0` |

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
    participant S as ListenableBatch Scheduler
    participant B as Left Map (rank 1)
    participant D as Right Map (rank 1)
    participant Z as CombiningValueListenable2 (rank 2)
    participant W as Widget Listener

    C->>S: ListenableBatch.run(depth = 1)
    C->>A: value = a1
    A->>S: ListenableBatch.schedule(A) [staged]
    C->>T: write(idle)
    T->>S: ListenableBatch.schedule(T) [staged]
    Note over S: Inside ListenableBatch.run; zero flushes or recomputations yet
    C->>S: ListenableBatch.run(depth = 0 -> two-phase flush)
    S->>A: Phase 1 (rank 0): flushBatch() -> enqueue B, D
    S->>T: Phase 1 (rank 0): flushBatch() -> notify rank-0 listeners
    S->>B: Phase 2 (rank 1): recompute -> enqueue Z (rank 2)
    S->>D: Phase 2 (rank 1): recompute -> Z already enqueued
    S->>Z: Phase 2 (rank 2): recompute ONCE with (b1, d1)
    alt Z output unchanged (equals/==)
        Z-->>S: suppress notification
    else Z output changed
        Z->>W: notifyListeners() [exactly once]
    end
```

### Internal Push-Pull Engine Contracts

1. **Pure construction**: `ConstantValueListenable`, `MapValueListenable`, `DistinctValueListenable`, `CombiningValueListenable2..8`, and `.map` / `.distinct` / `.zip` / `.mapN` **MUST NOT** call `addListener` on inputs or evaluate transforms during construction.
2. **Automatic ref-counted attach/detach**: A derived node **MUST** attach listeners to its direct inputs only when its listener count transitions `0 -> 1` (recursing upward), and **MUST** remove those listeners when its count transitions `1 -> 0` (cascading upward).
3. **Version-stamped detached memoization**: Every `BatchValueNotifiable` and derived node tracks a monotonic integer `version`, and derived nodes record upstream versions or snapshots at last evaluation. Reading `.value` while `Detached` **MUST** recursively validate upstream versions (for `BatchValueNotifiable`, `readOnly` views, and derived nodes) or input snapshot values (for external `ValueListenable` inputs) up to the sources, skip recomputation when unchanged, and propagate exceptions without mutating the prior cached value or leaving dirty flags stuck (when an initial evaluation throws before any cache exists, the node **MUST** remain uninitialized and retry on the next read). While `ListenableBatch.isBatching` is true, detached `.value` reads **MUST** evaluate against current staged upstream values without committing staged values or input versions to `_cachedValue`, preventing cache poisoning if a later write in the same batch reverts to the original committed value.
4. **Two-phase topological flush, batch reads & re-entrancy**: Every node computes `rank = max(input.rank) + 1` statically from its immutable DAG inputs (`0` for `BatchValueNotifier`, `BatchValueNotifier.readOnly`, custom `BatchValueNotifiable`, `ConstantValueListenable`, and external adapters). Inside `ListenableBatch.run` (before Phase 1 `flushBatch()` begins), `BatchValueNotifier.value` **MUST** return its latest staged value while `version` increments, downstream notifications, and attached derived recomputations defer until Phase 1 `flushBatch()`, and reading `.value` on an attached derived node **MUST** return its last committed cached snapshot. When `ListenableBatch.schedule(notifiable)` runs outside `ListenableBatch.run`, or when the outermost `ListenableBatch.run` exits inside `finally`, the scheduler **MUST** execute a two-phase flush:
   - **Phase 1 (rank 0)**: Commit staged values on built-in `BatchValueNotifier` instances before firing their Phase-1 listeners, and invoke `flushBatch()` on scheduled custom `BatchValueNotifiable` instances while coalescing downstream invalidations from their notifications. Mid-flush on-demand pulls become active once Phase-1 commits finish.
   - **Phase 2 (rank 1..N)**: Evaluate enqueued derived `*ValueListenable` nodes in ascending `rank` order so all parents settle before any child runs, evaluating and notifying each active node at most once per flush.
   - **Flush observation & re-entrancy**: Reading `.value` on an attached derived node during an active flush while an upstream `version` has already advanced **MUST** pull and recompute that node (and any dirty ancestors) on demand rather than returning a stale cached value. Writes scheduled via `ListenableBatch.schedule` during an active flush **MUST** enqueue for the next flush wave, and a nested `ListenableBatch.run` called inside a listener during an active flush **MUST** hold its writes until that inner batch finishes and merge them into the outer scheduler's next flush wave without interrupting the current rank walk. A derived node whose listener count drops to `0` during a flush **MUST** be skipped before its rank executes, and exceeding the bounded consecutive wave limit (100 waves) **MUST** throw a `StateError` after resetting scheduler state.
5. **External `ValueListenable` adaptation**: A process-wide `Expando<_ExternalSourceAdapter>` **MUST** adapt plain external `ValueListenable` instances (those not implementing `BatchValueNotifiable`) into a shared rank-0 node per instance (attaching lazily on first consumer and detaching at zero consumers), ensuring diamonds and `ListenableBatch.run` deduplication over external Flutter listenables (`ValueNotifier`, `TextEditingController`) remain glitch-free without leaking memory. Direct listeners attached to a plain Flutter `ValueNotifier` still fire synchronously on write; `ListenableBatch.run` defers and deduplicates all `fp_listenable` derived nodes downstream of `_ExternalSourceAdapter`.
6. **Zero-cost unobserved writes & equality filtering**: `BatchValueNotifier` **MUST** check `identical` first and **MUST NOT** invoke custom `equals` or `==` during `flushBatch()` while `hasListeners == false` (zero attached listeners and zero active derived dependents); it still increments `version` when the committed value changes reference so detached readers observe fresh inputs. When `equals` (or `==` when `equals` is omitted) returns `true` for a recomputed derived value, the node **MUST** retain its previously cached value instance, **MUST NOT** increment `version`, and **MUST NOT** notify downstream listeners.
7. **Exception-safe batching, flush recovery & notifier disposal**: Nested `ListenableBatch.run()` increments a depth counter and flushes inside `finally`, guaranteeing cleanup if the callback throws. If `flushBatch()`, a transform/combiner, `equals`, a listener throws during a flush, or the re-entrant wave limit triggers, the scheduler **MUST** still reset its active flush state and clear pending queues in `finally` so subsequent updates and batches recover cleanly. `BatchValueNotifier.dispose()` sets `isDisposed` to true, ignores subsequent writes and `addListener` calls, and keeps `removeListener` a safe no-op. `BatchValueNotifier.readOnly` **MUST** return a stable (cached) wrapper instance per notifier that cannot be cast to `BatchValueNotifier<T>` or `BatchValueNotifiable<T>` while participating natively in two-phase flushes, `version` checks, and `ValueGraphShape` (where `ValueGraphShape.sources` **MUST NOT** unwrap `readOnly` views into writable notifiers).
8. **Widget selector contract**: `ValueListenableSelector` **MUST** attach in `initState`, skip `setState` when selected output is equal per `equals`/`==`, re-subscribe cleanly in `didUpdateWidget` if `valueListenable` changes, re-evaluate `selector(valueListenable.value)` immediately whenever `valueListenable` or `selector` changes (preventing stale item data when a reused widget binds a new key or filter), reuse static `child`, and detach in `State.dispose()`.

## Constraints & Trade-offs

- **Self-implemented (~200-250 LOC) over third-party reactive packages**: Existing `ValueListenable` operator libraries lack cross-source atomic `ListenableBatch.run()` and rank-ordered diamond glitch-freedom while bundling mutable collection types, whereas ambient-tracking reactive libraries introduce a parallel reactive primitive rather than pure algebraic `ValueListenable` composition matching `fp_di`.
- **Read-only `*ValueListenable` naming over writable `*ValueNotifier`**: Flutter treats `ValueListenable` as read-only and `ValueNotifier` as writable. Naming derived classes `MapValueListenable`, `DistinctValueListenable`, and `CombiningValueListenable2..8` prevents caller confusion about mutability.
- **Sibling Flutter package boundary**: Keeping `fp_listenable` separate from pure-Dart `fp_di` upholds [Project architecture](../../architecture/spec.md)'s rule that `fp_di` never depends on Flutter.

## Verification

Every criterion in [requirements.md](requirements.md#verification) binds to automated tests and checks in `fp_listenable` following [Test specification](../../verification/test/spec.md):

- <a id="v-t-rt-vl-001"></a>**V-T-RT-VL-001** — `[test]` Algebraic law property suite
  - **Layer:** unit + property (`kiri_check`)
  - **Target:** `ConstantValueListenable`, `BatchValueNotifier`, `MapValueListenable`, `DistinctValueListenable`, `CombiningValueListenable2..8`, and `map` / `distinct` / `zip` / `mapN`
  - **Files:** `packages/fp_listenable/test/laws_test.dart` (mirroring `fp_di`'s `laws_test.dart`)
  - **Pass:** generated pure DAGs and random write histories satisfy functor identity, functor composition, product associativity (arity 2..8), left/right unit, and idempotent `distinct`.
- <a id="v-t-rt-vl-002"></a>**V-T-RT-VL-002** — `[test]` Zero-cost construction, auto attach/detach, `readOnly` encapsulation, and notifier disposal
  - **Layer:** unit
  - **Target:** derived graph listener lifecycle, `BatchValueNotifier.readOnly`, and `BatchValueNotifier.dispose()`
  - **Files:** `packages/fp_listenable/test/lifecycle_test.dart`
  - **Pass:** upstream listener count stays `0` on construction, transitions `0 -> 1` on first downstream listener, returns to `0` on last removal, re-attaches cleanly, returns a stable cached `readOnly` instance (`identical(n.readOnly, n.readOnly)`), rejects `notifier.readOnly is BatchValueNotifier` and `notifier.readOnly is BatchValueNotifiable`, ignores writes/`addListener` after `dispose()`, and keeps `removeListener` safe.
- <a id="v-t-rt-vl-003"></a>**V-T-RT-VL-003** — `[test]` Version-stamped memoization, equality skip, and error isolation
  - **Layer:** unit
  - **Target:** attached/detached `.value` caching, custom `ValueEquals`, transform exception recovery
  - **Files:** `packages/fp_listenable/test/memoization_test.dart`
  - **Pass:** repeated attached/detached reads (including multi-hop detached chains) increment transform call count at most once per version change; equal outputs emit `0` downstream notifications and retain the previously cached value instance (`identical`); unobserved writes invoke custom `equals` `0` times; thrown transform errors propagate without corrupting prior cache, and initial-read throws leave the node uninitialized for subsequent retry.
- <a id="v-t-rt-vl-004"></a>**V-T-RT-VL-004** — `[test]` Diamond glitch-freedom, custom `BatchValueNotifiable`, external adaptation, and `ListenableBatch.run()` recovery
  - **Layer:** unit + fuzz (`kiri_check`)
  - **Target:** two-phase rank-ordered scheduler, custom `BatchValueNotifiable` + `ListenableBatch.schedule`, `_ExternalSourceAdapter` `Expando`, `ListenableBatch.run()` read-your-own-writes, detached non-poisoning, mid-flush consistency, nested re-entrant batches, wave limit guard, and exception recovery
  - **Files:** `packages/fp_listenable/test/diamond_batch_test.dart`
  - **Pass:** generated and fixed diamond graphs (over `BatchValueNotifier`, `BatchValueNotifier.readOnly`, custom `BatchValueNotifiable`, and plain `ValueNotifier`) expose staged writes via `.value` inside `ListenableBatch.run()`, keep attached derived nodes on committed snapshots until flush, do not poison detached caches across `1 -> 2 -> 1` writes, commit rank-0 updates first, evaluate derived nodes and invoke listeners at most once per wave, pull on demand when read mid-flush, merge nested `ListenableBatch.run` writes cleanly into the next wave, skip nodes detached mid-flush, throw `StateError` past 100 re-entrant waves, and recover scheduler state cleanly after exceptions.
- <a id="v-t-rt-vl-005"></a>**V-T-RT-VL-005** — `[test]` Static `ValueGraphShape` inspection
  - **Layer:** unit
  - **Target:** `ValueGraphShape.of`, `sources`, `depth`, `nodeCount`, `hasDiamond`, `toMermaid`, `toJsonObject`, `toJson`
  - **Files:** `packages/fp_listenable/test/shape_graph_test.dart`
  - **Pass:** shape metadata and JSON/Mermaid exports match expected topology with `0` transform calls and `0` upstream listener attachments, `sources` never unwraps `readOnly` views, and graphs mixing a notifier and its `readOnly` view deduplicate them across `nodeCount` / `hasDiamond` / exports.
- <a id="v-t-rt-vl-006"></a>**V-T-RT-VL-006** — `[test]` `ValueListenableBuilder` and `ValueListenableSelector` widget behavior
  - **Layer:** widget
  - **Target:** `ValueListenableBuilder`, `ValueListenableSelector` wired to `BatchValueNotifier`, `BatchValueNotifier.readOnly`, custom `BatchValueNotifiable`, `MapValueListenable`, `DistinctValueListenable`, and `CombiningValueListenable2..8`
  - **Files:** `packages/fp_listenable/test/widget_selector_test.dart`
  - **Pass:** unrelated source changes trigger `0` child rebuilds; static `child` widget instance stays `identical`; `didUpdateWidget` swaps listeners cleanly on source swap and immediately updates the selected value when `selector` changes on the same source; unmounting drops upstream listener counts to `0`.
- <a id="v-t-rt-vl-007"></a>**V-T-RT-VL-007** — `[test]` Stateful model-based property suite (`kiri_check/stateful_test`)
  - **Layer:** stateful property (`kiri_check`)
  - **Target:** interleaved lifecycle, batching, coalescing, mid-flush pulls, re-entrancy, disposal, and static shape over generated DAGs
  - **Files:** `packages/fp_listenable/test/stateful_property_test.dart`
  - **Pass:** all generated command sequences satisfy reference-model equivalence, at-most-once evaluation/notification per wave, exact listener ref-counting, and all coverage floors.
- <a id="v-t-rt-vl-008"></a>**V-T-RT-VL-008** — `[test]` TLA+ formal model verification (`Listenable.tla`)
  - **Layer:** formal (`TLC`)
  - **Target:** two-phase rank-ordered scheduler, Phase 1a/1b commit-before-notify, attach/detach lifecycle, detached multi-hop memoization, mid-flush pull, next-wave promotion, and flush abort cleanup
  - **Files:** `verification/tla/listenable/Listenable.tla`, `verification/tla/listenable/scenarios.json`
  - **Pass:** `ListenableConforming`, `ListenableAbortConforming`, `ListenableProgress`, all 3 witness scenarios, and all 6 negative controls exit `0` with `ok` under `verification/check.dart`.
- <a id="v-l-rt-vl-001"></a>**V-L-RT-VL-001** — `[lint]` Spec validation, vocabulary check, and Dart static analysis
  - **Layer:** lint + static-analysis
  - **Target:** `specs/runtime/listenable` and `packages/fp_listenable`
  - **Pass:** `dart run agents/scripts/validate_specs.dart --final specs/runtime/listenable`, `dart run agents/scripts/check_vocabulary.dart --prose`, and `dart analyze` exit `0` with zero warnings or issues.
