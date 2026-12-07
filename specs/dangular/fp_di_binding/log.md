---
type: log
title: "fp_di Binding — Decision Log"
description: "Accepted design decisions for dangular_fp_di and dangular_fp_di_flutter."
tags: [fp-di, binding, log]
---

# fp_di Binding — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Isolate fp_di integration into pure-Dart and Flutter binding packages

- Context: Core `dangular` packages must remain container-agnostic, while `fp_di` users need ergonomic cancellation bridging, `init()`/`dispose()` lifecycle wiring, `ScopeProvider` to `ViewModelScope` integration, and safe session teardown ordering.
- Decision: Add `dangular_fp_di` (pure Dart) and `dangular_fp_di_flutter` (Flutter) as optional binding packages above the core suite, using workspace `dependency_overrides` for sibling local development while keeping package `pubspec.yaml` constraints publish-ready.
- Consequences: Core six packages stay completely free of `fp_di`; `fp_di` users get zero-boilerplate lifecycle safety and `DisposedScopeError`-free session swaps.
