---
type: spec
title: "Typed Path Algebra — Spec"
description: "Design of fp_path: sealed RouteablePath ADT, typed path/query codecs, DSL operators, alias matching, and parser contracts."
tags: [path, url, adt, fp_path]
---

# Typed Path Algebra — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`fp_path` is a zero-dependency pure-Dart algebraic path library that models
URL schemas and concrete bound URLs as a sealed `RouteablePath` ADT
(`PatternPath` and `CanonicalPath`). Typed slot codecs (`PathCodec<T>`) decode
and encode path and query parameters without `build_runner`, while `PathParser`
resolves inbound `Uri` inputs (including legacy aliases) into bound canonical
paths.

This design fulfills [the typed path requirements](requirements.md) and records
accepted design choices in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Dart isolate** (`packages/fp_path/`). `fp_path`
owns path schemas, codecs, canonical formatting, and URI matching; it owns no
Navigator state or app redirect policy.

```mermaid
flowchart LR
  subgraph fppath[fp_path - Pure Dart, 0 Runtime Deps]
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

### 1. Sealed `RouteablePath` ADT (`packages/fp_path/lib/src/routeable_path.dart`)

- `sealed class RouteablePath` with two concrete `final` subtypes:
  - `PatternPath`: holds immutable `List<PathSegment>` (`LiteralSegment` or
    `ParamSegment<dynamic>`), immutable `List<QuerySlot<dynamic>>`, and
    immutable `List<PatternPath> aliases`.
    - Static seed: `PatternPath.root`.
    - Operators:
      - `PatternPath operator /(Object segment)` — accepts `String` (literal,
        trimmed/validated non-empty without `/`) or `PathParam<T>`.
      - `PatternPath operator &(QuerySlot<dynamic> slot)` — appends a
        `QueryParam<T>` or `OptionalQueryParam<T>`. Note that in Dart `/` binds
        tighter than `&`, so `PatternPath.root / 'clubs' / clubId & modeQuery`
        parses naturally without extra parentheses.
      - `PatternPath withAliases(List<PatternPath> aliases)` — attaches legacy
        URL templates that resolve back to this primary pattern.
    - Conversion:
      - `CanonicalPath toCanonical({Map<String, Object?> path = const {}, Map<String, Object?> query = const {}})` —
        validates every `PathParam` and required `QueryParam`, encodes values
        via each slot's `PathCodec`, drops missing `OptionalQueryParam`s,
        ignores undeclared keys, and throws `StateError` if any required slot is
        missing or fails encoding.
      - `Uri toUri()` — throws `StateError` if any parameter or required query
        slot exists; otherwise returns the static `Uri`.
  - `CanonicalPath`: holds optional `PatternPath? boundPattern`, immutable
    encoded path segments, immutable encoded query map, and immutable typed
    value maps.
    - Static seed: `CanonicalPath.root` (plus literal composition `operator /`
      and `withQuery` for test fixtures).
    - `bool get hasNamedParams` — true when bound to a `PatternPath` (or
      explicitly carrying named slots), false for ad-hoc literal-only fixtures.
    - `PatternPath toPattern()` — returns `boundPattern` when present, or a
      literal `PatternPath` derived from its segments.
    - Typed readers: `T? pathOf<T>(PathParam<T> param)`,
      `T? queryOf<T>(QuerySlot<T> slot)`, plus raw `String? rawPathValue(String name)`
      and `String? rawQueryValue(String name)`.
    - `Uri toUri()` and `String toString()` — deterministic percent-encoded URL
      serialization.
    - Strict equality: `PatternPath == CanonicalPath` is ALWAYS `false`.

### 2. Typed Slots & Codecs (`packages/fp_path/lib/src/path_slots.dart`)

- `final class PathCodec<T>`: `{required String Function(T) encode, required T? Function(String) decode}`.
  - Built-in codecs: `PathCodecs.string`, `PathCodecs.integer`,
    `PathCodecs.doubleValue`, `PathCodecs.boolean`, `PathCodecs.enumByName<E extends Enum>(List<E> values)`.
- `final class PathParam<T>`: `{required String name, required PathCodec<T> codec, Object? metadata}`.
- `sealed class QuerySlot<T>`:
  - `final class QueryParam<T>` (required)
  - `final class OptionalQueryParam<T>` (optional)
- Convenience constructors: `pathParam<T>(...)`, `queryParam<T>(...)`,
  `optionalQueryParam<T>(...)`.

### 3. Parser Contract & Matching (`packages/fp_path/lib/src/path_parser.dart`)

- `abstract interface class RouteablePathParser`:
  - `CanonicalPath? toCanonicalPath(Uri uri);`
  - `PatternPath? toPatternPath(Uri uri);`
  - `bool isRegistered(RouteablePath path);`
- `final class PatternPathParser implements RouteablePathParser`:
  - Registers a list of primary `PatternPath` specs (rejecting duplicate
    primary/alias normalized templates with `ArgumentError`).
  - Matches literal segments before parameterized segments at equal depth so
    static routes (e.g., `/clubs/new`) win over dynamic routes (`/clubs/:id`).
  - Matches aliases and emits a `CanonicalPath` whose `boundPattern` is the
    **primary** `PatternPath`.

## Runtime Behavior

### Inbound URI Parse & Alias Normalization Flow

```mermaid
sequenceDiagram
  participant Caller as Caller / Router
  participant Parser as PatternPathParser
  participant Spec as Matched Pattern (or Alias)
  participant Codec as PathCodec<T>

  Caller->>Parser: toCanonicalPath(uri)
  Parser->>Spec: match normalized path segments (static before param)
  alt no match
    Parser-->>Caller: null
  else matched primary or alias
    Parser->>Codec: decode each PathParam and declared QuerySlot
    alt required slot missing or decode returns null
      Parser-->>Caller: null
    else all required slots valid
      Parser-->>Caller: CanonicalPath(boundPattern: primaryPattern, typedValues)
    end
  end
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-fp-pth-001"></a>V-T-FP-PTH-001 — `[test]` Pattern DSL, strict equality, and eager `toCanonical` validation

- **Layer:** unit (Dart VM)
- **Target:** `PatternPath`, `CanonicalPath`, `PathParam`, `QueryParam`, `OptionalQueryParam`
- **Files:** `packages/fp_path/test/routeable_path_test.dart`
- **Fakes / Fixtures:** pure-Dart pattern and codec fixtures
- **Pass:** `PatternPath == CanonicalPath` is false; missing required path or query slots throw `StateError`; missing optional query slots omit cleanly; undeclared extra keys are dropped; `toPattern()` recovers the originating pattern.
- **Evidence:** present

#### <a id="v-t-fp-pth-002"></a>V-T-FP-PTH-002 — `[test]` Inbound URI parsing, static precedence, codecs, and alias normalization

- **Layer:** unit (Dart VM)
- **Target:** `PatternPathParser`, `PathCodecs`
- **Files:** `packages/fp_path/test/path_parser_test.dart`
- **Fakes / Fixtures:** primary + alias pattern registries
- **Pass:** valid and alias URIs return `CanonicalPath` bound to the primary `PatternPath` with decoded typed values; static routes beat parameterized siblings; invalid codec values and unknown paths return `null` without throwing; duplicate templates throw `ArgumentError`.
- **Evidence:** present

#### <a id="v-t-fp-pth-003"></a>V-T-FP-PTH-003 — `[test]` Percent-encoding round-trip and literal-only detection

- **Layer:** unit (Dart VM)
- **Target:** `CanonicalPath.toUri`, `CanonicalPath.hasNamedParams`, `PatternPathParser`
- **Files:** `packages/fp_path/test/routeable_path_test.dart`
- **Fakes / Fixtures:** Unicode/reserved-character path and query values
- **Pass:** special characters round-trip losslessly through `toUri()` and parsing; bound paths report `hasNamedParams == true` while literal-only fixtures report `false`.
- **Evidence:** present

#### <a id="v-l-fp-pth-001"></a>V-L-FP-PTH-001 — `[lint]` Pure-Dart zero-dependency boundary

- **Layer:** static-analysis
- **Target:** `packages/fp_path/`
- **Files:** `agents/scripts/check_boundaries.dart`, `packages/fp_path/pubspec.yaml`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/fp_path` exit 0.
- **Evidence:** present
