---
type: log
title: "Typed Path Algebra — Decision Log"
description: "Accepted design decisions for fp_path."
tags: [path, log]
---

# Typed Path Algebra — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-06] decision | Model route paths as a sealed PatternPath and CanonicalPath ADT without codegen

- Context: Raw string paths blur route templates and concrete URLs and hide missing parameters until runtime, while code-generated routers add mandatory `build_runner` overhead.
- Decision: Implement `RouteablePath` as a sealed pure-Dart ADT splitting `PatternPath` (template) from `CanonicalPath` (bound URL), using `/` and `&` operators and `PathCodec<T>` codecs with zero runtime dependencies.
- Consequences: Eliminates pattern-versus-concrete equality bugs and catches missing required parameters eagerly at construction time without code generation.

## [2026-12-09] decision | Enforce type-safe toCanonical bindings, type-first MappedPathCodec, and const slots

- Context: `PatternPath.toCanonical` took untyped `Map<String, Object?>` inputs while `CanonicalPath` readers were typed, built-in `PathCodecs` were `static final` rather than `static const`, top-level `pathParam`/`queryParam`/`optionalQueryParam` functions duplicated constructors, `PathCodec` lacked invariant composition, `PatternPath` lacked `toString()`, and aliases did not check parameter completeness until runtime parsing.
- Decision: Replace untyped `toCanonical` maps with `Iterable<PathParamValue<Object?>>` and `Iterable<QuerySlotValue<Object?>>` backed by `.withValue(T)`. Introduce `sealed PathCodec<T>`, `const MappedPathCodec<S, T>`, and `PathCodecAlgebra.imap`. Make built-in `PathCodecs` (`string`, `integer`, `doubleValue`, `boolean`) `static const`, remove top-level slot factory functions, add `PatternPath.toString()`, and assert primary path parameter completeness for aliases in `withAliases` and `PatternPathParser`.
- Consequences: `fp_path` aligns with `fp_di` and `fp_signal` type-first algebra and `const` slot ergonomics, eliminating untyped binding typos at compile time and surfacing invalid aliases in debug builds.
- References: [spec](spec.md), [path_slots.dart](../../../packages/fp_path/lib/src/path_slots.dart), [routeable_path.dart](../../../packages/fp_path/lib/src/routeable_path.dart).
