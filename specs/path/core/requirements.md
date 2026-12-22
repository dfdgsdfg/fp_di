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

Applications need a pure-Dart algebraic path library that
separates route templates from concrete bound paths at compile time, validates
required slots eagerly, parses typed path and query values cleanly, and
supports legacy URL aliases without polluting fallback policies.

## Scope

- Sealed generic path algebra separating `PatternPath<P>` schemas from bound
  `CanonicalPath<P>` URLs under `RouteablePath<P>`.
- Typed path parameter slots, required query slots, optional query slots, and
  `Tagged*<T, M>` metadata subtypes with `const` and algebraic `PathCodec<T>`
  (`MappedPathCodec`, `.imap`).
- Composable DSL operators (`/` and `.literal` for static `String` segments,
  `.param`, `.query`, and `.optionalQuery` for flat Dart 3 Record payloads up to
  8 slots with nested fallback beyond 8, and `.imap` for domain projection).
- Compile-time binding (`PatternPath<()>.toCanonical()` / `toUri()` and
  `PatternPath<P>.toCanonical(P)`), direct typed payload access (`params`),
  safe narrowing (`CanonicalPath.match<R>`), and compile-time typed aliases
  (`withAliases(List<PatternPath<P>>)`), and query-free route templates
  (`pathTemplate`).
- Legacy URL alias matching that resolves inbound URIs to their primary pattern
  and bound payload.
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
  - Trigger: composing static literals, typed path slots, query slots, and `.imap` projections
  - Preconditions: none
  - Main flow: A pattern **MUST** be immutable. It **MUST** compose `String` literals with `/` or `.literal`, typed slots with `.param`, `.query`, and `.optionalQuery`, and domain projections with `.imap`. A pattern and a canonical path with identical URL strings **MUST NOT** compare equal via `==`. Only a parameter-free `PatternPath<()>` **MUST** expose zero-argument `toCanonical()` and `toUri()`. Calling `toUri()` on a parameterized `PatternPath<P>` **MUST** fail at compile time.
  - Alternative flows: A parameter-free pattern with no parameter or required query slots **MAY** convert to a canonical path without arguments.
  - Postcondition: Pattern schemas remain statically distinguishable from concrete URLs, and incomplete routes cannot invoke `toUri()`.

- <a id="r-uc-fp-pth-002"></a>**R-UC-FP-PTH-002** — Bind patterns into canonical paths with compile-time validation
  - Actor: caller constructing a concrete URL
  - Trigger: binding a typed payload onto a pattern
  - Preconditions: pattern schema declared
  - Main flow: Binding **MUST** accept the pattern's strongly-typed payload `P` via `toCanonical(P)`. Missing required slots, duplicate slot bindings, and foreign slot mixing **MUST** be rejected at compile time. Optional query slots **MUST** map to nullable `T?` fields in `P` and omit cleanly when `null`. Codec or projection encode errors **MUST** throw `StateError`. A bound `CanonicalPath<P>` **MUST** preserve its originating `boundPattern` so `toPattern()` recovers it, expose `P params` without casts, and support safe existential narrowing via `match<R>(PatternPath<R>)`.
  - Alternative flows: Callers **MAY** format any `CanonicalPath<P>` to a normalized URL string or `Uri` with percent-encoding, and **MAY** format a `PatternPath<P>` template with `pathTemplate` (segments only) or `toString()`. Literal fixture helpers (`/` and `withQuery`) **MUST** apply only to `CanonicalPath<()>`. Aliases **MUST** match the primary pattern's payload type `P` at compile time via `withAliases(List<PatternPath<P>>)`, append recursively flattened nested aliases, and propagate subsequent combinators. `ParamSegment` encoding and parsing **MUST** reject empty segment values while query slots **MAY** hold empty strings under `PathCodecs.string`.
  - Postcondition: Incomplete URLs fail at compile time rather than at deep-link emission time.

- <a id="r-uc-fp-pth-003"></a>**R-UC-FP-PTH-003** — Parse inbound URIs with typed slot decoding and aliases
  - Actor: router parser or JSON deserializer
  - Trigger: matching an inbound `Uri` or URL string against registered patterns
  - Preconditions: parser configured with one or more patterns (with optional aliases)
  - Main flow: Both `PatternPath<P>.parseUri(Uri)` and `RouteablePathParser` **MUST** match static segments ahead of parameterized segments. Both **MUST** decode typed path slots, query slots, and `.imap` projections, and drop undeclared query keys. When a URI matches an alias, parsing **MUST** return a `CanonicalPath<P>` bound to the primary pattern with its reified type `P` preserved. If a required slot is absent, a codec or projection returns `null`, or no pattern matches, parsing **MUST** return `null` without throwing uncaught format errors.
  - Alternative flows: Literal-only concrete paths built for tests **MUST** report that they lack named parameter bindings.
  - Postcondition: Inbound URIs round-trip cleanly to canonical paths and typed payloads.

## Verification

- <a id="v-t-fp-pth-001"></a>**V-T-FP-PTH-001** `[test]` Given `const` plain and `Tagged*` slots with built-in and `MappedPathCodec`/`.imap` codecs, patterns built with `/`, `.literal`, `.param`, `.query`, `.optionalQuery`, and `.imap` across arities 0..9+, when compared against canonical paths, formatted with `toString()`, and bound via `toCanonical`, then `PatternPath == CanonicalPath` is false, `params` returns exact typed payloads, optional `null` slots omit cleanly, `match` narrows safely, encode errors throw `StateError`, and aliases propagate downstream combinators. Covers: R-US-FP-PTH-001, R-US-FP-PTH-002, R-UC-FP-PTH-001, R-UC-FP-PTH-002.
- <a id="v-t-fp-pth-002"></a>**V-T-FP-PTH-002** `[test]` Given `PatternPath.parseUri` and a `PatternPathParser` with primary patterns, typed path/query codecs, `.imap` projections, and legacy aliases, when matching valid URIs, alias URIs, invalid codec or projection values, and unknown paths, then valid and alias URIs resolve to reified `CanonicalPath<P>` instances bound to the primary pattern while invalid or unknown URIs return null without throwing. Covers: R-US-FP-PTH-002, R-UC-FP-PTH-003.
- <a id="v-t-fp-pth-003"></a>**V-T-FP-PTH-003** `[test]` Given percent-encoded path/query values and test-only literal canonical paths, when round-tripped through `toUri()` and parsed back, then encoded values survive losslessly and `hasNamedParams` distinguishes bound paths from literal-only paths. Covers: R-US-FP-PTH-001, R-UC-FP-PTH-002, R-UC-FP-PTH-003.
- <a id="v-l-fp-pth-001"></a>**V-L-FP-PTH-001** `[lint]` Given `packages/fp_path`, when boundary checks and `dart analyze` run, then `fp_path` depends only on pure-Dart `fp_key`, imports no Flutter library, and passes analysis cleanly. Covers: R-US-FP-PTH-001.
