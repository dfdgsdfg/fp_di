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

## [2026-12-10] decision | Upgrade RouteablePath to strongly-typed PatternPath<P>, CanonicalPath<P>, and typed slot metadata

- Context: Non-generic `PatternPath` and `CanonicalPath` accepted `Object` segments in `/`, erased slots to `ParamSegment<dynamic>` and `QuerySlot<dynamic>`, checked missing/duplicate/foreign slots only at runtime in `toCanonical`, cast slot reads via `T? pathOf<T>` / `queryOf<T>`, erased slot `metadata` to `Object?`, and checked alias parameter parity only in debug `assert`.
- Decision: Parameterize `RouteablePath<P>`, `PatternPath<P>`, and `CanonicalPath<P>` with flat Dart 3 Record accumulation (arities 0..8 via `PatternPath0`..`PatternPath7` extensions and nested tuple fallback beyond 8), `.literal(String)` + `operator /(String)`, `.param`/`.query`/`.optionalQuery`, `.imap<R>` projection, compile-time `toCanonical(P)` / `EmptyPatternPath.toUri()`, direct `CanonicalPath<P>.params`, safe `CanonicalPath.match<R>`, compile-time `withAliases(List<PatternPath<P>>)` with downstream combinator propagation, and `TaggedPathParam<T, M>` / `TaggedQueryParam<T, M>` / `TaggedOptionalQueryParam<T, M>` subtypes. Remove `PathParamValue`, `QuerySlotValue`, `.withValue`, `pathOf`, and `queryOf`. Defer declaration-site variance (`dart-lang/language#524`) until supported by Dart.
- Consequences: Missing parameters, duplicate slots, wrong slot types, non-string segments, invalid `toUri()` calls, and mismatched aliases become compile-time errors while removing runtime binding hash-map allocations. `dangular_router` upgrades to `RouteDefinition<P>`.
- References: [spec](spec.md), [requirements](requirements.md), [path_slots.dart](../../../packages/fp_path/lib/src/path_slots.dart), [routeable_path.dart](../../../packages/fp_path/lib/src/routeable_path.dart), [path_parser.dart](../../../packages/fp_path/lib/src/path_parser.dart).

## [2026-12-22] decision | Resolve G-FP-PTH-001, add structural enumByName equality, cache O(n) identityKey, and release fp_path 0.2.0 fixes

- Context: Code review against `fp_path` + `fp_key` found: (1) `PathCodecs.enumByName` returned anonymous closures breaking `PatternPath.==`, (2) `PatternPath.root.identityKey` collided with `CanonicalPath.root.identityKey` at `'/'`, (3) empty `ParamSegment` values broke round-trip parsing (`G-FP-PTH-001`) and produced ambiguous `'/'` URIs, (4) `RouteablePath.identityKey` reallocated O(n^2) lists on each call, (5) `withAliases` overwrote prior aliases and ignored nested aliases, and (6) `PatternPath` lacked a query-free template string getter.
- Decision: Implement structural `_EnumByNamePathCodec<E>` (and document `.imap` tear-off / `static final` usage); namespace and sort `PatternPath.identityKey` under `TypedIdentityKey<PatternPath<Object?>>`, caching both `PatternPath.identityKey` and `CanonicalPath.identityKey` via `late final` and `IdentityKey.fromSegments`; add `PathCodecs.nonEmptyString` and reject empty `ParamSegment` encodings/segments while keeping empty query values valid under `PathCodecs.string`; make `withAliases` append and recursively flatten nested aliases; add `PatternPath.pathTemplate`; close `G-FP-PTH-001`; and bump `fp_path` to `0.2.0` (`fp_key: ^0.1.1`).
- Consequences: All `PatternPath` prism and equality laws hold without trailing-slash ambiguity, `RouteablePath.identityKey` computes once in O(n), and `fp_path 0.2.0` avoids breaking `0.1.0` pub.dev consumers.
- References: [spec](spec.md), [requirements](requirements.md), [key log](../../key/core/log.md).
