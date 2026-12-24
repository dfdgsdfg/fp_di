# fp_listenable - Algebraic ValueListenable composition for Flutter

**Flutter ValueListenables. Pure Signal algebra. Bidirectional zero-duplication bridges.**

`fp_listenable` extends [`fp_signal`](https://pub.dev/packages/fp_signal) `base`
classes directly onto Flutter `ValueListenable<T>` and `ValueNotifier<T>`. You
get `BatchValueNotifier`, `.readOnly` encapsulation, `.map` / `.distinct` /
`.zip` / `.mapN` and Selective (`.choose` / `.when` / `.orElse` / `.select` /
`.branch`) combinators, coalescing `ListenableBatch.run` flushes, inline
`ValueListenableSelector` widgets, and bidirectional `.asValueListenable()` /
`.asSignal()` bridges sharing one scheduler.

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fp_listenable/fp_listenable.dart';

final price = BatchValueNotifier<int>(100);
final quantity = BatchValueNotifier<int>(2);

final ValueListenable<String> summary = (price.readOnly, quantity.readOnly)
    .zip
    .mapN((int p, int q) => 'qty=$q total=${p * q}');

// Update both notifiers in one coalesced batch flush.
void upgradeCart() {
  ListenableBatch.run(() {
    price.value += 50;
    quantity.value += 1;
  });
}
```

## Why fp_listenable

- **Zero duplicated engine logic.** Every `*ValueListenable` extends its
  `fp_signal` `base` class, and `ListenableBatch` delegates directly to
  `SignalBatch`.
- **Same automatic lifecycle and diamond safety.** Derived listenables attach
  upward on `0 -> 1`, detach cleanly on `1 -> 0` when widgets unmount, keep
  inactive selective branches unsubscribed (`0` listeners), and flush once per
  batch wave in topological rank order.
- **Bidirectional Signal ↔ ValueListenable bridges.** Pure-Dart `fp_signal`
  domain stores compose directly with `TextEditingController` or any Flutter
  `ValueListenable<T>` inside a single batch.
- **Inline slice selector.** `ValueListenableSelector` projects a focused value
  with custom `equals` and static `child` reuse.
- **Static DAG tooling.** `package:fp_listenable/tooling.dart` exposes
  `ValueShapeGraph` without attaching listeners or evaluating transforms.

## Derived listenables and batches

| Construct | Role |
|---|---|
| `WritableValueListenable<T>` / `BatchValueNotifier<T>` | Widget-free write contract (`contract.dart`) and `ValueNotifier<T>` extending `MutableSignal<T>` with a cached non-writable `.readOnly` `SignalValueListenable<T>` view |
| `ConstantValueListenable<T>` / `ValueListenables.constant` | Constant `SignalValueListenable<T>` with zero listeners |
| `MapValueListenable<TIn, TOut>` / `.map` | Transforms one `ValueListenable<TIn>` with optional `equals` and `debugLabel` |
| `DistinctValueListenable<T>` / `.distinct` | Suppresses consecutive equal updates |
| `CombiningValueListenable2`..`CombiningValueListenable8` / `.zip` + `.mapN` | Fuses 2 to 8 `ValueListenable` sources in rank order |
| `SelectValueListenable`, `BranchValueListenable`, `IfValueListenable`, `OrElseValueListenable` | Selective `SignalValueListenable` nodes attaching only to active Flutter branches (`.select`, `.branch`, `.choose`, `.when`, `.orElse`) |
| `BatchValueNotifiable<T>` | Coordinator contract for custom `ValueListenable` batch participants |
| `ListenableBatch` | Delegates `isBatching`, `run`, and `schedule` to `SignalBatch` |

All derived `ValueListenable` combinators return `SignalValueListenable<T>` and
never expose mutable `.value=` setters.

## Bridging Signal and ValueListenable

Use `.asValueListenable()` on a `Signal<T>` and `.asSignal()` on any
`ValueListenable<T>`:

```dart
final banner = CombiningValueListenable3<int, int, TextEditingValue, String>(
  source1: domainStore.count.asValueListenable(),
  source2: domainStore.doubled.asValueListenable(),
  source3: textController,
  combiner: (int c, int d, TextEditingValue label) => '${label.text}: $c -> $d',
);
```

Bridge invariants:

- **Identity and unwrap preservation.** Bridging a `Signal` that already
  implements `ValueListenable` returns it directly; bridging an adapter back to
  its original interface unwraps it without adding extra hops.
- **`readOnly` encapsulation.** Calling `.asValueListenable()` on a
  non-writable signal never yields a `ValueNotifier` or writable interface.
- **Diamond deduplication via `SignalBridge` & `fp_key_flutter`.** Covariant
  `.asSignal()` views of one external `ValueNotifier` (for example `Signal<int>`
  and `Signal<Object?>`) share one `UniqueIdentityKey` `sourceIdentity` (matching
  `notifier.identityKey` via `ValueListenableIdentityKeyBridge` without adapter
  allocation and `ValueShapeNode.identityKey`) and attach a single upstream
  listener. `package:fp_listenable/fp_listenable.dart` re-exports
  `fp_key_flutter`, so any signal or listenable `.identityKey` projects cleanly
  to Flutter `LocalKey` via `.toLocalKey()` and unwraps via `.tryToIdentityKey()`.

## Selective branching

Compose `ValueListenable`s (including plain `ValueNotifier` and
`TextEditingController`) conditionally with `SignalChoice` (`SignalLeft`,
`SignalRight`), `.choose`, `.when`, `.orElse`, `.select`, and `.branch`:

```dart
final useCustom = BatchValueNotifier<bool>(false);
final summary = useCustom.readOnly.choose<String>(
  onTrue: customController.map((TextEditingValue v) => v.text),
  onFalse: presetController.map((TextEditingValue v) => v.text),
);
```

Inactive branches keep zero listeners and zero evaluations, `ListenableBatch.run`
flushes branch switches in one widget rebuild, and `ValueShapeGraph.of`
renders selective branch edges as dashed `-.->` lines in `toMermaid()`.

## Pure contracts (`package:fp_listenable/contract.dart`)

Import `package:fp_listenable/contract.dart` in non-widget contracts, domain
interfaces, and fake listenables to depend on `SignalValueListenable<T>`,
`WritableValueListenable<T>`, `BatchValueNotifiable<T>`, `ValueEquals<T>`, and
`package:fp_signal/contract.dart` without pulling in `flutter/widgets.dart`,
`ValueListenableSelector`, or `ListenableBatch`. Implement contracts directly only
for rank-0 sources and test fakes; never wrap derived listenables in external
decorators.

## Temporal contracts and testing

Import `package:fp_listenable/temporal.dart` to re-export
`package:fp_signal/temporal.dart` without adding direct `temporal_prop*`
dependencies. Core barrels (`fp_listenable.dart`, `contract.dart`, and
`tooling.dart`) keep zero temporal imports.

Import `package:fp_listenable/testing.dart` in Flutter tests to attach
`ListenableTemporalObserver<T>` (via `.attach` or `.attachHost`) to any
`BatchValueNotifier`, `readOnly` view, plain `ValueNotifier`, or derived
`ValueListenable`, inside `ListenableBatch.run` or `testWidgets`:

```dart
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';

final total = BatchValueNotifier<int>(0);
final observer = ListenableTemporalObserver.attach<int>(
  total.readOnly,
  spec: SignalTemporalSpecs.invariant<int>('nonNegative', holds: (int v) => v >= 0),
);
ListenableBatch.run(() => total.value = 10);
observer.dispose();
```

Inside `TemporalTestZone.capture` or with `onTemporalViolation`, even plain
`ValueNotifier` violations surface cleanly without triggering spurious
`FlutterError.reportError` failures.

## ValueListenableSelector

`ValueListenableSelector<T, R>` derives a slice inline inside `build`, filters
rebuilds with custom `equals`, and keeps `child` static:

```dart
ValueListenableSelector<CartState, int>(
  valueListenable: cartListenable,
  selector: (CartState s) => s.itemCount,
  equals: (int a, int b) => a == b,
  child: const Icon(Icons.shopping_cart),
  builder: (BuildContext context, int count, Widget? child) {
    return Row(children: <Widget>[child!, Text('$count')]);
  },
)
```

## Static shape inspection

Import `package:fp_listenable/tooling.dart` to inspect any `ValueListenable` DAG
without attaching listeners or evaluating transforms:

```dart
import 'package:fp_listenable/tooling.dart';

final shape = ValueShapeGraph.of(summary);
print('depth=${shape.depth}, nodes=${shape.nodeCount}, diamond=${shape.hasDiamond}');
print(shape.toMermaid());
print(shape.toJson());
```

Unlabelled `.readOnly` views preserve their encapsulated type label
(`BatchValueNotifier<int>.readOnly`), and external Flutter listenables use their
runtime type rather than internal bridge wrapper names.

## Examples

Each file in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_listenable/example)
is a standalone Flutter app verified by a widget test in
[`test/example_test.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_listenable/test/example_test.dart):

| Example | Shows |
|---|---|
| [`main.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_listenable/example/main.dart) | Diamond DAG with `BatchValueNotifier.readOnly`, `ListenableBatch.run`, and `ValueListenableBuilder` |
| [`selector_list.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_listenable/example/selector_list.dart) | Per-row filtering with `ValueListenableSelector`, custom `equals`, and static `child` reuse |
| [`signal_bridge.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_listenable/example/signal_bridge.dart) | Pure-Dart `fp_signal` store combined with a `TextEditingController` via `.asValueListenable()` and `SignalBatch.run` |
| [`selective_branch.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_listenable/example/selective_branch.dart) | Selective `.choose` switching between two `TextEditingController`s in `ListenableBatch.run` |

This package has no platform folders, so `flutter run` cannot launch an example
directly. Copy a file into `lib/main.dart` of a Flutter app, or run the test
suite:

```sh
flutter test test/example_test.dart
```

## Performance

Adapter overhead and `ValueListenableSelector` rebuild cost tests live in
[`test/cost_test.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_listenable/test/cost_test.dart):

```sh
flutter test test/cost_test.dart --concurrency=1 --reporter=expanded
```

Recorded measurements are stored alongside the `fp_signal` cost suite in
[`fp_signal/doc/performance.md`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_signal/doc/performance.md).

## Learn more

- The [listenable specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/signal/listenable/spec.md)
  states the adapter hierarchy, bridge caching, and selector contracts.
- The [signal temporal specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/signal/temporal/spec.md)
  defines `temporal.dart` contract parity and `ListenableTemporalObserver` rules.

## Agent Skills

`fp_listenable` ships a Dart `package:skills`-compliant Agent Skill under `skills/`:

- [`fp-listenable-flutter`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_listenable/skills/fp-listenable-flutter/SKILL.md) — `BatchValueNotifier`, selective listenables, `ListenableBatch`, `.asValueListenable()`/`.asSignal()` bridges, `ValueListenableSelector`, and `temporal.dart` / `testing.dart` observers

Install bundled skills into your workspace with:

```sh
dart run skills@ get
```

## Installation

```sh
flutter pub add fp_listenable
```
