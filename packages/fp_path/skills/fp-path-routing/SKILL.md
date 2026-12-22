---
name: fp-path-routing
description: >-
  Define compile-time safe typed URL schemas, canonical paths, custom codecs,
  record projections (.imap), and alias-aware URI parsers with fp_path. Use
  when modeling routes, query slots, deep links, or navigation path matching.
---

# `fp_path` Typed URL Routing & Codecs

Follow the sealed ADT and slot-composition rules of `fp_path` to catch missing or
mismatched route arguments at compile time.

## Sealed ADT: `PatternPath<P>` vs. `CanonicalPath<P>`

- **`RouteablePath<P>`** is sealed into two disjoint subtypes:
  - `PatternPath<P>`: Route schema template (e.g. `/clubs/:clubId?mode&page?`).
  - `CanonicalPath<P>`: Concrete URL carrying a decoded payload of type `P`.
- Templates and concrete paths never compare equal.
- Only parameterless `PatternPath<()>` exposes `toUri()`, preventing unbound
  templates from turning into broken URLs at runtime.
- Construct bound URLs via `pattern.toCanonical(payload)`.

## `const` Slots, Metadata, and Domain Codecs

- Declare reusable top-level `const` slots with `PathParam<T>`, `QueryParam<T>`,
  `OptionalQueryParam<T>`, or `Tagged*<T, M>` for typed metadata (for example
  analytics IDs or auth policies).
- Built-in codecs on `PathCodecs`: `string` (empty values allowed in queries,
  non-empty required on `ParamSegment`), `nonEmptyString`, `integer`,
  `doubleValue`, `boolean` (strict `'true'`/`'false'`), and
  `enumByName(values)` (structurally comparable by `values`).
- Derive validated value-object or extension-type codecs with
  `MappedPathCodec<S, T>(source: ..., decode: ..., encode: ...)` or `.imap`.

## Building & Projecting Schemas

- Build paths from `PatternPath.root` using `.literal('seg')` (or `/`),
  `.param(slot)`, `.query(slot)`, and `.optionalQuery(slot)`.
- Slot payloads accumulate into flat Dart 3 Records (for 0..8 slots; nested
  tuples beyond 8). Duplicate parameter or query names fail fast with
  `ArgumentError`.
- Project accumulated tuples into named domain structs/records using
  `pattern.imap<R>(decode: ..., encode: ...)`; ALWAYS pass top-level or `static`
  tear-offs (or reuse a `static final` pattern) because anonymous closures
  break `PatternPath.==` and `CanonicalPath.match`.
- Use `pattern.pathTemplate` when formatting query-free route names (e.g.
  `/clubs/:clubId` for analytics), versus `CanonicalPath.toString()` for
  percent-encoded URLs.

## Inbound Parsing, Aliases, & Narrowing

- Attach legacy URLs to a primary route via `.withAliases([...])` (additive and
  recursively flattened; compile-time payload type parity guaranteed across
  aliases).
- Parse incoming URIs with `PatternPath.parseUri` or `PatternPathParser(routes)`:
  - **Static-first precedence**: Literal segments always beat parameter
    segments regardless of route registration order.
  - **Alias normalization**: Matching an alias returns a reified
    `CanonicalPath<P>` bound to the normalized primary `PatternPath<P>`.
  - Duplicate route templates (including across aliases) throw `ArgumentError`.
- Narrow `AnyCanonicalPath` safely without casts using `parsed.match(pattern)`
  (returns `CanonicalPath<R>?`).
- Derive structured page/route identities directly with `path.identityKey`
  (`fp_key` free-monoid `IdentityKey` re-exported via
  `package:fp_key/contract.dart`).
