---
type: spec
title: "Typed Path Algebra — Spec"
description: "Design of fp_path: sealed RouteablePath ADT, typed path/query codecs, DSL operators, alias matching, and parser contracts."
tags: [path, url, adt, fp_path]
---

# Typed Path Algebra — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`fp_path` is a pure-Dart algebraic path library built on `fp_key` that models
URL schemas and concrete bound URLs as a sealed `RouteablePath` ADT
(`PatternPath` and `CanonicalPath`). Typed slot codecs (`PathCodec<T>`) decode
and encode path and query parameters without `build_runner`, while
`RouteablePathParser` resolves inbound `Uri` inputs (including legacy aliases)
into bound canonical paths.

This design fulfills [the typed path requirements](requirements.md) and records
accepted design choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Dart isolate** (`packages/fp_path/`). `fp_path`
owns path schemas, codecs, canonical formatting, and URI matching; it owns no
Navigator state or app redirect policy.

```mermaid
flowchart LR
  subgraph fppath[fp_path - Pure Dart, fp_key Only]
    codec[PathCodec and Built-in Codecs]
    slots[PathParam, QueryParam, OptionalQueryParam]
    adt[RouteablePath: PatternPath & CanonicalPath]
    parser[RouteablePathParser & PatternPathParser]
    codec --> slots
    slots --> adt
    adt --> parser
  end
  caller[Router, Overlay, or Pure Dart Caller] -->|compose / toCanonical / parseUri| fppath
```

## Building Blocks

### 1. Sealed `RouteablePath<P>` ADT (`packages/fp_path/lib/src/routeable_path.dart`)

- `sealed class RouteablePath<P>` with existential aliases
  `AnyRouteablePath = RouteablePath<Object?>`,
  `AnyPatternPath = PatternPath<Object?>`, and
  `AnyCanonicalPath = CanonicalPath<Object?>`. Two concrete `final` subtypes:
  - `PatternPath<P>`: holds immutable `List<PathSegment>` (`LiteralSegment` or
    reified `ParamSegment<T>`), immutable `List<QuerySlot<Object?>>`, immutable
    `List<PatternPath<P>> aliases`, and an internal structural `_PayloadCodec<P>`.
    - Static seed: `PatternPath.root` (`PatternPath<()>`).
    - `IdentityKey get identityKey`: cached $O(n)$ via
      `IdentityKey.fromSegments` under a `TypedIdentityKey<PatternPath<Object?>>`
      namespace with name-sorted `querySlots` (disjoint from
      `CanonicalPath.identityKey` even at `'/'`; excludes `aliases` and `.imap`
      closures).
    - `String get pathTemplate`: deterministic unencoded route template without
      query slots (e.g., `'/'`, `'/clubs/:clubId'`).
    - Static segment builders:
      - `PatternPath<P> operator /(String literal)` and
        `PatternPath<P> literal(String value)` — validates a trimmed non-empty
        `String` without `/`, appends a `LiteralSegment`, and propagates to all
        `aliases`.
    - Flat Record slot accumulators (`PatternPath0`..`PatternPath7` extensions
      for arities 0..8, plus `_AppendFromUnitCodec`, `_PairPayloadCodec`, and
      `_Append3..8PayloadCodec` for fallback beyond 8 slots or after `.imap`):
      - `.param<T>(PathParam<T> param)` — accumulates `T` (non-null); rejects
        empty or duplicate path parameter names with `ArgumentError`.
      - `.query<T>(QueryParam<T> slot)` — accumulates `T` (non-null); rejects
        empty or duplicate query slot names with `ArgumentError`.
      - `.optionalQuery<T>(OptionalQueryParam<T> slot)` — accumulates `T?`
        (nullable); rejects empty or duplicate query slot names with
        `ArgumentError`.
      - Each accumulator propagates itself to every alias in `aliases`.
    - Domain projection:
      - `PatternPath<R> imap<R>({required R? Function(P value) decode, required P Function(R value) encode})` —
        projects `P` into a domain value `R` (or rejects cross-slot invalid
        values by returning `null` from `decode`) and propagates to `aliases`.
    - Aliases and direct parsing:
      - `PatternPath<P> withAliases(List<PatternPath<P>> aliases)` — appends
        and recursively flattens nested aliases while enforcing compile-time
        payload type equivalence across primary and alias patterns.
      - `CanonicalPath<P>? parseUri(Uri uri)` — matches `[this, ...aliases]`
        with static-before-parameter precedence and returns `CanonicalPath<P>?`.
      - `String toString()` — deterministic unencoded template string with
        declared query slots (e.g., `'/'`, `'/clubs/:id'`,
        `'/clubs/:id?mode&page?'`); use `CanonicalPath.toString()` for
        percent-encoded concrete URLs.
    - Conversion extensions:
      - `EmptyPatternPath on PatternPath<()>`: `CanonicalPath<()> toCanonical([() params = ()])`
        and `Uri toUri()`.
      - `BoundPatternPath<P> on PatternPath<P>`: `CanonicalPath<P> toCanonical(P params)`.
        Parameterized patterns do not expose `toUri()`, so calling `toUri()` on
        a parameterized pattern fails at compile time. `toCanonical(P)` encodes
        every slot and throws `StateError` if a slot codec or `.imap` encoder
        throws.
  - `CanonicalPath<P>`: holds optional `PatternPath<P>? boundPattern`, immutable
    encoded path segments, immutable encoded query map, and typed `final P params`.
    - `IdentityKey get identityKey`: cached $O(n)$ structural URL identity via
      `IdentityKey.fromSegments` (`IdentityKey.root` at `'/'`, sorted query
      entries, excludes `boundPattern`).
    - Static seed: `CanonicalPath.root` (`CanonicalPath<()>`), with
      `EmptyCanonicalPath on CanonicalPath<()>` exposing `operator /(String)`
      and `withQuery(String, String)` that clear `boundPattern` so literal
      fixtures never corrupt bound schemas.
    - `bool get hasNamedParams` — true when bound to a `PatternPath<P>` (or
      carrying named slots), false for ad-hoc literal-only fixtures.
    - `PatternPath<P> toPattern()` — returns `boundPattern` when present, or a
      literal `PatternPath<()>` derived from its segments.
    - `CanonicalPath<R>? match<R>(PatternPath<R> pattern)` — narrows an
      existential `CanonicalPath<Object?>` to `CanonicalPath<R>?` when
      `boundPattern == pattern` without caller casts.
    - Raw readers: `String? rawPathValue(String name)` and
      `String? rawQueryValue(String name)`.
    - `Uri toUri()` and `String toString()` — deterministic percent-encoded URL
      serialization.
    - Strict equality: `PatternPath<P> == CanonicalPath<P>` is ALWAYS `false`.

### 2. Typed Slots & Codecs (`packages/fp_path/lib/src/path_slots.dart`)

- `sealed class PathCodec<T>`: `const factory PathCodec({required String Function(T) encode, required T? Function(String) decode})`.
  - `final class MappedPathCodec<S, T> extends PathCodec<T>`: `const MappedPathCodec({required PathCodec<S> source, required T? Function(S) decode, required S Function(T) encode})`.
  - `extension PathCodecAlgebra<T> on PathCodec<T>`: `imap<R>({required R? Function(T) decode, required T Function(R) encode})` delegating to `MappedPathCodec<T, R>`.
  - Built-in codecs: `static const` `PathCodecs.string`,
    `PathCodecs.nonEmptyString`, `PathCodecs.integer`,
    `PathCodecs.doubleValue`, `PathCodecs.boolean`, plus structurally
    comparable `PathCodecs.enumByName<E extends Enum>(List<E> values)`. Note
    that `MappedPathCodec` and `.imap` compare closures by identity; pass
    top-level or `static` tear-offs when schema equality is needed.
- `sealed class PathParam<T>`: `const factory PathParam({required String name, required PathCodec<T> codec})` and
  `final class TaggedPathParam<T, M> extends PathParam<T>` carrying typed non-null `final M metadata`.
- `sealed class QuerySlot<T>`:
  - `sealed class QueryParam<T>` (`const`, required) + `final class TaggedQueryParam<T, M>`.
  - `sealed class OptionalQueryParam<T>` (`const`, optional) + `final class TaggedOptionalQueryParam<T, M>`.

### 3. Parser Contract & Matching (`packages/fp_path/lib/src/path_parser.dart`)

- `abstract interface class RouteablePathParser`:
  - `CanonicalPath<Object?>? toCanonicalPath(Uri uri);`
  - `PatternPath<Object?>? toPatternPath(Uri uri);`
  - `bool isRegistered(RouteablePath<Object?> path);`
- `final class PatternPathParser implements RouteablePathParser`:
  - Registers `List<PatternPath<Object?>>` primary schemas (rejecting duplicate
    primary/alias normalized templates with `ArgumentError`).
  - Matches literal segments before parameterized segments at equal depth so
    static routes (e.g., `/clubs/new`) win over dynamic routes (`/clubs/:id`).
  - Matches aliases and emits a reified `CanonicalPath<P>` bound to the
    **primary** `PatternPath<P>`.

## Algebraic Laws

| Structure | Law / Contract | Preconditions & Explicit Non-Laws |
|---|---|---|
| **Partial Prism (`PathCodec<T>`)** | `codec.decode(codec.encode(v)) == v` | Holds on valid domain values `v`; `PathCodecs.doubleValue` excludes `double.nan` (`NaN != NaN`) |
| **Invariant Functor (`imap`)** | `c.imap(decode: (x) => x, encode: (x) => x) ≡ c`, `(c.imap(decode: d1, encode: e1)).imap(decode: d2, encode: e2) ≡ c.imap(decode: composeOpt(d2, d1), encode: (z) => e1(e2(z)))` | Holds on `PathCodec<T>` and `PatternPath<P>` for partial `decode` and total inverse `encode` |
| **Indexed Monoid Action (`/`)** | `PatternPath.root` (`PatternPath<()>`) acts as the empty segment identity; valid literal segments append associatively to the segment list without altering `P` | Rejects empty strings or strings containing `/` with `ArgumentError` |
| **Alias Homomorphism** | `(p.withAliases(A) / s) ≡ (p / s).withAliases(A.map((a) => a / s))` (and symmetrically for `.param`, `.query`, `.optionalQuery`, `.imap`) | Every builder combinator distributes into `aliases` in declaration order |
| **Pattern Prism Round-Trip** | `p.parseUri(p.toCanonical(x).toUri()) == p.toCanonical(x)` | Requires valid codec values; `ParamSegment` rejects empty segment encodings (`StateError` on `toCanonical`, `null` on parse), allowing total round-trip without trailing-slash ambiguity |
| **Parser Precedence Order** | `_compareTemplateSegments` defines a strict weak ordering (irreflexive, asymmetric, transitive) ranking literal segments before parameter segments at each index, then shorter paths first | Combined with unique normalized templates in `PatternPathParser`, dispatch is deterministic and order-independent |

**Explicit non-laws:** `PatternPath.withAliases` does not reject duplicate templates locally (only `PatternPathParser` enforces global template uniqueness). `EmptyCanonicalPath` operators (`/` and `withQuery`) intentionally drop `boundPattern` so ad-hoc fixtures cannot forge bound schemas.

## Runtime Behavior

### Inbound URI Parse & Alias Normalization Flow

```mermaid
sequenceDiagram
  participant Caller as Caller / Router
  participant Parser as PatternPathParser
  participant Spec as Matched Pattern (or Alias)
  participant Codec as PathCodec<T> and PayloadCodec

  Caller->>Parser: toCanonicalPath(uri)
  Parser->>Spec: match normalized path segments (static before param)
  alt no match
    Parser-->>Caller: null
  else matched primary or alias
    Parser->>Codec: decode each PathParam, QuerySlot, and .imap projection
    alt required slot missing or decode returns null
      Parser-->>Caller: null
    else valid payload P
      Parser-->>Caller: CanonicalPath<P>(boundPattern: primaryPattern, params: P)
    end
  end
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-fp-pth-001"></a>V-T-FP-PTH-001 — `[test]` Pattern DSL, `const` codecs/slots, flat Records, `.imap`, and typed metadata

- **Layer:** unit (Dart VM)
- **Target:** `PatternPath<P>`, `CanonicalPath<P>`, `PathParam<T>`, `TaggedPathParam<T, M>`, `QueryParam<T>`, `TaggedQueryParam<T, M>`, `OptionalQueryParam<T>`, `TaggedOptionalQueryParam<T, M>`, `MappedPathCodec`, `PathCodecAlgebra.imap`
- **Files:** `packages/fp_path/test/routeable_path_test.dart`
- **Fakes / Fixtures:** pure-Dart `const` pattern, `Tagged*`, and codec fixtures
- **Pass:** `PatternPath == CanonicalPath` is false; `const` slots and `MappedPathCodec`/`.imap` compose cleanly; flat Record accumulation covers arities 0..8 and nested fallback at 9+; `.imap` transforms and validates cross-slot payloads; optional `null` slots omit cleanly; `CanonicalPath<P>.params` returns typed values and `match<R>` narrows cleanly; `EmptyCanonicalPath` drops `boundPattern`; aliases propagate downstream combinators.
- **Evidence:** present

#### <a id="v-t-fp-pth-002"></a>V-T-FP-PTH-002 — `[test]` Inbound URI parsing, static precedence, codecs, and alias normalization

- **Layer:** unit (Dart VM)
- **Target:** `PatternPath.parseUri`, `PatternPathParser`, `PathCodecs`, `MappedPathCodec`
- **Files:** `packages/fp_path/test/path_parser_test.dart`
- **Fakes / Fixtures:** primary + alias pattern registries
- **Pass:** valid and alias URIs return reified `CanonicalPath<P>` bound to the primary `PatternPath<P>` with decoded typed payloads (including `MappedPathCodec` and `.imap` codecs); static routes beat parameterized siblings; invalid codec or projection values and unknown paths return `null` without throwing; duplicate templates throw `ArgumentError`.
- **Evidence:** present

#### <a id="v-t-fp-pth-003"></a>V-T-FP-PTH-003 — `[test]` Percent-encoding round-trip and literal-only detection

- **Layer:** unit (Dart VM)
- **Target:** `CanonicalPath.toUri`, `CanonicalPath.hasNamedParams`, `PatternPathParser`
- **Files:** `packages/fp_path/test/routeable_path_test.dart`
- **Fakes / Fixtures:** Unicode/reserved-character path and query values
- **Pass:** special characters round-trip losslessly through `toUri()` and parsing; bound paths report `hasNamedParams == true` while literal-only fixtures report `false`.
- **Evidence:** present

#### <a id="v-l-fp-pth-001"></a>V-L-FP-PTH-001 — `[lint]` Pure-Dart `fp_key`-only boundary

- **Layer:** static-analysis
- **Target:** `packages/fp_path/`
- **Files:** `agents/scripts/check_boundaries.dart`, `packages/fp_path/pubspec.yaml`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/fp_path` exit 0.
- **Evidence:** present
