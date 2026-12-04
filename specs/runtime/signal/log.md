---
type: log
title: "Algebraic Signal Composition — Decision Log"
description: "Accepted architectural decisions for the pure-Dart fp_signal package."
tags: [runtime, signal, algebra, dart]
---

# Algebraic Signal Composition — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-04] decision | Define pure-Dart Signal<T> as the synchronous time-axis core for fp_signal and fp_listenable

- Context: Dart standard libraries cover synchronous pull (`Iterable<T>`), single async (`Future<T>`), and async event streams (`Stream<T>`), leaving synchronous time-varying values (`Time -> T`) coupled to Flutter's `ValueListenable<T>` (`package:flutter/foundation.dart`). Implementing the entire push-pull engine inside Flutter-bound `fp_listenable` prevents pure-Dart domain packages, CLI tools, servers, and Dart VM tests from composing synchronous reactive graphs without Flutter, even though the scheduler and algebraic core depend on no Flutter widget or platform APIs.
- Decision: introduce a standalone pure-Dart package `fp_signal` defining `Signal<T>` (`value`, `addListener`, `removeListener` matching Flutter `ValueListenable<T>` signatures), `SignalBatch`, `BatchSignalNotifiable<T>`, `MutableSignal<T>` with a cached `readOnly` view, `base` derived combinator classes (`ConstantSignal`, `MapSignal`, `DistinctSignal`, `CombiningSignal2..8`), `.map` / `.distinct` / `.zip` / `.mapN` chaining extensions, and `SignalGraphShape` tooling. Expose `base class` inheritance points rather than `final class` so `fp_listenable` can implement `ValueListenable<T>` and `ValueNotifier<T>` directly over `fp_signal` with zero scheduler or ref-counting duplication.
- Consequences: pure-Dart domain layers gain first-class algebraic synchronous signals running under `dart test` with zero Flutter dependency; `fp_listenable` shrinks to a thin Flutter adapter (`*ValueListenable extends *Signal implements ValueListenable`, `BatchValueNotifier extends MutableSignal implements ValueNotifier`, bidirectional `asValueListenable()` / `asSignal()` bridges, and `ValueListenableSelector`) sharing one `SignalBatch` transaction coordinator and TLA+/property verification base. The primary trade-offs are explicit `base class` exposure in `fp_signal`, Applicative-only static DAGs (excluding ambient dynamic tracking), and maintaining a package boundary between `fp_signal` and `fp_listenable` just like `fp_di` and `fp_di_flutter`.
