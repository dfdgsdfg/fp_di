---
type: requirement
title: "Typed Path Algebra — Requirements"
description: "Requirements for the pure-Dart sealed RouteablePath ADT (fp_path) separating URL pattern schemas from bound canonical paths."
tags: [path, url, adt, fp_path]
id_prefix: "FP-PTH"
---

# Typed Path Algebra — Requirements

[Spec](spec.md) · [Decisions](log.md)

## Problem Statement

String-based URL paths cannot distinguish a route template (`/clubs/:id`) from
a concrete URL (`/clubs/5`), lose parameter slot names after concatenation, and
fail silently at runtime when required path or query parameters are omitted.
Code-generated route builders avoid raw strings only by introducing heavy
`build_runner` dependencies.

Applications need a zero-dependency pure-Dart algebraic path library that
separates route templates from concrete bound paths at compile time, validates
required slots eagerly, parses typed path and query values cleanly, and
supports legacy URL aliases without polluting fallback policies.

## Scope

- Sealed path algebra separating route pattern templates from bound concrete
  canonical paths.
- Typed path parameter slots, required query slots, and optional query slots
  with `const` and algebraic `PathCodec` conversion (`MappedPathCodec`,
  `.imap`) and optional metadata tags (for analytics or inspection).
- Composable DSL operators for building path segments and query schemas, plus
  type-safe slot value bindings (`PathParamValue`, `QuerySlotValue`, `.withValue`).
- Strict conversion from pattern to concrete path (failing fast on missing
  required slots) and reverse projection from concrete path back to its bound
  pattern.
- Legacy URL alias matching that resolves inbound URIs to their canonical
  pattern and bound parameter values.
- App-agnostic path parser contract for inbound URI matching and round-trip
  serialization.

## Out of Scope

- Flutter `Navigator`, `Page`, `Widget`, or route stack mutation (owned by
  [router requirements](../../router/core/requirements.md)).
- App-specific fallback UX, redirects, or analytics SDK calls.
- Code generation via `build_runner`.

## User Stories

- <a id="r-us-fp-pth-001"></a>**R-US-FP-PTH-001** — As a Dart developer, I want route templates and concrete URLs to be distinct compile-time types, so that I never accidentally compare a pattern against a bound URL or lose parameter names.
- <a id="r-us-fp-pth-002"></a>**R-US-FP-PTH-002** — As a route author, I want typed path and query parameter slots with composable `/` and `&` operators and alias support, so that URL construction and inbound deep-link parsing are type-safe without code generation.

## Use Cases

- <a id="r-uc-fp-pth-001"></a>**R-UC-FP-PTH-001** — Compose typed pattern schemas and enforce strict type equality
  - Actor: route author
  - Trigger: composing static literals, typed path slots, and required or optional query slots
  - Preconditions: none
  - Main flow: A pattern **MUST** be immutable and composable with `/` for path segments and `&` for query slots. A pattern and a concrete path with identical URL strings **MUST NOT** compare equal via `==`. Calling `toUri()` on a pattern with unfilled parameter slots **MUST** throw `StateError`.
  - Alternative flows: A static pattern with no parameter or required query slots **MAY** convert to a concrete path with empty arguments.
  - Postcondition: Pattern schemas remain statically distinguishable from concrete URLs.

- <a id="r-uc-fp-pth-002"></a>**R-UC-FP-PTH-002** — Bind patterns into canonical paths with eager validation
  - Actor: caller constructing a concrete URL
  - Trigger: binding path and query values onto a pattern
  - Preconditions: pattern schema declared
  - Main flow: Binding **MUST** take type-safe slot value pairs (`PathParamValue<T>` and `QuerySlotValue<T>` via `.withValue(T)`) and **MUST** validate that every required path slot and required query slot receives a value, throwing `StateError` if any required slot is missing and `ArgumentError` on duplicate slot values. Optional query slots with absent values **MUST** be omitted cleanly. Extra undeclared slot values **MUST** be ignored without polluting the canonical path. A bound canonical path **MUST** preserve its originating pattern so `toPattern()` recovers the pattern identity and typed readers extract decoded values.
  - Alternative flows: Callers **MAY** format any canonical path to a normalized URL string or `Uri` with proper percent-encoding, and **MAY** format a `PatternPath` template with `toString()`. Debug builds **MUST** assert that every alias declares every path parameter required by its primary pattern.
  - Postcondition: Incomplete URLs fail at construction time rather than at deep-link emission time.

- <a id="r-uc-fp-pth-003"></a>**R-UC-FP-PTH-003** — Parse inbound URIs with typed slot decoding and aliases
  - Actor: router parser or JSON deserializer
  - Trigger: matching an inbound `Uri` or URL string against registered patterns
  - Preconditions: parser configured with one or more patterns (with optional aliases)
  - Main flow: The parser **MUST** match static segments and decode typed path and query slots using each slot's codec, dropping undeclared query keys. When a URI matches an alias declared on a pattern, the parser **MUST** return a canonical path bound to the primary canonical pattern. If a required slot fails decoding or no pattern matches, matching **MUST** fail cleanly (returning `null` or a typed failure result) without throwing uncaught format errors.
  - Alternative flows: Literal-only concrete paths built for tests **MUST** report that they lack named parameter bindings.
  - Postcondition: Inbound URIs round-trip cleanly to canonical paths and typed slot values.

## Verification

- <a id="v-t-fp-pth-001"></a>**V-T-FP-PTH-001** `[test]` Given `const` slots with built-in and `MappedPathCodec`/`.imap` codecs, patterns built with `/`, `&`, required slots, and optional query slots, and `.withValue` bindings, when compared against canonical paths, formatted with `toString()`, and converted via `toCanonical`/`toUri`, then `PatternPath == CanonicalPath` is false, duplicate slot bindings throw `ArgumentError`, missing required slots throw `StateError`, optional missing slots drop cleanly, extra undeclared slot values are ignored, and debug builds assert alias parameter completeness. Covers: R-US-FP-PTH-001, R-US-FP-PTH-002, R-UC-FP-PTH-001, R-UC-FP-PTH-002.
- <a id="v-t-fp-pth-002"></a>**V-T-FP-PTH-002** `[test]` Given a parser with primary patterns, typed path/query codecs, and legacy aliases, when matching valid URIs, alias URIs, invalid codec values, and unknown paths, then valid and alias URIs resolve to canonical paths bound to the primary pattern with decoded typed values while invalid or unknown URIs return null without throwing. Covers: R-US-FP-PTH-002, R-UC-FP-PTH-003.
- <a id="v-t-fp-pth-003"></a>**V-T-FP-PTH-003** `[test]` Given percent-encoded path/query values and test-only literal canonical paths, when round-tripped through `toUri()` and parsed back, then encoded values survive losslessly and `hasNamedParams` distinguishes bound paths from literal-only paths. Covers: R-US-FP-PTH-001, R-UC-FP-PTH-002, R-UC-FP-PTH-003.
- <a id="v-l-fp-pth-001"></a>**V-L-FP-PTH-001** `[lint]` Given `packages/fp_path`, when boundary checks and `dart analyze` run, then `fp_path` declares zero runtime dependencies, imports no Flutter library, and passes analysis cleanly. Covers: R-US-FP-PTH-001.
