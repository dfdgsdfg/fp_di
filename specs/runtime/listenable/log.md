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
