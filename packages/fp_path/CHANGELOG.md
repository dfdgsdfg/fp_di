# Changelog

All notable changes to this package will be documented in this file.

## 0.2.0

- Upgrade `RouteablePath<P>`, `PatternPath<P>`, and `CanonicalPath<P>` to
  strongly-typed generics with existential aliases (`AnyRouteablePath`,
  `AnyPatternPath`, `AnyCanonicalPath`).
- Replace `Object` `/` concatenation, `&`, `PathParamValue`, `QuerySlotValue`,
  `.withValue`, `pathOf`, and `queryOf` with compile-time-safe `operator /(String)`,
  `.literal(String)`, `.param`, `.query`, `.optionalQuery` (flat Record
  accumulation for arities 0..8 and nested fallback beyond 8), `.imap<R>`,
  `PatternPath<P>.parseUri`, `CanonicalPath<P>.params`, and
  `CanonicalPath.match<R>`.
- Restrict zero-argument `toCanonical()` and `toUri()` to `PatternPath<()>`
  (`EmptyPatternPath`) and literal fixture mutation (`/`, `withQuery`) to
  `CanonicalPath<()>` (`EmptyCanonicalPath`).
- Enforce compile-time payload type equivalence in
  `PatternPath<P>.withAliases(List<PatternPath<P>>)` with downstream combinator
  propagation, additive chaining, and recursive nested-alias flattening.
- Replace erased `Object? metadata` on `PathParam` and `QuerySlot` with
  strongly-typed `TaggedPathParam<T, M>`, `TaggedQueryParam<T, M>`, and
  `TaggedOptionalQueryParam<T, M>`.
- Depend on `fp_key: ^0.1.1`, re-export `package:fp_key/contract.dart`, and
  expose cached `RouteablePath.identityKey` (`O(n)` via `IdentityKey.fromSegments`,
  disjoint `PatternPath` namespace at `/`, sorted query slots/entries).
- Fix `PathCodecs.enumByName` structural equality via `_EnumByNamePathCodec<E>`.
- Add `PathCodecs.nonEmptyString`, reject empty `ParamSegment` encodings and
  inbound empty path parameter segments (closing `G-FP-PTH-001` while allowing
  empty query parameter values with `PathCodecs.string`), and add
  `PatternPath.pathTemplate` (query-free template string).
- Bundled Dart `package:skills` Agent Skill (`skills/fp-path-routing`).

## 0.1.0

- Initial release with sealed `RouteablePath` ADT (`PatternPath` and
  `CanonicalPath`).
- `const` slot declarations (`PathParam`, `QueryParam`, `OptionalQueryParam`)
  with type-safe bindings (`PathParamValue`, `QuerySlotValue`, `.withValue`).
- `sealed class PathCodec<T>`, built-in `const` `PathCodecs` (`string`,
  `integer`, `doubleValue`, `boolean`, `enumByName`), `const MappedPathCodec`,
  and `.imap` invariant codec derivation.
- Route composition with `/` and `&`, `PatternPath.toString()` template
  formatting, `toCanonical` validation, and `PatternPathParser` with
  static-before-parameter precedence and alias normalization.
