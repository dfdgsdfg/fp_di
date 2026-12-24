---
name: fp-listenable-flutter
description: >-
  Use fp_listenable to compose Flutter ValueListenable graphs with
  BatchValueNotifier, selective branching, ListenableBatch, bidirectional
  .asValueListenable() and .asSignal() bridges, ValueListenableSelector,
  ValueShapeGraph inspection, and temporal.dart / testing.dart observers.
---

# `fp_listenable` Flutter Reactive Adapters

Follow these patterns when integrating `fp_signal` graphs with Flutter widgets
and controllers.

## Core Types & Combinators

- **Pure contract boundary**: Import `package:fp_listenable/contract.dart` in
  non-widget interfaces (`SignalValueListenable`, `WritableValueListenable`,
  `BatchValueNotifiable`, `ValueEquals`) without importing `flutter/widgets.dart`
  or `ListenableBatch`. Only implement contracts for rank-0 sources and fakes;
  do not wrap derived listenables externally.
- **`BatchValueNotifier<T>`**: `ValueNotifier<T>` backed directly by
  `MutableSignal<T>`. Expose `.readOnly` (`SignalValueListenable<T>`) externally
  so widgets cannot mutate `.value`.
- **Derived combinators**: `.map(..., equals: ...)`, `.distinct(equals: ...)`,
  `(a, b).zip.mapN(...)`, selective combinators (`.choose`, `.when`, `.orElse`,
  `.select`, `.branch`), and `ValueListenables.constant` all return non-writable
  `SignalValueListenable<T>` instances with `0 -> 1` attach and `1 -> 0` detach.

## Selective Branching

- Re-exports `SignalChoice`, `SignalLeft`, and `SignalRight` directly from
  `package:fp_listenable/fp_listenable.dart`.
- Keeps inactive Flutter `ValueNotifier` or `TextEditingController` branches
  at zero listeners and flushes branch switches in one `ListenableBatch.run`
  rebuild.
- Dedicated `SignalValueListenable*Selective` extensions avoid ambiguity when
  both `package:fp_signal/fp_signal.dart` and
  `package:fp_listenable/fp_listenable.dart` are imported together.
- **`ListenableBatch.run(() { ... })`**: Coalesces multiple notifier updates into
  one diamond-glitch-free topological flush (delegating directly to `SignalBatch`).
  Pass synchronous closures only.

## Bidirectional Signal ↔ `ValueListenable` Bridges

- **Domain to UI**: Call `.asValueListenable()` on a pure-Dart `Signal<T>` to
  bind domain stores directly into `ValueListenableBuilder` or combinators.
  Bridging a `ReadOnlySignal` never yields a writable `ValueNotifier`.
- **UI to Domain**: Call `.asSignal()` on any Flutter `ValueListenable<T>` (such
  as `TextEditingController` or `Animation<double>`).
- **Identity, deduplication & Flutter keys**: Unwrapping back to the original
  interface returns the underlying object directly. Covariant `.asSignal()`
  views of the same external `ValueNotifier` share one `UniqueIdentityKey`
  `sourceIdentity` via `SignalBridge`, matching direct `.identityKey`
  (`ValueListenableIdentityKeyBridge`) without adapter allocation.
  `fp_listenable.dart` re-exports `fp_key_flutter` so `.identityKey.toLocalKey()`
  and `.tryToIdentityKey()` project and unwrap cleanly with Flutter widget `LocalKey`s.

## Inline Selection & Static Tooling

- Use `ValueListenableSelector<T, R>` inside `build` to select a sub-value,
  filter rebuilds with custom `equals`, and keep expensive `child` subtrees
  static.
- Inspect listenable DAGs without attaching listeners via
  `package:fp_listenable/tooling.dart` (`ValueShapeGraph.of(...)`,
  `toMermaid()`, `toJson()`).

## Temporal Contracts & Testing

- **Contract parity**: Import `package:fp_listenable/temporal.dart` to re-export
  `package:fp_signal/temporal.dart` with zero extra pubspec dependencies.
- **Widget & notifier observer**: Import `package:fp_listenable/testing.dart`
  for `ListenableTemporalObserver<T>` (`attach`, `attachHost`, `recordDispose`,
  `checkQuiescence`, `dispose`) over `BatchValueNotifier`, plain `ValueNotifier`,
  `ListenableBatch.run`, and `testWidgets` (zero spurious `FlutterError` reports
  under `TemporalTestZone.capture` or `onTemporalViolation`).
