# fp_signal - Synchronous reactive signals for Dart

**Pure compositions. Automatic lifecycle. Glitch-free coalescing batches.**

Each `Signal<T>` exposes a synchronous current value (`.value`) and synchronous
invalidation listeners (`addListener` / `removeListener`). Derived expressions
allocate zero upstream listeners at construction, attach upward on the first
listener (`0 -> 1`), detach upward when the last listener leaves (`1 -> 0`),
and flush in ascending topological rank order so downstream diamonds never see
torn state.

```dart
import 'package:fp_signal/fp_signal.dart';

void main() {
  final price = MutableSignal<int>(100);
  final quantity = MutableSignal<int>(2);

  // Derived expressions allocate zero upstream listeners until watched.
  final subtotal = (price.readOnly, quantity.readOnly).zip.mapN(
    (int p, int q) => p * q,
  );
  final label = subtotal.map((int s) => 'Total: $s');

  // Detached reads compute lazily and memoize without retaining listeners.
  print(label.value); // Total: 200
  print(price.hasListeners); // false

  // First listener attaches upward (0 -> 1).
  void onChanged() => print(label.value);
  label.addListener(onChanged); // price.hasListeners == true

  price.value = 150; // prints: Total: 300

  // Last listener detaches upward (1 -> 0).
  label.removeListener(onChanged); // price.hasListeners == false

  price.dispose();
  quantity.dispose();
}
```

`fp_signal` does not import Flutter and depends only on the zero-dependency
[`fp_key`](https://pub.dev/packages/fp_key) and `temporal_prop_core` kernel
packages. Core barrels (`fp_signal.dart`, `contract.dart`, and `tooling.dart`)
re-export `package:fp_key/contract.dart` with zero `temporal_prop_core` imports,
while temporal contracts isolate into `package:fp_signal/temporal.dart` and
test observers isolate into `package:fp_signal/testing.dart`.
[`fp_listenable`](https://pub.dev/packages/fp_listenable) adapts `Signal<T>` to
Flutter `ValueListenable<T>` and `ValueListenableSelector`.

## Why fp_signal

- **Declarative and zero-cost until used.** Constructing `.map`, `.distinct`,
  `.zip.mapN`, or selective expressions attaches zero upstream listeners and
  evaluates nothing until read or listened to.
- **Active-branch-only selective branching.** `.choose`, `.when`, `.orElse`,
  `.select`, and `.branch` subscribe to and evaluate only the selector and
  currently active branch.
- **Automatic ref-counted lifecycle.** Subscriptions cascade up on `0 -> 1` and
  tear down on `1 -> 0`, with rollback if an initial attach throws.
- **Diamond glitch-freedom.** `SignalBatch.run` commits every scheduled source
  before Phase-1 notifications and evaluates derived nodes once in topological
  rank order.
- **Version-stamped memoization.** Repeated reads skip recomputation while
  inputs hold the same version, and `equals` filters redundant downstream
  notifications.
- **Safe at arbitrary depth.** Attach, detach, detached reads, and static shape
  inspection use explicit stacks, handling 10,000-hop chains without stack
  overflow.

## Sources and derived signals

| Construct | Role |
|---|---|
| `WritableSignal<T>` / `MutableSignal<T>` | Write-side interface (`contract.dart`) and writable rank-0 batch source with a cached non-writable `.readOnly` view (`ReadOnlySignal<T>`) |
| `ConstantSignal<T>` / `Signals.constant` | Immutable algebraic identity unit that retains zero listeners |
| `MapSignal<TIn, TOut>` / `.map` | Projects one upstream signal with optional `equals` filtering and `debugLabel` |
| `DistinctSignal<T>` / `.distinct` | Suppresses consecutive equal values per `equals` |
| `CombiningSignal2`..`CombiningSignal8` / `.zip` + `.mapN` | Fuses 2 to 8 signals with synchronous combine semantics |
| `SelectSignal`, `BranchSignal`, `IfSignal`, `OrElseSignal` / `.select`, `.branch`, `.choose`, `.when`, `.orElse` | Dynamic selective branching attaching only to the active branch (`SignalChoice`, `bool`, or nullable source) |
| `BatchSignalNotifiable<T>` | Coordinator interface for custom rank-0 batch sources |
| `SignalBridge<T>` | Interface for adapters wrapping an external observable source while sharing one `UniqueIdentityKey` `sourceIdentity` |
| `SignalIdentityKeyBridge` | `.identityKey` projection returning the opaque nominal `UniqueIdentityKey` shared across `MutableSignal`, `.readOnly`, `SignalBridge` views, and `SignalShapeNode.identityKey` |

## Automatic lifecycle and memoization

- **Attach and detach cascades.** Calling `addListener` on a derived node moves
  the node and its derived ancestors from detached (`0`) to attached (`1`) and
  stamps upstream versions. Calling `removeListener` back to `0` unsubscribes
  every upstream edge that is no longer needed.
- **Detached reads.** Reading `.value` outside listeners validates ancestors once
  per read epoch, memoizes outputs without retaining subscriptions, and computes
  without poisoning caches when called inside a batch.
- **Unobserved equality skipping.** Writing to an unobserved `MutableSignal`
  updates the stored value and skips custom `equals` checks until a listener
  attaches.
- **Disposal.** Calling `dispose()` on a `MutableSignal` freezes its committed
  value, discards any staged write, removes it from batch queues, and drops
  direct listeners while keeping later `removeListener` calls safe no-ops.

## Coalescing batches and diamond glitch-freedom

`SignalBatch.run` delimits a synchronous deferred coalescing batch:

```dart
final a = MutableSignal<int>(10);
final b = a.map((x) => x * 2);
final c = a.map((x) => x + 1);
final d = (b, c).zip.mapN((x, y) => x + y);

SignalBatch.run(() {
  a.value = 20;
  // Direct source reads see staged writes immediately: a.value == 20.
  a.value = 30;
}); // `b`, `c`, and `d` flush once in rank order on exit.
```

Batch rules:

- **Synchronous callbacks only.** Passing an `async` callback or one returning a
  `Future` throws `ArgumentError` and discards pending staged writes from the
  outermost batch.
- **Coalescing, not transactional rollback.** Throwing inside a batch propagates
  the exception without rolling back staged writes; the flush runs in cleanup and
  keeps the callback's exception if a listener also throws.
- **Two-phase rank flush.** Phase 1a commits all scheduled rank-0 sources,
  Phase 1b dispatches direct source listeners, and Phase 2 evaluates dirty
  derived nodes in ascending topological rank order.

## Selective branching

Use `SignalChoice` (`SignalLeft`, `SignalRight`), `.choose`, `.when`, `.orElse`,
`.select`, and `.branch` when a downstream dependency is conditional:

```dart
final useVip = MutableSignal<bool>(false);
final vipPrice = MutableSignal<int>(70);
final regularPrice = MutableSignal<int>(100);

final activePrice = useVip.readOnly.choose(
  onTrue: vipPrice.readOnly,
  onFalse: regularPrice.readOnly,
);
```

Selective invariants:

- **Active-branch-only subscription and evaluation.** Detached reads, two-stage
  mid-flush pulls, and attached propagation skip inactive branches completely.
- **Glitch-free branch switches.** Switching attaches the new branch before
  detaching the old branch, preserving shared ancestors without transient
  `1 -> 0 -> 1` drops and rolling back cleanly if the new branch throws.
- **Over-approximated static shapes.** `SignalShapeGraph.of` inspects all
  declared branches with zero listener attachments and renders selective branch
  edges as dashed `-.->` lines in `toMermaid()`.

## Pure contracts and custom rank-0 sources

Import `package:fp_signal/contract.dart` in domain boundaries, fake stores, or
abstract modules that need `Signal<T>`, `WritableSignal<T>`, `SignalBridge<T>`,
`BatchSignalNotifiable<T>`, or `SignalChoice` without pulling in `SignalBatch`
or combinator implementations.

Implement `Signal<T>` or `WritableSignal<T>` directly only for rank-0 sources
and test fakes (implement `SignalBridge<T>` for covariant diamond deduplication
or `BatchSignalNotifiable<T>` for native `SignalBatch.run` participation). Never
wrap derived signals in external `Signal<T>` decorators, as resetting rank to 0
breaks topological diamond glitch-freedom.

## Temporal contracts and testing

Import `package:fp_signal/temporal.dart` to attach contract-only
`SignalTemporalSpec<T>` values to domain hosts via `SignalTemporalSpecifiable<T>`
without pulling in runtime monitor engines. Unreferenced specs and getters
are stripped by release AOT tree-shaking.

Import `package:fp_signal/testing.dart` in tests to attach
`SignalTemporalObserver<T>` to any `Signal<T>` or `SignalTemporalSpecifiable<T>`
host, project nullable or host records with `projectState` / `liftTo`, and check
safety, transition, past-time LTL, and liveness invariants:

```dart
import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/testing.dart';

final spec = SignalTemporalSpecs.invariant<int>(
  'nonNegative',
  holds: (int v) => v >= 0,
);

final balance = MutableSignal<int>(10);
final observer = SignalTemporalObserver.attach<int>(
  balance.readOnly,
  spec: spec,
);
balance.value = 25;
observer.dispose();
```

## Static shape inspection

Import `package:fp_signal/tooling.dart` to inspect the static DAG of any
composed signal without attaching listeners or running transforms:

```dart
import 'package:fp_signal/tooling.dart';

final shape = SignalShapeGraph.of(label);
print('depth=${shape.depth}, nodes=${shape.nodeCount}, diamond=${shape.hasDiamond}');
print(shape.toMermaid());
print(shape.toJson());
```

`SignalShapeGraph` exposes immutable `nodes`, `sources`, `depth`, `nodeCount`,
and `hasDiamond` fields plus deterministic `toMermaid()`, `toJsonObject()`, and
`toJson()` exports.

## Examples

Each script in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_signal/example)
runs directly on the Dart VM with zero Flutter dependencies:

| Example | Shows |
|---|---|
| [`basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/example/basic.dart) | `MutableSignal`, `.readOnly`, `.map`, `.zip.mapN`, detached reads, and `0 -> 1` / `1 -> 0` attach/detach |
| [`diamond_batch.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/example/diamond_batch.dart) | Diamond glitch-freedom, `SignalBatch.run` staged reads, and `A -> B -> A` coalescing |
| [`custom_batch_source.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/example/custom_batch_source.dart) | Custom `BatchSignalNotifiable` source sharing `SignalBatch.run` with `MutableSignal` and external `Signal`s |
| [`memoization_and_distinct.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/example/memoization_and_distinct.dart) | Multi-hop detached memoization, `.distinct(equals: ...)`, and unobserved equality skipping |
| [`shape_export.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/example/shape_export.dart) | Static `SignalShapeGraph.of` inspection plus Mermaid and JSON export |
| [`selective.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/example/selective.dart) | Active-branch-only `.choose`/`.branch`/`.orElse`, batched switch, and dashed `SignalShapeGraph` edges |

```sh
dart run example/basic.dart
dart run example/diamond_batch.dart
```

## Performance

Cost-bound regression tests live in
[`test/quality/cost_test.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/test/quality/cost_test.dart):

```sh
dart test test/quality/cost_test.dart --concurrency=1 --reporter=expanded
```

Recorded measurements are kept in
[`doc/performance.md`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/doc/performance.md).

## Learn more

- The [core specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/signal/core/spec.md)
  states the laws, batch phase contract, and memory/cost bounds.
- The [signal temporal specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/signal/temporal/spec.md)
  defines contract-only `temporal.dart` isolation, projection, and test observer
  rules.

## Agent Skills

`fp_signal` ships a Dart `package:skills`-compliant Agent Skill under `skills/`:

- [`fp-signal-reactive`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/skills/fp-signal-reactive/SKILL.md) — `MutableSignal`, `.readOnly` views, applicative/selective combinators, `SignalBatch.run`, ref-counted lifecycle, `SignalShapeGraph`, and `temporal.dart` / `testing.dart` verification

Install bundled skills into your workspace with:

```sh
dart run skills@ get
```

## Installation

```sh
dart pub add fp_signal
```

For Flutter, add [`fp_listenable`](https://pub.dev/packages/fp_listenable):

```sh
flutter pub add fp_listenable
```
