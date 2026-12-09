# Changelog

## Unreleased

- Breaking: `PatternPath.toCanonical` now takes type-safe
  `Iterable<PathParamValue<Object?>>` and `Iterable<QuerySlotValue<Object?>>`
  via `slot.withValue(value)` instead of untyped maps.
- Breaking: removed redundant top-level `pathParam`, `queryParam`, and
  `optionalQueryParam` factory functions; use the `const` `PathParam`,
  `QueryParam`, and `OptionalQueryParam` constructors directly.
- Added `sealed class PathCodec<T>`, `const MappedPathCodec<S, T>`, and
  `PathCodecAlgebra.imap` for invariant codec derivation.
- Made built-in `PathCodecs.string`, `PathCodecs.integer`,
  `PathCodecs.doubleValue`, and `PathCodecs.boolean` `static const`.
- Added `PatternPath.toString()` template formatting and debug `assert` checks
  for alias path parameter completeness in `withAliases` and
  `PatternPathParser`.

## 0.1.0

- Initial import into `fp_di_workspace` as `fp_path`.
